import ActivityKit
import Foundation

struct RouteActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var progress: Double
        var speed: Double
        var remainingMeters: Double
        var status: String
    }
    var mode: String
}
