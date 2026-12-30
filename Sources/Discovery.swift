import Foundation
import SystemConfiguration

struct Speaker: Identifiable, Hashable {
    /// What the speaker looks like in the menu.
    enum Kind: String { case mini, homepod, homeview, other }
    let id: String, name: String, host: String, port: UInt16
    var model = "", color = ""
    /// The same for both HomePods of a stereo pair, empty for a single speaker.
    var pair = "", pairName = ""
    /// Version of the HomePod software, empty if the speaker doesn't tell it.
    var software = ""
    var kind: Kind {
        if model.hasPrefix("HomeAccessory17,") { return .homeview }
        if ["AudioAccessory5,1", "AudioAccessory11,1"].contains(model) { return .mini }
        return model.hasPrefix("AudioAccessory") ? .homepod : .other
    }

    /// The first big HomePod has no Sound Glow, and HomeView has a screen instead of the lamp.
    var hasLight: Bool { kind == .mini || kind == .homepod && !model.hasPrefix("AudioAccessory1,") }

    /// Sound Glow came with HomePod software 27.2.
    var isTooOldForLight: Bool { hasLight && !software.isEmpty && software.compare("27.2", options: .numeric) == .orderedAscending }

    /// Name of the finish, by the code that the speaker announces. The codes are the ones macOS uses in its own list of devices.
    var finish: String {
        let known: [String: [String: String]] = [
            "AudioAccessory5,1": ["1": "gray", "7": "yellow", "8": "orange", "9": "blue"],
            "AudioAccessory11,1": ["3": "green", "5": "pink", "36": "navy", "49": "midnight"],
            "AudioAccessory1,1": ["1": "midnight"], "AudioAccessory1,2": ["1": "midnight"], "AudioAccessory6,1": ["1": "midnight"],
            "HomeAccessory17,1": ["2": "gray", "3": "starlight", "4": "pink"], "HomeAccessory17,2": ["2": "gray"]]
        return known[model]?[color] ?? "white"
    }

    /// What a device says about itself in the network. PodLine needs AirPlay audio (bit 9) and pairing without a code (bit 48).
    static func canPlay(features: String) -> Bool {
        let words = features.split(separator: ",").map { UInt64($0.trimmingCharacters(in: .whitespaces).dropFirst(2), radix: 16) ?? 0 }
        let bits = (words.first ?? 0) | (words.count > 1 ? words[1] << 32 : 0)
        return bits >> 9 & 1 == 1 && bits >> 48 & 1 == 1
    }
}

/// Finds HomePods and other AirPlay 2 speakers in the local network with Bonjour.
final class Discovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var pending = Set<NetService>()
    var onFound: (Speaker) -> Void = { _ in }
    var onLost: (String) -> Void = { _ in }
    func start() { browser.delegate = self; browser.searchForServices(ofType: "_airplay._tcp", inDomain: "local.") }
    func netServiceBrowser(_ b: NetServiceBrowser, didFind s: NetService, moreComing: Bool) { pending.insert(s); s.delegate = self; s.resolve(withTimeout: 5) }
    func netServiceBrowser(_ b: NetServiceBrowser, didRemove s: NetService, moreComing: Bool) { onLost(s.name) }
    func netServiceDidResolveAddress(_ s: NetService) {
        defer { pending.remove(s) }
        let txt = s.txtRecordData().map(NetService.dictionary(fromTXTRecord:)) ?? [:]
        func text(_ key: String) -> String { txt[key].map { String(decoding: $0, as: UTF8.self) } ?? "" }
        let model = text("model"), me = (SCDynamicStoreCopyLocalHostName(nil) as String?)?.lowercased()
        guard let h = s.hostName, model.hasPrefix("AudioAccessory") || Speaker.canPlay(features: text("features")) else { return }
        if let me, h.lowercased().hasPrefix(me + ".local") { return }                  // this Mac is an AirPlay receiver too
        let pod = model.hasPrefix("AudioAccessory")                                    // an Apple TV with HomePods as its speakers has the same mark
        onFound(Speaker(id: s.name, name: s.name, host: h, port: UInt16(s.port), model: model, color: text("c"), pair: pod ? text("tsid") : "", pairName: pod ? text("gpn") : "", software: pod ? text("osvers") : ""))
    }
    func netService(_ s: NetService, didNotResolve e: [String: NSNumber]) { pending.remove(s) }
}
