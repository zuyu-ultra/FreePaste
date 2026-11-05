import AppKit
import Foundation

// The approved image-generation output is the source of truth. This script only
// resamples it for macOS; rebuilding never recreates or replaces the artwork.
guard CommandLine.arguments.count == 2 else {
    fputs("Usage: swift scripts/make-icon.swift <project-root>\n", stderr)
    exit(2)
}
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let brand = root.appendingPathComponent("Resources/Brand", isDirectory: true)
let sourceURL = brand.appendingPathComponent("Vestigio-Icon-Generated.png")
let catalog = root.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
let iconset = root.appendingPathComponent("Resources/AppIcon.iconset", isDirectory: true)

guard let sourceData = try? Data(contentsOf: sourceURL),
      let source = NSImage(data: sourceData),
      let representation = NSBitmapImageRep(data: sourceData),
      representation.pixelsWide == representation.pixelsHigh,
      representation.pixelsWide >= 1024, representation.hasAlpha else {
    fputs("Missing or invalid approved Vestigio artwork: \(sourceURL.path). Expected a square PNG, at least 1024 px, with alpha.\n", stderr)
    exit(1)
}
try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func scaledIcon(pixels: Int) throws -> Data {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .calibratedRGB, bytesPerRow: pixels * 4, bitsPerPixel: 32),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw NSError(domain: "VestigioIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot allocate icon bitmap"])
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    context.cgContext.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    source.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero,
                operation: .copy, fraction: 1, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.high])
    NSGraphicsContext.restoreGraphicsState()
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "VestigioIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot encode icon PNG"])
    }
    return data
}

try scaledIcon(pixels: 1024).write(to: brand.appendingPathComponent("Vestigio-Icon-1024.png"), options: .atomic)
var images: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        let data = try scaledIcon(pixels: size * scale)
        try data.write(to: catalog.appendingPathComponent(name), options: .atomic)
        try data.write(to: iconset.appendingPathComponent(name), options: .atomic)
        images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
    }
}
let json: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: catalog.appendingPathComponent("Contents.json"), options: .atomic)
try Data("{\"info\":{\"author\":\"xcode\",\"version\":1}}".utf8).write(to: catalog.deletingLastPathComponent().appendingPathComponent("Contents.json"), options: .atomic)
print("Prepared Vestigio icon: 1024 px master and 10 macOS icon representations")
