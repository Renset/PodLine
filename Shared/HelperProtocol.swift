import Foundation

/// Shared by the app and its helper service. Both sides accept only programs signed by the same team.
enum HelperInfo {
    static let label = "com.notfullin.podline.helper"
    #if LAB
    static let app = "com.notfullin.podline.lab"                 // see build.sh
    #else
    static let app = "com.notfullin.podline"
    #endif
    static let team = "ZRB8WDV435"
    static func requirement(_ identifier: String) -> String {
        "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }
}

@objc protocol HelperProtocol {
    /// Replies with nil, or with the reason why it did not work.
    func setWiFiFix(_ on: Bool, reply: @escaping (String?) -> Void)
    /// How many times each network interface was switched off again since the fix was turned on.
    func counters(reply: @escaping ([String: Int]) -> Void)
}
