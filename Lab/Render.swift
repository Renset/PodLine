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
    case "stereo": Engine(demo: [mini, office], states: [.on, .on])
    case "many": Engine(demo: [view, big, mini, office], states: [.on, .on, .on, .connecting], advance: 70)
    case "problem": Engine(demo: [mini], states: [.problem(String(localized: "The speaker refused to pair (\(470)). In the Home app, allow access to anyone on the same network"))])
    case "blocked": { let e = connectError(EHOSTUNREACH); return Engine(demo: [mini], states: [.problem(e.message)], isBlocked: e.isBlocked) }()
    default: Engine(demo: [mini], states: [])
    }
    let panel = Panel(engine: engine, wifi: WiFiFix(demo: state == "two"), updater: Updater(demo: state == "update" ? .available("0.3.0") : .idle))
    let v = NSHostingView(rootView: panel.background(dark ? Color(white: 0.17) : Color(white: 0.965)).environment(\.colorScheme, dark ? .dark : .light).environment(\.controlActiveState, .key))
    let w = KeyWindow(contentRect: NSRect(origin: .zero, size: v.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = v
    RunLoop.main.run(until: Date().addingTimeInterval(0.8))
    v.setFrameSize(v.fittingSize); v.layoutSubtreeIfNeeded()
    guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { throw PodError("no image") }
    v.cacheDisplay(in: v.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    print("\(state): \(Int(v.bounds.width))x\(Int(v.bounds.height))")
}
