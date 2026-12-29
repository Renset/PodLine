import AppKit

/// Small one-colour icons of the speakers for the menu bar and the list, drawn from their real proportions (in mm).
enum SpeakerIcon {
    /// Silhouette of a speaker seen slightly from above, half the width of the opening on top and the height of its middle.
    /// The origin is the middle of the base.
    private static func shape(_ kind: Speaker.Kind) -> (body: CGPath, rim: CGFloat, high: CGFloat, size: CGSize) {
        let p = CGMutablePath(), lift: CGFloat = kind == .homepod ? 13 : 11
        func back(_ rim: CGFloat, _ high: CGFloat) {                             // the far edge of the opening
            p.addCurve(to: CGPoint(x: -rim, y: high), control1: CGPoint(x: rim * 0.62, y: high + lift * 1.33), control2: CGPoint(x: -rim * 0.62, y: high + lift * 1.33))
        }
        switch kind {
        case .homepod:
            let w: CGFloat = 71, high: CGFloat = 154, rim: CGFloat = 57
            p.move(to: CGPoint(x: -40, y: 1)); p.addQuadCurve(to: CGPoint(x: 40, y: 1), control: CGPoint(x: 0, y: -3))
            p.addCurve(to: CGPoint(x: w, y: 42), control1: CGPoint(x: 62, y: 3), control2: CGPoint(x: w, y: 18)); p.addLine(to: CGPoint(x: w, y: 112))
            p.addCurve(to: CGPoint(x: rim, y: high), control1: CGPoint(x: w, y: 134), control2: CGPoint(x: 66, y: 147)); back(rim, high)
            p.addCurve(to: CGPoint(x: -w, y: 112), control1: CGPoint(x: -66, y: 147), control2: CGPoint(x: -w, y: 134)); p.addLine(to: CGPoint(x: -w, y: 42))
            p.addCurve(to: CGPoint(x: -40, y: 1), control1: CGPoint(x: -w, y: 18), control2: CGPoint(x: -62, y: 3)); p.closeSubpath()
            return (p, rim, high, CGSize(width: 2 * w, height: high + lift))
        case .homeview:
            p.addRoundedRect(in: CGRect(x: -73, y: 34, width: 146, height: 146), cornerWidth: 36, cornerHeight: 36)
            p.addRoundedRect(in: CGRect(x: -42, y: 0, width: 84, height: 22), cornerWidth: 8, cornerHeight: 8)
            return (p, 0, 0, CGSize(width: 146, height: 180))
        default:                                                                 // a ball with a flat top and a small base
            let r: CGFloat = 49, middle: CGFloat = 45, rim: CGFloat = 35, high = middle + (r * r - rim * rim).squareRoot(), foot = asin((middle - 2) / r), edge = asin((high - middle) / r)
            p.addArc(center: CGPoint(x: 0, y: middle), radius: r, startAngle: .pi - edge, endAngle: .pi + foot, clockwise: false)
            p.addQuadCurve(to: CGPoint(x: r * cos(foot), y: 2), control: CGPoint(x: 0, y: -4))
            p.addArc(center: CGPoint(x: 0, y: middle), radius: r, startAngle: -foot, endAngle: edge, clockwise: false); back(rim, high); p.closeSubpath()
            return (p, rim, high, CGSize(width: 2 * r, height: high + lift))
        }
    }

    /// `line` is the width of lines in points.
    private static func draw(_ kind: Speaker.Kind, filled: Bool, line: CGFloat, scale: CGFloat, in c: CGContext) {
        let (body, rim, high, _) = shape(kind), w = line / scale
        if filled {
            c.addPath(body); c.fillPath()
            c.saveGState(); c.setBlendMode(.clear); let h = 1.5 * w; c.fillEllipse(in: CGRect(x: -rim * 0.80, y: high - h * 0.58, width: rim * 1.60, height: h)); c.restoreGState()
        } else {
            c.saveGState(); c.addPath(body); c.clip(); c.setLineWidth(2 * w); c.addPath(body); c.strokePath()                       // the line stays inside the shape
            c.setLineWidth(w); c.move(to: CGPoint(x: -rim, y: high)); c.addQuadCurve(to: CGPoint(x: rim, y: high), control: CGPoint(x: 0, y: high - 10 - 2.1 * w))
            if rim > 0 { c.strokePath() }
            c.restoreGState()
        }
    }

    /// One speaker, or two when several of them play.
    static func image(_ kind: Speaker.Kind, filled: Bool, pair: Bool = false, height: CGFloat = 15, line: CGFloat = 1.25) -> NSImage {
        let size = shape(kind).size, tall: CGFloat = pair ? height * 0.86 : height, scale = tall / size.height, shift = pair ? size.width * scale * 0.62 : 0
        let i = NSImage(size: NSSize(width: size.width * scale + shift + 1, height: height + 1), flipped: false) { _ in
            let c = NSGraphicsContext.current!.cgContext
            c.beginTransparencyLayer(auxiliaryInfo: nil); defer { c.endTransparencyLayer() }
            func place(_ x: CGFloat, _ y: CGFloat, _ work: () -> Void) { c.saveGState(); c.translateBy(x: 0.5 + size.width * scale / 2 + x, y: 0.5 + y); c.scaleBy(x: scale, y: scale); work(); c.restoreGState() }
            if pair {
                place(0, height - tall) { draw(kind, filled: filled, line: line, scale: scale, in: c) }
                place(shift, 0) {                                                    // a clear edge around the one in front
                    let body = shape(kind).body
                    c.saveGState(); c.setBlendMode(.clear); c.setLineWidth(2.4 * line / scale); c.addPath(body); c.drawPath(using: .fillStroke); c.restoreGState()
                }
            }
            place(shift, 0) { draw(kind, filled: filled, line: line, scale: scale, in: c) }
            return true
        }
        i.isTemplate = true; i.accessibilityDescription = "PodLine"; return i
    }
}
