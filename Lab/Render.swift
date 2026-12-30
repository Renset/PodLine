import SwiftUI

/// Looks active without taking the focus away from other apps.
private final class KeyWindow: NSWindow { override var isKeyWindow: Bool { true }; override var isMainWindow: Bool { true } }

/// Saves the window to a file, so that it can be checked without a screenshot. States: off, on, two, minis, bigs, many, mixed, other, problem, update.
@MainActor func renderPanel(to path: String, state: String, dark: Bool) throws {
    NSApplication.shared.setActivationPolicy(.accessory)
    func s(_ n: String, _ m: String, _ c: String = "") -> Speaker { Speaker(id: n, name: n, host: "", port: 0, model: m, color: c) }
    let mini = s("Living Room", "AudioAccessory5,1"), big = s("Bedroom", "AudioAccessory6,1"), view = s("Kitchen", "HomeAccessory17,1"), office = s("Office", "AudioAccessory11,1")
    let engine: Engine = switch state {
    case let c where c.hasPrefix("color:"):                                     // color:AudioAccessory5,1/9 or two of them with a plus sign
        { let all = state.dropFirst(6).split(separator: "+").enumerated().map { i, t in let p = t.split(separator: "/"); return s(["Living Room", "Office"][i], String(p[0]), String(p[1])) }
          return Engine(demo: all, states: all.map { _ in .on }) }()
    case "mixed": Engine(demo: [mini, s("Soundbar", "Soundbar")], states: [.on, .on])
    case "other": Engine(demo: [s("Soundbar", "Soundbar")], states: [.on])
    case "minis": Engine(demo: [mini, office], states: [.on, .on])
    case "bigs": Engine(demo: [big, view], states: [.on, .on])
    case "on": Engine(demo: [mini], states: [.on])
    case "two": Engine(demo: [mini, big], states: [.on, .on], advance: 145)
    case "stereo", "stereo2":                                                    // one stereo pair, alone or with another speaker
        { let half = ["Left", "Right"].map { Speaker(id: $0, name: $0, host: "", port: 0, model: "AudioAccessory5,1", color: "2", pair: "1", pairName: "Living Room") }
          return Engine(demo: state == "stereo" ? half : half + [big], states: [.on, .on, .on]) }()
    case "many": Engine(demo: [view, big, mini, office], states: [.on, .on, .on, .connecting], advance: 70)
    case "problem": Engine(demo: [mini], states: [.problem(String(localized: "The speaker refused to pair (\(470)). In the Home app, allow access to anyone on the same network"))])
    case "blocked": { let e = connectError(EHOSTUNREACH); return Engine(demo: [mini], states: [.problem(e.message)], isBlocked: e.isBlocked) }()
    case "hint": Engine(demo: [mini], states: [.on], asksAboutLight: true)
    case "old": { var m = mini; m.software = "27.1"; return Engine(demo: [m], states: [.on]) }()
    case "colors": Engine(demo: [view, mini], states: [.on, .on])
    default: Engine(demo: [mini], states: [])
    }
    if let g = option("glow").flatMap(Glow.init) { engine.glow = g }; engine.glowEvery = Int(option("every") ?? "0")!; engine.glowBrightness = Double(option("brightness") ?? "1")!; engine.glowSaturation = Double(option("saturation") ?? "1")!; engine.glowIsOn = option("light") != "off"
    let panel = Panel(engine: engine, wifi: WiFiFix(demo: state == "two"), updater: Updater(demo: state == "update" ? .available("0.3.0") : .idle), showsColors: CommandLine.arguments.contains("--open"))
    let v = NSHostingView(rootView: panel.background(dark ? Color(white: 0.17) : Color(white: 0.965)).environment(\.colorScheme, dark ? .dark : .light).environment(\.controlActiveState, .key))
    let w = KeyWindow(contentRect: NSRect(origin: .zero, size: v.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = v
    RunLoop.main.run(until: Date().addingTimeInterval(0.8))
    v.setFrameSize(v.fittingSize); v.layoutSubtreeIfNeeded()
    if let seconds = option("film").flatMap(Double.init) {                       // the moving light: 30 pictures a second into a folder, or only its cost if there is no folder
        func used() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        w.alphaValue = 0.02; w.ignoresMouseEvents = true; w.orderFrontRegardless(); RunLoop.main.run(until: Date().addingTimeInterval(1))
        let start = Date(), before = used(); var n = 0
        while Date().timeIntervalSince(start) < seconds {
            RunLoop.main.run(until: start.addingTimeInterval(Double(n + 1) / 30)); n += 1
            if let folder = option("folder"), let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: r); try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: String(format: "%@/%04d.png", folder, n))) }
        }
        print(String(format: "%.1f %% of one core", (used() - before) / Date().timeIntervalSince(start) * 100)); w.orderOut(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5)); let closed = used(); RunLoop.main.run(until: Date().addingTimeInterval(3)); print(String(format: "%.1f %% while it is closed", (used() - closed) / 3 * 100))
    }
    guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { throw PodError("no image") }
    v.cacheDisplay(in: v.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    print("\(state): \(Int(v.bounds.width))x\(Int(v.bounds.height))")
}
