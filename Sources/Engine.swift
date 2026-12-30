import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// Connects capture and sending. Every chosen speaker has its own link, which reconnects by itself when it drops.
final class Engine: ObservableObject {
    enum LinkState: Equatable { case connecting, on, problem(String) }
    private struct Link { var state = LinkState.connecting, token = 0, sender: Sender?, offset = 0.0, lastProblem: String?, isBlocked = false }

    @Published private(set) var isOn = false
    @Published private(set) var speakers = [Speaker]()
    @Published private(set) var chosen = [String]() { didSet { if saves { defaults.set(chosen, forKey: "speakers") } } }
    @Published private var links = [String: Link]()
    @Published private(set) var resends = 0
    @Published private(set) var gaps = 0
    @Published private(set) var airDropActive = isInterfaceUp("awdl0")
    @Published var advance = 145.0 { didSet { if saves { defaults.set(advance, forKey: "advance") }; if isOn, saves { relinkSoon() } } }
    @Published var volume = 0.5 { didSet { if !quiet, saves { applyVolume() } } }

    private var saves = true                                             // false for pictures of the window
    private let defaults = UserDefaults.standard, discovery = Discovery()
    private let audioQueue = DispatchQueue(label: "podline.capture")
    private var speakerQueues = [String: DispatchQueue]()
    private var audio: (capture: SystemAudio, shared: Broadcast)?          // only on audioQueue
    private var counter = 0, relink = 0, quiet = false, device: AudioObjectID?, meter: Broadcast?
    private var savedMacVolume: (device: AudioObjectID, value: Float)?
    private var volumeListener: (AudioObjectID, AudioObjectPropertyListenerBlock)?

    /// Stops of the latency slider: 100, 110, 125 (the default), 150, 200 (survives AirDrop) and 270 ms (for a weak network).
    static let stops = [168.0, 160, 145, 120, 70, 0]
    var isFast: Bool { latency < 200 }
    var stop: Int {
        get { Self.stops.indices.min { abs(Self.stops[$0] - advance) < abs(Self.stops[$1] - advance) }! }
        set { if Self.stops[newValue] != advance { advance = Self.stops[newValue] } }
    }
    /// Full delay from an app on the Mac to the sound, measured on a HomePod mini, to the nearest 5 ms.
    var latency: Int { Int(((268 - advance) / 5).rounded()) * 5 }
    /// The reserve is small, so a 60-90 ms Wi-Fi pause caused by AirDrop will be audible.
    var fragile: Bool { advance > 70 }

    /// While a broken link is trying again, its problem stays visible.
    func state(_ id: String) -> LinkState? {
        guard let l = links[id] else { return nil }
        if l.state == .connecting, let p = l.lastProblem { return .problem(p) }
        return l.state
    }
    var playing: [Speaker] { shown.filter { links[$0.id]?.state == .on } }
    /// Chosen speakers in the order of choice. One that is not in the network now is still listed.
    var shown: [Speaker] { chosen.map { id in speakers.first { $0.id == id } ?? Speaker(id: id, name: id, host: "", port: 0, model: defaults.string(forKey: "model." + id) ?? "", color: defaults.string(forKey: "color." + id) ?? "") } }
    /// Loudness of the sound that is being sent, 0 to 1.
    func level() -> Double { meter?.level ?? (demoLevel ?? 0) }
    private var demoLevel: Double?
    var problem: String? { shown.lazy.compactMap { if case .problem(let m)? = self.state($0.id) { return m }; return nil }.first }

    /// macOS keeps PodLine out of the local network, so the window offers the settings.
    var isBlocked: Bool { isOn && links.values.contains { $0.isBlocked } }

    init() {
        moveOldSettings()
        advance = defaults.object(forKey: "advance") as? Double ?? 145
        advance = Self.stops[stop]
        chosen = defaults.stringArray(forKey: "speakers") ?? []
        restoreVolumeAfterCrash()
        let auto = CommandLine.arguments.contains("--on")
        discovery.onFound = { [weak self] s in
            guard let self else { return }
            speakers.removeAll { $0.id == s.id }; speakers.append(s); speakers.sort { ($0.kind == .other ? 1 : 0, $0.name) < ($1.kind == .other ? 1 : 0, $1.name) }
            defaults.set(s.model, forKey: "model." + s.id); defaults.set(s.color, forKey: "color." + s.id)
            if chosen.isEmpty, s.kind != .other { chosen = [s.id] }
            if auto, !isOn, chosen.contains(s.id) { toggle(true) } else if isOn, chosen.contains(s.id), case .problem? = links[s.id]?.state { connect(s.id) }
        }
        discovery.onLost = { [weak self] n in self?.speakers.removeAll { $0.id == n } }
        discovery.start()
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(systemObject, &a, .main) { [weak self] _, _ in
            guard let self, isOn, let device, device != defaultOutput() else { return }
            disconnectAll(); chosen.forEach(connect)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.quit() }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let up = isInterfaceUp("awdl0"); if up != airDropActive { airDropActive = up }
            guard isOn else { return }
            let sum = links.values.reduce(0) { $0 + ($1.sender?.stats.resendRequests ?? 0) }; if sum != resends { resends = sum }
            audioQueue.async { [weak self] in let n = self?.audio?.capture.underruns ?? 0; DispatchQueue.main.async { if let self, self.gaps != n { self.gaps = n } } }
        }
    }

    func toggle(_ on: Bool) {
        isOn = on
        if on { chosen.forEach(connect) } else { disconnectAll() }
    }
    /// The last chosen speaker stays chosen.
    func choose(_ id: String, _ on: Bool) {
        if on, !chosen.contains(id) { chosen.append(id); if isOn { connect(id) } }
        if !on, chosen.count > 1 { chosen.removeAll { $0 == id }; disconnect(id) }
    }

    // MARK: Links

    private func queue(_ id: String) -> DispatchQueue {
        if let q = speakerQueues[id] { return q }
        let q = DispatchQueue(label: "podline.speaker"); speakerQueues[id] = q; return q
    }

    private func connect(_ id: String) {
        dropSender(id); counter += 1
        let token = counter, adv = advance
        links[id] = Link(token: token, lastProblem: links[id]?.lastProblem, isBlocked: links[id]?.isBlocked ?? false)
        guard let sp = speakers.first(where: { $0.id == id }) else { failed(id, token, PodError(String(localized: "Looking for the speaker"))); return }
        queue(id).async { [weak self] in
            do {
                let s = try Sender(host: sp.host, port: sp.port, settings: SenderSettings(advanceMs: adv, warmup: 300))
                s.onFailure = { e in DispatchQueue.main.async { self?.failed(id, token, e) } }
                guard let shared = try self?.sharedAudio(for: id, token) else { s.stop(); return }
                try s.start(align: shared.slot) { _, t, out in shared.read(at: t, out) }
                let level = max(0, min(1, (((s.info["initialVolume"] as? NSNumber)?.doubleValue ?? -15) + 30) / 30))
                DispatchQueue.main.async {
                    guard let self else { return s.stop() }
                    guard self.links[id]?.token == token else { self.queue(id).async { s.stop() }; self.closeIfUnused(); return }
                    self.links[id]?.sender = s; self.links[id]?.state = .on; self.links[id]?.lastProblem = nil; self.links[id]?.isBlocked = false
                    if self.savedMacVolume == nil { self.followVolume(start: level) }
                    self.links[id]?.offset = level - self.volume
                }
            } catch { DispatchQueue.main.async { self?.failed(id, token, error) } }
        }
    }

    /// Opens the capture for the first speaker that answers. Until then the Mac keeps playing the sound itself.
    private func sharedAudio(for id: String, _ token: Int) throws -> Broadcast? {
        guard DispatchQueue.main.sync(execute: { links[id]?.token == token }) else { return nil }
        return try audioQueue.sync {
            if let audio { return audio.shared }
            let c = try SystemAudio(), shared = Broadcast { c.read($0) }
            audio = (c, shared)
            DispatchQueue.main.async { self.device = c.outputDevice; self.meter = shared }
            return shared
        }
    }

    private func dropSender(_ id: String) {
        if let s = links[id]?.sender { links[id]?.sender = nil; queue(id).async { s.stop() } }
    }
    private func disconnect(_ id: String) { dropSender(id); links[id] = nil; closeIfUnused() }
    private func disconnectAll() { chosen.forEach(dropSender); links = [:]; closeIfUnused() }

    /// Without speakers the sound goes back to the Mac.
    private func closeIfUnused() {
        guard !links.values.contains(where: { $0.state == .on || $0.state == .connecting }) else { return }
        if let (d, b) = volumeListener { var a = Self.volumeAddress; AudioObjectRemovePropertyListenerBlock(d, &a, .main, b); volumeListener = nil }
        if let v = savedMacVolume { Self.setVolume(v.device, v.value); savedMacVolume = nil; defaults.removeObject(forKey: "macVolume") }
        device = nil; meter = nil; resends = 0; gaps = 0
        audioQueue.async { self.audio?.capture.close(); self.audio = nil }
    }

    private func failed(_ id: String, _ token: Int, _ e: Error) {
        guard links[id]?.token == token, isOn else { closeIfUnused(); return }
        dropSender(id); links[id]?.state = .problem(e.localizedDescription); links[id]?.lastProblem = e.localizedDescription; links[id]?.isBlocked = (e as? PodError)?.isBlocked ?? false; closeIfUnused()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in if let self, isOn, links[id]?.token == token { connect(id) } }
    }

    /// Changing the latency on the fly gives about 10 s of crackle, so the streams are reopened once the slider stops.
    private func relinkSoon() {
        relink += 1; let r = relink
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in if let self, isOn, relink == r { chosen.forEach(connect) } }
    }

    // MARK: Volume. The volume keys of the Mac control the speakers. The Mac volume is restored on switching off.

    private static var volumeAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static func setVolume(_ d: AudioObjectID, _ v: Float) { var a = volumeAddress, v = v; AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v) }
    private static func getVolume(_ d: AudioObjectID) -> Float? { audioProperty(d, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput, Float(0)) }

    private func followVolume(start: Double) {
        quiet = true; volume = start; quiet = false
        let device = device ?? defaultOutput()
        guard let now = Self.getVolume(device) else { return }
        savedMacVolume = (device, now)
        if let uid = audioString(device, kAudioDevicePropertyDeviceUID) { defaults.set(["device": uid, "value": now], forKey: "macVolume") }
        Self.setVolume(device, Float(start))
        let b: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, let v = Self.getVolume(device), abs(Double(v) - volume) > 0.004 else { return }
            quiet = true; volume = Double(v); quiet = false; sendVolume()
        }
        var a = Self.volumeAddress
        AudioObjectAddPropertyListenerBlock(device, &a, .main, b); volumeListener = (device, b)
    }
    private func applyVolume() {
        if let v = savedMacVolume { Self.setVolume(v.device, Float(volume)) }
        sendVolume()
    }
    /// Speakers keep their difference in loudness when the common volume changes.
    private func sendVolume() {
        for (id, link) in links {
            guard let s = link.sender else { continue }
            let v = volume < 0.005 ? 0 : max(0, min(1, volume + link.offset))
            queue(id).async { s.setVolume(v < 0.005 ? -144 : v * 30 - 30) }
        }
    }
    private func restoreVolumeAfterCrash() {
        guard let d = defaults.dictionary(forKey: "macVolume"), let uid = d["device"] as? String, let v = d["value"] as? NSNumber else { return }
        defaults.removeObject(forKey: "macVolume")
        if audioString(defaultOutput(), kAudioDevicePropertyDeviceUID) == uid { Self.setVolume(defaultOutput(), v.floatValue) }
    }

    /// Before version 0.2 the app had another identifier.
    private func moveOldSettings() {
        guard defaults.object(forKey: "speakers") == nil, let old = UserDefaults(suiteName: "local.podline.app") else { return }
        if let a = old.object(forKey: "advance") as? Double { defaults.set(a, forKey: "advance") }
        if let s = old.string(forKey: "speaker"), !s.isEmpty { defaults.set([s], forKey: "speakers") }
    }

    func quit() {
        let senders = links.compactMap { id, l in l.sender.map { (queue(id), $0) } }
        isOn = false; links = [:]; closeIfUnused()
        for (q, s) in senders { q.sync { s.stop() } }
        audioQueue.sync {}
    }

    #if LAB
    /// Fixed state for pictures of the window.
    init(demo: [Speaker], states: [LinkState], advance: Double = 160, isBlocked: Bool = false) {
        saves = false; speakers = demo; chosen = demo.map(\.id); self.advance = advance; isOn = !states.isEmpty; airDropActive = false; volume = 0.42; demoLevel = 1
        for (s, st) in zip(demo, states) { links[s.id] = Link(state: st, isBlocked: isBlocked) }
    }
    #endif
}

func isInterfaceUp(_ name: String) -> Bool {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let list else { return false }
    defer { freeifaddrs(list) }
    return sequence(first: list, next: { $0.pointee.ifa_next }).contains { String(cString: $0.pointee.ifa_name) == name && $0.pointee.ifa_flags & UInt32(IFF_UP) != 0 }
}
