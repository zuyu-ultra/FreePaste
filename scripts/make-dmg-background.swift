import AppKit

// This is an installer layout, drawn from text and vector paths at 2x resolution.
// It deliberately leaves both icon positions empty for Finder's real draggable items.
guard CommandLine.arguments.count == 3 else {
    fatalError("Usage: make-dmg-background.swift OUTPUT.png VERSION")
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let version = CommandLine.arguments[2]
let size = NSSize(width: 720, height: 480)
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1440, pixelsHigh: 960,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
bitmap.size = size
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.cgContext.translateBy(x: 0, y: size.height)
context.cgContext.scaleBy(x: 1, y: -1)
let ink = NSColor(srgbRed: 0.09, green: 0.09, blue: 0.10, alpha: 1)
let muted = NSColor(srgbRed: 0.43, green: 0.43, blue: 0.47, alpha: 1)
let accent = NSColor(srgbRed: 0.988, green: 0.420, blue: 0.176, alpha: 1)
NSColor(srgbRed: 0.965, green: 0.965, blue: 0.978, alpha: 1).setFill()
NSRect(origin: .zero, size: size).fill()

func text(_ string: String, at rect: NSRect, size: CGFloat, weight: NSFont.Weight = .regular,
          color: NSColor = ink, alignment: NSTextAlignment = .left, mono: Bool = false) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakMode = .byClipping
    let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
    // NSString's flipped text drawing must be explicit in this bitmap context.
    NSGraphicsContext.saveGraphicsState()
    context.cgContext.translateBy(x: 0, y: rect.minY * 2 + rect.height)
    context.cgContext.scaleBy(x: 1, y: -1)
    (string as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    NSGraphicsContext.restoreGraphicsState()
}

text("FreePaste", at: NSRect(x: 44, y: 30, width: 210, height: 42), size: 30, weight: .semibold)
text(".", at: NSRect(x: 187, y: 30, width: 18, height: 42), size: 30, weight: .semibold, color: accent)
text("FOR MAC / \(version)", at: NSRect(x: 476, y: 43, width: 200, height: 19), size: 10, color: muted, alignment: .right, mono: true)

text("拖入「应用程序」，即可开始。", at: NSRect(x: 44, y: 101, width: 632, height: 34), size: 22, weight: .medium, alignment: .center)
text("Drag FreePaste into Applications to install.", at: NSRect(x: 44, y: 141, width: 632, height: 23), size: 13, color: muted, alignment: .center)

// Fine arrow, not an interactive control. The only draggable elements are real icons.
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 321, y: 262))
arrow.line(to: NSPoint(x: 399, y: 262))
arrow.move(to: NSPoint(x: 387, y: 250))
arrow.line(to: NSPoint(x: 399, y: 262))
arrow.line(to: NSPoint(x: 387, y: 274))
arrow.lineWidth = 2.5
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
accent.setStroke()
arrow.stroke()

NSColor(srgbRed: 0.86, green: 0.86, blue: 0.89, alpha: 1).setFill()
NSRect(x: 44, y: 399, width: 632, height: 0.5).fill()
text("安装完成后，从「应用程序」打开 FreePaste。", at: NSRect(x: 44, y: 419, width: 632, height: 20), size: 12, color: ink, alignment: .center)
text("Once copied, open FreePaste from Applications. Then eject this disk.", at: NSRect(x: 44, y: 444, width: 632, height: 18), size: 10.5, color: muted, alignment: .center)

NSGraphicsContext.restoreGraphicsState()
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
try bitmap.representation(using: .png, properties: [:])!.write(to: output)
