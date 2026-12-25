// Puts the contents of a backup file in the place of what the app knows, completely or not at all.

import CoreData
import os
import WorkoutDataKit

extension LiteweightBackup {
    /// Reads the file and restores it. Large files are better read in the background, with `BackupArchive.read`.
    static func restoreBackupData(
        data: Data,
        managedObjectContext: NSManagedObjectContext,
        exerciseStore: ExerciseStore,
        userDefaults: UserDefaults = .appGroup,
        trackingDefaults: UserDefaults = .standard,
        notesDefaults: UserDefaults = .standard,
        settingsDefaults: UserDefaults = .standard,
        saveParent: ((NSManagedObjectContext) throws -> Void)? = nil
    ) throws {
        try restore(BackupArchive.read(data), managedObjectContext: managedObjectContext, exerciseStore: exerciseStore,
                    userDefaults: userDefaults, trackingDefaults: trackingDefaults, notesDefaults: notesDefaults,
                    settingsDefaults: settingsDefaults, saveParent: saveParent)
    }

    /// Replaces the finished workouts, the plans and the person's own exercises by those in the archive. A workout in
    /// progress stays as it is. When this throws, nothing has changed.
    ///
    /// Call this on the main thread with the main context. The `userDefaults` are those of the app group. `saveParent`
    /// takes the place of saving `managedObjectContext`.
    static func restore(
        _ archive: BackupArchive,
        managedObjectContext: NSManagedObjectContext,
        exerciseStore: ExerciseStore,
        userDefaults: UserDefaults = .appGroup,
        trackingDefaults: UserDefaults = .standard,
        notesDefaults: UserDefaults = .standard,
        settingsDefaults: UserDefaults = .standard,
        saveParent: ((NSManagedObjectContext) throws -> Void)? = nil
    ) throws {
        restoringBackupData = true
        defer { restoringBackupData = false }

        // Everything happens in a context of its own first, so that the given one sees all of it or nothing.
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.parent = managedObjectContext
        // What the given context holds needs no query for each object when the new one reads and deletes it.
        let loaded = try (allWorkouts(in: managedObjectContext), allPlans(in: managedObjectContext))
        defer { withExtendedLifetime(loaded) {} }
        let workouts = try allWorkouts(in: context)
        let workoutsInProgress = workouts.filter(\.isCurrentWorkout)
        let exercisesInProgress = Set(workoutsInProgress.flatMap(\.exercises).compactMap(\.exerciseUuid))

        try checkIdentifiers(of: archive, against: workoutsInProgress)
        let previousExercises = exerciseStore.customExercises
        let customExercises = try archive.customExercises
            + exercisesToKeep(from: previousExercises.filter { exercisesInProgress.contains($0.uuid) }, besides: archive)

        try replacePlansAndWorkouts(in: context, workouts: workouts, by: archive)

        let measurements = archive.replacesBodyMeasurements ? archive.bodyMeasurementsData : nil
        let measurementsURL = BodyMeasurementStorage.fileURL(for: userDefaults)
        var stagedMeasurements: URL?
        try exerciseStore.replaceCustomExercises(with: customExercises)
        do {
            if let measurements {
                // Written out before the workouts are saved, so that a full disk shows while there is a way back.
                stagedMeasurements = try BodyMeasurementStorage.stage(measurements, fileURL: measurementsURL)
            }
            try managedObjectContext.persistMutation(
                save: {
                    if let saveParent {
                        try saveParent(managedObjectContext)
                    } else {
                        try managedObjectContext.save()
                    }
                },
                mutation: { try context.save() }
            )
        } catch {
            removeStagedFile(stagedMeasurements)
            do {
                try exerciseStore.replaceCustomExercises(with: previousExercises)
            } catch {
                os_log("Own exercises could not be put back after a failed restore: %{public}@",
                       log: .backup, type: .fault, String(describing: error))
            }
            throw error
        }

        if let measurements {
            do {
                try BodyMeasurementStorage.install(measurements, staged: stagedMeasurements,
                                                   defaults: userDefaults, fileURL: measurementsURL)
            } catch {
                // The workouts are already restored. Reporting a failure would say that nothing has changed.
                os_log("Restored body measurements could not be put in place: %{public}@",
                       log: .backup, type: .fault, String(describing: error))
                removeStagedFile(stagedMeasurements)
            }
        }
        mergePreferences(from: archive, activeExerciseIDs: exercisesInProgress, trackingDefaults: trackingDefaults,
                         notesDefaults: notesDefaults, settingsDefaults: settingsDefaults, appGroupDefaults: userDefaults)
    }

    /// The workout in progress stays, so nothing in the file may have an identifier that is in use there.
    private static func checkIdentifiers(of archive: BackupArchive, against workoutsInProgress: [Workout]) throws {
        let exercises = workoutsInProgress.flatMap(\.exercises)
        let taken = Set(workoutsInProgress.compactMap(\.uuid)
            + exercises.compactMap(\.uuid)
            + exercises.flatMap(\.sets).compactMap(\.uuid))
        if let identifier = archive.workoutIdentifiers.first(where: taken.contains) {
            throw RestoreValidationError.duplicateIdentifier(identifier)
        }
    }

    /// Those of the `needed` own exercises that the file doesn't have. It must not have a different version of one: the
    /// workout in progress would then show another exercise than the one it was started with.
    private static func exercisesToKeep(from needed: [Exercise], besides archive: BackupArchive) throws -> [Exercise] {
        let restored = Dictionary(uniqueKeysWithValues: archive.customExercises.map { ($0.uuid, $0) })
        return try needed.filter { exercise in
            guard let other = restored[exercise.uuid] else { return true }
            guard other == exercise else {
                throw RestoreValidationError.conflictingRetainedCustomExercise(exercise.uuid)
            }
            return false
        }
    }

    private static func replacePlansAndWorkouts(
        in context: NSManagedObjectContext, workouts: [Workout], by archive: BackupArchive
    ) throws {
        // Deleting the plans cuts the links to them, so the origin of a workout in progress is noted first.
        let origins = workouts.filter(\.isCurrentWorkout).compactMap { workout in
            workout.plan?.uuid.map { (workout: workout, plan: $0) }
        }
        try allPlans(in: context).forEach(context.delete)
        workouts.filter { !$0.isCurrentWorkout }.forEach(context.delete)

        var plans: [UUID: TrainingPlan] = [:]
        for (position, plan) in archive.plans.enumerated() {
            plans[plan.uuid] = plan.insert(into: context, position: position)
        }
        for workout in archive.workouts {
            _ = workout.insert(into: context, plan: workout.planUuid.flatMap { plans[$0] })
        }
        for origin in origins {
            if let plan = plans[origin.plan] {
                origin.workout.plan = plan
            }
        }
    }

    private static func removeStagedFile(_ file: URL?) {
        guard let file else { return }
        try? FileManager.default.removeItem(at: file)
    }
}
