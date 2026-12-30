import AppKit
import Foundation

private let args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: "--" + name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

/// Modes for measuring and testing. They exist only in a LAB build. Returns false when the normal app has to start.
@MainActor func runLab() -> Bool {
    setvbuf(stdout, nil, _IOLBF, 0)
    func run(_ body: () throws -> Void) -> Never {
        do { try body(); exit(0) } catch { print("error: \(error.localizedDescription)"); exit(1) }
    }
    let host = option("host") ?? ""
    switch args.first {
    case "probe":
        run {
            let s = try Sender(host: host)
            print("paired")
            for (k, v) in s.info.sorted(by: { $0.key < $1.key }) { print("  \(k) = \(String(describing: v).replacingOccurrences(of: "\n", with: " ").prefix(200))") }
            s.stop()
        }
    case "hold": holdConnection(seconds: Double(option("seconds") ?? "75")!); return true
    case "gaps":
        run {
            try measureGaps(host: host, advances: (option("advance") ?? "160").components(separatedBy: ",").compactMap { Double($0) },
                            seconds: Double(option("seconds") ?? "12")!, level: Float(option("level") ?? "0.012")!)
        }
    case "starts":
        run {
            try measureStarts(host: host, setups: (option("setup") ?? "130:0.8:300").components(separatedBy: ","), count: Int(option("count") ?? "8")!,
                              seconds: Double(option("seconds") ?? "3")!, level: Float(option("level") ?? "0")!)
        }
    case "render": run { try renderPanel(to: args[1], state: option("state") ?? "off", dark: args.contains("--dark")) }
    case "soak":
        run { try measureSoak(seconds: Double(option("seconds") ?? "15")!, level: Float(option("level") ?? "0.005")!) }
    case "update":                                 // checks the feed in PODLINE_FEED and installs what it offers
        _ = NSApplication.shared; Updater.relaunchArgument = "help"
        let u = Updater()
        Task { await u.check(byUser: true); print("\(Updater.current): \(u.state)"); await u.install(resume: false); print("\(u.state)"); exit(0) }
        RunLoop.main.run(until: Date().addingTimeInterval(30)); return true
    case "help": print("podline probe|starts|gaps|soak|render|update --host <address>"); return true
    default: return false
    }
}
