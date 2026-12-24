// Finding exercises, hiding built-in ones and replacing the person's own with those of a backup.

import Combine
import Foundation

extension ExerciseStore {
    public static func find(in exercises: [Exercise], with uuid: UUID?) -> Exercise? {
        guard let uuid else { return nil }
        return exercises.first { $0.uuid == uuid }
    }
}

// MARK: - Hidden exercises

extension ExerciseStore {
    /// Hides a built-in exercise from the lists. The person's own exercises can't be hidden.
    public func hide(exercise: Exercise) {
        guard !exercise.isCustom else {
            assertionFailure("Only built-in exercises can be hidden")
            return
        }
        guard !isHidden(exercise: exercise) else { return }
        objectWillChange.send()
        userDefaults.hiddenExerciseUuids.append(exercise.uuid)
    }

    public func show(exercise: Exercise) {
        guard isHidden(exercise: exercise) else { return }
        objectWillChange.send()
        userDefaults.hiddenExerciseUuids.removeAll { $0 == exercise.uuid }
    }

    public func isHidden(exercise: Exercise) -> Bool {
        userDefaults.hiddenExerciseUuids.contains(exercise.uuid)
    }
}

// MARK: - Restoring a backup

extension ExerciseStore {
    /// Replaces the person's own exercises, in the file and in the store. The store takes what the file
    /// contains afterwards, so both agree, and stays as it was when the file can't be written.
    public func replaceCustomExercises(with exercises: [Exercise]) throws {
        guard let url = customExercisesURL else { throw CocoaError(.fileNoSuchFile) }
        try ExerciseFiles.write(exercises, to: url)
        setCustomExercises(try ExerciseFiles.read(url).map(enriched))
    }
}
