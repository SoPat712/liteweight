// The workout database as the widgets open it.

import CoreData
import WorkoutDataKit

extension WorkoutDataStorage {
    static let shared = WorkoutDataStorage(
        storeDescription: NSPersistentStoreDescription(url: AppGroup.workoutStoreURL)
    )
}
