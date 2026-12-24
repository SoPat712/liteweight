// The app-wide exercise and settings stores, and a workout's log text in the person's weight unit.

import Foundation
import WorkoutDataKit

extension ExerciseStore {
    static let shared = ExerciseStore(customExercisesURL: AppGroup.customExercisesURL, userDefaults: .appGroup)
}

extension SettingsStore {
    static let shared = SettingsStore(userDefaults: .appGroup)
}

extension Workout {
    func logText(in exercises: [Exercise], weightUnit: WeightUnit) -> String? {
        logText(in: exercises, unit: weightUnit.unit, formatter: weightUnit.formatter)
    }
}
