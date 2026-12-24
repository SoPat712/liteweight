// Small HealthKit values the app uses in several places.

import HealthKit

extension HealthManager {
    var workoutConfiguration: HKWorkoutConfiguration {
        let strengthTraining = HKWorkoutConfiguration()
        strengthTraining.activityType = .traditionalStrengthTraining
        return strengthTraining
    }

    /// How many workouts an export pass created, deleted and modified in Health.
    struct WorkoutUpdates {
        var created = 0
        var deleted = 0
        var modified = 0
    }
}
