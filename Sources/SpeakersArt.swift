import SwiftUI

/// The chosen HomePods as a group photo: one floor, one camera, real sizes. One speaker, two of them, or two and "+N".
/// Other AirPlay speakers have no picture.
struct SpeakersArt: View {
    let speakers: [Speaker], playing: Set<String>
    /// How loud the sound is now, 0 to 1. The light on top follows it.
    var level: () -> Double = { 1 }
    @Environment(\.accessibilityReduceMotion) private var calm

    /// What a picture covers around the point where the speaker stands, and the size of the speaker itself, in mm. See tools/assets.swift.
    private struct Size { let side, below, above, width, height: CGFloat }
    private static let sizes: [Speaker.Kind: Size] = [
        .mini: Size(side: 90, below: 32, above: 98, width: 98, height: 92), .homepod: Size(side: 112, below: 36, above: 186, width: 142, height: 182),
        .homeview: Size(side: 116, below: 36, above: 190, width: 166, height: 180)]
    private static func image(_ name: String) -> NSImage? { Bundle.main.url(forResource: name, withExtension: "heic").flatMap { url in
        if let i = cache.object(forKey: name as NSString) { return i }
        guard let i = NSImage(contentsOf: url) else { return nil }
        cache.setObject(i, forKey: name as NSString); return i
    } }
    private static let cache = NSCache<NSString, NSImage>()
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
                let on = playing.contains(p.id)
                ZStack {
                    picture(p, "off", mm)
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !on || calm)) { _ in
                        picture(p, "on", mm).opacity(calm ? 1 : 0.55 + 0.45 * level())
                    }.opacity(on ? 1 : 0)
                }
                .animation(.easeInOut(duration: 0.6), value: on)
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
        if let i = look == "shadow" ? Self.image(kind + "-shadow") : Self.image("\(kind)-\(p.speaker.finish)-\(look)") ?? Self.image("\(kind)-white-\(look)") {
            let s = Self.sizes[p.speaker.kind]!
            Image(nsImage: i).resizable().interpolation(.high)
                .frame(width: 2 * s.side * mm, height: (s.below + s.above) * mm)
                .offset(x: p.x * mm, y: (s.below + p.y) * mm - 14)
        }
    }
}
