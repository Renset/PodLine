import AppKit
import Security

/// Looks for a new release on GitHub. Installs it on click, and only if it is signed by the same developer.
@MainActor final class Updater: ObservableObject {
    enum State: Equatable { case idle, checking, upToDate, available(String), installing, failed(String) }
    private struct Release: Decodable {
        struct Asset: Decodable { let name: String, browser_download_url: URL }
        let tag_name: String, assets: [Asset]
    }
    @Published private(set) var state = State.idle
    private var package: URL?
    static var relaunchArgument = ""
    static let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    private static var feed: URL {
        #if LAB
        if let f = ProcessInfo.processInfo.environment["PODLINE_FEED"], let u = URL(string: f) { return u }
        #endif
        return URL(string: "https://api.github.com/repos/Renset/PodLine/releases/latest")!
    }

    /// Checks at launch and then once a day.
    func start() {
        Task { while !Task.isCancelled { await check(byUser: false); try? await Task.sleep(for: .seconds(86_400)) } }
    }

    func check(byUser: Bool) async {
        if state == .checking || state == .installing { return }
        if byUser { state = .checking }
        do {
            var r = URLRequest(url: Self.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            r.setValue("PodLine/" + Self.current, forHTTPHeaderField: "User-Agent"); r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: r)
            if (response as? HTTPURLResponse)?.statusCode == 404 { state = byUser ? .upToDate : .idle; return }      // no releases yet
            if let code = (response as? HTTPURLResponse)?.statusCode, code != 200 { throw PodError(String(localized: "GitHub answered \(code)")) }
            let latest = try JSONDecoder().decode(Release.self, from: data)
            let version = latest.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "v"))
            if Self.isNewer(version, than: Self.current), let a = latest.assets.first(where: { $0.name == "PodLine-\(version).zip" }) {
                package = a.browser_download_url; state = .available(version)
            } else { state = byUser ? .upToDate : .idle }
        } catch { if byUser { state = .failed(error.localizedDescription) } }
    }

    static func isNewer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

    func install(resume: Bool) async {
        guard case .available(let version) = state, let package else { return }
        state = .installing
        do {
            let (zip, _) = try await URLSession.shared.download(from: package)
            let app = Bundle.main.bundleURL
            let fresh = try await Task.detached { try Self.unpack(zip, version: version, near: app) }.value
            do { _ = try FileManager.default.replaceItemAt(app, withItemAt: fresh) } catch { throw PodError(String(localized: "Could not replace the app. Move PodLine to the Applications folder and try again")) }
            // Waits until this copy has quit, then opens the new one.
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; if [ -n \"$3\" ]; then open \"$2\" --args \"$3\"; else open \"$2\"; fi", "sh", "\(ProcessInfo.processInfo.processIdentifier)", app.path, resume ? "--on" : Self.relaunchArgument]
            try p.run()
            NSApp.terminate(nil)
        } catch { state = .failed(error.localizedDescription) }
    }

    /// Unpacks the archive and checks the signature, the team and the version of the app inside.
    private nonisolated static func unpack(_ zip: URL, version: String, near app: URL) throws -> URL {
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-xk", zip.path, folder.path]
        try p.run(); p.waitUntilExit()
        let fresh = folder.appendingPathComponent("PodLine.app")
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: fresh.path) else { throw PodError(String(localized: "The update archive is damaged")) }
        var code: SecStaticCode?, rule: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(fresh as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(HelperInfo.requirement(HelperInfo.app) as CFString, [], &rule) == errSecSuccess,
              SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess,
              Bundle(url: fresh)?.infoDictionary?["CFBundleShortVersionString"] as? String == version
        else { throw PodError(String(localized: "The update is not signed by the PodLine developer")) }
        return fresh
    }

    #if LAB
    init(demo: State) { state = demo }
    #endif
    init() {}
}
