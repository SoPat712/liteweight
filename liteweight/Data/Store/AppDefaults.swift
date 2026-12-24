// Single values the app keeps in the user defaults.

import Foundation

private enum Key {
    static let finishedWorkoutsCount = "finishedWorkoutsCount"
    static let watchWorkoutUuid = "watchWorkoutUuid"
}

extension UserDefaults {
    var finishedWorkoutsCount: Int {
        get { integer(forKey: Key.finishedWorkoutsCount) }
        set { set(newValue, forKey: Key.finishedWorkoutsCount) }
    }

    /// The workout the Watch is recording.
    var watchWorkoutUuid: UUID? {
        get { string(forKey: Key.watchWorkoutUuid).flatMap(UUID.init(uuidString:)) }
        set { set(newValue?.uuidString, forKey: Key.watchWorkoutUuid) }
    }
}
