// Starting a new or repeated workout in one save, and the notes that come along from its plan.

import CoreData
import WorkoutDataKit

extension Workout {
    /// Kept outside Core Data's schema and independent of Health test/export state.
    var wasStartedOnWatch: Bool { WatchConnectionManager.shared.wasStartedOnWatch(self) }

    enum StartError: LocalizedError {
        case workoutAlreadyActive
        case workoutUnavailable

        var errorDescription: String? {
            switch self {
            case .workoutAlreadyActive:
                return "A workout is already active. Finish or discard it before starting another."
            case .workoutUnavailable:
                return "This workout is no longer available."
            }
        }
    }

    /// Create the log and its sets inside the save boundary so a failed start
    /// cannot leave an orphan history entry or partially copied routine.
    static func startNew(
        in context: NSManagedObjectContext,
        routine: WorkoutRoutine? = nil,
        notesDefaults: UserDefaults = .standard,
        save: (() throws -> Void)? = nil
    ) throws -> Workout {
        if let routine, routine.managedObjectContext !== context || routine.isDeleted {
            throw StartError.workoutUnavailable
        }
        return try startCreatedWorkout(in: context, save: save, afterSave: { workout in
            let sources = routine?.workoutRoutineExercises?.array as? [WorkoutRoutineExercise] ?? []
            let destinations = workout.workoutExercises?.array as? [WorkoutExercise] ?? []
            for (source, destination) in zip(sources, destinations) {
                if let id = destination.uuid {
                    WorkoutRoutineNoteLinks.setRoutineExerciseID(source.uuid, for: id, defaults: notesDefaults)
                }
            }
        }) {
            guard let routine else { return Workout.create(context: context) }
            let workout = routine.createWorkout(context: context)
            let sources = routine.workoutRoutineExercises?.array as? [WorkoutRoutineExercise] ?? []
            let destinations = workout.workoutExercises?.array as? [WorkoutExercise] ?? []
            for (source, destination) in zip(sources, destinations) {
                // Plan cues are displayed through their source; this field belongs only to this session.
                destination.comment = nil
                let type = source.setTrackingType
                let targets = source.workoutRoutineSets?.array as? [WorkoutRoutineSet] ?? []
                let sets = destination.workoutSets?.array as? [WorkoutSet] ?? []
                let weights = PlanWeightPrefill.weights(for: source, type: type)
                for (index, pair) in zip(targets, sets).enumerated() {
                    let (target, set) = pair
                    if let weight = weights[index] { set.weightValue = weight }
                    set.distanceValue = type.usesDistance ? SetTrackingPreferences.routineDistance(for: target.uuid) : nil
                    if type.usesReps { set.repetitionsValue = target.maxRepetitionsValue ?? target.minRepetitionsValue ?? 5 }
                    set.prepare(for: type)
                }
            }
            return workout
        }
    }

    static func startRepeating(_ source: Workout, blank: Bool, trackingDefaults: UserDefaults = .standard,
                               save: (() throws -> Void)? = nil) throws -> Workout {
        guard let context = source.managedObjectContext, !source.isDeleted else {
            throw StartError.workoutUnavailable
        }
        let trackingDraft = source.repeatTrackingDraft(defaults: trackingDefaults)
        return try startCreatedWorkout(in: context, save: save, afterSave: { workout in
            trackingDraft.commit()
            let sources = source.workoutExercises?.array as? [WorkoutExercise] ?? []
            let destinations = workout.workoutExercises?.array as? [WorkoutExercise] ?? []
            for (original, destination) in zip(sources, destinations) {
                if let id = destination.uuid {
                    WorkoutRoutineNoteLinks.setRoutineExerciseID(
                        original.routineNoteSource(defaults: trackingDefaults)?.uuid,
                        for: id, defaults: trackingDefaults)
                }
            }
        }) {
            guard let copy = source.copyForRepeat(blank: blank) else { throw StartError.workoutUnavailable }
            return copy
        }
    }

    /// Call only after the workout save succeeds; defaults cannot roll back with Core Data.
    func persistRoutineNoteLinks(defaults: UserDefaults = .standard) {
        for exercise in workoutExercises?.array as? [WorkoutExercise] ?? [] {
            guard let id = exercise.uuid,
                  WorkoutRoutineNoteLinks.routineExerciseID(for: id, defaults: defaults) == nil,
                  let sourceID = exercise.routineNoteSource(defaults: defaults)?.uuid else { continue }
            WorkoutRoutineNoteLinks.setRoutineExerciseID(sourceID, for: id, defaults: defaults)
        }
    }

    private static func startCreatedWorkout(
        in context: NSManagedObjectContext,
        save: (() throws -> Void)?,
        afterSave: (Workout) -> Void = { _ in },
        create: () throws -> Workout
    ) throws -> Workout {
        guard try context.count(for: Workout.currentWorkoutFetchRequest) == 0 else {
            throw StartError.workoutAlreadyActive
        }
        let workout = try context.persistMutation(save: { try save?() ?? context.save() }) {
            let workout = try create()
            workout.start = Date()
            workout.isCurrentWorkout = true
            if !workout.isImported && SettingsStore.shared.healthTestMode {
                workout.healthExportState = "test"
            }
            return workout
        }
        afterSave(workout)
        workout.didStart(startWatchCompanionErrorHandler: nil)
        return workout
    }

    /// Called synchronously when enabling the debug preference, before a quick
    /// off/finish can lose the fact that the active workout was a test.
    static func markCurrentWorkoutAsHealthTestWorkout(in context: NSManagedObjectContext) throws {
        guard SettingsStore.shared.healthTestMode else { return }
        try context.performAndWait {
            let workouts = try context.fetch(Workout.currentWorkoutFetchRequest).filter {
                !$0.isImported && $0.healthExportState != "test"
            }
            guard !workouts.isEmpty else { return }
            try context.persistMutation(save: { try context.save() }) {
                for workout in workouts { workout.healthExportState = "test" }
            }
        }
    }

    /// Resolve before blanking the measurements. Publishing is deferred until
    /// the new session saves, before Watch/Live Activity snapshots are created.
    func repeatTrackingDraft(defaults: UserDefaults = .standard) -> RoutineSetTrackingDraft {
        let draft = RoutineSetTrackingDraft(defaults: defaults)
        for exercise in workoutExercises?.array as? [WorkoutExercise] ?? [] {
            guard let id = exercise.exerciseUuid else { continue }
            let type = exercise.trackingType(catalogExercise: ExerciseStore.shared.exercisesByUUID[id], defaults: defaults)
            draft.setOverride(type, for: id)
        }
        return draft
    }
}

extension WorkoutExercise {
    /// Resolve a plan cue without putting it in the logged, workout-only comment.
    /// The UUID link distinguishes repeated occurrences of the same catalog exercise.
    func routineNoteSource(defaults: UserDefaults = .standard) -> WorkoutRoutineExercise? {
        guard let context = managedObjectContext, let exerciseID = exerciseUuid else { return nil }
        if let sourceID = WorkoutRoutineNoteLinks.routineExerciseID(for: uuid, defaults: defaults) {
            let request: NSFetchRequest<WorkoutRoutineExercise> = WorkoutRoutineExercise.fetchRequest()
            request.fetchLimit = 1
            request.predicate = NSPredicate(format: "uuid == %@ AND exerciseUuid == %@",
                                            sourceID as NSUUID, exerciseID as NSUUID)
            return (try? context.fetch(request))?.first
        }
        // Older sessions and legacy backups have the workout relationship but no UUID map.
        let peers = workout?.workoutExercises?.array as? [WorkoutExercise] ?? []
        let matches = peers.filter { $0.exerciseUuid == exerciseID }
        guard let occurrence = matches.firstIndex(where: { $0.objectID == objectID }) else { return nil }
        let sources = workout?.workoutRoutine?.workoutRoutineExercises?.array as? [WorkoutRoutineExercise] ?? []
        let candidates = sources.filter { $0.exerciseUuid == exerciseID && !$0.isDeleted }
        return candidates.indices.contains(occurrence) ? candidates[occurrence] : nil
    }

    var routineNote: String? {
        let text = routineNoteSource()?.comment?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
}
