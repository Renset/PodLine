// Tests without sound and without a HomePod: pretend speakers on this Mac answer like real ones and check what they receive.
// Run: Tests/run.sh
import CryptoKit
import AppKit
setvbuf(stdout, nil, _IOLBF, 0)

final class Fake {
    let listener: Int32, port: UInt16, udp = try! UDPSocket(), ctl = try! UDPSocket()
    var requests = [String](), shk = Data(), volumes = [String](), commands = [[String: Any]](), hellos = [[String: Any]]()
    var stop = false
    init() {
        let fd = socket(AF_INET, SOCK_STREAM, 0); listener = fd; var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withSockaddr(a) { Darwin.bind(fd, $0, $1) }; listen(fd, 2)
        var l = socklen_t(16); _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &l) } }
        port = UInt16(bigEndian: a.sin_port)
        spawn("fake") { [self] in let c = accept(fd, nil, nil); serve(c) }
    }
    func serve(_ c: Int32) {
        let f = ModArithmetic(modulus: SRPClient.nBytes), salt = randomBytes(16), b = randomBytes(32)
        func pad(_ d: Data) -> Data { Data(repeating: 0, count: max(0, 384 - d.count)) + d }
        let x = sha512(salt + sha512(Data("Pair-Setup:3939".utf8))), v = f.pow(f.value(Data([5])), x)
        let k = sha512(SRPClient.nBytes + pad(Data([5])))
        let kv = f.mul(f.value(k), v), gb = f.pow(f.value(Data([5])), b)
        let zero = f.sub(gb, gb), B = f.sub(gb, f.sub(zero, kv)), Bm = ModArithmetic.minimalBytes(B)      
        var framing: SecureFraming?, buf = Data()
        func reply(_ body: Data, _ cseq: String?, _ type: String = "application/x-apple-binary-plist") {
            var h = "RTSP/1.0 200 OK\r\n"; if let cseq { h += "CSeq: \(cseq)\r\n" }
            h += "Content-Type: \(type)\r\nContent-Length: \(body.count)\r\n\r\n"
            let raw = Data(h.utf8) + body, out = try! framing?.seal(raw) ?? raw
            _ = out.withUnsafeBytes { Darwin.send(c, $0.baseAddress!, $0.count, 0) }
        }
        var chunk = [UInt8](repeating: 0, count: 16384)
        while !stop {
            let n = recv(c, &chunk, chunk.count, 0); guard n > 0 else { return }
            buf += try! framing?.open(Data(chunk[0..<n])) ?? Data(chunk[0..<n])
            while let r = RTSPClient.parse(&buf) {
                let line = r.headers[""]!, method = String(line.split(separator: " ")[0]), cseq = r.headers["cseq"]
                if line.contains("pair-pin-start") { reply(Data(), nil); continue }
                if line.contains("pair-setup") {
                    let t = TLV.decode(r.body)
                    if t[6] == Data([1]) { reply(TLV.encode([(6, Data([2])), (2, salt), (3, Bm)]), nil); continue }
                    let A = t[3]!, u = sha512(pad(A) + pad(Bm)), S = f.pow(f.mul(f.value(A), f.pow(v, u)), b), key = sha512(ModArithmetic.minimalBytes(S))
                    reply(TLV.encode([(6, Data([4])), (4, sha512(A + t[4]! + key))]), nil)
                    framing = SecureFraming(out: hkdf("Control-Salt", "Control-Read-Encryption-Key", key), in: hkdf("Control-Salt", "Control-Write-Encryption-Key", key))
                    continue
                }
                requests.append(line.contains("/info") ? "GET /info" : line.contains("/feedback") ? "feedback" : method)
                let d = RTSPClient.decode(r.body); var out: [String: Any] = [:]
                if line.contains("/command") { commands.append(d) }
                if method == "SETUP", d["streams"] == nil { hellos.append(d) }
                if method == "SETUP", let s = (d["streams"] as? [[String: Any]])?.first {
                    shk = s["shk"] as! Data; out = ["streams": [["type": 96, "dataPort": Int(udp.port), "controlPort": Int(ctl.port)]]]
                }
                if method == "SET_PARAMETER" { volumes.append(String(decoding: r.body, as: UTF8.self)) }
                reply(try! PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0), cseq)
            }
        }
    }
}

extension Fake {
    /// What arrived: for every packet its content and the moment when it has to sound, by the clock of the Mac.
    func hear(until end: UInt64) -> (packets: [Int: Double], broken: Int, syncs: Int) {
        var marks = [(rtp: UInt32, ntp: UInt64)](), raw = [(UInt32, Int)](), seen = Set<UInt16>(), broken = 0
        func u32(_ d: Data, _ i: Int) -> UInt32 { d[(d.startIndex + i)..<(d.startIndex + i + 4)].reduce(0) { $0 << 8 | UInt32($1) } }
        while shk.isEmpty, Clock.now() < end { usleep(2000) }
        let key = SymmetricKey(data: shk)
        while Clock.now() < end {
            while let (m, _) = ctl.receive(timeoutMs: 0) { if m[1] == 0xD4 { marks.append((u32(m, 4), UInt64(u32(m, 8)) << 32 | UInt64(u32(m, 12)))) } }
            guard let (d, _) = udp.receive(timeoutMs: 5) else { continue }
            let b = Data(d), seq = UInt16(b[2]) << 8 | UInt16(b[3])
            guard let box = try? ChaChaPoly.SealedBox(nonce: .init(data: Data(count: 4) + b.suffix(8)), ciphertext: b[12..<(b.count - 24)], tag: b[(b.count - 24)..<(b.count - 8)]),
                  let p = try? ChaChaPoly.open(box, using: key, authenticating: b[4..<12]), p.count == 1408 else { broken += 1; continue }
            if seen.insert(seq).inserted { raw.append((u32(b, 4), Int(p[p.startIndex]) << 8 | Int(p[p.startIndex + 1]))) }
        }
        guard let m = marks.last else { return ([:], broken, 0) }
        let base = Double(m.ntp >> 32) + Double(m.ntp & 0xFFFF_FFFF) / 4_294_967_296
        var out = [Int: Double](); for (rtp, n) in raw where n > 0 { out[n] = base + Double(Int32(bitPattern: rtp &- m.rtp)) / 44100 }
        return (out, broken, marks.count)
    }
}

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  " : "FAILED", what); if !ok { failures += 1 } }

/// Two speakers connect at different moments and share one captured sound. The same piece of sound has to play at the same time on both.
func severalSpeakers() throws {
    var made = 0
    let shared = Broadcast { out in made += 1; for k in 0..<704 { out[k] = Int16(made) } }            // packet number instead of sound
    let fakes = [Fake(), Fake()], end = Clock.now() + 5_000_000_000, group = DispatchGroup()
    var heard = [Int: (packets: [Int: Double], broken: Int, syncs: Int)](), senders = [Sender]()
    let lock = NSLock()
    for (i, f) in fakes.enumerated() { DispatchQueue.global().async(group: group) { let r = f.hear(until: end); lock.withLock { heard[i] = r } } }
    for (i, f) in fakes.enumerated() {
        if i == 1 { usleep(1_300_000) }                                                              // the second one joins later
        let s = try Sender(host: "127.0.0.1", port: f.port, settings: .init(advanceMs: 160, warmup: 300))
        s.onFailure = { print("       lost:", $0.localizedDescription) }
        try s.start(align: shared.slot) { _, t, out in shared.read(at: t, out) }; senders.append(s)
    }
    group.wait()
    let stats = senders.map(\.stats); senders.forEach { $0.stop() }; fakes.forEach { $0.stop = true }
    let a = heard[0]!, b = heard[1]!, both = Set(a.packets.keys).intersection(b.packets.keys)
    check(a.broken + b.broken == 0, "every packet can be decrypted")
    check(a.packets.count > 400 && b.packets.count > 200, "packets heard: \(a.packets.count) and \(b.packets.count)")
    let n = a.packets.keys.sorted(); check(zip(n, n.dropFirst()).allSatisfy { $1 == $0 + 1 }, "no holes on the first speaker while the second one joins")
    let m = b.packets.keys.sorted(); check(zip(m, m.dropFirst()).allSatisfy { $1 == $0 + 1 }, "no holes on the second speaker")
    let worst = both.map { abs(a.packets[$0]! - b.packets[$0]!) * 1000 }.max() ?? .infinity
    check(both.count > 200 && worst < 0.1, String(format: "same sound at the same time: %d packets, largest difference %.3f ms", both.count, worst))
    check(made <= n.count + 40, "the sound is captured once for both: \(made) packets made")
    let who = fakes.compactMap(\.hellos.first)
    check(who.count == 2 && who[0]["deviceID"] as? String == who[1]["deviceID"] as? String && who[0]["sessionUUID"] as? String != who[1]["sessionUUID"] as? String, "both speakers see one sender with two sessions")
    check(stats.allSatisfy { $0.sendErrors == 0 }, "no send errors, late packets: \(stats.map(\.lateSends))")
}

/// One speaker goes away: the other one has to go on.
func oneLeaves() throws {
    var made = 0
    let shared = Broadcast { out in made += 1; for k in 0..<704 { out[k] = Int16(made) } }
    let fakes = [Fake(), Fake()], senders = try fakes.map { try Sender(host: "127.0.0.1", port: $0.port, settings: .init(advanceMs: 145, warmup: 300)) }
    for s in senders { try s.start(align: shared.slot) { _, t, out in shared.read(at: t, out) } }
    usleep(900_000); senders[0].setVolume(-12.5); senders[0].stop()
    let r = fakes[1].hear(until: Clock.now() + 1_500_000_000), n = r.packets.keys.sorted()
    check(n.count > 150 && zip(n, n.dropFirst()).allSatisfy { $1 == $0 + 1 }, "the other speaker plays on without holes: \(n.count) packets")
    check(fakes[0].requests.contains("TEARDOWN") && !fakes[1].requests.contains("TEARDOWN"), "only the first one is closed")
    check(fakes[0].volumes == ["volume: -12.50"] && fakes[1].volumes.isEmpty, "volume goes only to its speaker")
    senders[1].stop(); fakes.forEach { $0.stop = true }
}

/// Which devices from the network get into the list. The first two lines are what a real HomePod mini and a Mac announce.
func devices() {
    check(Speaker.canPlay(features: "0x4A7FCA00,0x3C354BD0"), "HomePod mini can play")
    check(Speaker.canPlay(features: "0x4A7FCFD5,0x38174FDE"), "another Mac can play")
    check(!Speaker.canPlay(features: "0x4A7FCA00,0x3C344BD0") && !Speaker.canPlay(features: "0x4A7FC800,0x3C354BD0"), "a device that needs a code or has no sound is left out")
    check(!Speaker.canPlay(features: "") && !Speaker.canPlay(features: "0x445F8A00"), "an old or silent announcement is left out")
    let kinds = ["AudioAccessory5,1", "AudioAccessory11,1", "AudioAccessory6,1", "HomeAccessory17,1", "Soundbar"].map { Speaker(id: "", name: "", host: "", port: 0, model: $0).kind }
    func finish(_ m: String, _ c: String) -> String { Speaker(id: "", name: "", host: "", port: 0, model: m, color: c).finish }
    check([finish("AudioAccessory5,1", "2"), finish("AudioAccessory5,1", "9"), finish("AudioAccessory11,1", "3"), finish("AudioAccessory11,1", "34"), finish("AudioAccessory6,1", "1"), finish("HomeAccessory17,1", "4")]
          == ["white", "blue", "green", "white", "midnight", "pink"] && finish("AudioAccessory5,1", "77") == "white" && finish("AudioAccessory5,1", "") == "white", "colours are recognised, an unknown one is white")
    check(kinds == [.mini, .mini, .homepod, .homeview, .other], "models are recognised")
}

/// The window offers the settings only when macOS itself keeps the app out.
func errors() {
    check(connectError(EHOSTUNREACH).isBlocked && !connectError(ETIMEDOUT).isBlocked && !connectError(ECONNREFUSED).isBlocked && !connectError(0).isBlocked, "only a block by macOS is shown as one")
    do { _ = try TCPSocket(host: "127.0.0.1", port: 9); check(false, "a closed port gives an error") } catch { check((error as? PodError)?.isBlocked == false, "a closed port is an ordinary error") }
}

/// What the speaker hears about the track, and in which order.
func nowPlaying() throws {
    let fake = Fake(), s = try Sender(host: "127.0.0.1", port: fake.port), picture = Track.picture([.red, .blue], side: 64)
    check(try s.announce(Track(title: "Song", artist: "Band", picture: picture), playing: true) == [200, 200, 200, 200, 200], "the speaker takes the description")
    try s.announce(playing: false); let other = Track.picture([.green], side: 64); try s.describe(Track(title: "Song", artist: "Band", picture: other), playing: true); s.stop(); fake.stop = true
    let last = (fake.commands.last?["params"] as? [String: Any])?["params"] as? [String: Any] ?? [:], c = Array(fake.commands.dropLast()), p = c.map { $0["params"] as? [String: Any] ?? [:] }, info = p[1]["params"] as? [String: Any] ?? [:], key = "kMRMediaRemoteNowPlayingInfo"
    check(c.dropFirst().map { $0["type"] as? String ?? "" } == ["updateMRNowPlayingInfo", "updateMRSupportedCommands", "updateMRPlaybackState", "updateMRNowPlayingClient", "updateMRPlaybackState"], "messages go in the right order")
    check(info[key + "Title"] as? String == "Song" && info[key + "ArtworkData"] as? Data == picture && picture?.prefix(2) == Data([0xFF, 0xD8]), "title and picture arrive")
    let tracks = Glow.allCases.map { Light(glow: $0).track }, all = sequence(first: Glow.fruit) { $0.next == .fruit ? nil : $0.next }.map { $0 }
    check(Set(tracks).count == 8 && tracks.allSatisfy { ($0.picture?.count ?? 0) > 2000 } && all == Glow.allCases, "eight sets of colors follow each other")
    let hue = { (c: [NSColor]) in c.map { ($0.hueComponent * 360).rounded() } }, plain = Glow.ocean.colors
    let dark = Glow.ocean.colors(brightness: 0.1, saturation: 1), soft = Glow.ocean.colors(brightness: 1, saturation: 0.5), gray = Glow.ocean.colors(brightness: 1, saturation: 0)
    check(zip(dark, plain).allSatisfy { $0.brightnessComponent < $1.brightnessComponent * 0.11 && abs($0.saturationComponent - $1.saturationComponent) < 0.01 }, "brightness keeps the saturation")
    check(zip(soft, plain).allSatisfy { abs($0.saturationComponent - $1.saturationComponent / 2) < 0.01 && abs($0.brightnessComponent - $1.brightnessComponent) < 0.01 } && hue(soft) == hue(plain) && gray.allSatisfy { $0.saturationComponent < 0.01 }, "saturation keeps the brightness and the hue")
    let art = URL(fileURLWithPath: "Resources"), load = { (n: String) in NSImage(contentsOf: art.appendingPathComponent(n + ".heic")) ?? NSImage(contentsOf: art.appendingPathComponent(n + ".png")) }
    let finishes = try! FileManager.default.contentsOfDirectory(atPath: art.path).filter { $0.hasSuffix("-off.heic") }.map { String($0.dropLast(9)) }
    let painted = finishes.filter { f in
        let kind = String(f.prefix { $0 != "-" })
        let lights = (kind == "homeview" ? ["-light"] : ["-light0", "-light1", "-light2"]).compactMap { load(kind + $0) }
        guard let off = load(f + "-off"), let white = load(kind + "-white-off"), let glass = load(kind + "-glass"), let lamp = Lamp(off: off, white: white, lights: lights, glass: glass, isScreen: kind == "homeview") else { return false }
        let l = Light(glow: .ocean).linear; return lamp.image(kind == "homeview" ? l : Flow.colors(l, at: 0)) != nil
    }
    // The glass of a HomePod may get a colour, but in no place may it get dark. Measured by the brightest channel: a tinted glass loses some of it when the light has the opposite colour, a white one doesn't.
    var darkest = (white: 1.0, tinted: 1.0)
    for f in finishes where !f.hasPrefix("homeview") {
        let kind = String(f.prefix { $0 != "-" }), lamp = Lamp(off: load(f + "-off")!, white: load(kind + "-white-off")!, lights: (0..<3).map { load("\(kind)-light\($0)")! }, glass: load(kind + "-glass")!, isScreen: false)!
        func pixels(_ c: [SIMD3<Float>]) -> [UInt8] { let d = lamp.image(c)!.dataProvider!.data! as Data; return [UInt8](d) }
        let off = pixels([SIMD3<Float>](repeating: .zero, count: 9))
        for g in Glow.allCases { for b in [0.1, 0.4, 1] {
            let lit = pixels(Flow.colors(Light(glow: g, brightness: b).linear, at: 7))
            for i in stride(from: 0, to: off.count, by: 4) where off[i + 3] == 255 { let was = off[i..<i + 3].max()!, now = lit[i..<i + 3].max()!; if was > 60 { let r = Double(now) / Double(was); if f.hasSuffix("-white") { darkest.white = min(darkest.white, r) } else { darkest.tinted = min(darkest.tinted, r) } } }
        } }
    }
    check(darkest.white > 0.92 && darkest.tinted > 0.78, String(format: "the light never makes the glass dark: at least %.2f of its brightness on white, %.2f on tinted ones", darkest.white, darkest.tinted))
    let one = Light(glow: .neon).linear, times = stride(from: 0.0, to: 600, by: 0.1).map { Flow.colors(one, at: $0) }
    let step = zip(times, times.dropFirst()).map { a, b in zip(a, b).map { let d = $0 - $1; return max(abs(d.x), abs(d.y), abs(d.z)) }.max()! }.max()!
    let mix = times.map { $0[0] }, spread = mix.map(\.x).max()! - mix.map(\.x).min()!
    check(times.allSatisfy { $0.count == 9 && $0.allSatisfy { $0.min() >= 0 && $0.max() <= 1.001 } } && step < 0.12 && spread > 0.25, "colors flow without jumps: step \(step), spread \(spread)")
    check(painted.count == finishes.count && finishes.count == 15, "the light can be painted on every finish: \(painted.count) of \(finishes.count)")
    check(last[key + "ArtworkData"] as? Data == other && last[key + "UniqueIdentifier"] as? Int != info[key + "UniqueIdentifier"] as? Int, "new colors arrive as a new track")
    check((p[2]["mrSupportedCommandsFromSender"] as? [Data])?.count == 5 && p[3]["mrPlaybackState"] as? Int == 1 && p[5]["mrPlaybackState"] as? Int == 2, "buttons and pause arrive")
    let hello = p[0]["data"] as? Data ?? Data()
    check(hello.count > 130 && Int(hello[0] & 127) | Int(hello[1]) << 7 == hello.count - 2, "the introduction has the right length: \(hello.count) bytes")
}

func touches() {
    let names = ["play", "paus", "plps", "nitm", "pitm"]
    check(names.compactMap { MacPlayer.Button(message: ["type": "sendMediaRemoteCommand", "value": $0]) } == [.play, .pause, .toggle, .next, .previous], "touches become buttons")
    check(MacPlayer.Button(message: ["type": "updateInfo", "value": "play"]) == nil && MacPlayer.Button(message: ["type": "sendMediaRemoteCommand", "value": "dvlc"]) == nil, "other messages press nothing")
    var t = Touches(); let taps: [(String, Double)] = [("a", 0), ("b", 0.05), ("a", 0.4), ("a", 0.6), ("b", 0.9), ("b", 3)]
    check(taps.map { t.accepts(from: $0.0, at: $0.1) } == [true, false, true, true, false, true], "a touch that both halves of a pair report counts once, a double touch counts twice")
    var e = Playing(); let paused = e.expect(false), ringing = [true, true, false, false, false].map { e.update($0) }, again = e.expect(true), slow = [false, false, false, false, true].map { e.update($0) }
    check(paused && again && e.isOn && (ringing + slow).allSatisfy { $0 == nil }, "after a touch the state is right at once and the end of the sound doesn't turn it back")
    var w = Playing(); _ = w.expect(false); check([true, true, true, true].map { w.update($0) } == [nil, nil, nil, true], "if the player ignores the pause, the state comes back")
    var p = Playing(); let changes = [true, false, false, true, false, false, false, false, false, true].map { p.update($0) }
    func sounds(_ v: Int16) -> Bool { let b = Broadcast { $0.update(repeating: v, count: 704) }; var o = [Int16](repeating: 0, count: 704); b.read(at: b.slot(after: Clock.now()), &o); return b.isSounding }
    check(sounds(30) && !sounds(0), "a quiet place in a song is sound, silence is not")
    check(changes == [nil, nil, nil, nil, nil, nil, nil, false, nil, true], "a pause is noticed after 4 s and the sound at once")
}

/// The announcements are from real speakers of other people: a stereo pair in one room and a single speaker.
func pairs() {
    func pod(_ n: String, _ pair: String, _ name: String = "") -> Speaker { Speaker(id: n, name: n, host: "", port: 0, model: "AudioAccessory5,1", pair: pair, pairName: name) }
    let all = [pod("Left", "EAFA", "Office"), pod("Kitchen", ""), pod("Right", "EAFA", "Office"), pod("Hall", "")]
    check(all.units.map { $0.map(\.id) } == [["Left", "Right"], ["Kitchen"], ["Hall"]] && all.units.map(\.unitName) == ["Office", "Kitchen", "Hall"], "a stereo pair is one speaker with one name")
    check([pod("Left", "EAFA", "Office")].units.map(\.unitName) == ["Left"], "half a pair keeps its own name")
}

/// Sound Glow came with HomePod software 27.2.
func software() {
    func old(_ v: String, _ model: String = "AudioAccessory5,1") -> Bool { Speaker(id: "", name: "", host: "", port: 0, model: model, software: v).isTooOldForLight }
    check(["26.6", "27.0", "27.1.1", "9.0"].allSatisfy { old($0) } && !["27.2", "27.2.1", "27.10", "28.0", ""].contains { old($0) }, "old HomePod software without the light is recognised")
    check(!old("26.6", "AudioAccessory1,1") && !old("26.6", "HomeAccessory17,1") && !old("1.0", "Soundbar"), "nobody is asked to update a speaker without a lamp")
}

func volumes() {
    func say(_ v: Any, inside: Bool = false) -> Double? { newVolume(["type": "sendMediaRemoteCommand", "value": "dvlc"].merging(inside ? ["params": ["volume": v]] : ["volume": v]) { $1 }) }
    check(say(0.25) == 0.25 && say(1) == 1 && say(0) == 0 && say(0.5, inside: true) == 0.5 && say(-15.0) == 0.5 && say(-144) == 0, "a new volume is understood")
    check(say(40) == nil && say("loud") == nil && newVolume(["type": "sendMediaRemoteCommand", "value": "paus", "volume": 0.3]) == nil && newVolume(["type": "updateInfo", "value": ["volume": 0.3]]) == nil, "nothing else is taken for a volume")

    var one = Loudness(); one.join("a", level: 0.4, common: 0.4, partner: nil)
    check(one.heard("a", 0.5, common: 0.4, unit: ["a"], playing: ["a"], at: 10) == .changed(common: 0.5, tell: []) && one.level(of: "a", common: 0.5) == 0.5, "one speaker: the slider follows it")
    // The slider goes from 0.5 to 0.8 while the speaker repeats every step a moment later.
    var echo = [Loudness.Answer](); for i in 0...6 { let t = 20 + Double(i) * 0.05; one.sending("a", 0.5 + Double(i) * 0.05, at: t); if i > 1 { echo.append(one.heard("a", 0.5 + Double(i - 2) * 0.05, common: 0.5 + Double(i) * 0.05, unit: ["a"], playing: ["a"], at: t + 0.01)) } }
    check(echo.allSatisfy { $0 == .later } && one.heard("a", 0.8, common: 0.8, unit: ["a"], playing: ["a"], at: 20.5) == .ours && one.takeLate("a") == nil, "the slider doesn't jump back while it is being moved")
    check(one.heard("a", 0.6, common: 0.8, unit: ["a"], playing: ["a"], at: 20.7) == .later && one.takeLate("a") == 0.6 && one.heard("a", 0.6, common: 0.8, unit: ["a"], playing: ["a"], at: 21.4) == .changed(common: 0.6, tell: []), "a touch right after the slider isn't lost")

    var two = Loudness(); two.join("a", level: 0.4, common: 0.4, partner: nil); two.join("b", level: 0.6, common: 0.4, partner: nil)
    check(abs(two.level(of: "b", common: 0.5) - 0.7) < 1e-9 && two.level(of: "b", common: 0) == 0 && two.level(of: "b", common: 0.9) == 1, "two speakers keep their difference")
    check(two.heard("b", 0.3, common: 0.4, unit: ["b"], playing: ["a", "b"], at: 5) == .changed(common: nil, tell: []) && two.level(of: "a", common: 0.4) == 0.4 && abs(two.level(of: "b", common: 0.5) - 0.4) < 1e-9, "two speakers: a touch changes only one of them")
    check(two.heard("b", 0.9, common: 0.4, unit: ["b"], playing: ["b"], at: 9) == .changed(common: 0.9, tell: []) && two.level(of: "b", common: 0.9) == 0.9, "the last one left takes the slider")

    var pair = Loudness(); pair.join("l", level: 0.4, common: 0.4, partner: nil); pair.join("r", level: 0.7, common: 0.4, partner: "l")
    check(pair.level(of: "r", common: 0.4) == 0.4, "the halves of a pair are equally loud")
    let first = pair.heard("l", 0.5, common: 0.4, unit: ["l", "r"], playing: ["l", "r"], at: 30); pair.sending("r", 0.5, forPair: true, at: 30)
    let same = pair.heard("r", 0.5, common: 0.5, unit: ["l", "r"], playing: ["l", "r"], at: 30.1), held = pair.heard("l", 0.55, common: 0.5, unit: ["l", "r"], playing: ["l", "r"], at: 30.2)
    check(first == .changed(common: 0.5, tell: ["r"]) && same == .ours && held == .changed(common: 0.55, tell: ["r"]), "a touch on one half changes both, also while the finger stays on it")
    // Speakers that always answer with a little more than they were told: the volume must not creep up.
    var odd = Loudness(), common = 0.4, told = 0, next: [(id: String, level: Double)] = [("l", 0.5)]
    odd.join("l", level: 0.4, common: 0.4, partner: nil); odd.join("r", level: 0.4, common: 0.4, partner: "l")
    for step in 0..<200 {
        guard !next.isEmpty else { break }
        let (id, level) = next.removeFirst(), t = 50 + Double(step) * 0.1
        if case .changed(let c, let others) = odd.heard(id, level, common: common, unit: ["l", "r"], playing: ["l", "r"], at: t) {
            common = c ?? common; for o in others { let v = odd.level(of: o, common: common); odd.sending(o, v, forPair: true, at: t); told += 1; next.append((o, v + 0.05)) }
        }
    }
    check(common == 0.5 && told == 1, "the halves of a pair don't push each other up")
    var home = Loudness(); home.join("l", level: 0.4, common: 0.4, partner: nil); home.join("r", level: 0.4, common: 0.4, partner: "l"); home.join("k", level: 0.2, common: 0.4, partner: nil)
    check(home.heard("r", 0.6, common: 0.4, unit: ["l", "r"], playing: ["l", "r", "k"], at: 5) == .changed(common: nil, tell: ["l"]) && abs(home.level(of: "l", common: 0.4) - 0.6) < 1e-9 && abs(home.level(of: "k", common: 0.4) - 0.2) < 1e-9, "a pair and a third speaker: the pair changes, the third one doesn't")
}

devices(); errors(); touches(); pairs(); software(); volumes()
do { try nowPlaying(); try severalSpeakers(); try oneLeaves() } catch { check(false, error.localizedDescription) }
print(failures == 0 ? "all tests passed" : "\(failures) failed"); exit(failures == 0 ? 0 : 1)
