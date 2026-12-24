// The names of what the phone and the Watch exchange besides `PhoneCommand`. Both apps rely on them, and one can be older.

import Foundation

enum PayloadKey {
    // Both ways, as encoded data.
    static let workoutSnapshot = "workoutSnapshot"
    static let workoutEventAck = "workoutEventAck"

    // From the Watch. The readings are never queued or stored.
    static let workoutEvent = "workoutEvent"
    static let workoutMetrics = "workoutMetrics"
    static let requestWorkoutLibrary = "requestWorkoutLibrary"
    /// Goes with a request for the library: the version the Watch has. Without it the Watch has none or wants a fresh one.
    static let libraryRevision = "libraryRevision"
    static let requestWorkoutSnapshot = "requestWorkoutSnapshot"

    // From the phone, with a transferred file.
    static let workoutLibrary = "workoutLibrary"

    // From the phone, in debug builds.
    static let healthTestMode = "healthTestMode"

    // Both ways, each with the time of its last change.
    static let plateInventory = "plateInventory"
    static let plateLoadouts = "plateLoadouts"

    /// Which workout a transferred picture belongs to.
    static let workoutID = "uuid"
}

/// The logging settings the Watch follows. The iPhone owns them and sends every change under these names. The Watch keeps
/// its last copy in its own defaults, for workouts logged without the iPhone. All of them start on.
enum LoggingSetting: String, CaseIterable {
    case logRPE
    case autoStartRestTimer
    case prefillPreviousValues
    case supersetAutoScroll
    case personalRecordAlerts

    static let names = Set(allCases.map(\.rawValue))

    func isOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: rawValue) as? Bool ?? true
    }

    static func values(in defaults: UserDefaults) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0.isOn(in: defaults)) })
    }

    /// Stores what the iPhone sent and tells whether that changed anything. An older iPhone app sends only some of them.
    static func store(_ message: [String: Any], in defaults: UserDefaults = .standard) -> Bool {
        var changed = false
        for setting in allCases {
            guard let isOn = message[setting.rawValue] as? Bool, isOn != setting.isOn(in: defaults) else { continue }
            defaults.set(isOn, forKey: setting.rawValue)
            changed = true
        }
        return changed
    }
}
