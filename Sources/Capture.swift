import CoreAudio
import Foundation
import os

let systemObject = AudioObjectID(kAudioObjectSystemObject)
func defaultOutput() -> AudioObjectID {
    audioProperty(systemObject, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, AudioObjectID(0)) ?? 0
}

/// Takes all sound of the Mac (process tap). The Mac speakers stay silent while it runs.
/// Returns packets of the requested rate and length: resamples the sound and smoothly follows clock drift.
final class SystemAudio {
    private var tap = AudioObjectID(0), aggregate = AudioObjectID(0), proc: AudioDeviceIOProcID?
    private(set) var rate = 48000.0
    private(set) var ioFrames = 0
    let outputDevice: AudioObjectID
    private let outRate: Double, outFrames: Int

    // Ring buffer: the CoreAudio thread writes, the sending thread reads.
    private static let size = 1 << 16
    private var ring = [Float](repeating: 0, count: SystemAudio.size * 2)
    private var written = 0, readPos = 0.0, primed = false, smooth = 0.0
    private var lock = os_unfair_lock()
    private(set) var underruns = 0, callbacks = 0
    private(set) var peak: Float = 0

    // Filter table: sinc with a Kaiser window.
    private static let phases = 256
    private var half = 16
    private var kernel = [Float]()

    init(outRate: Double = Sender.rate, outFrames: Int = Sender.frames) throws {
        self.outRate = outRate; self.outFrames = outFrames
        outputDevice = defaultOutput()
        guard let uid = audioString(outputDevice, kAudioDevicePropertyDeviceUID) else { throw PodError(String(localized: "No output device")) }
        let d = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        d.name = "PodLine"; d.isPrivate = true; d.muteBehavior = .mutedWhenTapped
        var err = AudioHardwareCreateProcessTap(d, &tap)
        guard err == noErr else { throw PodError(String(localized: "macOS didn't allow capturing sound (\(Int(err)))")) }
        if let f = audioProperty(tap, kAudioTapPropertyFormat, kAudioObjectPropertyScopeGlobal, AudioStreamBasicDescription()) { rate = f.mSampleRate }
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "PodLine", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: uid, kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: d.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        err = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &aggregate)
        guard err == noErr else { close(); throw PodError(String(localized: "Could not create the capture device (\(Int(err)))")) }
        rate = audioProperty(aggregate, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, 0.0) ?? rate
        setBuffer(frames: UInt32(rate / 375))                      // about 2.7 ms
        buildKernel()
        err = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { [unowned self] _, input, _, output, _ in
            for b in UnsafeMutableAudioBufferListPointer(output) { if let p = b.mData { memset(p, 0, Int(b.mDataByteSize)) } }
            // The captured sound is the last input stream; inputs of the device itself may come before it.
            guard let b = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)).last, let p = b.mData?.assumingMemoryBound(to: Float.self) else { return }
            push(p, channels: max(1, Int(b.mNumberChannels)), frames: Int(b.mDataByteSize) / 4 / max(1, Int(b.mNumberChannels)))
        }
        guard err == noErr, AudioDeviceStart(aggregate, proc) == noErr else { close(); throw PodError(String(localized: "Sound capture did not start (\(Int(err)))")) }
    }

    private func setBuffer(frames: UInt32) {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var n = frames
        AudioObjectSetPropertyData(aggregate, &a, 0, nil, 4, &n)
        ioFrames = Int(audioProperty(aggregate, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, UInt32(0)) ?? n)
    }

    private func buildKernel() {
        let cut = min(1, outRate / rate) * 0.95
        half = Int((16 / min(1, outRate / rate)).rounded(.up))
        func i0(_ x: Double) -> Double { var s = 1.0, t = 1.0; for k in 1..<30 { t *= (x / 2 / Double(k)) * (x / 2 / Double(k)); s += t }; return s }
        kernel = [Float](repeating: 0, count: (Self.phases + 1) * 2 * half)
        for p in 0...Self.phases {
            for k in 0..<(2 * half) {
                let x = Double(k - half + 1) - Double(p) / Double(Self.phases)
                let w = abs(x) < Double(half) ? i0(8 * (1 - (x / Double(half)) * (x / Double(half))).squareRoot()) / i0(8) : 0
                kernel[p * 2 * half + k] = Float(w * (x == 0 ? cut : sin(.pi * cut * x) / (.pi * x)))
            }
        }
    }

    private func push(_ p: UnsafePointer<Float>, channels: Int, frames: Int) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        for i in 0..<frames {
            let l = p[i * channels], r = channels > 1 ? p[i * channels + 1] : l
            let at = ((written + i) & (Self.size - 1)) * 2
            ring[at] = l; ring[at + 1] = r
            peak = max(peak, abs(l), abs(r))
        }
        written += frames; callbacks += 1
    }

    /// Reserve left after reading a packet: one CoreAudio buffer and a couple of milliseconds for jitter.
    private var target: Double { Double(ioFrames) + rate * 0.002 + Double(half) }

    /// Writes one packet of stereo sound, -1 to 1.
    func read(_ out: UnsafeMutablePointer<Float>) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        let nominal = rate / outRate, need = Double(outFrames) * nominal
        if !primed {
            guard Double(written) > need + target else { silence(out); return }
            readPos = Double(written) - need - target; smooth = target; primed = true
        }
        let left = Double(written) - readPos - need
        smooth += 0.02 * (left - smooth)
        if left < Double(half) || left > target + rate * 0.06 {      // ran out of sound or fell behind: start over
            if written > 0 { underruns += 1 }
            primed = false; silence(out); return
        }
        let step = nominal * (1 + max(-0.002, min(0.002, (smooth - target) / rate * 0.5)))
        ring.withUnsafeBufferPointer { ring in kernel.withUnsafeBufferPointer { kernel in
            for i in 0..<outFrames {
                let base = Int(readPos), f = (readPos - Double(base)) * Double(Self.phases), p = Int(f), mix = Float(f - Double(p))
                let a = p * 2 * half, b = a + 2 * half
                var l: Float = 0, r: Float = 0
                for k in 0..<(2 * half) {
                    let c = kernel[a + k] + mix * (kernel[b + k] - kernel[a + k])
                    let at = ((base + k - half + 1) & (Self.size - 1)) * 2
                    l += c * ring[at]; r += c * ring[at + 1]
                }
                out[2 * i] = max(-1, min(1, l)); out[2 * i + 1] = max(-1, min(1, r))
                readPos += step
            }
        } }
    }
    private func silence(_ out: UnsafeMutablePointer<Float>) { memset(out, 0, outFrames * 8) }

    private var scratch = [Float]()
    /// The same as 16-bit samples.
    func read(_ out: UnsafeMutablePointer<Int16>) {
        if scratch.isEmpty { scratch = [Float](repeating: 0, count: outFrames * 2) }
        scratch.withUnsafeMutableBufferPointer { read($0.baseAddress!) }
        for i in 0..<(outFrames * 2) { out[i] = Int16((scratch[i] * 32767).rounded()) }
    }

    func close() {
        if aggregate != 0 {
            if let proc { AudioDeviceStop(aggregate, proc); AudioDeviceDestroyIOProcID(aggregate, proc) }
            AudioHardwareDestroyAggregateDevice(aggregate); aggregate = 0
        }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
    deinit { close() }
}
