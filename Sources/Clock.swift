import Darwin
import Foundation

/// Monotonic clock of the Mac and its NTP form (32.32) for AirPlay packets.
enum Clock {
    static let timebase: (n: UInt64, d: UInt64) = {
        var t = mach_timebase_info_data_t(); mach_timebase_info(&t)
        return (UInt64(t.numer), UInt64(t.denom))
    }()
    static func now() -> UInt64 { nanos(mach_absolute_time()) }
    static func nanos(_ ticks: UInt64) -> UInt64 { ticks / timebase.d * timebase.n + ticks % timebase.d * timebase.n / timebase.d }
    static func ticks(_ ns: UInt64) -> UInt64 { ns / timebase.n * timebase.d + ns % timebase.n * timebase.d / timebase.n }

    private static let epoch: (mono: UInt64, unixNs: UInt64) = {
        var ts = timespec(); clock_gettime(CLOCK_REALTIME, &ts)
        return (now(), UInt64(ts.tv_sec) * 1_000_000_000 + UInt64(ts.tv_nsec))
    }()
    static func ntp(_ mono: UInt64) -> UInt64 {
        let t = epoch.unixNs &+ mono &- epoch.mono
        return (t / 1_000_000_000 + 0x83AA_7E80) << 32 | ((t % 1_000_000_000) << 32) / 1_000_000_000
    }
    static func sleepUntil(_ mono: UInt64) { mach_wait_until(ticks(mono)) }

    /// Asks the system for guaranteed time for the audio thread.
    static func makeRealtime(periodMs: Double) {
        func t(_ ms: Double) -> UInt32 { UInt32(ticks(UInt64(ms * 1e6))) }
        var p = thread_time_constraint_policy(period: t(periodMs), computation: t(0.5), constraint: t(2), preemptible: 1)
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &p) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_policy_set(pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
            }
        }
    }
}

func spawn(_ name: String, _ body: @escaping () -> Void) {
    let t = Thread(block: body); t.name = name; t.qualityOfService = .userInteractive; t.start()
}
