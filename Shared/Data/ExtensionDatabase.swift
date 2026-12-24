// The workout database as the widgets and Siri extensions open it.

import CoreData
import WorkoutDataKit

extension WorkoutDataStorage {
    static let shared = WorkoutDataStorage(
        storeDescription: NSPersistentStoreDescription(url: AppGroup.workoutStoreURL)
    )
}
