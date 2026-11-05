import AppKit
import XCTest
@testable import Mica

final class PasteTargetPolicyTests: XCTestCase {
    private let current: pid_t = 10
    private let external: pid_t = 20

    func testExplicitInvocationAcceptsLiveAccessoryDestination() {
        // A hotkey can be invoked from a menu-bar app's editable panel.
        XCTAssertEqual(action(.explicit, .accessory), .replace)
        XCTAssertEqual(action(.explicit, .regular), .replace)
        XCTAssertEqual(action(.explicit, .prohibited), .replace)
    }

    func testUnsupportedPassiveDestinationClearsThePreviousApp() {
        // Clicking an already-open Vestigio window after using a panel must
        // never send the next historical image to a stale earlier application.
        XCTAssertEqual(action(.activation, .accessory), .clear)
        XCTAssertEqual(action(.activation, .prohibited), .clear)
        XCTAssertEqual(action(.activation, .regular), .replace)
    }

    func testSelfActivationPreservesTheCapturedExternalDestination() {
        for capture in [PasteTargetPolicy.Capture.explicit, .activation] {
            for policy in [NSApplication.ActivationPolicy.regular, .accessory, .prohibited] {
                XCTAssertEqual(PasteTargetPolicy.action(processIdentifier: current, currentProcessIdentifier: current,
                                                       activationPolicy: policy, isTerminated: false, capture: capture), .preserve)
            }
        }
    }

    func testDisappearingExternalApplicationClearsInsteadOfKeepingOldDestination() {
        for capture in [PasteTargetPolicy.Capture.explicit, .activation] {
            XCTAssertEqual(PasteTargetPolicy.action(processIdentifier: external, currentProcessIdentifier: current,
                                                   activationPolicy: .regular, isTerminated: true, capture: capture), .clear)
        }
        XCTAssertEqual(PasteTargetPolicy.action(processIdentifier: nil, currentProcessIdentifier: current,
                                               activationPolicy: .prohibited, isTerminated: true, capture: .explicit), .clear)
        // A malformed workspace notification does not claim an activation.
        XCTAssertEqual(PasteTargetPolicy.action(processIdentifier: nil, currentProcessIdentifier: current,
                                               activationPolicy: .prohibited, isTerminated: true, capture: .activation), .preserve)
    }

    private func action(_ capture: PasteTargetPolicy.Capture, _ policy: NSApplication.ActivationPolicy) -> PasteTargetPolicy.Action {
        PasteTargetPolicy.action(processIdentifier: external, currentProcessIdentifier: current,
                                 activationPolicy: policy, isTerminated: false, capture: capture)
    }
}
