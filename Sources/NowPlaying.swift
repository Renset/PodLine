import AppKit
import Foundation

/// What a speaker is told about the sound: HomePod takes the colours of its light from the picture.
struct Track: Hashable {
    var title: String, artist = "", album = "", picture: Data?
}

/// MediaRemote messages, the same that an iPhone sends: POST /command with a binary property list inside.
extension AirPlaySession {
    @discardableResult
    private func command(_ type: String?, _ params: [String: Any]) throws -> Int {
        var root: [String: Any] = ["params": params]; if let type { root["type"] = type }
        let d = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        return try rtsp.request("POST", "/command", type: "application/x-apple-binary-plist", body: d, check: false).code
    }

    /// Introduces the app, describes the track and lists the buttons that work. Returns the answers of the speaker.
    @discardableResult
    func announce(_ t: Track, playing: Bool, app: String = Bundle.main.bundleIdentifier ?? "com.notfullin.podline") throws -> [Int] {
        let device = Proto().string(1, Self.myID).string(2, "PodLine").string(3, "Mac").string(4, "26C91").string(5, app).number(7, 1).number(8, 139)
            .number(9, 1).number(10, 1).string(12, app).number(13, 1).number(14, 1).number(17, 2).string(19, Self.myID).number(22, 1).data
        let hello = Proto().number(1, 15).bytes(20, device).string(85, UUID().uuidString).data
        let buttons = try [0, 1, 2, 4, 5].map { try PropertyListSerialization.data(fromPropertyList: ["kCommandInfoCommandKey": $0, "kCommandInfoEnabledKey": true], format: .binary, options: 0) }
        return [
            try command(nil, ["data": Proto.varint(UInt64(hello.count)) + hello]),
            try describe(t, playing: playing),
            try command("updateMRSupportedCommands", ["mrSupportedCommandsFromSender": buttons]),
            try announce(playing: playing),
            try command("updateMRNowPlayingClient", ["mrNowPlayingClient": Proto().number(1, UInt64(getpid())).string(2, app).string(7, "PodLine").data]),
        ]
    }
    /// Only the track and its picture: enough to change the colours while the sound plays.
    @discardableResult
    func describe(_ t: Track, playing: Bool) throws -> Int {
        var info: [String: Any] = [
            "Title": t.title, "Artist": t.artist, "Album": t.album, "ElapsedTime": 0.0, "PlaybackRate": playing ? 1.0 : 0.0, "DefaultPlaybackRate": 1.0,
            "Timestamp": Date(), "MediaType": "MRMediaRemoteMediaTypeMusic", "UniqueIdentifier": abs(t.hashValue % 1_000_000_000),
        ]
        if let p = t.picture {
            info["ArtworkIdentifier"] = sha512(p).prefix(8).map { String(format: "%02x", $0) }.joined()
            info["ArtworkMIMEType"] = "image/jpeg"; info["ArtworkData"] = p
        }
        return try command("updateMRNowPlayingInfo", ["type": "npi-text", "mergePolicy": "replace", "params": Dictionary(uniqueKeysWithValues: info.map { ("kMRMediaRemoteNowPlayingInfo" + $0, $1) })])
    }
    @discardableResult
    func announce(playing: Bool) throws -> Int { try command("updateMRPlaybackState", ["mrPlaybackState": playing ? 1 : 2]) }
}

/// Writes the few kinds of protobuf fields that these messages need.
private struct Proto {
    var data = Data()
    static func varint(_ v: UInt64) -> Data { var v = v, d = Data(); while v > 127 { d.append(UInt8(v & 127) | 128); v >>= 7 }; d.append(UInt8(v)); return d }
    func number(_ field: UInt64, _ v: UInt64) -> Proto { Proto(data: data + Self.varint(field << 3) + Self.varint(v)) }
    func bytes(_ field: UInt64, _ v: Data) -> Proto { Proto(data: data + Self.varint(field << 3 | 2) + Self.varint(UInt64(v.count)) + v) }
    func string(_ field: UInt64, _ v: String) -> Proto { bytes(field, Data(v.utf8)) }
}

/// Buttons for whatever plays on the Mac.
enum MacPlayer {
    private typealias Send = @convention(c) (UInt32, NSDictionary?) -> Bool
    private static let send: Send? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW), let f = dlsym(h, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(f, to: Send.self)
    }()
    enum Button: UInt32 {
        case play = 0, pause, toggle, next = 4, previous
        /// The names that a speaker uses for a touch on its top and for the buttons in the Home app.
        init?(message m: [String: Any]) {
            guard m["type"] as? String == "sendMediaRemoteCommand" else { return nil }
            switch m["value"] as? String {
            case "play": self = .play
            case "paus": self = .pause
            case "plps": self = .toggle
            case "nitm": self = .next
            case "pitm": self = .previous
            default: return nil
            }
        }
    }
    @discardableResult static func press(_ b: Button) -> Bool { send?(b.rawValue, nil) ?? false }
}

/// The new volume from 0 to 1 when somebody changes it on the speaker itself: with the plus and minus on its top or by asking Siri.
func newVolume(_ m: [String: Any]) -> Double? {
    guard m["type"] as? String == "sendMediaRemoteCommand", m["value"] as? String == "dvlc",
          let v = ((m["volume"] ?? (m["params"] as? [String: Any])?["volume"]) as? NSNumber)?.doubleValue else { return nil }
    if v < 0 { return max(0, min(1, (v + 30) / 30)) }                            // in decibels, -144 is mute
    return v <= 1 ? v : nil
}

/// Tells sound from silence, so that the light of the speaker goes out in a pause. Short silence between two songs doesn't count.
struct Playing {
    private(set) var isOn = true
    private var quietFor = 0, hold = 0
    /// After a touch the new state is known at once. The sound needs a moment to follow, so for 3 s it proves nothing. Returns true when the state has changed.
    mutating func expect(_ on: Bool) -> Bool { hold = 3; quietFor = on ? 0 : 4; defer { isOn = on }; return on != isOn }
    /// Called once a second. Returns the new state when it has changed.
    mutating func update(_ isSounding: Bool) -> Bool? {
        if hold > 0 { hold -= 1; return nil }
        quietFor = isSounding ? 0 : quietFor + 1
        let now = quietFor < 4
        guard now != isOn else { return nil }
        isOn = now; return now
    }
}

extension Track {
    /// A picture where the given colours flow into each other.
    static func picture(_ colors: [NSColor], side: Int = 600) -> Data? {
        guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
        NSGradient(colors: colors)?.draw(in: NSRect(x: 0, y: 0, width: side, height: side), angle: 45)
        NSGraphicsContext.current?.flushGraphics()
        return r.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }
}
