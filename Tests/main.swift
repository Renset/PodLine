// Tests without sound and without a HomePod: pretend speakers on this Mac answer like real ones and check what they receive.
// Run: Tests/run.sh
import CryptoKit
import Foundation
setvbuf(stdout, nil, _IOLBF, 0)

final class Fake {
    let listener: Int32, port: UInt16, udp = try! UDPSocket(), ctl = try! UDPSocket()
    var requests = [String](), shk = Data(), volumes = [String]()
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

devices(); errors()
do { try severalSpeakers(); try oneLeaves() } catch { check(false, error.localizedDescription) }
print(failures == 0 ? "all tests passed" : "\(failures) failed"); exit(failures == 0 ? 0 : 1)
