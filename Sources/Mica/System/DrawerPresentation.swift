import AppKit
import QuartzCore

enum DrawerLayout {
    static func frame(on screen: NSRect, height: CGFloat) -> NSRect {
        NSRect(x: screen.minX, y: screen.minY, width: screen.width, height: min(max(240, height.isFinite ? height : 320), min(640, max(0, screen.height - 40))))
    }
}

/// Stationary panel with native macOS frosted glass backing & spring-animated surface for 120Hz silky entrance/exit.
@MainActor final class DrawerSurfaceView: NSView {
    private let surface = NSView(), backdrop = NSVisualEffectView(), content: NSView
    private var preparedSize: NSSize?, preparedScale: CGFloat?, transitionID = 0, transitioning = false
    private(set) var hasPresentedFrame = false, isPresented = false
    private var pendingStart: (y: CGFloat, opacity: Float, until: CFTimeInterval)?

    init(content: NSView) {
        self.content = content; super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = true
        surface.wantsLayer = true; surface.autoresizingMask = [.width, .height]
        backdrop.material = .popover; backdrop.blendingMode = .behindWindow; backdrop.state = .active
        backdrop.wantsLayer = true; backdrop.autoresizingMask = [.width, .height]
        backdrop.layer?.cornerRadius = 20; backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]; backdrop.layer?.masksToBounds = true
        content.autoresizingMask = [.width, .height]
        addSubview(surface); surface.addSubview(backdrop); surface.addSubview(content)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        if surface.frame != bounds { surface.frame = bounds }
        if backdrop.frame != surface.bounds { backdrop.frame = surface.bounds }
        if content.frame != surface.bounds { content.frame = surface.bounds }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { transitioning ? (bounds.contains(point) ? self : nil) : super.hitTest(point) }

    @discardableResult func prewarmContent() -> Bool {
        guard !isPresented, !transitioning, bounds.width > 0, bounds.height > 0 else { return false }
        let scale = window?.backingScaleFactor ?? 1; guard preparedSize != bounds.size || preparedScale != scale else { return false }
        layoutSubtreeIfNeeded(); content.layoutSubtreeIfNeeded()
        let ok = autoreleasepool { () -> Bool in guard let b = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return false }; content.cacheDisplay(in: content.bounds, to: b); return true }
        if ok { preparedSize = bounds.size; preparedScale = scale; hasPresentedFrame = false }; return ok
    }
    func commitPreparedFrame() { layoutSubtreeIfNeeded(); content.layoutSubtreeIfNeeded(); window?.displayIfNeeded(); content.displayIfNeeded(); CATransaction.flush() }
    func markFirstFrameReady() { hasPresentedFrame = true }

    func resetHidden() {
        transitionID += 1; isPresented = false; transitioning = false; pendingStart = nil
        layer?.removeAllAnimations(); surface.layer?.removeAllAnimations()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        surface.layer?.transform = CATransform3DMakeTranslation(0, -bounds.height, 0); surface.layer?.opacity = 0; CATransaction.commit()
    }

    func setPresented(_ presented: Bool, animated: Bool, completion: @escaping @MainActor () -> Void = {}) {
        guard let layer = surface.layer else { completion(); return }
        transitionID += 1; let tok = transitionID; isPresented = presented
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let pres = layer.presentation(), fb = pendingStart.flatMap { $0.until > CACurrentMediaTime() ? $0 : nil }
        let y0 = pres?.transform.m42 ?? fb?.y ?? layer.transform.m42, a0 = pres?.opacity ?? fb?.opacity ?? layer.opacity
        let y1: CGFloat = presented || reduce ? 0 : -bounds.height, a1: Float = presented ? 1 : 0
        layer.removeAllAnimations(); CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.transform = CATransform3DMakeTranslation(0, y1, 0); layer.opacity = a1; CATransaction.commit()
        transitioning = animated; guard animated else { pendingStart = nil; completion(); return }
        let dur: CFTimeInterval = reduce ? 0.10 : (presented ? 0.22 : 0.15)
        pendingStart = (y0, a0, CACurrentMediaTime() + dur); let ease = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
        if !reduce {
            if presented {
                let sp = CASpringAnimation(keyPath: "transform.translation.y")
                sp.fromValue = y0; sp.toValue = y1; sp.stiffness = 390; sp.damping = 34; sp.mass = 0.9; sp.initialVelocity = 2.0
                sp.duration = min(0.28, sp.settlingDuration); layer.add(sp, forKey: "drawer.translation")
            } else {
                let sl = CABasicAnimation(keyPath: "transform.translation.y")
                sl.fromValue = y0; sl.toValue = y1; sl.duration = dur; sl.timingFunction = ease; layer.add(sl, forKey: "drawer.translation")
            }
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = reduce ? a0 : (presented ? 1 : a0); fade.toValue = a1; fade.duration = dur; fade.timingFunction = ease
        layer.add(fade, forKey: "drawer.opacity")
        DispatchQueue.main.asyncAfter(deadline: .now() + dur) { [weak self] in guard self?.transitionID == tok else { return }; self?.transitioning = false; self?.pendingStart = nil; completion() }
    }
}

@MainActor final class DrawerFirstFrameScheduler: NSObject {
    private var link: CADisplayLink?, action: (@MainActor () -> Void)?
    var isPending: Bool { action != nil }
    func schedule(on screen: NSScreen, action: @escaping @MainActor () -> Void) {
        cancel(); self.action = action; let l = screen.displayLink(target: self, selector: #selector(tick(_:))); link = l; l.add(to: .main, forMode: .common)
    }
    func cancel() { link?.invalidate(); link = nil; action = nil }
    @objc private func tick(_ l: CADisplayLink) { guard l === link else { return }; let fn = action; cancel(); fn?() }
}
