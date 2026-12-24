// The weight moved in an exercise.

import Foundation

extension WorkoutExercise {
    /// In kilograms, completed sets only.
    public var totalCompletedWeight: Double {
        // The pure Swift policy is also compiled into WorkoutDataKit so every
        // aggregate consumer uses the same dimensions and assistance rule.
        let preferred = SetTrackingPreferences.override(for: exerciseUuid) ?? .weightReps
        return sets.reduce(0) { total, set in
            guard set.isCompleted else { return total }
            let data = SetTrackingType.SetData(weight: set.weightValue,
                reps: Int(set.repetitionsValue), duration: set.durationValue, distance: set.distanceValue)
            let type = SetTrackingType.resolved(preferred, from: data)
            return total + type.volume(weight: set.weightValue, reps: Int(set.repetitionsValue))
        }
    }
}
