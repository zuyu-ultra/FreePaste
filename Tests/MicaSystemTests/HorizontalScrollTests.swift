import AppKit
import XCTest
@testable import Mica

final class HorizontalScrollTests: XCTestCase, @unchecked Sendable {
    private func wheel(vertical: Int32, horizontal: Int32 = 0, precise: Bool = false) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil,
                                      units: precise ? .pixel : .line,
                                      wheelCount: 2, wheel1: vertical, wheel2: horizontal, wheel3: 0))
        // Quartz otherwise inherits the user's currently held modifiers.
        cg.flags = []
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    func testMouseWheelBecomesHorizontalInBothDirectionsWithoutMutatingInput() throws {
        for amount: Int32 in [-3, 3] {
            let input = try wheel(vertical: amount)
            let output = try XCTUnwrap(DrawerScrollWheelMapping.horizontalEvent(from: input))
            XCTAssertEqual(output.scrollingDeltaY, 0)
            XCTAssertEqual(output.scrollingDeltaX, input.scrollingDeltaY)
            XCTAssertEqual(output.hasPreciseScrollingDeltas, input.hasPreciseScrollingDeltas)
            XCTAssertEqual(input.scrollingDeltaX, 0)
            XCTAssertNotEqual(input.scrollingDeltaY, 0)
        }
    }

    func testHorizontalAndDiagonalTrackpadGesturesRemainNative() throws {
        for (vertical, horizontal): (Int32, Int32) in [(0, -25), (-4, -25), (-25, -4)] {
            XCTAssertNil(DrawerScrollWheelMapping.horizontalEvent(from: try wheel(vertical: vertical, horizontal: horizontal, precise: true)))
        }
        XCTAssertNil(DrawerScrollWheelMapping.horizontalEvent(from: try wheel(vertical: 0, precise: true)),
                     "Zero-delta phase-ending events must reach AppKit unchanged")
    }

    func testPreciseWheelPreservesPhaseMomentumAndFractionalDelta() throws {
        let original = try wheel(vertical: -18, precise: true)
        let cg = try XCTUnwrap(original.cgEvent?.copy())
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: 4) // changed
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) // continued
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -1.375)
        let input = try XCTUnwrap(NSEvent(cgEvent: cg))
        let output = try XCTUnwrap(DrawerScrollWheelMapping.horizontalEvent(from: input))
        XCTAssertTrue(output.hasPreciseScrollingDeltas)
        XCTAssertEqual(output.scrollingDeltaX, input.scrollingDeltaY)
        XCTAssertEqual(output.phase, input.phase)
        XCTAssertEqual(output.momentumPhase, input.momentumPhase)
        XCTAssertEqual(try XCTUnwrap(output.cgEvent).getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2), -1.375)
    }

    func testZoomAndModifiedWheelShortcutsAreNotCaptured() throws {
        for flags: CGEventFlags in [.maskCommand, .maskControl, .maskAlternate] {
            let cg = try XCTUnwrap(try wheel(vertical: -3).cgEvent?.copy())
            cg.flags = flags
            XCTAssertNil(DrawerScrollWheelMapping.horizontalEvent(from: try XCTUnwrap(NSEvent(cgEvent: cg))))
        }
    }

    @MainActor func testConvertedWheelActuallyScrollsNativeCollectionAndStopsAtEdges() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 220),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let collection = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 220))
        window.contentView = collection
        collection.hasHorizontalScroller = true
        collection.hasVerticalScroller = false
        collection.horizontalScrollElasticity = .none
        collection.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 1600, height: 220))
        collection.layoutSubtreeIfNeeded()
        collection.scrollWheel(with: try XCTUnwrap(DrawerScrollWheelMapping.horizontalEvent(from: try wheel(vertical: -3))))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertGreaterThan(collection.contentView.bounds.origin.x, 0)
        for _ in 0..<80 {
            collection.scrollWheel(with: try XCTUnwrap(DrawerScrollWheelMapping.horizontalEvent(from: try wheel(vertical: 3))))
        }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(collection.contentView.bounds.origin.x, 0, "AppKit should clamp the first card without an artificial offset")
    }

    @MainActor func testOnlyCardCollectionOwnsWheelNotNestedScrollsOrControls() {
        _ = NSApplication.shared
        let collection = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 220))
        let cards = NSView(frame: NSRect(x: 0, y: 0, width: 1600, height: 220))
        collection.documentView = cards
        let card = NSView(frame: NSRect(x: 20, y: 20, width: 220, height: 180))
        cards.addSubview(card)
        XCTAssertTrue(DrawerScrollWheelMapping.accepts(hit: card, in: collection))
        XCTAssertFalse(DrawerScrollWheelMapping.accepts(hit: NSView(), in: collection))

        let editor = NSScrollView(frame: card.bounds)
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 220, height: 1000))
        editor.documentView = text
        card.addSubview(editor)
        XCTAssertFalse(DrawerScrollWheelMapping.accepts(hit: text, in: collection))
        XCTAssertFalse(DrawerScrollWheelMapping.accepts(hit: editor, in: collection))

        let slider = NSSlider(frame: NSRect(x: 0, y: 0, width: 120, height: 20))
        card.addSubview(slider)
        XCTAssertFalse(DrawerScrollWheelMapping.accepts(hit: slider, in: collection))
    }
}
