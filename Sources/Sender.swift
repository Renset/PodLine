import CryptoKit
import Foundation

struct SenderSettings {
    var latencyMinFrames = 11025          // announced to the speaker in SETUP
    var advanceMs = 60.0                  // how much earlier than announced the speaker is asked to play
    var copies = 1                        // extra copies of every packet
    var frames = 352                      // frames per packet
    /// Send this many ms of silence ahead of time. Without it the speaker sometimes starts 20-45 ms too early
    /// and then slows the sound down for about 8 s to get back on time, which is heard as crackle and gaps.
    var warmup = 0.0
    var extra: [String: Any] = [:]        // extra stream fields for experiments
    var volumeDb: Double? = nil           // nil: leave the speaker volume alone
}

/// Sends 44.1 kHz / 16-bit stereo PCM to one speaker: AirPlay 2, realtime stream (type 96).
final class Sender: AirPlaySession {
    static let rate = 44100.0, frames = 352
    /// Fills the frames of packet number `index` (interleaved stereo). The time is when the packet is sent.
    typealias Source = (_ index: Int, _ sendTime: UInt64, _ out: UnsafeMutablePointer<Int16>) -> Void

    private let timing: UDPSocket, control: UDPSocket, audio: UDPSocket
    private let key = randomBytes(32)
    private var dataAddr = sockaddr_in(), controlAddr = sockaddr_in()
    private let baseSeq = UInt16.random(in: 0...UInt16.max)
    private let baseRTP = UInt32.random(in: 1_000_000...4_000_000_000)
    private var backlog = [Data?](repeating: nil, count: 1024)
    private var startTime: UInt64 = 0
    private var _advance: Double, _copies: Int
    private let settings: SenderSettings, spf: Int

    var advanceMs: Double {
        get { lock.withLock { _advance } }
        set { lock.withLock { _advance = newValue }; sendSync(first: false) }
    }

    var copies: Int { get { lock.withLock { _copies } } set { lock.withLock { _copies = newValue } } }
    func setPriority(_ n: String) { audio.setPriority(n) }

    init(host: String, port: UInt16 = 7000, settings: SenderSettings = .init()) throws {
        self.settings = settings; spf = settings.frames; _advance = settings.advanceMs; _copies = settings.copies
        timing = try UDPSocket(); control = try UDPSocket(); audio = try UDPSocket()
        audio.setPriority("AV")
        try super.init(host: host, port: port)
    }

    /// `align` may move the start a little later: several speakers have to share one timeline.
    func start(align: (UInt64) -> UInt64 = { $0 }, _ source: @escaping Source) throws {
        do { try open(align, source) } catch { stop(); throw error }
    }

    private func open(_ align: (UInt64) -> UInt64, _ source: @escaping Source) throws {
        spawn("podline.timing") { [weak self] in self?.timingLoop() }
        try openSession(["timingPort": Int(timing.port), "timingProtocol": "NTP"])
        let second = try rtsp.plist("SETUP", ["streams": [[
            "type": 96, "ct": 1, "audioFormat": 0x800, "audioMode": "default", "sr": 44100, "spf": spf,
            "isMedia": true, "supportsDynamicStreamID": false, "streamConnectionID": Int(rtsp.sessionID),
            "latencyMin": settings.latencyMinFrames, "latencyMax": 88200, "controlPort": Int(control.port), "shk": key,
        ].merging(settings.extra) { $1 }]])
        guard let s = (second["streams"] as? [[String: Any]])?.first,
              let dp = (s["dataPort"] as? NSNumber)?.uint16Value, let cp = (s["controlPort"] as? NSNumber)?.uint16Value
        else { throw PodError(String(localized: "The speaker did not open an audio stream")) }
        onLog("stream open: \(s.filter { $0.key != "streamID" })")
        dataAddr = try resolveIPv4(host, port: dp); controlAddr = try resolveIPv4(host, port: cp)
        if let v = settings.volumeDb { setVolume(v) }
        startTime = align(Clock.now() + 250_000_000 + UInt64(settings.warmup * 1e6))
        try rtsp.request("RECORD", headers: [("Range", "npt=0-")])
        try rtsp.request("FLUSH", headers: [("Range", "npt=0-"), ("RTP-Info", "seq=\(baseSeq);rtptime=\(baseRTP)")])
        spawn("podline.control") { [weak self] in self?.controlLoop() }
        spawn("podline.audio") { [weak self] in self?.audioLoop(source) }
        keepAlive()
    }

    override func closeSockets() { timing.close(); control.close(); audio.close() }

    /// Tells the speaker which frame has to sound right now by the Mac clock.
    private func sendSync(first: Bool) {
        let now = Clock.now()
        guard startTime > 0, isAlive else { return }
        let t = max(now, startTime)                      // also during the lead-in the mark refers to the normal schedule
        let sent = baseRTP &+ UInt32(truncatingIfNeeded: Int64(Double(t - startTime) * Self.rate / 1e9))
        let play = sent &+ UInt32(bitPattern: Int32(advanceMs * Self.rate / 1000))
        let ntp = Clock.ntp(t)
        var p = Data([first ? 0x90 : 0x80, 0xD4, 0x00, 0x07])
        p.be(play); p.be(UInt32(ntp >> 32)); p.be(UInt32(truncatingIfNeeded: ntp)); p.be(sent)
        control.send(p, to: controlAddr)
    }

    private func controlLoop() {
        sendSync(first: true)
        var next = Clock.now() + 500_000_000
        while isAlive {
            if Clock.now() >= next { sendSync(first: false); next += 500_000_000 }
            guard let (d, from) = control.receive(timeoutMs: 20), d.count >= 8, d[1] & 0x7F == 0x55 else { continue }
            let seq = UInt16(d[4]) << 8 | UInt16(d[5]), n = min(Int(d[6]) << 8 | Int(d[7]), 256)
            for i in 0..<n {
                let s = seq &+ UInt16(i)
                let packet: Data? = lock.withLock {
                    _stats.resendRequests += 1
                    let p = backlog[Int(s) & 1023]
                    guard let p, p[2] == UInt8(s >> 8), p[3] == UInt8(s & 0xFF) else { _stats.missed += 1; return nil }
                    _stats.resent += 1
                    return p
                }
                if let packet { control.send(Data([0x80, 0xD6, UInt8(s >> 8), UInt8(s & 0xFF)]) + packet, to: from) }
            }
        }
    }

    private func timingLoop() {
        while isAlive {
            guard let (d, from) = timing.receive(timeoutMs: 200), d.count >= 32, d[1] & 0x7F == 0x52 else { continue }
            let got = Clock.ntp(Clock.now())
            var r = Data([0x80, 0xD3]) + d[2..<4] + Data(count: 4) + d[24..<32]
            r.be(got); r.be(Clock.ntp(Clock.now()))
            timing.send(r, to: from)
            lock.withLock { _stats.timing += 1 }
        }
    }

    private func audioLoop(_ source: Source) {
        Clock.makeRealtime(periodMs: Double(spf) / 44.1)
        let symKey = SymmetricKey(data: key)
        var pcm = [Int16](repeating: 0, count: spf * 2)
        // The first packets are silence. The very first one leaves `warmup` ms early, then the lead shrinks to zero.
        let quiet = Int(settings.warmup * 2 / 1000 * Self.rate) / spf
        var i = 0
        while isAlive {
            let nominal = startTime + UInt64(Double(i * spf) / Self.rate * 1e9)
            let due = i < quiet ? nominal - UInt64(settings.warmup * 1e6 * Double(quiet - i) / Double(quiet)) : nominal
            if due > Clock.now() { Clock.sleepUntil(due) }
            let late = Double(Int64(Clock.now()) - Int64(due)) / 1e6
            if i < quiet { for k in 0..<pcm.count { pcm[k] = 0 } } else { pcm.withUnsafeMutableBufferPointer { source(i, due, $0.baseAddress!) } }
            for k in 0..<pcm.count { pcm[k] = pcm[k].bigEndian }
            let seq = baseSeq &+ UInt16(truncatingIfNeeded: i)
            var h = Data([0x80, i == 0 ? 0xE0 : 0x60]); h.be(seq)
            h.be(baseRTP &+ UInt32(truncatingIfNeeded: i * spf)); h.be(rtsp.sessionID)
            let body = pcm.withUnsafeBytes { Data($0) }
            guard let box = try? ChaChaPoly.seal(body, using: symKey, nonce: SecureFraming.nonce(UInt64(i)), authenticating: h[4..<12]) else { return }
            let packet = h + box.ciphertext + box.tag + withUnsafeBytes(of: UInt64(i).littleEndian) { Data($0) }
            lock.withLock { backlog[Int(seq) & 1023] = packet }
            let ok = audio.send(packet, to: dataAddr)
            // A copy travels with the next packet: a single Wi-Fi loss is inaudible and needs no resend request.
            for c in 0..<min(copies, i) {
                if let old = lock.withLock({ backlog[Int(seq &- UInt16(c + 1)) & 1023] }) { audio.send(old, to: dataAddr) }
            }
            lock.withLock {
                _stats.packets += 1
                if !ok { _stats.sendErrors += 1 }
                if late > 2 { _stats.lateSends += 1 }
                _stats.worstLateMs = max(_stats.worstLateMs, late)
            }
            i += 1
        }
    }
}
