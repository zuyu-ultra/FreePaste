import XCTest
@testable import Mica

final class HotkeyEventPolicyTests: XCTestCase {
    func testRecordingEventDeliveredSecondsAfterModalDismissalDoesNotDispatch() {
        var gate = ShortcutDispatchGate()
        var policy = HotkeyEventPolicy()
        var deliveredCommands: [String] = []
        gate.suspend()
        policy.discard(through: 10) // Registration while recording completes.
        gate.advance(modifiersHeld: false, alertVisible: true, now: 11)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 14)
        gate.advance(modifiersHeld: false, alertVisible: false, now: 14.2)
        XCTAssertTrue(gate.allowsCommands)
        policy.discard(through: 14.2) // Resume after the modal and physical release.

        // Delivery is now 20.0: the time-only gate is already open, but the
        // occurrence timestamp still identifies the final recorded keystroke.
        let lateRecordingEvent = (name: "recording key", occurredAt: 10.1, deliveredAt: 20.0)
        let newUserCommand = (name: "new command", occurredAt: 20.1, deliveredAt: 20.2)
        for event in [lateRecordingEvent, newUserCommand] {
            gate.advance(modifiersHeld: false, alertVisible: false, now: event.deliveredAt)
            if gate.allowsCommands && policy.accepts(occurredAt: event.occurredAt) { deliveredCommands.append(event.name) }
        }
        XCTAssertEqual(deliveredCommands, ["new command"])
    }

    func testReRegistrationDiscardsTasksFromAnEarlierShortcutLifetime() {
        var policy = HotkeyEventPolicy()
        policy.discard(through: 1)
        XCTAssertTrue(policy.accepts(occurredAt: 2))
        // An event that had not reached MainActor before another registration
        // must not invoke the newly installed action.
        policy.discard(through: 3)
        XCTAssertFalse(policy.accepts(occurredAt: 2))
        XCTAssertFalse(policy.accepts(occurredAt: 3))
        XCTAssertTrue(policy.accepts(occurredAt: 3.001))
    }

    func testCutoffCannotMoveBackwardsOrAcceptInvalidEventTimes() {
        var policy = HotkeyEventPolicy()
        policy.discard(through: 100)
        policy.discard(through: 99)
        XCTAssertFalse(policy.accepts(occurredAt: 99.9))
        XCTAssertFalse(policy.accepts(occurredAt: .nan))
        XCTAssertFalse(policy.accepts(occurredAt: .infinity))
        XCTAssertTrue(policy.accepts(occurredAt: 100.1))
    }
}
