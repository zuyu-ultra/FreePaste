import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Mica
import MicaCore

/// These workflows use local fixtures and named pasteboards only. No Vision
/// model, privacy prompt, general clipboard, or synthetic keystroke is involved.
final class ImageWorkflowTests: XCTestCase, @unchecked Sendable {
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Vestigio-image-workflow-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private static func image(width: Int, height: Int, type: UTType = .png, orientation: Int = 1) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.98, green: 0.42, blue: 0.18, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.12, green: 0.2, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 3, height: height / 2))
        let pixels = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, pixels, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func draft(_ images: [(String, Data)], title: String = "Image") -> ClipDraft {
        ClipDraft(kind: .image, title: title,
                  records: images.map { .init(representations: [.init(type: $0.0, data: $0.1)]) },
                  imageData: images.first.flatMap { ClipboardImage.previewPNG(from: $0.1) })
    }

    @MainActor private func waitUntil(_ condition: @escaping @MainActor () async throws -> Bool,
                                      file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTFail("Image workflow did not finish", file: file, line: line)
    }

    @MainActor func testLegacyOriginalNeverFallsBackToThousandPixelPreview() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard(name: .init("vestigio.tests.\(UUID())")); defer { board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board)
        let original = try Self.image(width: 1800, height: 1200, type: .tiff)
        let item = try await model.repository.upsert(draft([("NeXT TIFF v4.0 pasteboard type", original)]))
        let loaded = try await model.originalImageData(item)
        XCTAssertEqual(loaded, original)
        let pixels = try XCTUnwrap(ClipboardImage.normalizedCGImage(from: loaded))
        XCTAssertEqual(pixels.width, 1800); XCTAssertEqual(pixels.height, 1200)
        let preview = try Data(contentsOf: XCTUnwrap(model.imageURL(item)))
        XCTAssertEqual(ClipboardImage.normalizedCGImage(from: preview)?.width, 1000)
    }

    @MainActor func testCorruptSecondOriginalRejectsPartialCopyAndExport() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard(name: .init("vestigio.tests.\(UUID())")); defer { board.releaseGlobally() }
        board.setString("Keep the user's previous copy", forType: .string)
        let version = board.changeCount
        let model = try AppModel(root: root, demoMode: true, pasteboard: board)
        let valid = try Self.image(width: 80, height: 40)
        let item = try await model.repository.upsert(draft([("public.png", valid), ("public.png", Data("corrupt".utf8))]))
        do { _ = try await model.originalImageDatas(item); XCTFail("A surviving preview must not hide a corrupt original") } catch {}
        let result = await model.copyItem(id: item.id)
        if case .failed = result {} else { XCTFail("Partial image copy must fail") }
        XCTAssertEqual(board.changeCount, version)
        let destination = root.appendingPathComponent("Export")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        do { _ = try await model.exportImages(id: item.id, to: destination); XCTFail("Partial image export must fail") } catch {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
    }

    @MainActor func testPreviewCopyResolvesRepositoryIDOutsideCurrentSearchAndReportsDeletion() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard(name: .init("vestigio.tests.\(UUID())")); defer { board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board)
        let pixels = try Self.image(width: 120, height: 60)
        let item = try await model.repository.upsert(draft([("public.png", pixels)]))
        let other = try await model.repository.upsert(.text("Different search result"))
        model.items = [other]; model.selectedIDs = [other.id]
        let result = await model.copyItem(id: item.id)
        XCTAssertEqual(result, .copiedOnly)
        XCTAssertEqual(board.data(forType: .png), pixels)
        XCTAssertEqual(model.selectedIDs, [other.id], "Preview copy must not change the library's selection")
        let version = board.changeCount
        try await model.repository.delete(ids: [item.id])
        let removedResult = await model.copyItem(id: item.id)
        if case .failed = removedResult {} else { XCTFail("Deleted previews must report an error") }
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(board.changeCount, version)
    }

    @MainActor func testExportNormalizesEXIFOrientationAtFullResolution() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard(name: .init("vestigio.tests.\(UUID())")); defer { board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board)
        let jpeg = try Self.image(width: 1600, height: 900, type: .jpeg, orientation: 6)
        let item = try await model.repository.upsert(draft([("public.jpeg", jpeg)]))
        let exported = try await model.exportImages(id: item.id, to: root, baseName: "Oriented")
        XCTAssertEqual(exported.count, 1)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(exported[0] as CFURL, nil))
        let pixels = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(pixels.width, 900); XCTAssertEqual(pixels.height, 1600)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertEqual((properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1, 1)
    }

    @MainActor func testMultipleImagesSurviveOriginalDeletionExportAllAndCopyCurrent() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard(name: .init("vestigio.tests.\(UUID())")); defer { board.releaseGlobally() }
        let model = try AppModel(root: root.appendingPathComponent("Library"), demoMode: true, pasteboard: board)
        let originals = [try Self.image(width: 1500, height: 600), try Self.image(width: 640, height: 1280)]
        let files = [root.appendingPathComponent("one.png"), root.appendingPathComponent("two.png")]
        for index in files.indices { try originals[index].write(to: files[index]) }
        let records = files.map { ClipboardRecord(representations: [.init(type: "public.file-url", data: Data($0.absoluteString.utf8))]) }
        let captured = try XCTUnwrap(ClipboardSnapshot(records: records, sourceBundleID: "test", sourceName: "Test", copiedAt: Date()).makeDraft())
        XCTAssertEqual(captured.kind, .image)
        let item = try await model.repository.upsert(captured)
        for file in files { try FileManager.default.removeItem(at: file) }
        let images = try await model.originalImageDatas(item)
        XCTAssertEqual(images.count, 2)
        let exported = try await model.exportImages(id: item.id, to: root, baseName: "Images.png")
        XCTAssertEqual(exported.count, 2)
        XCTAssertEqual(exported[0].lastPathComponent, "Images 1.png")
        for index in exported.indices {
            let data = try Data(contentsOf: exported[index])
            let actual = try XCTUnwrap(ClipboardImage.normalizedCGImage(from: data))
            let expected = try XCTUnwrap(ClipboardImage.normalizedCGImage(from: originals[index]))
            XCTAssertEqual(actual.width, expected.width); XCTAssertEqual(actual.height, expected.height)
        }
        let secondExport = try await model.exportImages(id: item.id, to: root, baseName: "Images.png")
        XCTAssertTrue(Set(exported).isDisjoint(with: secondExport))
        let wholeResult = await model.copyItem(id: item.id)
        XCTAssertEqual(wholeResult, .copiedOnly); XCTAssertEqual(board.pasteboardItems?.count, 2)
        XCTAssertTrue(board.pasteboardItems?.allSatisfy { !$0.types.contains(.fileURL) } == true)
        let currentResult = await model.copyImage(id: item.id, imageIndex: 1)
        XCTAssertEqual(currentResult, .copiedOnly); XCTAssertEqual(board.pasteboardItems?.count, 1)
        let current = try XCTUnwrap(board.data(forType: .png)).withImage()
        XCTAssertEqual(current?.width, 640); XCTAssertEqual(current?.height, 1280)
    }

    @MainActor func testPendingOCRResumesFromDiskWithBoundedConcurrency() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard(name: .init("vestigio.tests.\(UUID())")); defer { board.releaseGlobally() }
        let repository = try MicaRepository(root: root)
        var ids: [UUID] = []
        for width in 20..<25 {
            ids.append(try await repository.upsert(draft([("public.png", try Self.image(width: width, height: 10))])).id)
        }
        let probe = WorkflowOCRProbe()
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, recognizeImage: { try await probe.recognize($0) })
        await model.resumePendingOCR()
        XCTAssertLessThanOrEqual(model.activeOCR.count, 2)
        try await waitUntil {
            for id in ids { if try await model.repository.item(id: id)?.ocrState != .complete { return false } }
            return model.activeOCR.isEmpty
        }
        let stats = await probe.statistics()
        XCTAssertEqual(stats.count, 5); XCTAssertEqual(stats.maximum, 2)
        await model.shutdown()
    }

    @MainActor func testOCRCombinesEveryImageAndFailedJobCanRetry() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard(name: .init("vestigio.tests.\(UUID())")); defer { board.releaseGlobally() }
        let probe = WorkflowOCRProbe(failFirst: true)
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, recognizeImage: { try await probe.recognize($0) })
        let item = try await model.repository.upsert(draft([("public.png", try Self.image(width: 42, height: 10)), ("public.png", try Self.image(width: 64, height: 10))]))
        await model.resumePendingOCR()
        try await waitUntil { try await model.repository.item(id: item.id)?.ocrState == .failed && !model.isRecognizing(item.id) }
        model.copyOCR(item)
        try await waitUntil { try await model.repository.item(id: item.id)?.ocrState == .complete && !model.isRecognizing(item.id) }
        let completed = try await model.repository.item(id: item.id)
        XCTAssertEqual(completed?.ocrText, "42px\n\n64px")
        await model.shutdown()
    }

    @MainActor func testRotateWorksOnTheOrientedFullResolutionImage() async throws {
        let root = try temporaryRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard(name: .init("vestigio.tests.\(UUID())")); defer { board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, recognizeImage: { _ in "" })
        let original = try Self.image(width: 1400, height: 800, type: .jpeg, orientation: 6)
        let item = try await model.repository.upsert(draft([("public.jpeg", original)]))
        model.rotateImage(item, imageIndex: 0)
        try await waitUntil { try await model.repository.stats().itemCount == 2 }
        let clips = try await model.repository.search(SearchQuery())
        let rotated = try XCTUnwrap(clips.first { $0.id != item.id })
        let loaded = try await model.originalImageData(rotated)
        let pixels = try XCTUnwrap(ClipboardImage.normalizedCGImage(from: loaded))
        XCTAssertEqual(pixels.width, 1400); XCTAssertEqual(pixels.height, 800)
        try await waitUntil { try await model.repository.pendingOCRItems().isEmpty && model.activeOCR.isEmpty }
        await model.shutdown()
    }
}

private actor WorkflowOCRProbe {
    private var active = 0
    private var maximum = 0
    private var count = 0
    private var failFirst: Bool
    init(failFirst: Bool = false) { self.failFirst = failFirst }

    func recognize(_ data: Data) async throws -> String {
        active += 1; count += 1; maximum = max(maximum, active)
        defer { active -= 1 }
        try await Task.sleep(for: .milliseconds(70))
        if failFirst { failFirst = false; throw NSError(domain: "OCR fixture", code: 1) }
        let width = ClipboardImage.normalizedCGImage(from: data)?.width ?? 0
        return "\(width)px"
    }
    func statistics() -> (count: Int, maximum: Int) { (count, maximum) }
}

private extension Data {
    func withImage() -> CGImage? { ClipboardImage.normalizedCGImage(from: self) }
}
