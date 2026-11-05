import XCTest
import MicaCore

final class QueueTests: XCTestCase {
    func testRemainingQueueReorderDoesNotChangeConsumedItems() {
        let ids = (0..<4).map { _ in UUID() }
        var queue = PasteQueue(); queue.begin(ids); queue.advance()
        queue.reverseRemaining()
        XCTAssertEqual(queue.items, [ids[0], ids[3], ids[2], ids[1]])
        queue.move(from: 1, to: 0)
        XCTAssertEqual(queue.current, ids[3])
        queue.move(from: 3, to: 1)
        XCTAssertEqual(queue.current, ids[1])
    }
    func testQueuePreviousRemoveAndFinish() {
        let ids = (0..<3).map { _ in UUID() }
        var queue = PasteQueue(); queue.begin(ids)
        queue.advance(); queue.remove(ids[0])
        XCTAssertEqual(queue.current, ids[1]); XCTAssertEqual(queue.position, 0)
        queue.advance(); queue.advance(); queue.advance()
        XCTAssertNil(queue.current); XCTAssertEqual(queue.remaining, 0)
        queue.previous(); XCTAssertEqual(queue.current, ids[2])
        queue.end(); XCTAssertEqual(queue.items, []); XCTAssertNil(queue.current)
    }
}
