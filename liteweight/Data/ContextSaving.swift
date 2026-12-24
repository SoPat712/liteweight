// Saving a Core Data context, with readable errors in the log.

import CoreData
import os.log

extension NSManagedObjectContext {
    /// Saves, and stops the app when that fails: running on would show workouts that aren't stored.
    func saveOrCrash() {
        guard let problem = problemOnSaving() else { return }
        os_log("Saving failed: %{public}@", log: .workoutData, type: .error, problem)
        fatalError("Saving failed: \(problem)")
    }

    /// Saves when nobody could act on a failure, such as on leaving the app with a full disk.
    func saveOrKeepChanges() {
        // A failed save leaves the changes in the context, so the next save tries them again.
        guard let problem = problemOnSaving() else { return }
        os_log("Saving failed, changes kept: %{public}@", log: .workoutData, type: .error, problem)
    }

    /// Saves any changes and tells what went wrong, or nil.
    private func problemOnSaving() -> String? {
        guard hasChanges else { return nil }
        let result = Result { try save() }
        guard case .failure(let error) = result else { return nil }
        return Self.descriptionWithDetailedErrors(error: error as NSError)
    }

    /// Where Core Data puts the single errors when several objects fail validation. `NSDetailedErrorsKey` can't be
    /// used: Foundation exports a symbol of the same name with another value, and the app is linked to that one.
    static let detailedErrorsKey = "NSDetailedErrors"

    /// The error and all errors inside it, one per line, each after the name of the entity that failed validation.
    static func descriptionWithDetailedErrors(error: NSError) -> String {
        let invalidObject = error.userInfo[NSValidationObjectErrorKey] as? NSManagedObject
        let line = [invalidObject?.entity.name, error.localizedDescription]
            .compactMap { $0 }
            .joined(separator: ": ")
        let detailedErrors = error.userInfo[detailedErrorsKey] as? [NSError] ?? []
        return ([line] + detailedErrors.map(descriptionWithDetailedErrors(error:))).joined(separator: "\n")
    }
}
