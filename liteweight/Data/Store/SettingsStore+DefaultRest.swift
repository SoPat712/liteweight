// Picks the default rest time that fits a kind of exercise.

import Foundation
import WorkoutDataKit

extension SettingsStore {
    /// The settings are dynamic members, which need the `self`.
    func restTime(for type: Exercise.ExerciseType?) -> TimeInterval {
        switch type {
        case .barbell: return self.defaultRestTimeBarbellBased
        case .dumbbell: return self.defaultRestTimeDumbbellBased
        default: return self.defaultRestTime
        }
    }
}
