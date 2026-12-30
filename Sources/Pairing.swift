import CryptoKit
import Foundation

struct PodError: LocalizedError {
    let message: String
    var isBlocked = false                                // macOS keeps the app out of the local network
    init(_ m: String, isBlocked: Bool = false) { message = m; self.isBlocked = isBlocked }
    var errorDescription: String? { message }
}

func randomBytes(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8.random(in: 0...255) }) }
func sha512(_ d: Data) -> Data { Data(SHA512.hash(data: d)) }
func hkdf(_ salt: String, _ info: String, _ secret: Data) -> Data {
    HKDF<SHA512>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Data(salt.utf8),
                           info: Data(info.utf8), outputByteCount: 32).withUnsafeBytes { Data($0) }
}

/// SRP-6a client (3072-bit group from RFC 5054, SHA-512) with Apple's specifics:
/// the key and the proofs use numbers without leading zeros, k and u use numbers padded to 384 bytes.
struct SRPClient {
    static let nBytes = Data(hex: """
        ffffffffffffffffc90fdaa22168c234c4c6628b80dc1cd129024e088a67cc74020bbea63b139b22514a08798e3404dd\
        ef9519b3cd3a431b302b0a6df25f14374fe1356d6d51c245e485b576625e7ec6f44c42e9a637ed6b0bff5cb6f406b7ed\
        ee386bfb5a899fa5ae9f24117c4b1fe649286651ece45b3dc2007cb8a163bf0598da48361c55d39a69163fa8fd24cf5f\
        83655d23dca3ad961c62f356208552bb9ed529077096966d670c354e4abc9804f1746c08ca18217c32905e462e36ce3b\
        e39e772c180e86039b2783a2ec07a28fb5c55df06f4c52c9de2bcbf6955817183995497cea956ae515d2261898fa0510\
        15728e5a8aaac42dad33170d04507a33a85521abdf1cba64ecfb850458dbef0a8aea71575d060c7db3970f85a6e1e4c7\
        abf5ae8cdb0933d71e8c94e04a25619dcee3d2261ad2ee6bf12ffa06d98a0864d87602733ec86a64521f2b18177b200c\
        bbe117577a615d6c770988c0bad946e208e24fa074e5ab3143db5bfce0fd108e4b82d120a93ad2caffffffffffffffff
        """)
    let field = ModArithmetic(modulus: SRPClient.nBytes)
    let secret = randomBytes(32)
    let a: ModArithmetic.Limbs
    var publicKey: Data { ModArithmetic.minimalBytes(a) }

    init() { a = field.pow(field.value(Data([5])), secret) }

    private static func pad(_ d: Data) -> Data { Data(repeating: 0, count: max(0, 384 - d.count)) + d }

    func finish(salt: Data, serverPublic: Data, user: String = "Pair-Setup", pin: String = "3939") throws -> (key: Data, proof: Data, expected: Data) {
        let b = field.value(serverPublic)
        guard b.contains(where: { $0 != 0 }) else { throw PodError(String(localized: "The speaker sent a wrong key")) }
        let aMin = publicKey, bMin = ModArithmetic.minimalBytes(b)
        let k = sha512(Self.nBytes + Self.pad(Data([5])))
        let u = sha512(Self.pad(aMin) + Self.pad(bMin))
        let x = sha512(salt + sha512(Data("\(user):\(pin)".utf8)))
        let v = field.pow(field.value(Data([5])), x)
        let base = field.sub(b, field.mul(field.value(k), v))
        let s = field.mul(field.pow(base, secret), field.pow(field.pow(base, u), x))
        let key = sha512(ModArithmetic.minimalBytes(s))
        let group = Data(zip(sha512(Self.nBytes), sha512(Data([5]))).map { $0 ^ $1 })
        let proof = sha512(group + sha512(Data(user.utf8)) + salt + aMin + bMin + key)
        return (key, proof, sha512(aMin + proof + key))
    }
}

enum TLV {
    static func encode(_ items: [(UInt8, Data)]) -> Data {
        var out = Data()
        for (tag, value) in items {
            var rest = value
            repeat {
                let part = rest.prefix(255)
                out.append(tag); out.append(UInt8(part.count)); out.append(part)
                rest = Data(rest.dropFirst(part.count))
            } while !rest.isEmpty
        }
        return out
    }
    static func decode(_ d: Data) -> [UInt8: Data] {
        let b = [UInt8](d); var out: [UInt8: Data] = [:]; var i = 0
        while i + 2 <= b.count, i + 2 + Int(b[i + 1]) <= b.count {
            out[b[i], default: Data()].append(contentsOf: b[(i + 2)..<(i + 2 + Int(b[i + 1]))])
            i += 2 + Int(b[i + 1])
        }
        return out
    }
}

/// Encrypted HomeKit TCP channel: frames of up to 1024 bytes, the 2-byte length is authenticated.
final class SecureFraming {
    private let outKey: SymmetricKey, inKey: SymmetricKey
    private var outCount: UInt64 = 0, inCount: UInt64 = 0
    private var pending = [UInt8]()
    init(out: Data, in inK: Data) { outKey = SymmetricKey(data: out); inKey = SymmetricKey(data: inK) }

    static func nonce(_ c: UInt64) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(repeating: 0, count: 4) + withUnsafeBytes(of: c.littleEndian) { Data($0) })
    }
    func seal(_ plain: Data) throws -> Data {
        var out = Data(), rest = plain
        while !rest.isEmpty {
            let part = Data(rest.prefix(1024)); rest = Data(rest.dropFirst(part.count))
            let len = withUnsafeBytes(of: UInt16(part.count).littleEndian) { Data($0) }
            let box = try ChaChaPoly.seal(part, using: outKey, nonce: Self.nonce(outCount), authenticating: len)
            outCount += 1
            out += len + box.ciphertext + box.tag
        }
        return out
    }
    func open(_ chunk: Data) throws -> Data {
        pending += chunk
        var plain = Data()
        while pending.count >= 2 {
            let len = Int(pending[0]) | Int(pending[1]) << 8
            guard pending.count >= len + 18 else { break }
            let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(inCount), ciphertext: pending[2..<(2 + len)], tag: pending[(2 + len)..<(18 + len)])
            plain += try ChaChaPoly.open(box, using: inKey, authenticating: pending[0..<2])
            inCount += 1
            pending.removeFirst(len + 18)
        }
        return plain
    }
}

extension Data {
    init(hex: String) {
        let c = hex.filter { $0.isHexDigit }.map { UInt8($0.hexDigitValue!) }
        self.init(stride(from: 0, to: c.count - 1, by: 2).map { c[$0] << 4 | c[$0 + 1] })
    }
    mutating func be<T: FixedWidthInteger>(_ v: T) { Swift.withUnsafeBytes(of: v.bigEndian) { append(contentsOf: $0) } }
}
