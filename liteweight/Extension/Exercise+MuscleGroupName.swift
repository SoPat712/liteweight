// The names the app shows for the catalog's muscle groups.

import WorkoutDataKit

extension Exercise {
    static func displayName(forMuscleGroup muscleGroup: String) -> String {
        muscleGroup.lowercased() == "abdominals" ? "Abs" : muscleGroup.capitalized
    }
}
