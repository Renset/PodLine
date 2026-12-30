import Darwin
import Foundation

private func lastError() -> String { String(cString: strerror(errno)) }

func resolveIPv4(_ host: String, port: UInt16) throws -> sockaddr_in {
    var hints = addrinfo(); hints.ai_family = AF_INET; hints.ai_socktype = SOCK_STREAM
    var res: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, String(port), &hints, &res) == 0, let r = res else { throw PodError(String(localized: "Could not find the address of \(host)")) }
    defer { freeaddrinfo(res) }
    return r.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
}

func withSockaddr<R>(_ a: sockaddr_in, _ body: (UnsafePointer<sockaddr>, socklen_t) -> R) -> R {
    var a = a
    return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
}

/// macOS answers EHOSTUNREACH at once when an app has no access to the local network. A speaker that is off just doesn't answer.
/// After switching between users macOS sometimes keeps the block although the settings show the access as allowed.
func connectError(_ code: Int32) -> PodError {
    switch code {
    case EHOSTUNREACH: PodError(String(localized: "macOS seems to block the local network. Under Local Network, turn PodLine off and on"), isBlocked: true)
    case 0: PodError(String(localized: "Can't reach the speaker: \(String(localized: "no answer"))"))
    default: PodError(String(localized: "Can't reach the speaker: \(String(cString: strerror(code)))"))
    }
}

final class TCPSocket {
    private let fd: Int32
    private let lock = NSLock()
    private var closed = false
    let localIP: String

    init(host: String, port: UInt16) throws {
        let addr = try resolveIPv4(host, port: port)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        self.fd = fd
        guard fd >= 0 else { throw PodError(String(localized: "Network error: \(lastError())")) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, 4)
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, 4)
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        if withSockaddr(addr, { Darwin.connect(fd, $0, $1) }) != 0 {
            guard errno == EINPROGRESS else { let e = errno; Darwin.close(fd); throw connectError(e) }
            var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            var err: Int32 = 0; var len = socklen_t(4)
            guard poll(&p, 1, 5000) > 0, getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len) == 0, err == 0 else {
                Darwin.close(fd); throw connectError(err)
            }
        }
        _ = fcntl(fd, F_SETFL, flags)
        var me = sockaddr_in(); var l = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &me) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &l) } }
        localIP = String(cString: inet_ntoa(me.sin_addr))
    }
    func send(_ d: Data) throws {
        try d.withUnsafeBytes { b in
            var off = 0
            while off < b.count {
                let n = Darwin.send(fd, b.baseAddress! + off, b.count - off, 0)
                if n <= 0 { if errno == EINTR { continue }; throw PodError(String(localized: "Connection lost: \(lastError())")) }
                off += n
            }
        }
    }
    /// nil: timed out.
    func receive(timeout: Double) throws -> Data? {
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let r = poll(&p, 1, Int32(timeout * 1000))
        if r == 0 || (r < 0 && errno == EINTR) { return nil }
        var buf = [UInt8](repeating: 0, count: 16384)
        let n = recv(fd, &buf, buf.count, 0)
        guard n > 0 else { throw PodError(String(localized: "The speaker closed the connection")) }
        return Data(buf[0..<n])
    }
    deinit { close() }
    func close() { lock.withLock { if !closed { closed = true; shutdown(fd, SHUT_RDWR); Darwin.close(fd) } } }
}

final class UDPSocket {
    private let fd: Int32
    private let lock = NSLock()
    private var closed = false
    let port: UInt16

    /// Port 0 means any free port. macOS lets a normal user take ports 319 and 320 when listening on all addresses.
    init(port want: UInt16 = 0) throws {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        self.fd = fd
        guard fd >= 0 else { throw PodError(String(localized: "Network error: \(lastError())")) }
        var size: Int32 = 262_144, service = Int32(NET_SERVICE_TYPE_VO)
        setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, 4)
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, 4)
        setsockopt(fd, SOL_SOCKET, SO_NET_SERVICE_TYPE, &service, 4)
        var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = want.bigEndian
        guard withSockaddr(a, { Darwin.bind(fd, $0, $1) }) == 0 else { let e = lastError(); Darwin.close(fd); throw PodError(String(localized: "Network error: \(e)")) }
        var me = sockaddr_in(); var l = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &me) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &l) } }
        port = UInt16(bigEndian: me.sin_port)
    }
    /// Wi-Fi traffic priority: VO is voice, AV is video, BE is normal.
    func setPriority(_ name: String) {
        var v = Int32(name == "AV" ? NET_SERVICE_TYPE_AV : name == "BE" ? NET_SERVICE_TYPE_BE : NET_SERVICE_TYPE_VO)
        setsockopt(fd, SOL_SOCKET, SO_NET_SERVICE_TYPE, &v, 4)
    }
    @discardableResult
    func send(_ d: Data, to a: sockaddr_in) -> Bool {
        d.withUnsafeBytes { b in withSockaddr(a) { sendto(fd, b.baseAddress, b.count, 0, $0, $1) } } == d.count
    }
    func receive(timeoutMs: Int32) -> (Data, sockaddr_in)? {
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&p, 1, timeoutMs) > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: 2048)
        var from = sockaddr_in(); var l = socklen_t(MemoryLayout<sockaddr_in>.size)
        let n = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &l) } }
        return n > 0 ? (Data(buf[0..<n]), from) : nil
    }
    deinit { close() }
    func close() { lock.withLock { if !closed { closed = true; Darwin.close(fd) } } }
}
