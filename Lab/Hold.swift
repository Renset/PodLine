import AppKit
import Foundation

/// Runs the real engine without a window and prints every change: does the connection live through silence and pauses?
@MainActor func holdConnection(seconds: Double) {
    let engine = Engine(), start = Date(); var last = ""
    func say(_ s: String) { print(String(format: "%5.1f  ", Date().timeIntervalSince(start)) + s) }
    engine.trace = { say($0) }
    while Date().timeIntervalSince(start) < seconds {
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        let now = "\(engine.playing.isEmpty ? engine.problem ?? "not connected" : "connected"), sound \(engine.level() > 0 ? "on" : "off")"
        if now != last { say(now); last = now }
    }
    engine.quit(); say("end")
}

/// `--log <file>`: writes what the speakers say while the app runs as usual.
@MainActor func writeLog(of engine: Engine) {
    guard let path = option("log"), FileManager.default.createFile(atPath: path, contents: nil), let f = FileHandle(forWritingAtPath: path) else { return }
    let time = DateFormatter(); time.dateFormat = "HH:mm:ss.SSS"
    engine.trace = { f.write(Data("\(time.string(from: Date()))  \($0)\n".utf8)) }
}

private var lastNews = [String: String]()
/// What is new in a message of a speaker, compared with the previous one of the same type.
func news(in m: [String: Any]) -> String {
    var now = [String: String]()
    func walk(_ x: Any, _ path: String) {
        if let d = x as? [String: Any] { for (k, v) in d { walk(v, path + "/" + k) } }
        else if let a = x as? [Any] { for (i, v) in a.enumerated() { walk(v, path + "[\(i)]") } }
        else { now[path] = String("\((x as? Data).map { "\($0.count) bytes \($0.hashValue)" } ?? "\(x)")".prefix(80)) }
    }
    walk(m, "\(m["type"] ?? "?")")
    let type = "\(m["type"] ?? "?")", old = lastNews.filter { $0.key.hasPrefix(type) }
    lastNews = lastNews.filter { !$0.key.hasPrefix(type) }.merging(now) { $1 }
    let changed = Set(old.keys).union(now.keys).filter { old[$0] != now[$0] }.sorted()
    return "  new: " + (old.isEmpty ? "\(now.count) values" : changed.isEmpty ? "nothing" : changed.map { "\($0) \(old[$0] ?? "-") -> \(now[$0] ?? "-")" }.joined(separator: "; "))
}
