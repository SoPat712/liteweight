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
        let weight = { WeightUnit.format(weight: $0, from: .metric, to: weightUnit) }
        return summaryText(
            in: exercises,
            dateAndTime: { $0.formatted(date: .long, time: .shortened) },
            weight: weight,
            set: { set in
                let title = set.title(weight: weight)
                return set.tagValue.map { "\(title) (\($0.title.capitalized))" } ?? title
            }
        )
    }
}
