import AppKit
import XCTest
@testable import Mica
import MicaCore

/// Private named pasteboards and injected dispatch avoid user's clipboard,
/// Accessibility prompts, application activation, and actual key events.
final class PasteFeedbackTests: XCTestCase, @unchecked Sendable {
    private func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-feedback-\(UUID())") }
    @MainActor private func board() -> NSPasteboard { NSPasteboard(name: .init("vestigio-feedback-\(UUID())")) }
    private let destination = PasteDestination(name: "TextEdit", bundleID: "com.apple.TextEdit", processIdentifier: 42)

    @MainActor func testFallbackPublishesLocalizedManualPasteFeedbackWithoutModal() async throws {
        let root = root(), board = board()
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, pasteEventDispatcher: { _, _ in .copiedOnly })
        model.settings.language = "zh-Hans"
        var messages: [PasteFeedback] = []
        model.onPasteFeedback = { messages.append($0) }
        let item = try await model.repository.upsert(.text("Content remains private"))
        let result = await model.pasteItem(id: item.id)
        XCTAssertEqual(result, .copiedOnly)
        let feedback = try XCTUnwrap(messages.first)
        XCTAssertEqual(feedback.kind, .information)
        XCTAssertEqual(feedback.title, "已复制，请按 ⌘V")
        XCTAssertEqual(feedback.actionTitle, "打开剪贴板")
        XCTAssertFalse(feedback.message.contains("Content remains private"))
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(board.string(forType: .string), "Content remains private")
        await model.shutdown()
    }

    @MainActor func testSentRequestAndOrdinaryCopyDoNotPublishPasteHUD() async throws {
        let root = root(), board = board()
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, pasteEventDispatcher: { _, _ in .sent })
        model.settings.language = "en"
        var messages: [PasteFeedback] = []
        var dismissals = 0
        model.onPasteFeedbackDismiss = { dismissals += 1 }
        model.onPasteFeedback = { messages.append($0) }
        let item = try await model.repository.upsert(.text("Content"))
        let pasted = await model.pasteItem(id: item.id)
        XCTAssertEqual(pasted, .sent)
        XCTAssertTrue(messages.isEmpty)
        XCTAssertEqual(dismissals, 2, "Starting a fresh paste and completing dispatch both dismiss stale fallback HUDs")
        XCTAssertNil(model.statusMessage, "Dispatch must not be claimed as acceptance by another app")
        let copied = await model.copyItem(id: item.id)
        XCTAssertEqual(copied, .copiedOnly)
        XCTAssertTrue(messages.isEmpty)
        XCTAssertEqual(model.statusMessage, "Copied")
        await model.shutdown()
    }

    @MainActor func testSupersededWriteNeverProducesCopiedInstruction() async throws {
        let root = root(), board = board()
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, pasteEventDispatcher: { _, _ in
            board.clearContents()
            board.setString("Newer copy", forType: .string)
            return .failed("Synthetic focus failure / 模拟焦点失败")
        })
        model.settings.language = "en"
        var feedback: PasteFeedback?
        model.onPasteFeedback = { feedback = $0 }
        let item = try await model.repository.upsert(.text("Old copy"))
        let result = await model.pasteItem(id: item.id)
        guard case .failed = result else { return XCTFail("Expected dispatch failure") }
        XCTAssertEqual(feedback?.title, "Couldn’t paste")
        XCTAssertEqual(feedback?.kind, .warning)
        XCTAssertFalse(feedback?.message.contains("⌘V") ?? true)
        XCTAssertFalse(feedback?.message.contains(" / ") ?? true)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(board.string(forType: .string), "Newer copy")
        await model.shutdown()
    }

    @MainActor func testEmptyPayloadCannotClaimCopiedAndLeavesExistingClipboard() async throws {
        let board = board()
        defer { board.releaseGlobally() }
        board.setString("Preserve", forType: .string)
        let version = board.changeCount
        let service = PasteService(pasteboard: board, eventDispatcher: { _, _ in XCTFail("No payload must not dispatch"); return .sent })
        let delivery = await service.pasteWithFeedback(records: [], to: nil)
        XCTAssertNil(delivery.writtenVersion)
        XCTAssertFalse(service.isCurrent(delivery))
        XCTAssertEqual(delivery.issue, .noContent)
        let feedback = try XCTUnwrap(PasteFeedback.make(delivery: delivery, clipboardIsCurrent: service.isCurrent(delivery), destination: destination, chinese: false))
        XCTAssertEqual(feedback.title, "Couldn’t paste")
        XCTAssertEqual(board.changeCount, version)
        XCTAssertEqual(board.string(forType: .string), "Preserve")
    }

    @MainActor func testPostWriteFailureExplainsManualFallbackAndQueueDoesNotAdvance() async throws {
        let root = root(), board = board()
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, pasteEventDispatcher: { _, _ in .failed("Synthetic failure") })
        model.settings.language = "en"
        let first = try await model.repository.upsert(.text("First"))
        let second = try await model.repository.upsert(.text("Second"))
        model.items = [first, second]; model.selectedIDs = [first.id, second.id]
        model.beginQueue()
        let shown = expectation(description: "Nonmodal queue fallback")
        var feedback: PasteFeedback?
        model.onPasteFeedback = { feedback = $0; shown.fulfill() }
        model.pasteNext()
        await fulfillment(of: [shown], timeout: 2)
        XCTAssertEqual(feedback?.title, "Copied, ready for manual paste")
        XCTAssertTrue(feedback?.message.contains("queue has not advanced") ?? false)
        XCTAssertEqual(model.queue.current, first.id)
        XCTAssertEqual(board.string(forType: .string), "First")
        XCTAssertNil(model.errorMessage)
        await model.shutdown()
    }

    @MainActor func testPlainPasteNoTextFailurePublishesFeedbackWithoutChangingClipboard() async throws {
        let root = root(), board = board()
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        board.setData(Data([0, 1, 2]), forType: .png)
        let version = board.changeCount
        let model = try AppModel(root: root, demoMode: true, pasteboard: board, pasteEventDispatcher: { _, _ in XCTFail("Image cannot dispatch plain text"); return .sent })
        model.settings.language = "zh-Hans"
        let shown = expectation(description: "Plain text failure feedback")
        var feedback: PasteFeedback?
        model.onPasteFeedback = { feedback = $0; shown.fulfill() }
        model.pasteClipboardAsPlainText()
        await fulfillment(of: [shown], timeout: 2)
        XCTAssertEqual(feedback?.title, "未能粘贴")
        XCTAssertTrue(feedback?.message.contains("没有纯文本") ?? false)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(board.changeCount, version)
        await model.shutdown()
    }

    func testFeedbackDoesNotClaimAcceptanceAndHonorsQueueAndDestination() throws {
        XCTAssertNil(PasteFeedback.make(delivery: .init(outcome: .sent, writtenVersion: 1), clipboardIsCurrent: true, destination: destination, chinese: false))
        let copied = PasteFeedback.make(delivery: .init(outcome: .copiedOnly, writtenVersion: 1), clipboardIsCurrent: true, destination: destination, isQueue: true, chinese: false)
        XCTAssertEqual(copied?.destinationName, "TextEdit")
        XCTAssertTrue(copied?.message.contains("TextEdit") ?? false)
        XCTAssertTrue(copied?.message.contains("queue has not advanced") ?? false)
        let failed = PasteFeedback.make(delivery: .init(outcome: .failed("Could not prepare / 无法准备"), issue: .preparation), clipboardIsCurrent: false, destination: nil, chinese: true)
        XCTAssertEqual(failed?.message, "无法准备")
    }
}
