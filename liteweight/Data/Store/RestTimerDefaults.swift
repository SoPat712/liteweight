// The rest timer's state in the user defaults, so that it survives a relaunch.

import Foundation
import WorkoutDataKit

private enum Key {
    static let start = "restTimerStart"
    static let duration = "restTimerDuration"
    static let pausedRemaining = "restTimerPausedRemaining"
    static let recentTimes = "recentRestTimes"
}

extension UserDefaults {
    /// When the timer was started. A date in the future can't be right and reads as nil.
    var restTimerStart: Date? {
        get {
            guard let start = object(forKey: Key.start) as? Date, start <= Date() else { return nil }
            return start
        }
        set { set(newValue, forKey: Key.start) }
    }

    var restTimerDuration: TimeInterval? {
        get { positiveInterval(forKey: Key.duration) }
        set { set(newValue, forKey: Key.duration) }
    }

    /// The seconds left while the timer is paused, so that no screen shows a running end date meanwhile.
    var restTimerPausedRemaining: TimeInterval? {
        get { positiveInterval(forKey: Key.pausedRemaining) }
        set { set(newValue, forKey: Key.pausedRemaining) }
    }

    /// The lengths picked last, newest first: at most five, each once.
    var recentRestTimes: [TimeInterval] {
        get { array(forKey: Key.recentTimes) as? [TimeInterval] ?? [] }
        set { set(Array(newValue.uniqed().prefix(5)), forKey: Key.recentTimes) }
    }

    private func positiveInterval(forKey key: String) -> TimeInterval? {
        // A missing value reads as zero.
        let interval = double(forKey: key)
        return interval > 0 ? interval : nil
    }
}
