import AppKit
import XCTest
@testable import Mica

final class PreviewCommandTests: XCTestCase, @unchecked Sendable {
    @MainActor private func key(_ keyCode: UInt16, characters: String = "", modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                      windowNumber: 0, context: nil, characters: characters,
                                      charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }

    @MainActor func testPreviewCopyAndPasteShortcutsRetainPlainTextVariant() throws {
        XCTAssertEqual(PreviewCommand.matching(try key(8, characters: "c", modifiers: .command)), .copy(plain: false))
        XCTAssertEqual(PreviewCommand.matching(try key(8, characters: "C", modifiers: [.command, .shift])), .copy(plain: true))
        XCTAssertEqual(PreviewCommand.matching(try key(36)), .paste(plain: false))
        XCTAssertEqual(PreviewCommand.matching(try key(36, modifiers: .shift)), .paste(plain: true))
        XCTAssertEqual(PreviewCommand.matching(try key(76, modifiers: .numericPad)), .paste(plain: false))
    }

    @MainActor func testPreviewLeavesSelectionAndSystemShortcutsUnhandled() throws {
        for event in [try key(123), try key(124), try key(51), try key(18, characters: "1", modifiers: .command),
                      try key(0, characters: "a", modifiers: .command), try key(3, characters: "f", modifiers: .command),
                      try key(8, characters: "c"), try key(36, modifiers: .command),
                      try key(36, modifiers: .option), try key(8, characters: "c", modifiers: [.command, .control])] {
            XCTAssertNil(PreviewCommand.matching(event))
        }
    }

    @MainActor func testPreviewNotificationsAreScopedToTheirModel() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vestigio-preview-command-\(UUID())")
        let board = NSPasteboard(name: .init("vestigio-preview-command-\(UUID())"))
        defer { try? FileManager.default.removeItem(at: root); board.releaseGlobally() }
        let first = try AppModel(root: root.appendingPathComponent("First"), demoMode: true, pasteboard: board)
        let second = try AppModel(root: root.appendingPathComponent("Second"), demoMode: true, pasteboard: board)
        let notification = Notification(name: PreviewCommand.notificationName, object: first,
                                        userInfo: ["command": PreviewCommand.paste(plain: false)])
        XCTAssertEqual(PreviewCommand.received(notification, for: first), .paste(plain: false))
        XCTAssertNil(PreviewCommand.received(notification, for: second))
        XCTAssertNil(PreviewCommand.received(Notification(name: PreviewCommand.notificationName), for: first))
    }
}
