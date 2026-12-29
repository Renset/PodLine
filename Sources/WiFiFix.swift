import AppKit
import Security
import ServiceManagement

/// The "Fix macOS Wi-Fi" switch: keeps the interfaces of AirDrop and other nearby services down, so Wi-Fi never leaves its channel.
/// Works through a small helper service. It is active only while PodLine is running.
@MainActor final class WiFiFix: ObservableObject {
    @Published private(set) var isOn = false
    @Published private(set) var isChanging = false
    @Published private(set) var error: String?
    private var connection: NSXPCConnection?
    private let defaults = UserDefaults.standard
    private static let installed = URL(fileURLWithPath: "/Library/PrivilegedHelperTools/" + HelperInfo.label)
    private static let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchServices/" + HelperInfo.label)

    /// Turns the switch on again after a restart, but never asks for a password by itself.
    func restore() {
        guard defaults.bool(forKey: "wifiFix"), Self.isInstalled else { return }
        Task { await set(true) }
    }

    func toggle(_ on: Bool) {
        guard !isChanging, !on || isWarningAccepted() else { return }
        defaults.set(on, forKey: "wifiFix")
        Task { await set(on) }
    }

    private func set(_ on: Bool) async {
        isChanging = true; error = nil
        defer { isChanging = false }
        do {
            if on, !Self.isInstalled { try await Task.detached { try Self.install() }.value }
            if let problem = try await call(on) { throw PodError(problem) }
            isOn = on
            if !on { connection?.invalidate(); connection = nil }
        } catch is CancellationError {
            defaults.set(false, forKey: "wifiFix")
        } catch {
            isOn = false; defaults.set(false, forKey: "wifiFix"); self.error = error.localizedDescription
        }
    }

    private func call(_ on: Bool) async throws -> String? {
        if !on, connection == nil { return nil }
        let c = connection ?? open()
        return try await withCheckedThrowingContinuation { done in
            let p = c.remoteObjectProxyWithErrorHandler { done.resume(throwing: $0) } as! HelperProtocol
            p.setWiFiFix(on) { done.resume(returning: $0) }
        }
    }

    private func open() -> NSXPCConnection {
        let c = NSXPCConnection(machServiceName: HelperInfo.label, options: .privileged)
        c.setCodeSigningRequirement(HelperInfo.requirement(HelperInfo.label))
        c.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        let lost: @Sendable () -> Void = { [weak self, key = ObjectIdentifier(c)] in
            Task { @MainActor in if let self, let now = self.connection, ObjectIdentifier(now) == key { self.connection = nil; self.isOn = false } }
        }
        c.invalidationHandler = lost; c.interruptionHandler = lost
        c.resume(); connection = c; return c
    }

    /// The installed helper is current if it is ours and has the same version. A new version asks for the password again,
    /// so the version in Helper/Info.plist changes only together with the helper.
    private static var isInstalled: Bool {
        func version(_ u: URL) -> String? { (CFBundleCopyInfoDictionaryForURL(u as CFURL) as? [String: Any])?["CFBundleVersion"] as? String }
        guard let have = version(installed), have == version(bundled) else { return false }
        var code: SecStaticCode?, rule: SecRequirement?
        return SecStaticCodeCreateWithPath(installed as CFURL, [], &code) == errSecSuccess && SecRequirementCreateWithString(HelperInfo.requirement(HelperInfo.label) as CFString, [], &rule) == errSecSuccess
            && SecStaticCodeCheckValidity(code!, [], rule) == errSecSuccess
    }

    /// macOS shows its own password window here. PodLine never sees the password.
    private nonisolated static func install() throws {
        var auth: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &auth) == errAuthorizationSuccess, let auth else { throw PodError(String(localized: "macOS did not allow installing the helper")) }
        defer { AuthorizationFree(auth, []) }
        let status = kSMRightBlessPrivilegedHelper.withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { i in
                var rights = AuthorizationRights(count: 1, items: i)
                return AuthorizationCopyRights(auth, &rights, nil, [.interactionAllowed, .extendRights, .preAuthorize], nil)
            }
        }
        if status == errAuthorizationCanceled { throw CancellationError() }
        guard status == errAuthorizationSuccess else { throw PodError(String(localized: "macOS did not allow installing the helper")) }
        var e: Unmanaged<CFError>?
        guard SMJobBless(kSMDomainSystemLaunchd, HelperInfo.label as CFString, auth, &e) else {
            throw e?.takeRetainedValue() ?? PodError(String(localized: "macOS did not allow installing the helper"))
        }
    }

    private func isWarningAccepted() -> Bool {
        if defaults.bool(forKey: "wifiFixAccepted") { return true }
        let a = NSAlert()
        a.messageText = String(localized: "Turn off AirDrop and similar services?")
        a.informativeText = String(localized: "They make Wi-Fi leave its channel for a moment, and the sound breaks. While the switch is on, AirDrop, Handoff, unlocking with Apple Watch and the search for AirPlay devices may not work. Everything comes back when you turn it off or quit PodLine.\n\nThe first time, macOS asks for your password to install a small helper.")
        a.addButton(withTitle: String(localized: "Turn On")); a.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return false }
        defaults.set(true, forKey: "wifiFixAccepted"); return true
    }

    #if LAB
    init(demo: Bool) { isOn = demo }
    #endif
    init() {}
}
