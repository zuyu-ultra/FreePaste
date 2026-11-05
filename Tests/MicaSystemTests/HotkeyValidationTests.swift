import XCTest
@testable import Mica
import MicaCore

final class HotkeyValidationTests: XCTestCase {
    @MainActor func testIndependentPlainTextBindingAndConflictValidation() throws {
        XCTAssertNoThrow(try HotkeyService.validate([.drawer, .next, .plainText]))
        XCTAssertThrowsError(try HotkeyService.validate([.drawer, .next, .drawer]))
        XCTAssertThrowsError(try HotkeyService.validate([.plainText, .next, .plainText]))
        XCTAssertThrowsError(try HotkeyService.validate([.drawer, .next, .init(keyCode: 9, modifiers: 256)]))
    }
}
