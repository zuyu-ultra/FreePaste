import AppKit

/// Small-size companion to the approved single-paw app artwork. A vector
/// template keeps its three detached toes legible on either menu-bar appearance.
enum FreePasteSymbol {
    @MainActor
    static func menuBarImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            // Artwork coordinates are top-down. Fit the paw, without its app
            // tile, into a 16 x 14.2 pt optical box.
            context.translateBy(x: 1, y: 16.1)
            context.scaleBy(x: 16 / 612, y: -16 / 612)
            context.setFillColor(NSColor.black.cgColor)

            let center = CGMutablePath()
            center.move(to: CGPoint(x: 242, y: 0))
            center.addLine(to: CGPoint(x: 370, y: 0))
            center.addQuadCurve(to: CGPoint(x: 396, y: 28), control: CGPoint(x: 399, y: 0))
            center.addLine(to: CGPoint(x: 380, y: 118))
            center.addQuadCurve(to: CGPoint(x: 354, y: 142), control: CGPoint(x: 377, y: 142))
            center.addLine(to: CGPoint(x: 258, y: 142))
            center.addQuadCurve(to: CGPoint(x: 232, y: 118), control: CGPoint(x: 235, y: 142))
            center.addLine(to: CGPoint(x: 216, y: 28))
            center.addQuadCurve(to: CGPoint(x: 242, y: 0), control: CGPoint(x: 213, y: 0))
            center.closeSubpath()
            context.addPath(center); context.fillPath()

            let toe = CGMutablePath()
            toe.move(to: CGPoint(x: 114, y: 59))
            toe.addQuadCurve(to: CGPoint(x: 147, y: 70), control: CGPoint(x: 136, y: 46))
            toe.addLine(to: CGPoint(x: 190, y: 147))
            toe.addQuadCurve(to: CGPoint(x: 182, y: 180), control: CGPoint(x: 202, y: 168))
            toe.addLine(to: CGPoint(x: 93, y: 238))
            toe.addQuadCurve(to: CGPoint(x: 61, y: 230), control: CGPoint(x: 74, y: 251))
            toe.addLine(to: CGPoint(x: 5, y: 151))
            toe.addQuadCurve(to: CGPoint(x: 12, y: 117), control: CGPoint(x: -8, y: 130))
            toe.closeSubpath()
            context.addPath(toe); context.fillPath()
            var mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 612, ty: 0)
            if let right = toe.copy(using: &mirror) { context.addPath(right); context.fillPath() }

            let pad = CGMutablePath()
            pad.move(to: CGPoint(x: 190, y: 208))
            pad.addLine(to: CGPoint(x: 422, y: 208))
            pad.addQuadCurve(to: CGPoint(x: 440, y: 220), control: CGPoint(x: 434, y: 208))
            pad.addLine(to: CGPoint(x: 550, y: 395))
            pad.addQuadCurve(to: CGPoint(x: 550, y: 427), control: CGPoint(x: 560, y: 411))
            pad.addLine(to: CGPoint(x: 476, y: 528))
            pad.addQuadCurve(to: CGPoint(x: 454, y: 540), control: CGPoint(x: 468, y: 540))
            pad.addLine(to: CGPoint(x: 158, y: 540))
            pad.addQuadCurve(to: CGPoint(x: 136, y: 528), control: CGPoint(x: 144, y: 540))
            pad.addLine(to: CGPoint(x: 62, y: 427))
            pad.addQuadCurve(to: CGPoint(x: 62, y: 395), control: CGPoint(x: 52, y: 411))
            pad.addLine(to: CGPoint(x: 172, y: 220))
            pad.addQuadCurve(to: CGPoint(x: 190, y: 208), control: CGPoint(x: 178, y: 208))
            pad.closeSubpath()
            context.addPath(pad); context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "FreePaste"
        return image
    }
}
