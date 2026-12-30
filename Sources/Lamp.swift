import AppKit

/// How the colours move over the lamp. A HomePod does it like this: one colour is a bright spot near the middle that wanders, grows and shrinks,
/// and the others flow around it. PodLine doesn't know what the real lamp shows at the moment, so it repeats only the character of the movement.
enum Flow {
    /// The middle of the lamp and eight points around it, to the right and to the back. The lamp was rendered for each of them, see tools/speakers.py.
    static let zones: [SIMD2<Float>] = [.zero] + (0..<8).map { let a = Float($0) * .pi / 4; return SIMD2(cos(a), sin(a)) * 0.62 }

    /// The colour of each zone at a moment, in seconds.
    static func colors(_ c: [SIMD3<Float>], at t: Double) -> [SIMD3<Float>] {
        func wave(_ slow: Double, _ fast: Double, _ phase: Double) -> Float { Float(0.6 * sin(2 * .pi * (slow * t + phase)) + 0.4 * sin(2 * .pi * (fast * t + phase * 2.7))) }
        let t = t * 1.5
        let spots = c.indices.map { i -> (color: SIMD3<Float>, at: SIMD2<Float>, power: Float) in
            let n = Double(i), main = i == 1                                                         // the second colour keeps the middle, like on the real lamp
            let turn = Float(2 * .pi * (n / Double(c.count) + 0.03 * t).truncatingRemainder(dividingBy: 1)) + 0.9 * wave(0.07 + 0.013 * n, 0.19, 0.31 * n)
            let far = main ? 0.22 + 0.20 * wave(0.09, 0.27, 0.40) : 0.62 + 0.22 * wave(0.11 - 0.017 * n, 0.27, 0.17 + 0.23 * n)
            let power = main ? 2 * exp(0.9 * wave(0.12, 0.31, 0.37)) : exp(1.2 * wave(0.10 + 0.021 * n, 0.24 - 0.03 * n, 0.37 * n))
            return (c[i], SIMD2(cos(turn), sin(turn)) * far, power)
        }
        let breath = 0.86 + 0.14 * wave(0.17, 0.41, 0.2)
        return zones.map { z in
            var sum = SIMD3<Float>.zero, all: Float = 0
            for s in spots { let d = z - s.at, w = s.power * exp(-(d.x * d.x + d.y * d.y) / 0.30); sum += s.color * w; all += w }
            return sum / all * breath
        }
    }
}

/// The part of a speaker that shines. Light adds up: the lamp was rendered zone by zone without any other light, so its picture in any colours is a sum.
/// The perspective, the dark edge and the shine on the fabric come from the renders. Fast enough to paint while the menu is open.
final class Lamp {
    /// The place of the picture in the whole picture of the speaker, in parts of its width and height, from the top left corner.
    let place: CGRect
    private struct Dot { var index: Int32, alpha: Float, back: SIMD3<Float>, gives: SIMD3<Float>, hides: Float }
    private let width, height: Int, dots: [Dot], shares: [[SIMD3<Float>]], context: CGContext, gain: Float, full: Float

    /// - Parameters:
    ///   - off: the speaker without the light, in its own colour. `white` is the same picture of a white one: together they tell how much light the fabric gives back.
    ///   - lights: three zones or colours in each picture, in red, green and blue.
    ///   - glass: what is over the speaker while the light is on, the lit glass or the words on the screen.
    ///   - isScreen: a lamp is brighter than its picture can show, a screen is not.
    init?(off: NSImage, white: NSImage, lights: [NSImage], glass: NSImage, isScreen: Bool) {
        guard let a = Pixels(off), let w = Pixels(white, like: a), let g = Pixels(glass, like: a) else { return nil }
        let l = lights.compactMap { Pixels($0, like: a) }; guard l.count == lights.count, !l.isEmpty else { return nil }
        var left = a.width, right = -1, top = a.height, bottom = -1
        func shines(_ x: Int, _ y: Int) -> Bool { g.alpha(x, y) > 0 || l.contains { let s = $0[x, y]; return max(s.x, s.y, s.z) > 0 } }
        var found: [(Int, Int)] = []
        for y in 0..<a.height { for x in 0..<a.width where shines(x, y) { found.append((x, y)); left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y) } }
        guard right > left, bottom > top, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        width = right - left + 1; height = bottom - top + 1
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), c.data != nil else { return nil }
        context = c; let wide = width
        place = CGRect(x: CGFloat(left) / CGFloat(a.width), y: CGFloat(top) / CGFloat(a.height), width: CGFloat(width) / CGFloat(a.width), height: CGFloat(height) / CGFloat(a.height))
        func fabric(_ x: Int, _ y: Int) -> SIMD3<Float> { ((Pixels.linear(a[x, y]) + 0.002) / (Pixels.linear(w[x, y]) + 0.002)).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1.5)) }
        let list = found.map { x, y -> Dot in
            let solid = g.alpha(x, y), own = isScreen && solid > 0 ? Pixels.linear(g[x, y] / solid) * solid + Pixels.linear(a[x, y]) * (1 - solid) : Pixels.linear(a[x, y])
            return Dot(index: Int32((y - top) * wide + x - left), alpha: a.alpha(x, y), back: own, gives: fabric(x, y) * (1 - solid) + solid, hides: isScreen ? 0 : solid)
        }
        let s = l.map { p in found.map { Pixels.linear(p[$0.0, $0.1]) } }; dots = list; shares = s
        full = max(0.01, list.indices.map { n in list[n].hides > 0.9 ? s.reduce(0) { $0 + $1[n].sum() } : 0 }.max() ?? 1)          // the most light that one place gets
        gain = isScreen ? 1 : 1.1 / full
    }

    /// Three colours for each picture of the light, as light and not as numbers for a screen.
    func image(_ colors: [SIMD3<Float>]) -> CGImage? {
        guard colors.count == shares.count * 3, let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let c = colors.map { $0 * gain }
        // The light colours the glass and never makes it dark: where it is weak, at the edge or everywhere, the glass keeps its own colour, white on a white HomePod and black on a black one.
        let covers = colors.map { min(1, pow(max($0.x, $0.y, $0.z), 0.6)) / full }
        dots.withUnsafeBufferPointer { dots in Pixels.back.withUnsafeBufferPointer { back in
            for (n, d) in dots.enumerated() {
                var sum = SIMD3<Float>.zero, cover: Float = 0
                for k in shares.indices { let s = shares[k][n]; sum += c[3 * k] * s.x + c[3 * k + 1] * s.y + c[3 * k + 2] * s.z; cover += covers[3 * k] * s.x + covers[3 * k + 1] * s.y + covers[3 * k + 2] * s.z }
                var v = d.back * (1 - d.hides * min(1, cover)) + sum * d.gives; let high = max(v.x, v.y, v.z)
                if high > 1 { v /= high; v += (1 - v) * min(0.8, (high - 1) * 0.5) }                          // too bright for the screen: closer to white
                let i = v * 4095, p = data + Int(d.index) * 4
                p[0] = back[Int(i.x)]; p[1] = back[Int(i.y)]; p[2] = back[Int(i.z)]; p[3] = UInt8(d.alpha * 255)
            }
        } }
        return context.makeImage()
    }
}

/// Premultiplied pixels of an image.
private struct Pixels {
    let width, height: Int, data: [UInt8]
    /// Not all finishes were rendered in the same size, so the other pictures follow the first one.
    init?(_ i: NSImage, like other: Pixels? = nil) {
        guard let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let w = other?.width ?? c.width, h = other?.height ?? c.height; var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard bytes.withUnsafeMutableBytes({ b -> Bool in
            guard let x = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            x.interpolationQuality = .high; x.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h)); return true
        }) else { return nil }
        width = w; height = h; data = bytes
    }
    func alpha(_ x: Int, _ y: Int) -> Float { Float(data[(y * width + x) * 4 + 3]) / 255 }
    subscript(x: Int, y: Int) -> SIMD3<Float> { let i = (y * width + x) * 4; return SIMD3(Float(data[i]), Float(data[i + 1]), Float(data[i + 2])) / 255 }

    private static let table: [Float] = (0...255).map { let v = Float($0) / 255; return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    static let back: [UInt8] = (0...4095).map { let v = Float($0) / 4095; return UInt8(((v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055) * 255).rounded()) }
    static func linear(_ c: SIMD3<Float>) -> SIMD3<Float> { let i = (c * 255).rounded(.toNearestOrEven).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255)); return SIMD3(table[Int(i.x)], table[Int(i.y)], table[Int(i.z)]) }
}

extension Light {
    /// The three colours as light: they can be added and mixed like real ones.
    var linear: [SIMD3<Float>] {
        func part(_ v: CGFloat) -> Float { v <= 0.04045 ? Float(v / 12.92) : Float(pow((v + 0.055) / 1.055, 2.4)) }
        return glow.colors(brightness: 1, saturation: saturation).map { SIMD3(part($0.redComponent), part($0.greenComponent), part($0.blueComponent)) * Float(pow(brightness, 1.3)) }
    }
}
