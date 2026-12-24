// Puts everything the app knows into the data of one backup file.

import CoreData
import WorkoutDataKit

extension LiteweightBackup {
    /// Call this on the queue of the context. The `userDefaults` are those of the app group.
    ///
    /// Copies in iCloud pass `false` for `includesBodyMeasurements`, because apps may not keep health information there.
    static func createBackupData(
        managedObjectContext: NSManagedObjectContext,
        exerciseStore: ExerciseStore,
        includesBodyMeasurements: Bool = true,
        userDefaults: UserDefaults = .appGroup,
        trackingDefaults: UserDefaults = .standard,
        notesDefaults: UserDefaults = .standard,
        settingsDefaults: UserDefaults = .standard
    ) throws -> Data {
        // Only there so that a person can read the file; restoring goes by the identifiers.
        let exercises = exerciseStore.exercisesByUUID
        let exerciseName = { (uuid: UUID) in exercises[uuid]?.title }

        // The plans stay in memory while the workouts are read, which each ask for the identifier of theirs.
        let plans = try allPlans(in: managedObjectContext)
        let workouts = try withExtendedLifetime(plans) {
            try allWorkouts(in: managedObjectContext)
                .filter { !$0.isCurrentWorkout }
                .map { WorkoutRecord($0, exerciseName: exerciseName) }
        }

        var bodyMeasurementsData: Data?
        if includesBodyMeasurements {
            let fileURL = BodyMeasurementStorage.fileURL(for: userDefaults)
            bodyMeasurementsData = try BodyMeasurementStorage.load(defaults: userDefaults, fileURL: fileURL)
        }

        return try BackupArchive(
            customExercises: exerciseStore.customExercises,
            plans: plans.map { PlanRecord($0, exerciseName: exerciseName) },
            workouts: newestFirst(workouts),
            bodyMeasurementsData: bodyMeasurementsData,
            leavesOutBodyMeasurements: !includesBodyMeasurements,
            trackingPreferences: SetTrackingPreferences.load(defaults: trackingDefaults),
            exerciseNotes: ExerciseNotes.load(defaults: notesDefaults),
            routineNoteLinks: WorkoutRoutineNoteLinks.load(defaults: notesDefaults),
            appSettingsData: AppSettingsArchive.capture(standard: settingsDefaults, appGroup: userDefaults)
        ).write()
    }

    /// Dates lose their fractions of a second in the file. Without them here too, and with something to go by when two
    /// workouts start together, a backup made after a restore has the same order as the restored one.
    private static func newestFirst(_ workouts: [WorkoutRecord]) -> [WorkoutRecord] {
        func second(of workout: WorkoutRecord) -> TimeInterval {
            guard let start = workout.start else { return -.infinity }
            return start.timeIntervalSinceReferenceDate.rounded(.down)
        }
        return workouts.sorted { one, other in
            let oneSecond = second(of: one), otherSecond = second(of: other)
            guard oneSecond == otherSecond else { return oneSecond > otherSecond }
            return one.uuid.uuidString < other.uuid.uuidString
        }
    }
}

// MARK: - Fetching

extension LiteweightBackup {
    /// All workouts, also the one in progress, together with their exercises and sets.
    static func allWorkouts(in context: NSManagedObjectContext) throws -> [Workout] {
        let entityName = Workout.currentWorkoutFetchRequest.entityName ?? "Workout"
        return try fetchWithParts(NSFetchRequest<Workout>(entityName: entityName), in: context)
    }

    /// All plans in the order of the lists, together with their exercises and sets.
    static func allPlans(in context: NSManagedObjectContext) throws -> [TrainingPlan] {
        try fetchWithParts(TrainingPlan.listFetchRequest, in: context)
    }

    /// Reads thousands of objects in a handful of queries, where following the relationships takes one for each object.
    private static func fetchWithParts<Object: NSManagedObject>(
        _ request: NSFetchRequest<Object>, in context: NSManagedObjectContext
    ) throws -> [Object] {
        // The request may be in use elsewhere.
        let request = request.copy() as! NSFetchRequest<Object>
        let entities = context.persistentStoreCoordinator?.managedObjectModel.entitiesByName ?? [:]
        if let entity = request.entityName.flatMap({ entities[$0] }) {
            request.relationshipKeyPathsForPrefetching = partKeyPaths(of: entity)
        }
        request.returnsObjectsAsFaults = false
        return try context.fetch(request)
    }

    /// The relationships to what an object consists of, meaning what is deleted with it, on every level:
    /// `exercises`, `exercises.sets`.
    private static func partKeyPaths(of entity: NSEntityDescription, seen: Set<NSEntityDescription> = []) -> [String] {
        let seen = seen.union([entity])
        return entity.relationshipsByName.flatMap { name, relationship -> [String] in
            guard relationship.deleteRule == .cascadeDeleteRule,
                  let part = relationship.destinationEntity, !seen.contains(part) else { return [] }
            return [name] + partKeyPaths(of: part, seen: seen).map { "\(name).\($0)" }
        }
    }
}
