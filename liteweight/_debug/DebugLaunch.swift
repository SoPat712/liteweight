// What the debug launch arguments do before the first screen appears.

#if DEBUG
import CoreData
import WorkoutDataKit

enum DebugLaunch {
    @MainActor static func run() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-liteweightFrameMeterReset") {
            LiteweightFrameMeter.shared.reset()
        }
        if arguments.contains("-liteweightFrameMeter") {
            LiteweightFrameMeter.shared.start()
        }
        LiteweightScrollTour.startIfRequested()
        seedSampleDataIfRequested()
        if arguments.contains("-liteweightRunImportedDataSmokeCheck") {
            Task { await LiteweightImportedDataSmokeCheck.run() }
        }
    }

    private static func seedSampleDataIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        let wantsActiveWorkout = arguments.contains("-liteweightSeedActiveWorkout")
        guard arguments.contains("-liteweightSeedSampleData") || wantsActiveWorkout else { return }
        // Reset first so repeated launches stay idempotent instead of stacking
        // duplicate history.
        LiteweightSampleDataSeeder.seed(reset: true, includeActiveWorkout: wantsActiveWorkout)
        if arguments.contains("-liteweightSeedHealthSaved") {
            LiteweightSampleDataSeeder.markSavedToHealth()
        }
        if wantsActiveWorkout && arguments.contains("-liteweightSeedNotes") {
            seedActiveWorkoutNotes()
        }
        if wantsActiveWorkout && arguments.contains("-liteweightSeedRecordSet") {
            seedActiveRecordSet()
        }
        if wantsActiveWorkout && arguments.contains("-liteweightSeedAllSetsLogged") {
            logAllActiveSets()
        }
    }

    /// Logs every set of the active workout, to look at the logger, the bar and the Live Activity with
    /// nothing left to do.
    private static func logAllActiveSets() {
        let context = WorkoutDataStorage.shared.persistentContainer.viewContext
        guard let workout = try? context.fetch(Workout.currentWorkoutFetchRequest).first else { return }
        for case let exercise as WorkoutExercise in workout.workoutExercises ?? [] {
            for case let set as WorkoutSet in exercise.workoutSets ?? [] where !set.isCompleted {
                if let values = exercise.prefilledValues(for: set) {
                    if let weight = values.weight { set.weightValue = weight }
                    if let repetitions = values.repetitions { set.repetitionsValue = Int16(clamping: repetitions) }
                }
                set.isCompleted = true
            }
        }
        context.saveOrCrash()
    }

    /// Makes the active workout's first exercise end on a set heavier than its history,
    /// so the logger's PR badge can be screenshotted (build 121).
    private static func seedActiveRecordSet() {
        let context = WorkoutDataStorage.shared.persistentContainer.viewContext
        guard let workout = try? context.fetch(Workout.currentWorkoutFetchRequest).first,
              let exercise = workout.workoutExercises?.firstObject as? WorkoutExercise,
              let set = (exercise.workoutSets?.array as? [WorkoutSet])?.last(where: \.isCompleted) else { return }
        set.weightValue += WeightUnit.convert(weight: 10, from: .imperial, to: .metric)
        context.saveOrCrash()
    }

    private static func seedActiveWorkoutNotes() {
        let context = WorkoutDataStorage.shared.persistentContainer.viewContext
        guard let workout = try? context.fetch(Workout.currentWorkoutFetchRequest).first,
              let exercise = workout.workoutExercises?.firstObject as? WorkoutExercise,
              let exerciseID = exercise.exerciseUuid, let loggedID = exercise.uuid else { return }

        // Use a real saved-plan row so the existing pinned-note resolver and
        // Watch snapshot include the plan cue and its stable source identity.
        let request: NSFetchRequest<WorkoutRoutine> = WorkoutRoutine.fetchRequest()
        let routines = (try? context.fetch(request)) ?? []
        guard let source = routines.compactMap({ routine in
            (routine.workoutRoutineExercises?.array as? [WorkoutRoutineExercise])?
                .first(where: { $0.exerciseUuid == exerciseID })
        }).first, let sourceID = source.uuid else { return }
        source.comment = "Superset with lateral raises"
        workout.workoutRoutine = source.workoutRoutine
        exercise.comment = "Controlled tempo today"
        context.saveOrCrash()
        WorkoutRoutineNoteLinks.setRoutineExerciseID(sourceID, for: loggedID)
        ExerciseNotes.setNote("Perform lateral flexion; keep elbows soft", for: exerciseID)
    }
}
#endif
