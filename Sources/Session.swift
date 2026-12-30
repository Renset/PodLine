import Foundation

struct SenderStats {
    var packets = 0, resendRequests = 0, resent = 0, missed = 0, timing = 0, lateSends = 0, sendErrors = 0
    var worstLateMs = 0.0
}

/// What every kind of stream needs: pairing, events, volume and keep-alive.
class AirPlaySession {
    let rtsp: RTSPClient, host: String
    let lock = NSLock()
    /// One sender for all speakers. The halves of a stereo pair must not take PodLine for two devices that compete for them.
    static let me = "02:" + (0..<5).map { _ in String(format: "%02X", UInt8.random(in: 0...255)) }.joined(separator: ":"), myID = UUID().uuidString
    var _stats = SenderStats()
    private var alive = true
    private var event: TCPSocket?
    private(set) var info: [String: Any] = [:]
    var onLog: (String) -> Void = { _ in }
    var onFailure: (Error) -> Void = { _ in }
    /// Messages from the speaker: touches on its top and changes of its volume.
    var onEvent: ([String: Any]) -> Void = { _ in }

    var stats: SenderStats { lock.withLock { _stats } }
    var isAlive: Bool { lock.withLock { alive } }

    init(host: String, port: UInt16) throws {
        self.host = host
        rtsp = try RTSPClient(host: host, port: port)
        do {
            try rtsp.pair()
            info = RTSPClient.decode(try rtsp.request("GET", "/info", check: false).body)
        } catch { rtsp.close(); throw error }
    }

    /// First SETUP: tells the speaker who we are and which clock we use.
    func openSession(_ timing: [String: Any]) throws {
        let r = try rtsp.plist("SETUP", [
            "deviceID": Self.me, "macAddress": Self.me, "sessionUUID": UUID().uuidString,
            "isMultiSelectAirPlay": true, "groupContainsGroupLeader": false, "senderSupportsRelay": true,
            "model": "Mac15,6", "name": "PodLine", "osName": "macOS", "osVersion": "27.3", "osBuildVersion": "26C91",
            "sourceVersion": "1005.13.2", "statsCollectionEnabled": false,
        ].merging(timing) { $1 })
        if let p = (r["eventPort"] as? NSNumber)?.uint16Value, p > 0, let s = try? TCPSocket(host: host, port: p) {
            event = s
            spawn("podline.event") { [weak self] in self?.eventLoop(s) }
        }
    }
    func keepAlive() { spawn("podline.feedback") { [weak self] in self?.feedbackLoop() } }

    func setVolume(_ db: Double) {
        _ = try? rtsp.request("SET_PARAMETER", type: "text/parameters", body: Data(String(format: "volume: %.2f", db).utf8), check: false)
    }

    func closeSockets() {}
    func stop() {
        let was = lock.withLock { let w = alive; alive = false; return w }
        guard was else { return }
        _ = try? rtsp.request("TEARDOWN", timeout: 1, check: false)
        event?.close(); rtsp.close(); closeSockets()
    }
    func fail(_ e: Error) {
        guard isAlive else { return }
        stop(); onFailure(e)
    }

    private func feedbackLoop() {
        while isAlive {
            Thread.sleep(forTimeInterval: 2)
            guard isAlive else { return }
            do { try rtsp.request("POST", "/feedback", timeout: 6, check: false) } catch { onLog("feedback failed"); fail(error); return }
        }
    }

    private func eventLoop(_ s: TCPSocket) {
        let f = SecureFraming(out: hkdf("Events-Salt", "Events-Read-Encryption-Key", rtsp.secret),
                              in: hkdf("Events-Salt", "Events-Write-Encryption-Key", rtsp.secret))
        var buf = Data()
        while isAlive {
            do {
                guard let chunk = try s.receive(timeout: 1) else { continue }
                buf += try f.open(chunk)
                while let r = RTSPClient.parse(&buf) {
                    let message = RTSPClient.decode(r.body)
                    let c = r.headers["cseq"].map { "CSeq: \($0)\r\n" } ?? ""
                    try s.send(f.seal(Data("RTSP/1.0 200 OK\r\nContent-Length: 0\r\n\(c)\r\n".utf8)))
                    onEvent(message)
                }
            } catch { onLog("event channel failed"); fail(error); return }
        }
    }
}
