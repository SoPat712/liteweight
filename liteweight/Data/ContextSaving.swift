// Saving a Core Data context, with readable errors in the log.

import CoreData
import os.log

extension NSManagedObjectContext {
    /// Saves, and stops the app when that fails: running on would show workouts that aren't stored.
    func saveOrCrash() {
        guard hasChanges else { return }
        do {
            try save()
        } catch {
            let description = Self.descriptionWithDetailedErrors(error: error as NSError)
            os_log("Saving failed: %{public}@", log: .workoutData, type: .error, description)
            fatalError("Saving failed: \(description)")
        }
    }

    /// Saves when nobody could act on a failure, such as on leaving the app with a full disk.
    func saveOrKeepChanges() {
        guard hasChanges else { return }
        do {
            try save()
        } catch {
            // A failed save leaves the changes in the context, so the next save tries them again.
            let description = Self.descriptionWithDetailedErrors(error: error as NSError)
            os_log("Saving failed, changes kept: %{public}@", log: .workoutData, type: .error, description)
        }
    }

    /// The error and all errors inside it, one per line, each after the name of the entity that failed validation.
    static func descriptionWithDetailedErrors(error: NSError) -> String {
        let invalidObject = error.userInfo[NSValidationObjectErrorKey] as? NSManagedObject
        let line = [invalidObject?.entity.name, error.localizedDescription]
            .compactMap { $0 }
            .joined(separator: ": ")
        let detailedErrors = error.userInfo[NSDetailedErrorsKey] as? [NSError] ?? []
        return ([line] + detailedErrors.map(descriptionWithDetailedErrors(error:))).joined(separator: "\n")
    }
}
