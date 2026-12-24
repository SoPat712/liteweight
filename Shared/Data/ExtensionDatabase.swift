// The workout database as the widgets open it.

import WorkoutDataKit

extension WorkoutStore {
    static let shared = WorkoutStore.openForReading(url: AppGroup.workoutStoreURL)
}
