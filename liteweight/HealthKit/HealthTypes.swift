// Small HealthKit values the app uses in several places.

import HealthKit

extension HealthManager {
    var workoutConfiguration: HKWorkoutConfiguration {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        return configuration
    }

    /// How many workouts an export pass created, deleted and modified in Health.
    struct WorkoutUpdates {
        var created = 0
        var deleted = 0
        var modified = 0
    }
}
