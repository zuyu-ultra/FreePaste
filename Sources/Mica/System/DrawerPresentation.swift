import AppKit
import QuartzCore

enum DrawerLayout {
    static func frame(on screen: NSRect, height: CGFloat) -> NSRect {
        let available = max(0, screen.height - 40)
        let height = min(max(240, height), min(640, available))
        return NSRect(x: screen.minX, y: screen.minY, width: screen.width, height: height)
    }
}

/// Keep the window stationary and animate a composited surface inside it.
/// This avoids AppKit constraining an offscreen window back above the Dock,
/// and avoids laying out the card collection on every animation frame.
@MainActor
final class DrawerSurfaceView: NSView {
    private let surface = NSView()
    private let content: NSView
    private var preparedSize: NSSize?
    private var preparedScale: CGFloat?
    private(set) var hasPresentedFrame = false
    private var transitionID = 0
    private var transitioning = false
    private var pendingStart: (y: CGFloat, opacity: Float, until: CFTimeInterval)?
    private(set) var isPresented = false

    init(content: NSView) {
        self.content = content
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        surface.wantsLayer = true
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
        content.autoresizingMask = [.width, .height]
        surface.addSubview(content)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if surface.frame != bounds { surface.frame = bounds }
        if surface.subviews.first?.frame != surface.bounds { surface.subviews.first?.frame = surface.bounds }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The compositor moves pixels, while AppKit hit testing uses layout.
        // Consume pointer clicks during the short entrance to prevent activating
        // a different card from the one currently under the cursor.
        if transitioning { return bounds.contains(point) ? self : nil }
        return super.hitTest(point)
    }

    /// Draw the actual hosting view without ordering its window or taking focus.
    /// Layout alone leaves SwiftUI's first paint and AppKit image caches cold.
    /// The temporary bitmap is discarded; it is never used in place of live UI.
    @discardableResult
    func prewarmContent() -> Bool {
        guard !isPresented, !transitioning, bounds.width > 0, bounds.height > 0 else { return false }
        let scale = window?.backingScaleFactor ?? 1
        guard preparedSize != bounds.size || preparedScale != scale else { return false }
        layoutSubtreeIfNeeded()
        content.layoutSubtreeIfNeeded()
        let drawn = autoreleasepool { () -> Bool in
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return false }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            return true
        }
        if drawn {
            preparedSize = bounds.size
            preparedScale = scale
            hasPresentedFrame = false
        }
        return drawn
    }

    /// Finish pending SwiftUI/AppKit drawing while the surface is still hidden.
    /// Flush this state separately from the entrance animation transaction.
    func commitPreparedFrame() {
        layoutSubtreeIfNeeded()
        content.layoutSubtreeIfNeeded()
        window?.displayIfNeeded()
        content.displayIfNeeded()
        CATransaction.flush()
    }

    /// Called only after the first display-cycle boundary has been crossed.
    /// A cancelled cold entrance must still take that boundary on its next try.
    func markFirstFrameReady() {
        hasPresentedFrame = true
    }

    func resetHidden() {
        transitionID += 1
        isPresented = false
        transitioning = false
        pendingStart = nil
        layer?.removeAllAnimations()
        surface.layer?.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.layer?.transform = CATransform3DMakeTranslation(0, -bounds.height, 0)
        surface.layer?.opacity = 0
        CATransaction.commit()
    }

    func setPresented(_ presented: Bool, animated: Bool, completion: @escaping @MainActor () -> Void = {}) {
        guard let layer = surface.layer else { completion(); return }
        transitionID += 1
        let token = transitionID
        isPresented = presented
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let presentation = layer.presentation()
        let fallback = pendingStart.flatMap { $0.until > CACurrentMediaTime() ? $0 : nil }
        let startY = presentation?.transform.m42 ?? fallback?.y ?? layer.transform.m42
        let startOpacity = presentation?.opacity ?? fallback?.opacity ?? layer.opacity
        let endY: CGFloat = presented || reduceMotion ? 0 : -bounds.height
        let endOpacity: Float = presented ? 1 : 0
        layer.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeTranslation(0, endY, 0)
        layer.opacity = endOpacity
        CATransaction.commit()
        transitioning = animated
        guard animated else { pendingStart = nil; completion(); return }

        let duration: CFTimeInterval = reduceMotion ? 0.10 : (presented ? 0.22 : 0.16)
        pendingStart = (startY, startOpacity, CACurrentMediaTime() + duration)
        let timing = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
        if !reduceMotion {
            let translation = CABasicAnimation(keyPath: "transform.translation.y")
            translation.fromValue = startY
            translation.toValue = endY
            translation.duration = duration
            translation.timingFunction = timing
            layer.add(translation, forKey: "drawer.translation")
        }
        let opacity = CABasicAnimation(keyPath: "opacity")
        // The sheet enters from the edge at full opacity; fading only softens
        // the last part of dismissal. Reduced motion uses an opacity crossfade.
        opacity.fromValue = reduceMotion ? startOpacity : (presented ? 1 : startOpacity)
        opacity.toValue = endOpacity
        opacity.duration = duration
        opacity.timingFunction = timing
        layer.add(opacity, forKey: "drawer.opacity")
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard self?.transitionID == token else { return }
            self?.transitioning = false
            self?.pendingStart = nil
            completion()
        }
    }
}

/// A screen display link also ticks while the drawer's content is hidden.
/// Unlike an arbitrary timer or Task.yield, this gives the initial hidden
/// window a display-cycle boundary before its entrance animation starts.
@MainActor
final class DrawerFirstFrameScheduler: NSObject {
    private var displayLink: CADisplayLink?
    private var action: (@MainActor () -> Void)?
    var isPending: Bool { action != nil }

    func schedule(on screen: NSScreen, action: @escaping @MainActor () -> Void) {
        cancel()
        self.action = action
        let link = screen.displayLink(target: self, selector: #selector(nextFrame(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    func cancel() {
        displayLink?.invalidate()
        displayLink = nil
        action = nil
    }

    @objc private func nextFrame(_ link: CADisplayLink) {
        guard link === displayLink else { return }
        let pending = action
        cancel()
        pending?()
    }
}
