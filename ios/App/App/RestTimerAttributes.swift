import Foundation
import ActivityKit

struct RestTimerAttributes: ActivityAttributes {
    /// Everything the lock screen shows lives in ContentState so one Live Activity can be
    /// updated in place from set to set (Activity.request is refused while the app is in
    /// the background, e.g. autoplay with the screen locked).
    public struct ContentState: Codable, Hashable {
        var endTime: Date
        var isPaused: Bool
        var pausedSecondsRemaining: Double
        var totalSeconds: Int
        var label: String
    }
}
