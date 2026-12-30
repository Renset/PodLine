import SwiftUI

/// The chosen HomePods as a group photo: one floor, one camera, real sizes. One speaker, two of them, or two and "+N".
/// Other AirPlay speakers have no picture.
struct SpeakersArt: View {
    let speakers: [Speaker], playing: Set<String>, light: Light
    @ObservedObject private var lamps = Lamps.shared
    @Environment(\.accessibilityReduceMotion) private var calm

    /// What a picture covers around the point where the speaker stands, and the size of the speaker itself, in mm. See tools/assets.swift.
    private struct Size { let side, below, above, width, height: CGFloat }
    private static let sizes: [Speaker.Kind: Size] = [
        .mini: Size(side: 90, below: 32, above: 98, width: 98, height: 92), .homepod: Size(side: 112, below: 36, above: 186, width: 142, height: 182),
        .homeview: Size(side: 116, below: 36, above: 190, width: 166, height: 180)]
    private struct Place: Identifiable { let speaker: Speaker, x, y: CGFloat; var id: String { speaker.id } }

    /// Same models stand side by side. A smaller one stands in front of a bigger one.
    private var places: [Place] {
        guard speakers.count > 1 else { return speakers.map { Place(speaker: $0, x: 0, y: 0) } }
        let order: [Speaker.Kind] = [.homeview, .homepod, .mini]                             // the screen looks towards its neighbour
        let pair = speakers.prefix(2).sorted { order.firstIndex(of: $0.kind)! < order.firstIndex(of: $1.kind)! }, a = Self.sizes[pair[0].kind]!, b = Self.sizes[pair[1].kind]!
        let behind = pair[0].kind != .mini && pair[1].kind == .mini, gap: CGFloat = pair[0].kind == .homeview ? (behind ? 0 : 30) : behind ? -14 : pair[0].kind == .mini ? 60 : 14, whole = a.width + gap + b.width
        return [Place(speaker: pair[0], x: (a.width - whole) / 2, y: 0), Place(speaker: pair[1], x: (whole - b.width) / 2, y: behind ? 9 : 0)]
    }
    var body: some View {
        let places = places, tall = places.map { Self.sizes[$0.speaker.kind]!.height }.max() ?? 0
        let minis = places.filter { $0.speaker.kind == .mini }.count
        let more = speakers.count > 2, mm = places.count < 2 ? min(1.3, 140 / max(1, tall)) : [0.58, 0.77, 0.82][minis]                            // points per millimetre
        ZStack(alignment: .bottom) {
            ForEach(places) { picture($0, "shadow", mm) }
            ForEach(places) { p in
                let screen = p.speaker.kind == .homeview, on = playing.contains(p.id) && (screen || light.isOn && p.speaker.hasLight)
                ZStack(alignment: .bottom) {
                    picture(p, "off", mm)
                    if let lamp = lamps.lamp(p.speaker) {
                        Group {
                            if screen { shine(p, lamp.image(light.linear), lamp.place, mm).id(light).transition(.opacity).animation(.easeInOut(duration: 0.8), value: light) }
                            else { place(MovingLight(lamp: lamp, light: light, moves: on && !calm, shift: p.x > 0 ? 40 : 0), p, lamp.place, mm) }       // two speakers never move in step
                        }.opacity(on ? 1 : 0)
                    }
                }
                .animation(.easeInOut(duration: 0.6), value: on).animation(.easeInOut(duration: 0.6), value: lamps.count)
                .accessibilityElement().accessibilityLabel(p.speaker.name)
            }
        }
        .offset(x: more ? -16 : 0)
        .frame(maxWidth: .infinity).frame(height: tall * mm + 14, alignment: .bottom).padding(.top, minis == 2 ? 18 : 0)
        .overlay(alignment: .trailing) {
            if more { Text(verbatim: "+\(speakers.count - 2)").font(.title2.weight(.medium)).monospacedDigit().foregroundStyle(.secondary) }
        }
    }
    @ViewBuilder private func picture(_ p: Place, _ look: String, _ mm: CGFloat) -> some View {
        let kind = p.speaker.kind.rawValue
        if let i = look == "shadow" ? Lamps.image(kind + "-shadow") : Lamps.image("\(kind)-\(p.speaker.finish)-off") ?? Lamps.image("\(kind)-white-off") {
            place(Image(nsImage: i).resizable().interpolation(.high), p, CGRect(x: 0, y: 0, width: 1, height: 1), mm)
        }
    }
    @ViewBuilder private func shine(_ p: Place, _ i: CGImage?, _ part: CGRect, _ mm: CGFloat) -> some View {
        if let i { place(Image(decorative: i, scale: 1).resizable().interpolation(.high), p, part, mm) }
    }
    /// `part` is where the picture belongs in the whole picture of the speaker, from 0 to 1.
    private func place(_ v: some View, _ p: Place, _ part: CGRect, _ mm: CGFloat) -> some View {
        let s = Self.sizes[p.speaker.kind]!, w = 2 * s.side * mm, h = (s.below + s.above) * mm
        return v.frame(width: w * part.width, height: h * part.height)
            .offset(x: p.x * mm + w * (part.midX - 0.5), y: (s.below + p.y) * mm - 14 + h * (part.maxY - 1))
    }
}

/// The lamp in a layer of its own: SwiftUI would draw the whole window again for every step of the movement.
private struct MovingLight: NSViewRepresentable {
    let lamp: Lamp, light: Light, moves: Bool, shift: Double
    func makeNSView(context: Context) -> LampView { LampView() }
    func updateNSView(_ v: LampView, context: Context) { v.show(lamp, light, moves: moves, shift: shift) }
}
final class LampView: NSView {
    private var lamp: Lamp?, goal: [SIMD3<Float>] = [], now: [SIMD3<Float>] = [], shift = 0.0, last = 0.0, link: CADisplayLink?
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layerContentsRedrawPolicy = .onSetNeedsDisplay }
    required init?(coder: NSCoder) { nil }

    func show(_ lamp: Lamp, _ light: Light, moves: Bool, shift: Double) {
        self.lamp = lamp; self.shift = shift; goal = light.linear
        if moves, link == nil {                                                  // stops by itself while the menu is closed
            let l = displayLink(target: self, selector: #selector(step)); l.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30); l.add(to: .main, forMode: .common); link = l
        }
        if moves { link?.isPaused = false } else { link?.isPaused = true; now = goal }
        needsDisplay = true
    }
    @objc private func step() { needsDisplay = true }
    override func viewDidMoveToWindow() { if window == nil { link?.invalidate(); link = nil } }

    override func draw(_ r: NSRect) {
        // New colours come slowly, over about a second.
        let t = Date.timeIntervalSinceReferenceDate, part = Float(1 - exp(-max(0, min(1, t - last)) / 0.35)); last = t
        now = now.count == goal.count ? zip(now, goal).map { $0 + ($1 - $0) * part } : goal
        guard let i = lamp?.image(Flow.colors(now, at: t + shift)), let c = NSGraphicsContext.current?.cgContext else { return }
        c.interpolationQuality = .high; c.draw(i, in: bounds)
    }
}

/// Reads the pictures of the speakers and prepares their lamps, away from the main thread.
@MainActor final class Lamps: ObservableObject {
    static let shared = Lamps()
    @Published private var ready: [String: Lamp] = [:]
    private var asked: Set<String> = []
    var count: Int { ready.count }

    func lamp(_ s: Speaker) -> Lamp? {
        let kind = s.kind.rawValue, finish = Self.image("\(kind)-\(s.finish)-off") == nil ? "white" : s.finish, key = kind + "-" + finish
        if let l = ready[key] { return l }
        guard asked.insert(key).inserted else { return nil }
        let screen = s.kind == .homeview, lights = (screen ? ["-light"] : ["-light0", "-light1", "-light2"]).compactMap { Self.image(kind + $0) }
        guard let off = Self.image(key + "-off"), let white = Self.image(kind + "-white-off"), let glass = Self.image(kind + "-glass"), !lights.isEmpty else { return nil }
        Task.detached(priority: .userInitiated) {
            guard let l = Lamp(off: off, white: white, lights: lights, glass: glass, isScreen: screen) else { return }
            await MainActor.run { self.ready[key] = l }
        }
        return nil
    }

    static func image(_ name: String) -> NSImage? {
        if let i = cache.object(forKey: name as NSString) { return i }
        guard let url = Bundle.main.url(forResource: name, withExtension: "heic") ?? Bundle.main.url(forResource: name, withExtension: "png"), let i = NSImage(contentsOf: url) else { return nil }
        cache.setObject(i, forKey: name as NSString); return i
    }
    private static let cache = NSCache<NSString, NSImage>()
}
