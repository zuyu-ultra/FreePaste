import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Mica
import MicaCore

/// Exercise the exact action used by history-card and image-preview double-clicks.
/// Named pasteboards and an injected dispatcher avoid real keystrokes and user data.
final class HistoryPasteActionTests: XCTestCase, @unchecked Sendable {
    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-history-paste-\(UUID())")
    }

    private func image(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, pixels, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func draft(_ images: [Data]) -> ClipDraft {
        var draft = ClipDraft(kind: .image, title: "Saved image",
                              records: images.map { .init(representations: [.init(type: UTType.png.identifier, data: $0)]) },
                              imageData: images.first.flatMap { ClipboardImage.previewPNG(from: $0) })
        draft.copiedAt = Date().addingTimeInterval(-86400)
        return draft
    }

    @MainActor func testDoubleClickActionPastesReopenedHistoryByIDAfterSelectionChanges() async throws {
        let root = temporaryRoot()
        let board = NSPasteboard(name: .init("vestigio-history-action-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        let original = try image(width: 1400, height: 900)
        let repository = try MicaRepository(root: root)
        let old = try await repository.upsert(draft([original]))
        let recent = try await repository.upsert(.text("A later copy"))
        board.setString("The clipboard has changed since the image was captured", forType: .string)
        var dispatches = 0
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, pasteEventDispatcher: { _, version in
            dispatches += 1
            XCTAssertEqual(board.changeCount, version)
            XCTAssertEqual(board.pasteboardItems?.count, 1)
            XCTAssertNotNil(NSImage(pasteboard: board), "A standard AppKit image consumer must accept the restored payload")
            return .sent
        })
        // A different search result/selection must never replace the clicked image.
        model.items = [recent]; model.selectedIDs = [recent.id]
        let result = await model.pasteItem(id: old.id)
        XCTAssertEqual(result, .sent)
        XCTAssertEqual(dispatches, 1)
        let pasted = ClipboardImage.normalizedCGImage(from: try XCTUnwrap(board.data(forType: .png)))
        XCTAssertEqual(pasted?.width, 1400); XCTAssertEqual(pasted?.height, 900)
        XCTAssertNil(board.string(forType: .string))
        XCTAssertEqual(model.selectedIDs, [recent.id])
        XCTAssertEqual(model.items.first?.id, old.id, "A used historical image should return to the front")
        await model.shutdown()
    }

    @MainActor func testPreviewDoubleClickPastesOnlyTheDisplayedImageAndCopyFallbackKeepsIt() async throws {
        let root = temporaryRoot()
        let board = NSPasteboard(name: .init("vestigio-preview-action-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        var dispatches = 0
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, pasteEventDispatcher: { _, _ in
            dispatches += 1
            return .copiedOnly
        })
        let item = try await model.repository.upsert(draft([try image(width: 80, height: 40), try image(width: 160, height: 240)]))
        let result = await model.pasteItem(id: item.id, imageIndex: 1)
        XCTAssertEqual(result, .copiedOnly)
        XCTAssertEqual(dispatches, 1)
        XCTAssertEqual(board.pasteboardItems?.count, 1)
        let pasted = ClipboardImage.normalizedCGImage(from: try XCTUnwrap(board.data(forType: .png)))
        XCTAssertEqual(pasted?.width, 160); XCTAssertEqual(pasted?.height, 240)
        XCTAssertNotNil(board.data(forType: .tiff))
        XCTAssertNotNil(model.statusMessage, "Without direct-paste access the user must receive copy feedback")
        await model.shutdown()
    }

    @MainActor func testDeletedOrInvalidPreviewCannotOverwriteClipboardOrDispatchPaste() async throws {
        let root = temporaryRoot()
        let board = NSPasteboard(name: .init("vestigio-missing-action-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        var dispatches = 0
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, pasteEventDispatcher: { _, _ in
            dispatches += 1
            return .sent
        })
        var feedbacks: [PasteFeedback] = []
        model.onPasteFeedback = { feedbacks.append($0) }
        let item = try await model.repository.upsert(draft([try image(width: 80, height: 40)]))
        board.setString("Keep this copy", forType: .string)
        let version = board.changeCount
        let invalidIndex = await model.pasteItem(id: item.id, imageIndex: 1)
        guard case .failed = invalidIndex else { return XCTFail("An unavailable image must fail") }
        try await model.repository.delete(ids: [item.id])
        let deleted = await model.pasteItem(id: item.id)
        guard case .failed = deleted else { return XCTFail("A deleted preview must fail") }
        XCTAssertEqual(dispatches, 0)
        XCTAssertEqual(board.changeCount, version)
        XCTAssertEqual(board.string(forType: .string), "Keep this copy")
        XCTAssertNil(model.errorMessage, "Paste failures must not steal focus with a modal alert")
        XCTAssertEqual(feedbacks.count, 2)
        XCTAssertTrue(feedbacks.allSatisfy { $0.kind == .warning })
        await model.shutdown()
    }

    @MainActor func testPreviewKeyboardCommandsUseDisplayedImageInsteadOfLibrarySelection() async throws {
        let root = temporaryRoot()
        let board = NSPasteboard(name: .init("vestigio-preview-keyboard-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        var dispatches = 0
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, pasteEventDispatcher: { _, _ in
            dispatches += 1
            return .sent
        })
        let displayed = try await model.repository.upsert(draft([try image(width: 80, height: 40), try image(width: 160, height: 240)]))
        let other = try await model.repository.upsert(.text("An unrelated selected clip"))
        model.items = [other]; model.selectedIDs = [other.id]
        let copied = await PreviewCommand.copy(plain: false).perform(in: model, item: displayed, imageIndex: 1)
        XCTAssertEqual(copied, .copiedOnly)
        let copiedImage = ClipboardImage.normalizedCGImage(from: try XCTUnwrap(board.data(forType: .png)))
        XCTAssertEqual(copiedImage?.width, 160); XCTAssertEqual(copiedImage?.height, 240)
        let pasted = await PreviewCommand.paste(plain: false).perform(in: model, item: displayed, imageIndex: 0)
        XCTAssertEqual(pasted, .sent)
        let pastedImage = ClipboardImage.normalizedCGImage(from: try XCTUnwrap(board.data(forType: .png)))
        XCTAssertEqual(pastedImage?.width, 80); XCTAssertEqual(pastedImage?.height, 40)
        XCTAssertEqual(dispatches, 1)
        XCTAssertEqual(model.selectedIDs, [other.id])
        await model.shutdown()
    }

    @MainActor func testPreviewPlainCommandsReadFreshOCRFromTheDisplayedClip() async throws {
        let root = temporaryRoot()
        let board = NSPasteboard(name: .init("vestigio-preview-ocr-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, pasteEventDispatcher: { _, _ in .sent })
        let displayed = try await model.repository.upsert(draft([try image(width: 80, height: 40)]))
        let other = try await model.repository.upsert(.text("An unrelated selected clip"))
        model.items = [other]; model.selectedIDs = [other.id]
        // OCR may finish while the preview is open; use the persisted result,
        // not its older ClipItem snapshot or another window's current selection.
        try await model.repository.updateOCR(id: displayed.id, text: "Freshly recognized image text", state: .complete)
        let pasted = await PreviewCommand.paste(plain: true).perform(in: model, item: displayed, imageIndex: 0)
        XCTAssertEqual(pasted, .sent)
        XCTAssertEqual(board.string(forType: .string), "Freshly recognized image text")
        XCTAssertNil(board.data(forType: .png)); XCTAssertNil(board.data(forType: .tiff))
        board.clearContents()
        let copied = await PreviewCommand.copy(plain: true).perform(in: model, item: displayed, imageIndex: 0)
        XCTAssertEqual(copied, .copiedOnly)
        XCTAssertEqual(board.string(forType: .string), "Freshly recognized image text")
        XCTAssertEqual(model.selectedIDs, [other.id])
        await model.shutdown()
    }
}
