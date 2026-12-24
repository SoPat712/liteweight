// The names of what the phone and the Watch exchange besides `PhoneCommand`. Both apps rely on them, and one can be older.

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
