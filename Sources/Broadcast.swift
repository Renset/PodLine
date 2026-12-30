import Accelerate
import Foundation
import os

/// One timeline for all speakers. Every packet of captured sound is made once, and each speaker gets the same packet for the same moment.
final class Broadcast {
    typealias Fill = (UnsafeMutablePointer<Int16>) -> Void
    private static let kept = 64
    private let origin = Clock.now(), length = Double(Sender.frames) / Sender.rate * 1e9, samples = Sender.frames * 2
    private let fill: Fill
    private var cache: [Int16], next = 0
    private var lock = os_unfair_lock(), loudness: Float = 0
    private var scratch = [Float](repeating: 0, count: Sender.frames * 2)

    init(_ fill: @escaping Fill) { self.fill = fill; cache = [Int16](repeating: 0, count: Self.kept * samples) }

    /// The first packet boundary after the given moment: a speaker that joins later starts there.
    func slot(after t: UInt64) -> UInt64 { origin + UInt64((Double(t - origin) / length).rounded(.up) * length) }

    /// Loudness of the sound now, 0 to 1: rises at once and falls slowly.
    var level: Double {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return Double(max(0, min(1, 1 + 20 * log10(max(loudness, 1e-5)) / 42)))                       // -42 dB and quieter is 0
    }
    /// False only in full silence, -80 dB. A quiet place in a song is still sound.
    var isSounding: Bool { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return loudness > 1e-4 }
    private func measure(_ p: UnsafePointer<Int16>) {
        var rms: Float = 0
        vDSP_vflt16(p, 1, &scratch, 1, vDSP_Length(samples)); vDSP_rmsqv(scratch, 1, &rms, vDSP_Length(samples))
        loudness = max(rms / 32768 * 1.6, loudness * 0.955)
    }

    /// Copies the packet that leaves at the given moment.
    func read(at t: UInt64, _ out: UnsafeMutablePointer<Int16>) {
        let index = Int((Double(t - origin) / length).rounded())
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        let missing = index >= next
        if missing { next = index }                                   // nobody asked for the packets in between
        cache.withUnsafeMutableBufferPointer { c in
            if missing { let packet = c.baseAddress! + (index % Self.kept) * samples; fill(packet); measure(packet); next += 1 }
            if next - index > Self.kept { memset(out, 0, samples * 2) } else { memcpy(out, c.baseAddress! + (index % Self.kept) * samples, samples * 2) }
        }
    }
}
