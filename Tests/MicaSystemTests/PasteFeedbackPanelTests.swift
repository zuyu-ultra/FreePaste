import AppKit
import XCTest
@testable import Mica

final class PasteFeedbackPanelTests: XCTestCase, @unchecked Sendable {
    @MainActor func testAnotherCopyDismissesStaleManualPasteInstructions() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw XCTSkip("A display is required") }
        let board = NSPasteboard(name: .init("vestigio-hud-\(UUID())"))
        defer { board.releaseGlobally() }
        board.setString("First", forType: .string)
        let controller = PasteFeedbackController(pasteboard: board)
        defer { controller.dismiss() }
        let feedback = PasteFeedback(kind: .information, title: "Copied", message: "Press ⌘V", actionTitle: "Open clipboard", destinationName: nil, clipboardVersion: board.changeCount)
        controller.show(feedback, on: screen, chinese: false, reopen: {})
        XCTAssertEqual(controller.currentID, feedback.id)
        board.clearContents()
        board.setString("Second", forType: .string)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertNil(controller.currentID)
        XCTAssertNil(controller.panel)
        controller.show(feedback, on: screen, chinese: false, reopen: {})
        XCTAssertNil(controller.panel, "Already superseded feedback must not reappear")
    }
    @MainActor func testFeedbackCannotTakePasteFocusAndReplacementDismissesOldPanel() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw XCTSkip("A display is required") }
        let previousKey = NSApp.keyWindow
        let controller = PasteFeedbackController()
        defer { controller.dismiss() }
        let copied = PasteFeedback(kind: .information, title: "Copied — press ⌘V", message: "Switch to your app and press ⌘V.", actionTitle: "Open clipboard", destinationName: nil)
        controller.show(copied, on: screen, chinese: false, reopen: { XCTFail("Showing feedback must not reopen or retry a paste") })
        let original = try XCTUnwrap(controller.panel)
        XCTAssertFalse(original.canBecomeKey)
        XCTAssertFalse(original.canBecomeMain)
        XCTAssertTrue(original.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(NSApp.keyWindow === previousKey)
        XCTAssertEqual(controller.currentID, copied.id)
        let failure = PasteFeedback(kind: .warning, title: "Couldn’t paste", message: "Choose the clip again.", actionTitle: "Open clipboard", destinationName: nil)
        controller.show(failure, on: screen, chinese: false, reopen: {})
        XCTAssertFalse(original.isVisible, "A later result replaces the earlier message")
        XCTAssertEqual(controller.currentID, failure.id)
        XCTAssertTrue(NSApp.keyWindow === previousKey)
        controller.dismiss()
        XCTAssertNil(controller.currentID)
        XCTAssertNil(controller.panel)
    }
    @MainActor func testFeedbackAutoDismissesAfterThreeSecondDefaultLifetime() async throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw XCTSkip("A display is required") }
        XCTAssertEqual(PasteFeedbackController().defaultLifetime, .seconds(3))
        let controller = PasteFeedbackController(lifetime: .milliseconds(120))
        defer { controller.dismiss() }
        let feedback = PasteFeedback(kind: .information, title: "Copied — press ⌘V", message: "Direct paste is unavailable.", actionTitle: "Open clipboard", destinationName: nil)
        controller.show(feedback, on: screen, chinese: false, reopen: {})
        XCTAssertNotNil(controller.panel)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(controller.panel)
        XCTAssertNil(controller.currentID)
    }
}
