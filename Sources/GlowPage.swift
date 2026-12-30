import SwiftUI

/// The colours of the light, one level deeper than the main menu, like the modules of Control Center: a way back, the speaker itself as the preview, and only then the controls.
struct GlowPage: View {
    @ObservedObject var engine: Engine
    let speakers: [Speaker], back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: back) { Image(systemName: "chevron.backward").font(.system(size: 12, weight: .semibold)).frame(width: 24, height: 24) }
                    .buttonStyle(RoundButton()).keyboardShortcut(.cancelAction).help("Back").accessibilityLabel("Back")
                Text("Glow").font(.headline)
                Spacer()
                Toggle(isOn: $engine.glowIsOn) { Text("Glow") }.toggleStyle(.switch).labelsHidden()
            }
            SpeakersArt(speakers: speakers, playing: Set(speakers.map(\.id)), light: engine.light).padding(.top, 10)
            Group {
                Text(verbatim: engine.glow.name).font(.title3.weight(.semibold)).padding(.top, 6)
                sets.padding(.top, 14)
                VStack(spacing: 12) {
                    ColorSlider("Brightness", value: $engine.glowBrightness, in: 0.1...1, colors: [dark, vivid])
                    ColorSlider("Saturation", value: $engine.glowSaturation, in: 0...1, colors: [pale, vivid])
                }.padding(.top, 18)
            }.disabled(!engine.glowIsOn).opacity(engine.glowIsOn ? 1 : 0.4)
            Divider().padding(.top, 16)
            HStack {
                Text("Change automatically"); Spacer()
                Picker(selection: $engine.glowEvery) {
                    ForEach(Engine.glowTimes, id: \.self) { t in
                        if t == 0 { Text("Never").tag(t) } else { Text(Duration.seconds(t), format: .units(allowed: [.minutes, .seconds], width: .abbreviated)).tag(t) }
                    }
                } label: { Text("Change automatically") }.labelsHidden().buttonStyle(.borderless).foregroundStyle(.secondary).tint(.secondary).fixedSize().padding(.trailing, -6)      // the arrows end where the switches do
            }.padding(.top, 10).disabled(!engine.glowIsOn)
        }.padding(.horizontal, 14).padding(.vertical, 12).animation(.easeOut(duration: 0.2), value: engine.glowIsOn)
    }

    /// Two rows from edge to edge.
    private var sets: some View {
        VStack(spacing: 10) {
            ForEach([Glow.allCases.prefix(4), Glow.allCases.suffix(4)], id: \.first) { row in
                HStack(spacing: 0) {
                    ForEach(row) { g in
                        if g != row.first { Spacer(minLength: 0) }
                        let on = g == engine.glow
                        Button { engine.glow = g } label: {
                            Swatch(glow: g).frame(width: 42, height: 42).padding(4.5).overlay(Circle().strokeBorder(.tint, lineWidth: 2.5).opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.9)).contentShape(Circle())
                        }.buttonStyle(PressButton()).help(g.name).accessibilityLabel(g.name).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }.animation(.spring(response: 0.3, dampingFraction: 1), value: engine.glow)
    }
    /// The main colour of the set in its three extremes, for the tracks of the sliders.
    private var vivid: Color { color(1) }
    private var pale: Color { color(0) }
    private var dark: Color { Color(nsColor: engine.glow.colors(brightness: 0.35, saturation: 1)[1]) }
    private func color(_ s: Double) -> Color { Color(nsColor: engine.glow.colors(brightness: s == 0 ? 0.8 : 1, saturation: s)[1]) }
}

/// The lamp from above in the colours of a set: the main colour in the middle and the others around it.
struct Swatch: View {
    let glow: Glow
    var body: some View {
        let c = glow.colors.map { Color(nsColor: $0) }
        GeometryReader { g in
            let r = g.size.width
            Circle().fill(c[1])
                .overlay(Circle().fill(RadialGradient(colors: [c[0], c[0].opacity(0)], center: UnitPoint(x: 0.12, y: 0.85), startRadius: 0, endRadius: r * 0.8)))
                .overlay(Circle().fill(RadialGradient(colors: [c[2], c[2].opacity(0)], center: UnitPoint(x: 0.9, y: 0.14), startRadius: 0, endRadius: r * 0.75)))
                .overlay(Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
        }.aspectRatio(1, contentMode: .fit)
    }
}

/// A slider that shows on its track what it does, like the ones for colours in macOS and iOS. The knob keeps its distance to the pointer.
struct ColorSlider: View {
    private let title: LocalizedStringKey, range: ClosedRange<Double>, colors: [Color]
    @Binding private var value: Double
    @State private var grab: CGFloat?
    @Environment(\.isEnabled) private var isEnabled
    private static let height: CGFloat = 24, knob: CGFloat = 20

    init(_ title: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>, colors: [Color]) { self.title = title; _value = value; self.range = range; self.colors = colors }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            GeometryReader { g in
                let room = g.size.width - Self.height, part = (value - range.lowerBound) / (range.upperBound - range.lowerBound), x = room * part
                Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
                    .overlay(alignment: .leading) {
                        Circle().fill(.white).shadow(color: .black.opacity(0.28), radius: 2, y: 0.5).overlay(Circle().strokeBorder(.black.opacity(0.06), lineWidth: 0.5))
                            .frame(width: Self.knob, height: Self.knob).padding((Self.height - Self.knob) / 2).offset(x: x)
                    }
                    .contentShape(Capsule())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                        let start = d.startLocation.x - Self.height / 2
                        if grab == nil { grab = abs(start - x) < Self.height / 2 ? start - x : 0 }            // a click next to the knob brings it there
                        let p = min(1, max(0, (d.location.x - Self.height / 2 - grab!) / max(1, room)))
                        value = ((range.lowerBound + p * (range.upperBound - range.lowerBound)) * 100).rounded() / 100
                    }.onEnded { _ in grab = nil })
            }.frame(height: Self.height)
        }.accessibilityRepresentation { Slider(value: $value, in: range) { Text(title) } }
    }
}

/// Answers at once when it is pressed.
struct PressButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.scaleEffect(configuration.isPressed ? 0.94 : 1).animation(.easeOut(duration: 0.1), value: configuration.isPressed) }
}
/// A quiet round button, visible as a button without a pointer over it.
struct RoundButton: ButtonStyle {
    private struct Face<Label: View>: View {
        let label: Label, pressed: Bool
        @State private var over = false
        var body: some View { label.background(.primary.opacity(pressed ? 0.18 : over ? 0.12 : 0.07), in: Circle()).contentShape(Circle()).onHover { over = $0 } }
    }
    func makeBody(configuration: Configuration) -> some View { Face(label: configuration.label, pressed: configuration.isPressed) }
}

/// A page comes from the side where it belongs. With less motion it only fades in.
struct Arrive: ViewModifier {
    let from: CGFloat
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var calm
    func body(content: Content) -> some View {
        content.opacity(here ? 1 : 0).offset(x: here || calm ? 0 : from).onAppear { withAnimation(.spring(response: 0.3, dampingFraction: 1)) { here = true } }
    }
}
