import Foundation

/// Control connection to the speaker: pairing and RTSP commands.
final class RTSPClient {
    struct Response { let code: Int; let headers: [String: String]; let body: Data }
    private let tcp: TCPSocket
    private var framing: SecureFraming?
    private var buffer = Data()
    private var cseq = 0
    private let lock = NSLock()
    let sessionID = UInt32.random(in: 100_000...UInt32.max)
    private let dacp = String(format: "%016llX", UInt64.random(in: 1...UInt64.max))
    private let remote = UInt32.random(in: 1...UInt32.max)
    private(set) var secret = Data()
    var localIP: String { tcp.localIP }
    var url: String { "rtsp://\(tcp.localIP)/\(sessionID)" }

    init(host: String, port: UInt16) throws { tcp = try TCPSocket(host: host, port: port) }
    func close() { tcp.close() }

    /// Transient HomeKit pairing without a code: the speaker must accept anyone on this network.
    func pair() throws {
        func post(_ path: String, _ body: Data?) throws -> Response {
            var h = "POST \(path) HTTP/1.1\r\nUser-Agent: AirPlay/1005.13.2\r\nConnection: keep-alive\r\nX-Apple-HKP: 4\r\n"
            h += "Content-Type: application/octet-stream\r\nContent-Length: \(body?.count ?? 0)\r\n\r\n"
            return try exchange(Data(h.utf8) + (body ?? Data()), cseq: nil, timeout: 5)
        }
        let srp = SRPClient()
        _ = try post("/pair-pin-start", nil)
        let r2 = try post("/pair-setup", TLV.encode([(0, Data([0])), (6, Data([1])), (0x13, Data([0x10]))]))
        guard r2.code == 200 else { throw PodError(String(localized: "The speaker refused to pair (\(r2.code)). In the Home app, allow access to anyone on the same network")) }
        let m2 = TLV.decode(r2.body)
        guard m2[7] == nil, let salt = m2[2], let pub = m2[3] else { throw PodError(String(localized: "Pairing failed: error \(Int(m2[7]?.first ?? 0))")) }
        let s = try srp.finish(salt: salt, serverPublic: pub)
        let m4 = TLV.decode(try post("/pair-setup", TLV.encode([(6, Data([3])), (3, srp.publicKey), (4, s.proof)])).body)
        guard m4[7] == nil, m4[4] == s.expected else { throw PodError(String(localized: "Pairing failed: error \(Int(m4[7]?.first ?? 0))")) }
        secret = s.key
        framing = SecureFraming(out: hkdf("Control-Salt", "Control-Write-Encryption-Key", s.key),
                                in: hkdf("Control-Salt", "Control-Read-Encryption-Key", s.key))
    }

    @discardableResult
    func request(_ method: String, _ uri: String? = nil, headers: [(String, String)] = [], type: String? = nil,
                 body: Data? = nil, timeout: Double = 5, check: Bool = true) throws -> Response {
        lock.lock(); defer { lock.unlock() }
        cseq += 1
        var h = "\(method) \(uri ?? url) RTSP/1.0\r\nUser-Agent: AirPlay/1005.13.2\r\nCSeq: \(cseq)\r\n"
        h += "DACP-ID: \(dacp)\r\nActive-Remote: \(remote)\r\nClient-Instance: \(dacp)\r\n"
        for (k, v) in headers { h += "\(k): \(v)\r\n" }
        if let body, let type { h += "Content-Type: \(type)\r\nContent-Length: \(body.count)\r\n" }
        h += "\r\n"
        let r = try exchange(Data(h.utf8) + (body ?? Data()), cseq: cseq, timeout: timeout)
        if check && r.code != 200 { throw PodError(String(localized: "The speaker answered \(r.code) to \(method)")) }
        return r
    }
    func plist(_ method: String, _ dict: [String: Any]) throws -> [String: Any] {
        let d = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        return Self.decode(try request(method, type: "application/x-apple-binary-plist", body: d).body)
    }
    static func decode(_ d: Data) -> [String: Any] {
        (try? PropertyListSerialization.propertyList(from: d, options: [], format: nil)) as? [String: Any] ?? [:]
    }

    private func exchange(_ raw: Data, cseq want: Int?, timeout: Double) throws -> Response {
        try tcp.send(framing?.seal(raw) ?? raw)
        let end = Date().addingTimeInterval(timeout)
        while true {
            while let r = Self.parse(&buffer) {
                if let want, let c = r.headers["cseq"].flatMap({ Int($0) }), c < want { continue }
                return r
            }
            let left = end.timeIntervalSinceNow
            guard left > 0 else { throw PodError(String(localized: "The speaker did not answer in time")) }
            if let chunk = try tcp.receive(timeout: left) { buffer += try framing?.open(chunk) ?? chunk }
        }
    }
    static func parse(_ buf: inout Data) -> Response? {
        guard let sep = buf.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: buf[buf.startIndex..<sep.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        var headers = ["": lines[0]]
        for l in lines.dropFirst() {
            if let c = l.firstIndex(of: ":") { headers[l[..<c].lowercased()] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces) }
        }
        let len = Int(headers["content-length"] ?? "0") ?? 0
        guard buf.endIndex - sep.upperBound >= len else { return nil }
        let body = Data(buf[sep.upperBound..<(sep.upperBound + len)])
        buf = Data(buf[(sep.upperBound + len)...])
        return Response(code: Int(lines[0].split(separator: " ").dropFirst().first ?? "0") ?? 0, headers: headers, body: body)
    }
}
