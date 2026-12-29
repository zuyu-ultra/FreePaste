import AppKit

enum FreePasteSymbol {
    @MainActor
    static func menuBarImage() -> NSImage {
        func poly(_ pts: [(CGFloat, CGFloat, CGFloat, CGFloat?)]) -> CGMutablePath {
            let p = CGMutablePath()
            for (i, seg) in pts.enumerated() {
                if i == 0 { p.move(to: CGPoint(x: seg.0, y: seg.1)) }
                else if let cy = seg.3 { p.addQuadCurve(to: CGPoint(x: seg.0, y: seg.1), control: CGPoint(x: seg.2, y: cy)) }
                else { p.addLine(to: CGPoint(x: seg.0, y: seg.1)) }
            }
            p.closeSubpath(); return p
        }
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState(); defer { ctx.restoreGState() }
            ctx.translateBy(x: 1, y: 16.1); ctx.scaleBy(x: 16 / 612, y: -16 / 612); ctx.setFillColor(NSColor.black.cgColor)
            let center = poly([(242,0,0,nil),(370,0,0,nil),(396,28,399,0),(380,118,0,nil),(354,142,377,142),(258,142,0,nil),(232,118,235,142),(216,28,0,nil),(242,0,213,0)])
            let toe = poly([(114,59,0,nil),(147,70,136,46),(190,147,0,nil),(182,180,202,168),(93,238,0,nil),(61,230,74,251),(5,151,0,nil),(12,117,-8,130)])
            let pad = poly([(190,208,0,nil),(422,208,0,nil),(440,220,434,208),(550,395,0,nil),(550,427,560,411),(476,528,0,nil),(454,540,468,540),(158,540,0,nil),(136,528,144,540),(62,427,0,nil),(62,395,52,411),(172,220,0,nil),(190,208,178,208)])
            for path in [center, toe, pad] { ctx.addPath(path); ctx.fillPath() }
            var mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 612, ty: 0)
            if let right = toe.copy(using: &mirror) { ctx.addPath(right); ctx.fillPath() }
            return true
        }
        img.isTemplate = true; img.accessibilityDescription = "FreePaste"; return img
    }
}
