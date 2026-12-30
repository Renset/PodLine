import SwiftUI

struct PodLineApp: App {
    @StateObject private var engine = Engine()
    @StateObject private var wifi = WiFiFix()
    @StateObject private var updater = Updater()
    var body: some Scene {
        MenuBarExtra { Panel(engine: engine, wifi: wifi, updater: updater) } label: {
            Image(nsImage: icon).task {
                #if LAB
                writeLog(of: engine)
                #endif
                wifi.restore(); updater.start()
            }
        }.menuBarExtraStyle(.window)
    }
    /// An outline while the sound plays on the Mac, a solid shape while it plays on a speaker, two shapes for several speakers.
    private var icon: NSImage {
        let kinds = Set(engine.shown.map(\.kind)), playing = engine.playing.count
        if kinds == [.other], let i = NSImage(systemSymbolName: "hifispeaker" + (playing > 1 ? ".2" : "") + (playing > 0 ? ".fill" : ""), accessibilityDescription: "PodLine") { return i }
        return SpeakerIcon.image(kinds.count == 1 ? kinds.first! : .mini, filled: playing > 0, pair: playing > 1)
    }
}

/// The window under the menu bar icon. It follows the menus of macOS itself: a title with a switch, sections, and plain rows.
struct Panel: View {
    @ObservedObject var engine: Engine
    @ObservedObject var wifi: WiFiFix
    @ObservedObject var updater: Updater
    @State var showsColors = false
    @State private var cameBack = false

    /// macOS 27 ignores the last part and opens Privacy & Security, so the hint names the section.
    private static let localNetworkSettings = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork")!

    private var title: String {
        let names = engine.shown.units.map(\.unitName)
        return names.isEmpty ? engine.speakers.isEmpty ? String(localized: "No HomePod found") : String(localized: "Choose a speaker") : names.count < 3 ? names.formatted(.list(type: .and)) : names.prefix(2).joined(separator: ", ") + " +\(names.count - 2)"
    }
    private var status: String {
        guard engine.isOn else { return String(localized: "Sound plays on the Mac") }
        if !engine.playing.isEmpty { return engine.playing.count < engine.shown.count ? String(localized: "Playing on \(engine.playing.count) of \(engine.shown.count)") : String(localized: "Playing") }
        return engine.problem ?? String(localized: "Connecting")
    }

    var body: some View {
        Group {
            if showsColors, lamps { GlowPage(engine: engine, speakers: engine.shown.filter { $0.kind != .other }) { showsColors = false }.modifier(Arrive(from: 24)) }
            else { menu.modifier(Arrive(from: cameBack ? -24 : 0)) }
        }.frame(width: 300).clipped().onChange(of: showsColors) { cameBack = true }.onDisappear { showsColors = false; cameBack = false }
    }
    private var lamps: Bool { engine.shown.contains(where: \.hasLight) }
    private var menu: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().padding(.horizontal, 14)
            if engine.shown.units.count > 1 || engine.speakers.contains(where: { !engine.chosen.contains($0.id) }) { speakerList; Divider().padding(.horizontal, 14) }
            if lamps { glow; Divider().padding(.horizontal, 14) }
            latency
            Divider().padding(.horizontal, 14)
            wifiSwitch
            Divider().padding(.horizontal, 14)
            footer
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: "PodLine").font(.headline)
                Spacer()
                Toggle(isOn: Binding(get: { engine.isOn }, set: engine.toggle)) { Text(verbatim: "PodLine") }.toggleStyle(.switch).labelsHidden().disabled(engine.shown.isEmpty)
            }
            let pods = engine.shown.isEmpty ? [Speaker(id: "", name: "", host: "", port: 0, model: "AudioAccessory5,1")] : engine.shown.filter { $0.kind != .other }
            if !pods.isEmpty {
                SpeakersArt(speakers: pods, playing: Set(engine.playing.map(\.id)), light: engine.light).opacity(engine.shown.isEmpty ? 0.35 : 1).padding(.top, 10)
            }
            Text(title).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle).padding(.top, pods.isEmpty ? 16 : 6)
            Text(status).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(4).fixedSize(horizontal: false, vertical: true).padding(.top, 1)
            if engine.isBlocked { Button("Open Settings…") { NSWorkspace.shared.open(Self.localNetworkSettings) }.controlSize(.small).padding(.top, 8) }
            Slider(value: $engine.volume, in: 0...1) { Text("Volume") } minimumValueLabel: { Image(systemName: "speaker.fill") } maximumValueLabel: { Image(systemName: "speaker.wave.3.fill") }
                .labelsHidden().foregroundStyle(.secondary).disabled(engine.playing.isEmpty).padding(.top, 14)
        }.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 14)
    }

    private var speakerList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Speakers").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 4)
            ForEach(engine.listed.units, id: \.[0].id) { unit in
                let s = unit[0], on = engine.chosen.contains(s.id)
                Button { engine.choose(s.id, !on) } label: {
                    HStack(spacing: 8) {
                        (s.kind == .other ? Image(systemName: "hifispeaker.fill") : Image(nsImage: SpeakerIcon.image(s.kind, filled: true, pair: unit.count > 1, height: unit.count > 1 ? 11 : 13, line: unit.count > 1 ? 0.9 : 1.1))).font(.system(size: 13))
                            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).frame(width: 26, height: 26)
                            .background(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: Circle())
                        Text(unit.unitName).lineLimit(1)
                        Spacer()
                        if on, engine.isOn { mark(unit.map { engine.state($0.id) }.first { $0 != .on } ?? .on) }
                    }
                }.buttonStyle(MenuRow()).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(.vertical, 10)
    }
    @ViewBuilder private func mark(_ state: Engine.LinkState?) -> some View {
        switch state {
        case .connecting: ProgressView().controlSize(.small)
        case .problem(let m): Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(m).accessibilityLabel(m)
        default: EmptyView()
        }
    }

    /// One switch. The colours wait behind the round button with the colour wheel.
    private var glow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text("Glow")
                Spacer()
                Button { showsColors = true } label: { wheel }.buttonStyle(PressButton()).disabled(!engine.glowIsOn).opacity(engine.glowIsOn ? 1 : 0.35).help("Colors").accessibilityLabel("Colors")
                Toggle(isOn: $engine.glowIsOn) { Text("Glow") }.toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            if let hint = engine.lightHint { lightHint(hint) }
        }.padding(.horizontal, 14).padding(.vertical, 12)
    }
    /// The picture in the menu glows in any case, so the window says what the HomePod itself needs.
    private func lightHint(_ hint: Engine.LightHint) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                switch hint {
                case .update: Text("The light needs HomePod software 27.2. Update the HomePod in the Home app")
                case .turnOn: Text("No light while music plays? Turn on Sound Glow for the HomePod in the Home app")
                }
            }.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Open Home") { if let home = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Home") { NSWorkspace.shared.openApplication(at: home, configuration: .init()) } }
                if hint == .turnOn { Button("It glows") { engine.lightWorks() } }
            }.controlSize(.small)
        }
    }
    /// The colours of now inside a ring with all of them, like the colour button of iOS.
    private var wheel: some View {
        Swatch(glow: engine.glow).padding(5)
            .overlay(Circle().strokeBorder(AngularGradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 0.85, brightness: 1) }, center: .center), lineWidth: 3))
            .frame(width: 24, height: 24).contentShape(Circle())
    }

    private var latency: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Latency"); Spacer()
                HStack(spacing: 2) {
                    if engine.isFast { Image(systemName: "bolt.fill").font(.caption).accessibilityHidden(true) }
                    if !engine.shown.contains(where: { $0.kind == .other }) { Text("\(engine.latency) ms").monospacedDigit() }       // measured only on HomePod
                }.foregroundStyle(.secondary)
            }
                .help(engine.isOn ? String(localized: "Packets sent again: \(engine.resends). Restarts of the capture: \(engine.gaps)") : "")
            Slider(value: Binding(get: { Double(engine.stop) }, set: { engine.stop = Int($0.rounded()) }), in: 0...Double(Engine.stops.count - 1), step: 1) { Text("Latency") }
                .labelsHidden().help("If the sound breaks, move the slider to the right")
            HStack { Text("Fast"); Spacer(); Text("Steady") }.font(.caption).foregroundStyle(.secondary)
            if engine.airDropActive, engine.fragile, !wifi.isOn { note(String(localized: "AirDrop is on and may break the sound at this latency.")) }
        }.padding(.horizontal, 14).padding(.vertical, 12)
    }
    private func note(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }

    private var wifiSwitch: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Fix macOS Wi-Fi")
                    Text(wifi.isOn ? String(localized: "AirDrop and Handoff are paused") : String(localized: "Pauses AirDrop and Handoff")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if wifi.isChanging { ProgressView().controlSize(.small) }
                Toggle(isOn: Binding(get: { wifi.isOn }, set: wifi.toggle)) { Text("Fix macOS Wi-Fi") }.toggleStyle(.switch).labelsHidden().controlSize(.small).disabled(wifi.isChanging)
            }
            if let e = wifi.error { note(e) }
        }.padding(.horizontal, 14).padding(.vertical, 12)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if case .failed(let m) = updater.state { note(m).padding(.horizontal, 14).padding(.vertical, 6) }
            switch updater.state {
            case .available(let v): Button { Task { await updater.install(resume: engine.isOn) } } label: { row("Update to \(v)…").foregroundStyle(.tint) }.buttonStyle(MenuRow())
            case .installing: HStack { Text("Installing the update"); Spacer(); ProgressView().controlSize(.small) }.foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 5)
            default:
                Button { Task { await updater.check(byUser: true) } } label: {
                    HStack {
                        Text("Check for Updates")
                        Spacer()
                        if updater.state == .checking { ProgressView().controlSize(.small) } else {
                            Text(updater.state == .upToDate ? String(localized: "\(Updater.current) is the latest") : Updater.current).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }.buttonStyle(MenuRow())
            }
            Button { NSApp.terminate(nil) } label: { row("Quit PodLine") }.buttonStyle(MenuRow()).keyboardShortcut("q")
        }.padding(.vertical, 6)
    }
    private func row(_ text: LocalizedStringKey) -> some View { HStack { Text(text); Spacer() } }
}

/// A row that lights up under the pointer, as in the menus of macOS.
struct MenuRow: ButtonStyle {
    private struct Row<Label: View>: View {
        let label: Label, pressed: Bool
        @State private var over = false
        var body: some View {
            label.padding(.horizontal, 9).padding(.vertical, 4).frame(minHeight: 24).contentShape(Rectangle())
                .background(.primary.opacity(pressed ? 0.14 : over ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .padding(.horizontal, 5).onHover { over = $0 }
        }
    }
    func makeBody(configuration: Configuration) -> some View { Row(label: configuration.label, pressed: configuration.isPressed) }
}
