import AppKit
import CryptoKit
import Darwin
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Mica
import MicaCore

final class ImageCaptureTests: XCTestCase, @unchecked Sendable {
    private func snapshot(_ records: [ClipboardRecord]) -> ClipboardSnapshot {
        .init(records: records, sourceBundleID: "test.images", sourceName: "Images", copiedAt: Date())
    }
    private func encoded(_ type: UTType = .png, width: Int = 1500, height: Int = 700, orientation: Int = 1) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
    private func fileRecord(_ url: URL) -> ClipboardRecord {
        .init(representations: [.init(type: "public.file-url", data: Data(url.absoluteString.utf8))])
    }
    private func archive(_ image: Data, markup: String = "<!DOCTYPE html><img src='source.png'>") throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "WebMainResource": ["WebResourceMIMEType": "text/html", "WebResourceURL": "https://fixture.invalid/", "WebResourceData": Data(markup.utf8)],
            "WebSubresources": [["WebResourceMIMEType": "image/png", "WebResourceURL": "https://fixture.invalid/source.png", "WebResourceData": image]]
        ], format: .binary, options: 0)
    }

    func testImageIOFormatsAndMIMEAliasesKeepOriginalBytesAndFullSizedPNG() throws {
        for type in [UTType.png, .tiff, .jpeg, .gif, .bmp] {
            let bytes = try encoded(type)
            let representation = ClipboardRepresentation(type: type.preferredMIMEType ?? type.identifier, data: bytes)
            let draft = try XCTUnwrap(snapshot([.init(representations: [representation])]).makeDraft())
            XCTAssertEqual(draft.kind, .image, type.identifier)
            XCTAssertEqual(draft.records.first?.representations.first, representation)
            XCTAssertEqual(ClipboardImage.originalData(in: draft.records), bytes)
            let png = try XCTUnwrap(draft.records.first?.representations.last(where: { $0.type == "public.png" })?.data)
            let original = try XCTUnwrap(ClipboardImage.normalizedCGImage(from: png))
            XCTAssertEqual(original.width, 1500)
            XCTAssertEqual(original.height, 700)
            let preview = try XCTUnwrap(ClipboardImage.normalizedCGImage(from: XCTUnwrap(draft.imageData)))
            XCTAssertEqual(max(preview.width, preview.height), 1000)
        }
    }

    func testWebPBytesAreCapturedWithoutAnyURL() throws {
        let bytes = try XCTUnwrap(Data(base64Encoded: "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA"))
        let draft = try XCTUnwrap(snapshot([.init(representations: [.init(type: "org.webmproject.webp", data: bytes)])]).makeDraft())
        XCTAssertEqual(draft.kind, .image)
        XCTAssertEqual(ClipboardImage.originalData(in: draft.records), bytes)
        XCTAssertNotNil(draft.records.first?.representations.first(where: { $0.type == "public.png" }))
    }

    @MainActor func testBrokenAdvertisedPNGFallsBackAndPasteContainsPixelsNotBrowserLinks() async throws {
        let tiff = try encoded(.tiff)
        let records = [ClipboardRecord(representations: [
            .init(type: "public.png", data: Data("broken".utf8)),
            .init(type: "NeXT TIFF v4.0 pasteboard type", data: tiff),
            .init(type: "public.url", data: Data("https://fixture.invalid/image".utf8)),
            .init(type: "public.html", data: Data("<img src='https://fixture.invalid/image'>".utf8))
        ])]
        let draft = try XCTUnwrap(snapshot(records).makeDraft())
        XCTAssertEqual(draft.kind, .image)
        XCTAssertTrue(draft.files.isEmpty)
        XCTAssertEqual(ClipboardImage.originalData(in: draft.records), tiff)
        XCTAssertEqual(Array(draft.records[0].representations.prefix(records[0].representations.count)), records[0].representations)
        let prepared = try XCTUnwrap(ClipboardImage.imageRecordsForPaste(draft.records))
        let board = NSPasteboard(name: .init("test.vestigio.images.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertEqual(PasteService(pasteboard: board).copy(records: prepared), .copiedOnly)
        let png = try XCTUnwrap(board.data(forType: .png))
        XCTAssertEqual(ClipboardImage.normalizedCGImage(from: png)?.width, 1500)
        XCTAssertNil(board.data(forType: .URL))
        XCTAssertNil(board.data(forType: .fileURL))
        XCTAssertNil(board.data(forType: .html))
    }

    func testSafariImageOnlyArchiveAndDataURIExtractOnlyEmbeddedOriginal() throws {
        let bytes = try encoded()
        let webarchive = try archive(bytes)
        let draft = try XCTUnwrap(snapshot([.init(representations: [.init(type: "com.apple.webarchive", data: webarchive)])]).makeDraft())
        XCTAssertEqual(draft.kind, .image)
        XCTAssertEqual(ClipboardImage.originalData(in: draft.records), bytes)
        XCTAssertEqual(draft.records[0].representations[0].data, webarchive)
        let withSourceURL = try XCTUnwrap(snapshot([.init(representations: [
            .init(type: "com.apple.webarchive", data: webarchive),
            .init(type: "public.utf8-plain-text", data: Data("https://fixture.invalid/source.png".utf8))
        ])]).makeDraft())
        XCTAssertEqual(withSourceURL.kind, .image)
        XCTAssertEqual(ClipboardImage.originalData(in: withSourceURL.records), bytes)
        let markup = "<img src='data:image/png;base64,\(bytes.base64EncodedString())'>"
        let inline = try XCTUnwrap(snapshot([.init(representations: [.init(type: "public.html", data: Data(markup.utf8))])]).makeDraft())
        XCTAssertEqual(inline.kind, .image)
        XCTAssertEqual(ClipboardImage.originalData(in: inline.records), bytes)
        let remote = [ClipboardRecord(representations: [
            .init(type: "public.html", data: Data("<img src='https://fixture.invalid/not-downloaded.png'>".utf8)),
            .init(type: "public.url", data: Data("https://fixture.invalid/not-downloaded.png".utf8))
        ])]
        let link = try XCTUnwrap(snapshot(remote).makeDraft())
        XCTAssertEqual(link.kind, .link)
        XCTAssertNil(link.imageData)
        XCTAssertEqual(link.records, remote)
    }

    @MainActor func testRichTextWithBitmapAndMixedRecordsKeepAllContent() async throws {
        let bytes = try encoded(width: 24, height: 24)
        let html = "<p>Selected article remains text.</p><img src='source.png'>"
        let rich = ClipboardRecord(representations: [
            .init(type: "public.png", data: bytes), .init(type: "public.html", data: Data(html.utf8)),
            .init(type: "com.apple.webarchive", data: try archive(bytes, markup: html))
        ])
        let draft = try XCTUnwrap(snapshot([rich]).makeDraft())
        XCTAssertEqual(draft.kind, .richText)
        XCTAssertEqual(draft.text, "Selected article remains text.")
        XCTAssertEqual(draft.records, [rich])
        XCTAssertNil(draft.imageData)
        var richWithFile = rich
        richWithFile.representations.append(.init(type: "public.file-url", data: Data("file:///missing/source.png".utf8)))
        let withFile = try XCTUnwrap(snapshot([richWithFile]).makeDraft())
        XCTAssertEqual(withFile.kind, .richText)
        XCTAssertEqual(withFile.text, "Selected article remains text.")
        XCTAssertEqual(withFile.records, [richWithFile])
        XCTAssertTrue(withFile.files.isEmpty)
        let mixed = [ClipboardRecord(representations: [.init(type: "public.png", data: bytes)])] + ClipDraft.text("Independent text item").records
        let mixedDraft = try XCTUnwrap(snapshot(mixed).makeDraft())
        XCTAssertNotEqual(mixedDraft.kind, .image)
        XCTAssertEqual(mixedDraft.records, mixed)
        XCTAssertEqual(ClipboardImage.imageRecordsForPaste(mixed), mixed, "Legacy misclassified clips must not lose non-image records")
        let board = NSPasteboard(name: .init("test.vestigio.rich.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertEqual(PasteService(pasteboard: board).copy(records: [rich]), .copiedOnly)
        XCTAssertEqual(board.data(forType: .html), Data(html.utf8))
        XCTAssertEqual(board.data(forType: .png), bytes)
    }

    @MainActor func testFinderImagePersistsAfterSourceDeletionAndChangedBytesDoNotDeduplicate() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-image-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Original artwork.png")
        let bytes = try encoded()
        try bytes.write(to: url)
        let fileReferenceURL = try XCTUnwrap((url as NSURL).fileReferenceURL())
        let finder = ClipboardRecord(representations: [
            .init(type: "public.file-url", data: Data(fileReferenceURL.absoluteString.utf8)),
            .init(type: "public.utf8-plain-text", data: Data(url.lastPathComponent.utf8)),
            .init(type: "public.utf16-external-plain-text", data: try XCTUnwrap(url.lastPathComponent.data(using: .utf16)))
        ])
        let first = try XCTUnwrap(snapshot([finder]).makeDraft())
        XCTAssertEqual(first.kind, .image)
        XCTAssertEqual(first.title, url.lastPathComponent)
        XCTAssertTrue(first.files.isEmpty)
        let repository = try MicaRepository(root: directory.appendingPathComponent("Library"))
        let item = try await repository.upsert(first)
        try encoded(width: 64, height: 32).write(to: url)
        let second = try XCTUnwrap(snapshot([fileRecord(url)]).makeDraft())
        let changed = try await repository.upsert(second)
        XCTAssertNotEqual(item.id, changed.id)
        try FileManager.default.removeItem(at: url)
        let saved = try await repository.records(for: item.id)
        XCTAssertEqual(ClipboardImage.originalData(in: saved), bytes)
        let prepared = try XCTUnwrap(ClipboardImage.imageRecordsForPaste(saved))
        let board = NSPasteboard(name: .init("test.vestigio.file-image.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertEqual(PasteService(pasteboard: board).copy(records: prepared), .copiedOnly)
        XCTAssertEqual(board.data(forType: .png), bytes)
        XCTAssertNil(board.data(forType: .fileURL))
        XCTAssertNil(board.data(forType: .string))
    }

    @MainActor func testMultipleFinderImagesRemainSeparateAndMixedFilesStayReferences() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-multiple-images-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let urls = [directory.appendingPathComponent("one.png"), directory.appendingPathComponent("two.tiff")]
        let contents = [try encoded(width: 23, height: 17), try encoded(.tiff, width: 37, height: 19)]
        for (url, data) in zip(urls, contents) { try data.write(to: url) }
        let draft = try XCTUnwrap(snapshot(urls.map(fileRecord)).makeDraft())
        XCTAssertEqual(draft.kind, .image)
        XCTAssertTrue(draft.files.isEmpty)
        for (record, expected) in zip(draft.records, contents) { XCTAssertEqual(ClipboardImage.originalData(in: [record]), expected) }
        let textURL = directory.appendingPathComponent("notes.txt")
        try Data("plain file".utf8).write(to: textURL)
        let mixed = try XCTUnwrap(snapshot([fileRecord(urls[0]), fileRecord(textURL)]).makeDraft())
        XCTAssertEqual(mixed.kind, .file)
        XCTAssertEqual(mixed.files.count, 2)
        for url in urls { try FileManager.default.removeItem(at: url) }
        let board = NSPasteboard(name: .init("test.vestigio.multiple.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertEqual(PasteService(pasteboard: board).copy(records: try XCTUnwrap(ClipboardImage.imageRecordsForPaste(draft.records))), .copiedOnly)
        XCTAssertEqual(board.pasteboardItems?.count, 2)
        XCTAssertTrue(board.pasteboardItems?.allSatisfy { $0.data(forType: .png) != nil && $0.data(forType: .fileURL) == nil } == true)
    }

    @MainActor func testFinderDocumentIconAndOldPNGDoNotReplaceSourcePixels() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-finder-icon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Artwork.png")
        let source = try encoded(width: 1500, height: 700)
        try source.write(to: url)
        // A valid ICNS container with a 256px PNG icon, as Finder advertises.
        let iconPixels = try encoded(width: 256, height: 256)
        var icon = Data("icns".utf8)
        withUnsafeBytes(of: UInt32(iconPixels.count + 16).bigEndian) { icon.append(contentsOf: $0) }
        icon.append(Data("ic08".utf8))
        withUnsafeBytes(of: UInt32(iconPixels.count + 8).bigEndian) { icon.append(contentsOf: $0) }
        icon.append(iconPixels)
        XCTAssertEqual(ClipboardImage.typeIdentifier(for: icon), "com.apple.icns")
        let reference = try XCTUnwrap((url as NSURL).fileReferenceURL())
        var finder = ClipboardRecord(representations: [
            .init(type: "public.file-url", data: Data(reference.absoluteString.utf8)),
            .init(type: "public.utf8-plain-text", data: Data(url.lastPathComponent.utf8)),
            .init(type: "public.utf16-external-plain-text", data: try XCTUnwrap(url.lastPathComponent.data(using: .utf16))),
            .init(type: "com.apple.icns", data: icon),
            .init(type: "public.png", data: iconPixels)
        ])
        let draft = try XCTUnwrap(snapshot([finder]).makeDraft())
        XCTAssertEqual(draft.kind, .image)
        let original = try XCTUnwrap(ClipboardImage.originalData(in: draft.records))
        XCTAssertEqual(SHA256.hash(data: original), SHA256.hash(data: source))
        let decoded = try XCTUnwrap(ClipboardImage.normalizedCGImage(from: original))
        XCTAssertEqual(decoded.width, 1500)
        XCTAssertEqual(decoded.height, 700)
        XCTAssertFalse(draft.records[0].representations.contains { $0.type == "com.apple.icns" || $0.data == iconPixels })
        let preview = try XCTUnwrap(ClipboardImage.normalizedCGImage(from: XCTUnwrap(draft.imageData)))
        XCTAssertEqual(preview.width, 1000)
        XCTAssertLessThan(preview.height, 500)
        try FileManager.default.removeItem(at: url)
        let prepared = try XCTUnwrap(ClipboardImage.imageRecordsForPaste(draft.records))
        let board = NSPasteboard(name: .init("test.vestigio.finder-icon.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertEqual(PasteService(pasteboard: board).copy(records: prepared), .copiedOnly)
        XCTAssertEqual(board.data(forType: .png), source)
        XCTAssertNil(board.data(forType: .fileURL))

        try source.prefix(40).write(to: url)
        finder.representations[0].data = Data(url.absoluteString.utf8)
        let broken = snapshot([finder]).makeDraftResult()
        XCTAssertNil(broken.draft, "A damaged source must not fall back to its valid ICNS/PNG icon")
        XCTAssertEqual(broken.issue, .unavailable)
        try source.write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(ClipboardImage.maximumFileBytes + 1))
        try handle.close()
        let oversized = snapshot([finder]).makeDraftResult()
        XCTAssertNil(oversized.draft, "An over-budget source must not fall back to its valid ICNS/PNG icon")
        XCTAssertEqual(oversized.issue, .tooLarge)

        let textURL = directory.appendingPathComponent("notes.txt")
        try Data("ordinary document".utf8).write(to: textURL)
        finder.representations[0].data = Data(textURL.absoluteString.utf8)
        finder.representations.removeAll { $0.type.contains("plain-text") }
        let ordinary = try XCTUnwrap(snapshot([finder]).makeDraft())
        XCTAssertEqual(ordinary.kind, .file, "A document icon must not turn an ordinary file into an image")
        XCTAssertNil(ordinary.imageData)
    }

    func testNonRegularFilesAndOversizedImageDoNotReadUnboundedData() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-image-limits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fifo = directory.appendingPathComponent("pipe.png")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        XCTAssertNil(try ClipboardImage.materializeFileURLs([fifo], preserving: [fileRecord(fifo)]))
        XCTAssertNil(try ClipboardImage.materializeFileURLs([directory], preserving: [fileRecord(directory)]))
        let url = directory.appendingPathComponent("oversized.png")
        try encoded(width: 16, height: 16).write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(ClipboardImage.maximumFileBytes + 1))
        try handle.close()
        let result = snapshot([fileRecord(url)]).makeDraftResult()
        XCTAssertNil(result.draft, "A known image exceeding the read budget must not silently become a file reference")
        XCTAssertEqual(result.issue, .tooLarge)
        let broken = directory.appendingPathComponent("broken.png")
        try encoded(width: 16, height: 16).prefix(40).write(to: broken)
        let corrupt = snapshot([fileRecord(broken)]).makeDraftResult()
        XCTAssertNil(corrupt.draft)
        XCTAssertEqual(corrupt.issue, .unavailable)
    }

    @MainActor func testCaptureErrorRemainsUntilNextSuccessfulCapture() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-image-status-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("too-large.png")
        try encoded(width: 16, height: 16).write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(ClipboardImage.maximumFileBytes + 1))
        try handle.close()
        let board = NSPasteboard(name: .init("test.vestigio.image-status.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let failed = expectation(description: "Capture issue reported")
        let succeeded = expectation(description: "Next text captured")
        var statuses: [String] = []
        let monitor = ClipboardMonitor(pasteboard: board, onCapture: { _ in succeeded.fulfill() }, onStatus: {
            statuses.append($0)
            if !$0.isEmpty { failed.fulfill() }
        })
        monitor.settings.ignoredBundleIDs = []
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        board.clearContents(); board.writeObjects([item]); monitor.poll()
        await fulfillment(of: [failed], timeout: 3)
        let failureStatus = statuses.last
        XCTAssertFalse(failureStatus?.isEmpty ?? true)
        monitor.poll(); monitor.poll()
        XCTAssertEqual(statuses.last, failureStatus)
        let text = NSPasteboardItem()
        text.setString("Next copy succeeds", forType: .string)
        board.clearContents(); board.writeObjects([text]); monitor.poll()
        await fulfillment(of: [succeeded], timeout: 3)
        XCTAssertEqual(statuses.last, "")
        monitor.stop()
    }

    @MainActor func testMonitorCapturesImageBytesAndStillRejectsPrivateImages() async throws {
        let board = NSPasteboard(name: .init("test.vestigio.monitor-image.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let bytes = try encoded(.gif, width: 25, height: 20)
        let captured = expectation(description: "One public image captured")
        var drafts: [ClipDraft] = []
        let monitor = ClipboardMonitor(pasteboard: board, onCapture: { drafts.append($0); captured.fulfill() }, onStatus: { _ in })
        monitor.settings.ignoredBundleIDs = []
        let privateItem = NSPasteboardItem()
        privateItem.setData(bytes, forType: .init("com.compuserve.gif"))
        privateItem.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        board.clearContents(); board.writeObjects([privateItem]); monitor.poll()
        let publicItem = NSPasteboardItem()
        publicItem.setData(bytes, forType: .init("com.compuserve.gif"))
        board.clearContents(); board.writeObjects([publicItem]); monitor.poll()
        await fulfillment(of: [captured], timeout: 3)
        monitor.stop()
        XCTAssertEqual(drafts.count, 1)
        XCTAssertEqual(drafts.first?.kind, .image)
        XCTAssertEqual(drafts.first.flatMap { ClipboardImage.originalData(in: $0.records) }, bytes)
    }
}
