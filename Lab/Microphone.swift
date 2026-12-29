import AVFoundation
import CoreAudio
import Foundation

func requestMicrophone() -> Bool {
    let done = DispatchSemaphore(value: 0); var ok = false
    AVCaptureDevice.requestAccess(for: .audio) { ok = $0; done.signal() }
    done.wait()
    return ok
}

/// Records the first microphone channel to memory with the exact time of every sample.
final class Microphone {
    let device: AudioObjectID, rate: Double, name: String
    private var proc: AudioDeviceIOProcID?
    private var samples = [Float](), marks = [(index: Int, time: UInt64)]()
    private let lock = NSLock()

    init(nameContains: String? = nil) throws {
        let sys = AudioObjectID(kAudioObjectSystemObject)
        var pick = audioProperty(sys, kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, AudioObjectID(0)) ?? 0
        if let want = nameContains, let d = audioObjects(sys, kAudioHardwarePropertyDevices).first(where: {
            !audioObjects($0, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).isEmpty && (audioString($0, kAudioObjectPropertyName) ?? "").contains(want)
        }) { pick = d }
        device = pick
        name = audioString(pick, kAudioObjectPropertyName) ?? "?"
        rate = audioProperty(pick, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, 0.0) ?? 48000
        samples.reserveCapacity(Int(rate) * 180)
        let err = AudioDeviceCreateIOProcIDWithBlock(&proc, pick, nil) { [unowned self] _, input, time, _, _ in
            let b = input.pointee.mBuffers
            guard let p = b.mData?.assumingMemoryBound(to: Float.self), b.mNumberChannels > 0 else { return }
            let ch = Int(b.mNumberChannels), n = Int(b.mDataByteSize) / 4 / ch
            lock.withLock {
                marks.append((samples.count, Clock.nanos(time.pointee.mHostTime)))
                for i in 0..<n { samples.append(p[i * ch]) }
            }
        }
        guard err == noErr, AudioDeviceStart(pick, proc) == noErr else { throw PodError("The microphone is not available (\(err))") }
    }
    func stop() { AudioDeviceStop(device, proc); if let proc { AudioDeviceDestroyIOProcID(device, proc) } }

    /// The piece of the recording that starts at the given moment.
    func slice(from: UInt64, seconds: Double) -> [Float]? {
        lock.withLock {
            let lat = UInt64(deviceLatencyFrames(device, kAudioObjectPropertyScopeInput) / rate * 1e9)
            guard let m = marks.last(where: { $0.time <= from + lat }) else { return nil }
            let i = m.index + Int(Double(from + lat - m.time) / 1e9 * rate), n = Int(seconds * rate)
            return i >= 0 && i + n <= samples.count ? Array(samples[i..<(i + n)]) : nil
        }
    }
    var peak: Float { lock.withLock { samples.lazy.map(abs).max() ?? 0 } }
}
