import XCTest
@testable import Mica

final class ShortcutDispatchGateTests: XCTestCase {
    func testRecordingKeystrokeIsSuppressedUntilModifiersReleaseAndSettle() {
        var gate = ShortcutDispatchGate()
        XCTAssertTrue(gate.allowsCommands)
        gate.suspend()
        gate.advance(modifiersHeld: true, alertVisible: false, now: 1)
        gate.advance(modifiersHeld: true, alertVisible: false, now: 4)
        XCTAssertFalse(gate.allowsCommands)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 5)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 5.10)
        XCTAssertFalse(gate.allowsCommands)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 5.16)
        XCTAssertTrue(gate.allowsCommands)
    }

    func testLateConflictCallbackRemainsSuppressedAfterAlertDismissal() {
        var gate = ShortcutDispatchGate()
        gate.suspend()
        gate.advance(modifiersHeld: false, alertVisible: true, now: 1)
        gate.advance(modifiersHeld: false, alertVisible: true, now: 10)
        XCTAssertFalse(gate.allowsCommands)
        // Dismissal may release a Carbon event that waited in the modal loop.
        gate.advance(modifiersHeld: false, alertVisible: false, now: 11)
        XCTAssertFalse(gate.allowsCommands)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 11.10)
        XCTAssertFalse(gate.allowsCommands)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 11.16)
        XCTAssertTrue(gate.allowsCommands)
    }

    func testRepressedModifiersOrAnotherAlertRestartTheQuietInterval() {
        var gate = ShortcutDispatchGate()
        gate.suspend()
        gate.advance(modifiersHeld: false, alertVisible: false, now: 1)
        gate.advance(modifiersHeld: true, alertVisible: false, now: 1.1)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 2)
        gate.advance(modifiersHeld: false, alertVisible: true, now: 2.1)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 3)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 3.10)
        XCTAssertFalse(gate.allowsCommands)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 3.16)
        XCTAssertTrue(gate.allowsCommands)
        // Ordinary commands work even with modifiers down once recording settled.
        gate.advance(modifiersHeld: true, alertVisible: false, now: 4)
        XCTAssertTrue(gate.allowsCommands)
        gate.suspend()
        XCTAssertFalse(gate.allowsCommands)
    }
}
