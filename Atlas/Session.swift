import ActivityKit
import Foundation
struct JourneyStatus: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var mode: String
        var points: Int
    }
    var started: Date
}
