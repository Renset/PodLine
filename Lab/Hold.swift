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
