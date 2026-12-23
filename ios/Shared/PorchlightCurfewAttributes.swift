import ActivityKit
import Foundation

struct PorchlightCurfewAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var teenName: String
        var curfewClock: String
        var countdown: String
        var homeLabel: String
        var status: String
    }

    var familyName: String
}
