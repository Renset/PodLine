import Foundation

/// Runs as root and does one thing: keeps the interfaces that disturb Wi-Fi down while PodLine asks for it.
/// When PodLine quits or crashes, the connection ends, everything is restored and the service exits.
final class Helper: NSObject, NSXPCListenerDelegate, HelperProtocol {
    private let listener = NSXPCListener(machServiceName: HelperInfo.label)
    private let work = DispatchQueue(label: "podline.helper")          // everything happens here, one thing at a time
    private var clients = 0

    func run() -> Never { listener.delegate = self; listener.resume(); dispatchMain() }

    func listener(_ l: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.setCodeSigningRequirement(HelperInfo.requirement(HelperInfo.app))        // a message from any other program closes its connection
        c.exportedInterface = NSXPCInterface(with: HelperProtocol.self); c.exportedObject = self
        c.invalidationHandler = { [self] in work.async { self.clients -= 1; self.finishIfUnused() } }
        work.async { self.clients += 1 }
        c.resume(); return true
    }
    private func finishIfUnused() {
        guard clients == 0 else { return }
        _ = call(wifi_guard_stop)
        work.asyncAfter(deadline: .now() + 20) { if self.clients == 0 { exit(0) } }
    }
    private func call(_ f: (UnsafeMutablePointer<CChar>?, Int) -> Int32) -> String? {
        var text = [CChar](repeating: 0, count: 256)
        return f(&text, text.count) == 0 ? nil : String(cString: text)
    }
    func setWiFiFix(_ on: Bool, reply: @escaping (String?) -> Void) { work.async { reply(self.call(on ? wifi_guard_start : wifi_guard_stop)) } }
    func counters(reply: @escaping ([String: Int]) -> Void) {
        work.async { reply(Dictionary(uniqueKeysWithValues: (0..<wifi_guard_count()).map { (String(cString: wifi_guard_name($0)), Int(wifi_guard_hits($0))) })) }
    }
}
let helper = Helper()          // the listener does not keep its delegate alive
helper.run()
