import Foundation

/// Montgomery arithmetic for an odd modulus. Only SRP-6a needs it.
struct ModArithmetic {
    typealias Limbs = [UInt64]            // least significant first
    let n: Limbs
    let count: Int
    private let n0inv: UInt64             // -n^{-1} mod 2^64
    private let r2: Limbs                 // (2^(64*count))^2 mod n

    init(modulus bytes: Data) {
        let words = (bytes.count + 7) / 8
        n = Self.limbs(bytes, count: words)
        count = words
        var inv: UInt64 = 1
        for _ in 0..<6 { inv = inv &* (2 &- n[0] &* inv) }
        n0inv = 0 &- inv
        var acc = Limbs(repeating: 0, count: words)
        acc[0] = 1
        for _ in 0..<(2 * 64 * words) { acc = Self.doubleMod(acc, n) }
        r2 = acc
    }

    static func limbs(_ bytes: Data, count: Int) -> Limbs {
        var out = Limbs(repeating: 0, count: count)
        for (i, b) in bytes.reversed().enumerated() where i / 8 < count {
            out[i / 8] |= UInt64(b) << UInt64(8 * (i % 8))
        }
        return out
    }

    /// Big-endian, without leading zeros.
    static func minimalBytes(_ v: Limbs) -> Data {
        var out = Data()
        for w in v.reversed() { for s in stride(from: 56, through: 0, by: -8) { out.append(UInt8(truncatingIfNeeded: w >> UInt64(s))) } }
        let lead = out.prefix { $0 == 0 }.count
        return lead == out.count ? Data([0]) : Data(out.dropFirst(lead))
    }

    private static func geq(_ a: Limbs, _ b: Limbs) -> Bool {
        for i in stride(from: a.count - 1, through: 0, by: -1) where a[i] != b[i] { return a[i] > b[i] }
        return true
    }

    private static func subRaw(_ a: Limbs, _ b: Limbs) -> Limbs {
        var out = a, borrow: UInt64 = 0
        for i in 0..<a.count {
            let (d1, o1) = a[i].subtractingReportingOverflow(b[i])
            let (d2, o2) = d1.subtractingReportingOverflow(borrow)
            out[i] = d2
            borrow = (o1 || o2) ? 1 : 0
        }
        return out
    }

    private static func doubleMod(_ a: Limbs, _ n: Limbs) -> Limbs {
        var out = a, carry: UInt64 = 0
        for i in 0..<a.count { let next = a[i] >> 63; out[i] = (a[i] << 1) | carry; carry = next }
        return (carry == 1 || geq(out, n)) ? subRaw(out, n) : out
    }

    private func montMul(_ a: Limbs, _ b: Limbs) -> Limbs {
        var t = Limbs(repeating: 0, count: count + 2)
        for i in 0..<count {
            var carry: UInt64 = 0
            for j in 0..<count {
                let p = a[j].multipliedFullWidth(by: b[i])
                let (s1, o1) = p.low.addingReportingOverflow(t[j])
                let (s2, o2) = s1.addingReportingOverflow(carry)
                t[j] = s2
                carry = p.high &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
            let (s, o) = t[count].addingReportingOverflow(carry)
            t[count] = s
            t[count + 1] = o ? 1 : 0
            let m = t[0] &* n0inv
            let p0 = m.multipliedFullWidth(by: n[0])
            carry = p0.high &+ (p0.low.addingReportingOverflow(t[0]).overflow ? 1 : 0)
            for j in 1..<count {
                let p = m.multipliedFullWidth(by: n[j])
                let (s1, o1) = p.low.addingReportingOverflow(t[j])
                let (s2, o2) = s1.addingReportingOverflow(carry)
                t[j - 1] = s2
                carry = p.high &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
            let (e, oe) = t[count].addingReportingOverflow(carry)
            t[count - 1] = e
            t[count] = t[count + 1] &+ (oe ? 1 : 0)
        }
        let low = Limbs(t[0..<count])
        return (t[count] != 0 || Self.geq(low, n)) ? Self.subRaw(low, n) : low
    }

    func value(_ bytes: Data) -> Limbs {                       // bytes < 2^(64*count)
        let v = Self.limbs(bytes, count: count)
        return Self.geq(v, n) ? Self.subRaw(v, n) : v
    }

    func mul(_ a: Limbs, _ b: Limbs) -> Limbs { montMul(montMul(a, b), r2) }

    func sub(_ a: Limbs, _ b: Limbs) -> Limbs {
        if Self.geq(a, b) { return Self.subRaw(a, b) }
        return Self.subRaw(n, Self.subRaw(b, a))
    }

    func pow(_ base: Limbs, _ exponent: Data) -> Limbs {
        var one = Limbs(repeating: 0, count: count); one[0] = 1
        var acc = montMul(one, r2)
        let b = montMul(base, r2)
        for byte in exponent {
            for bit in stride(from: 7, through: 0, by: -1) {
                acc = montMul(acc, acc)
                if (byte >> UInt8(bit)) & 1 == 1 { acc = montMul(acc, b) }
            }
        }
        return montMul(acc, one)
    }
}
