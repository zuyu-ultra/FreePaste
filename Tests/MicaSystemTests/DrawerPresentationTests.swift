import AppKit
import XCTest
@testable import Mica

@MainActor
private final class FirstPaintView: NSView {
    var draws = 0
    override func draw(_ dirtyRect: NSRect) {
        draws += 1
        NSColor.orange.setFill()
        bounds.fill()
    }
}

final class DrawerPresentationTests: XCTestCase, @unchecked Sendable {
    @MainActor func testColdContentIsPaintedWithoutOrderingOrFocusingWindow() throws {
        _ = NSApplication.shared
        let previousKey = NSApp.keyWindow
        let content = FirstPaintView()
        let surface = DrawerSurfaceView(content: content)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 320),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = surface
        defer { window.close() }
        surface.layoutSubtreeIfNeeded()
        XCTAssertTrue(surface.prewarmContent())
        XCTAssertGreaterThan(content.draws, 0, "Initial paint must happen before the first animation starts")
        XCTAssertFalse(window.isVisible, "Prewarming must not flash a panel or cover another app")
        XCTAssertTrue(NSApp.keyWindow === previousKey, "Prewarming must not steal keyboard focus")
        XCTAssertFalse(surface.hasPresentedFrame)
        surface.resetHidden()
        let layer = try XCTUnwrap(surface.subviews.first?.layer)
        XCTAssertEqual(layer.opacity, 0)
        XCTAssertEqual(layer.transform.m42, -320)
        XCTAssertFalse(surface.prewarmContent(), "Warm openings must not repeat the bitmap render")
        surface.commitPreparedFrame()
        XCTAssertFalse(surface.hasPresentedFrame, "Drawing alone must not skip the first display-cycle boundary")
        XCTAssertEqual(layer.opacity, 0, "The prepared frame must remain hidden until entrance")
        surface.markFirstFrameReady()
        XCTAssertTrue(surface.hasPresentedFrame)
        window.setContentSize(NSSize(width: 1000, height: 400))
        surface.layoutSubtreeIfNeeded()
        XCTAssertTrue(surface.prewarmContent(), "A different screen geometry must prepare its own first frame")
        XCTAssertFalse(surface.hasPresentedFrame)
    }

    @MainActor func testFirstDisplayFrameCanBeCancelledAndReplaced() async throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { throw XCTSkip("A display is required") }
        let scheduler = DrawerFirstFrameScheduler()
        let surface = DrawerSurfaceView(content: NSView())
        surface.frame = NSRect(x: 0, y: 0, width: 800, height: 320)
        surface.layoutSubtreeIfNeeded()
        surface.resetHidden()
        surface.commitPreparedFrame()
        var cancelledCalls = 0
        scheduler.schedule(on: screen) {
            surface.markFirstFrameReady()
            cancelledCalls += 1
        }
        XCTAssertTrue(scheduler.isPending)
        scheduler.cancel()
        XCTAssertFalse(scheduler.isPending)
        XCTAssertFalse(surface.hasPresentedFrame, "Cancelling a cold entrance must keep the next opening cold")
        let completed = expectation(description: "The replacement runs on one display frame")
        var completedCalls = 0
        scheduler.schedule(on: screen) {
            surface.markFirstFrameReady()
            completedCalls += 1
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 2)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(cancelledCalls, 0, "Esc or a second toggle must cancel a pending entrance")
        XCTAssertEqual(completedCalls, 1, "A one-shot display callback must not restart the animation")
        XCTAssertFalse(scheduler.isPending)
        XCTAssertTrue(surface.hasPresentedFrame)
    }

    func testDrawerTouchesPhysicalBottomAndSpansScreen() {
        // visibleFrame would reserve the Dock and produce a gap here.
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertEqual(DrawerLayout.frame(on: screen, height: 320), NSRect(x: 0, y: 0, width: 1512, height: 320))
        let secondary = NSRect(x: -1920, y: -1080, width: 1920, height: 1080)
        XCTAssertEqual(DrawerLayout.frame(on: secondary, height: 420), NSRect(x: -1920, y: -1080, width: 1920, height: 420))
    }

    func testDrawerHeightFitsSmallScreens() {
        XCTAssertEqual(DrawerLayout.frame(on: NSRect(x: 0, y: 0, width: 800, height: 600), height: 900).height, 560)
        XCTAssertEqual(DrawerLayout.frame(on: NSRect(x: 0, y: 0, width: 800, height: 600), height: 100).height, 240)
    }

    @MainActor func testReopeningCancelsOldDismissalCompletion() async throws {
        let view = DrawerSurfaceView(content: NSView())
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 320)
        view.layoutSubtreeIfNeeded(); view.resetHidden()
        var dismissed = false
        view.setPresented(true, animated: true)
        view.setPresented(false, animated: true) { dismissed = true }
        view.setPresented(true, animated: true)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(view.isPresented)
        XCTAssertFalse(dismissed, "An old close completion must not hide the reopened drawer")
    }

    @MainActor func testImmediateDismissalCompletesBeforeReturning() async throws {
        let view = DrawerSurfaceView(content: NSView())
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 320)
        view.layoutSubtreeIfNeeded(); view.resetHidden()
        var staleDismissal = false
        var immediateDismissal = false
        view.setPresented(true, animated: true)
        view.setPresented(false, animated: true) { staleDismissal = true }
        view.setPresented(false, animated: false) { immediateDismissal = true }
        XCTAssertTrue(immediateDismissal, "Paste must release the drawer before dispatching keyboard events")
        view.setPresented(true, animated: true)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(staleDismissal)
        XCTAssertTrue(view.isPresented)
    }
}
