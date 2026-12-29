import Accelerate
import CoreAudio
import Foundation

// Measurements with the microphone. All of them are quiet on purpose: a soft rustle or a low hum, no beeps.

func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? .nan : s[s.count / 2] }

/// A soft rustle of 150-1500 Hz: hard to hear, but a recording of it is easy to match with the original.
enum Rustle {
    static let rate = Sender.rate, count = 44100 * 20
    static let samples: [Float] = {
        var g = UInt64(0x9E37_79B9_7F4A_7C15), a = Float(0), b = Float(0), c = Float(0), out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            g ^= g << 13; g ^= g >> 7; g ^= g << 17
            let w = Float(Int32(truncatingIfNeeded: g >> 16)) / 2_147_483_648
            a += 0.19 * (w - a); b += 0.19 * (a - b); c += 0.021 * (b - c); out[i] = b - c
        }
        var r = Float(0); vDSP_rmsqv(out, 1, &r, vDSP_Length(count)); return out.map { $0 / r }
    }()
    /// Where the piece from...from+seconds sounds in the recording and how fast the speaker plays it.
    /// The recording starts when this piece was sent. `level` is relative to the original, `noise` is the same for 0-50 ms, where no sound can be yet.
    static func find(from: Int, seconds: Double, in raw: [Float], rate full: Double) -> (delay: Double, speed: Double, level: Float, noise: Float) {
        let step = Int(full / 8000), rate = full / Double(step)                     // the rustle is below 1.5 kHz, so 8 kHz is enough
        var x = [Float](repeating: 0, count: raw.count / step - 1)
        for i in 1..<x.count { var a = Float(0); for k in (1 - step)..<step { a += raw[i * step + k] * Float(step - abs(k)) }; x[i] = a / Float(step * step) }
        let m = Int(seconds * rate), n = x.count - m, cut = Int(0.05 * rate)
        var best = (delay: 0.0, speed: 1.0, level: Float(0), noise: Float(0)), noise = Float(0), tries = 0
        for tenth in stride(from: -30, through: 30, by: 2) {
            let speed = 1 + Double(tenth) / 1000
            let ref = (0..<m).map { i -> Float in
                let p = Double(from) + Double(i) * Self.rate / rate * speed, k = Int(p), f = Float(p - Double(k))
                return k + 1 < count ? samples[k] * (1 - f) + samples[k + 1] * f : 0
            }
            var r = [Float](repeating: 0, count: n), e = Float(0)
            vDSP_conv(x, 1, ref, 1, &r, 1, vDSP_Length(n), vDSP_Length(m)); vDSP_vabs(r, 1, &r, 1, vDSP_Length(n)); vDSP_svesq(ref, 1, &e, vDSP_Length(m))
            noise += r[..<cut].max()! / e; tries += 1
            let k = r[cut...].indices.max { r[$0] < r[$1] }!
            if r[k] / e > best.level { best = (Double(k) / rate * 1000, speed, r[k] / e, 0) }
        }
        best.noise = noise / Float(tries); return best
    }
}

/// Many short connections in a row: does the speaker always start on time? Level 0 makes no sound at all.
/// Setups take turns. 130:2:300 means advance 130 ms, a 2 s pause before connecting and a 300 ms lead-in.
func measureStarts(host: String, setups: [String], count: Int, seconds: Double, level: Float) throws {
    var mic: Microphone?
    if level > 0 { guard requestMicrophone() else { throw PodError("No access to the microphone") }; mic = try Microphone() }
    defer { mic?.stop() }
    let mute = try SystemAudio()                     // keeps other sounds of the Mac quiet during the measurement
    defer { mute.close() }
    let noise = Rustle.samples
    for n in 0..<count {
        let setup = setups[n % setups.count], f = setup.components(separatedBy: ":")
        let head = f.count > 2 ? Double(f[2])! : 0, warm = head * 2 / 1000                 // the lead-in is silent
        let lock = NSLock(); var base = UInt64(0), s: Sender!
        do {
            s = try Sender(host: host, settings: SenderSettings(advanceMs: Double(f[0])!, warmup: head))
            try s.start { i, due, out in
                lock.withLock { if base == 0 { base = due - UInt64(Double(i * Sender.frames) / Sender.rate * 1e9) } }
                for k in 0..<Sender.frames {
                    let p = i * Sender.frames + k, v = level > 0 ? Int16(noise[p % noise.count] * level * min(1, Float(p) / 11025) * 32767) : 0
                    out[2 * k] = v; out[2 * k + 1] = v
                }
            }
        } catch { print("\(setup): \(error.localizedDescription)"); s?.stop(); Thread.sleep(forTimeInterval: 2); continue }
        Thread.sleep(forTimeInterval: seconds + warm + 0.55 + head / 1000)
        var line = "\(setup)"
        if let mic {
            let t0 = lock.withLock { base }
            line += " |"
            func look(_ w: Double) -> Bool {
                guard let x = mic.slice(from: t0 + UInt64(w * 1e9), seconds: 0.65) else { return true }
                let r = Rustle.find(from: Int(w * Sender.rate), seconds: 0.4, in: x, rate: mic.rate), heard = r.level > 2 * r.noise
                line += heard ? String(format: " %.0f", r.delay) + (abs(r.speed - 1) > 0.003 ? String(format: "(%+.1f%%)", (r.speed - 1) * 100) : "") : " -"
                return heard && abs(r.speed - 1) < 0.003
            }
            var w = warm + 0.3, bad = 0
            while w < warm + seconds - 0.4 { if !look(w) { bad += 1 }; w += 0.4 }
            if bad > 1 {                                                             // a failed start: see how it ends
                Thread.sleep(forTimeInterval: 8)
                while w < warm + seconds + 7.5 { _ = look(w); w += 0.4 }
                line += "  <- FAILED"
            }
        }
        print(line)
        s.stop(); Thread.sleep(forTimeInterval: Double(setups[(n + 1) % setups.count].components(separatedBy: ":").dropFirst().first ?? "0.8")!)
    }
}

/// A quiet 400 Hz hum straight to the speaker, to find short gaps. A dip shows in the tone itself, a click shows above 1.5 kHz.
func measureGaps(host: String, advances: [Double], seconds: Double, level: Float) throws {
    guard requestMicrophone() else { throw PodError("No access to the microphone") }
    let mic = try Microphone(), mute = try SystemAudio()
    defer { mic.stop(); mute.close() }
    for adv in advances {
        let s = try Sender(host: host, settings: SenderSettings(advanceMs: adv, warmup: 300))
        try s.start { i, _, out in
            for k in 0..<Sender.frames {
                let n = i * Sender.frames + k, v = Int16(sinf(Float(n % 441) * 2 * .pi * 4 / 441) * level * min(1, Float(max(0, n - 26460)) / 22050) * 32767)
                out[2 * k] = v; out[2 * k + 1] = v
            }
        }
        Thread.sleep(forTimeInterval: 2.2)
        let from = Clock.now(); Thread.sleep(forTimeInterval: seconds + 0.3)
        let a = s.stats; s.stop()
        guard let x = mic.slice(from: from, seconds: seconds) else { continue }
        let rate = mic.rate, w = Int(rate * 0.01), hop = Int(rate * 0.005)
        var amp = [Double](), high = [Double]()
        for b in 0..<((x.count - w) / hop) {
            var re = 0.0, im = 0.0, h = 0.0
            for k in 0..<w {
                let i = b * hop + k, win = 0.5 - 0.5 * cos(2 * .pi * Double(k) / Double(w)), p = 2 * .pi * 400 * Double(i) / rate
                re += win * Double(x[i]) * cos(p); im += win * Double(x[i]) * sin(p)
                if k > 1 { let d = Double(x[i]) - 2 * Double(x[i - 1]) + Double(x[i - 2]); h += d * d }      // the second difference removes the low tone
            }
            amp.append(4 * hypot(re, im) / Double(w)); high.append(h)
        }
        let ref = median(amp), calm = median(high)
        func runs(_ hit: (Int) -> Bool) -> Int { var n = 0, last = -10; for i in amp.indices where hit(i) { if i - last > 4 { n += 1 }; last = i }; return n }
        let dips = runs { amp[$0] < ref * 0.6 }, clicks = runs { high[$0] > calm * 12 }, lost = amp.filter { $0 < ref * 0.6 }.count * 5
        print(String(format: "advance %.0f: tone level %.5f, dips %d (%d ms in all), clicks %d in %.0f s, deepest dip %.2f, resend requests %d, late sends %d (worst %.1f ms)", adv, ref, dips, lost, clicks, seconds, amp.min()! / ref, a.resendRequests, a.lateSends, a.worstLateMs))
        // Where the dips are: one character for each quarter of a second.
        print("  [" + stride(from: 0, to: amp.count, by: 50).map { i in let n = amp[i..<min(i + 50, amp.count)].filter { $0 < ref * 0.6 }.count; return n == 0 ? "." : n < 10 ? String(n) : "#" }.joined() + "]")
        Thread.sleep(forTimeInterval: 0.8)
    }
}

/// Checks the whole app: the rustle plays as normal Mac sound, PodLine sends it, and the microphone listens to the speaker.
func measureSoak(seconds: Double, level: Float) throws {
    guard requestMicrophone() else { throw PodError("No access to the microphone") }
    let mic = try Microphone(), player = try RustlePlayer(level: level)
    Thread.sleep(forTimeInterval: seconds + 1.2); player.stop(); mic.stop()
    var delays = [Double](), line = "", missed = 0, odd = 0
    for w in stride(from: 0.3, to: seconds, by: 0.4) {
        guard let x = mic.slice(from: player.start + UInt64(w * 1e9), seconds: 0.65) else { continue }
        let r = Rustle.find(from: Int(w * Sender.rate) % (Rustle.count - 44100), seconds: 0.4, in: x, rate: mic.rate)
        if r.level > 2 * r.noise { delays.append(r.delay); if abs(r.speed - 1) > 0.003 { odd += 1 }; line += String(format: " %.0f", r.delay) } else { missed += 1; line += " -" }
    }
    print(line); print(String(format: "latency %.1f ms (%.1f to %.1f), not heard %d of %d, wrong speed %d", median(delays), delays.min() ?? .nan, delays.max() ?? .nan, missed, missed + delays.count, odd))
}

/// Plays the rustle through the normal output of the Mac. Repeats every 19 s, and so does the search in measureSoak.
final class RustlePlayer {
    private let device = defaultOutput()
    private var proc: AudioDeviceIOProcID?, frame = 0
    private(set) var start: UInt64 = 0
    init(level: Float) throws {
        let rate = audioProperty(device, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, 0.0) ?? 48000, noise = Rustle.samples
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil, { [unowned self] _, _, _, output, time in
            guard let b = UnsafeMutableAudioBufferListPointer(output).first, let p = b.mData?.assumingMemoryBound(to: Float.self) else { return }
            if frame == 0 { start = Clock.nanos(time.pointee.mHostTime) }
            let ch = Int(b.mNumberChannels), n = Int(b.mDataByteSize) / 4 / ch
            for i in 0..<n {
                let q = (Double(frame + i) * Rustle.rate / rate).truncatingRemainder(dividingBy: Double(Rustle.count - 44100)), k = Int(q), f = Float(q - Double(k))
                let v = (noise[k] * (1 - f) + noise[k + 1] * f) * level * min(1, Float(frame + i) / 12000)
                for x in 0..<ch { p[i * ch + x] = v }
            }
            frame += n
        }) == noErr, AudioDeviceStart(device, proc) == noErr else { throw PodError("Sound output did not start") }
    }
    func stop() { AudioDeviceStop(device, proc); if let proc { AudioDeviceDestroyIOProcID(device, proc) } }
}
