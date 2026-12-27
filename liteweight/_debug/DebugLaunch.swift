// What the debug launch arguments do before the first screen appears.

#if DEBUG
import CoreData
import HealthKit
import WatchConnectivity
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
        HealthCopyLog.startIfRequested()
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
        let context = WorkoutStore.shared.viewContext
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
        let context = WorkoutStore.shared.viewContext
        guard let workout = try? context.fetch(Workout.currentWorkoutFetchRequest).first,
              let exercise = workout.workoutExercises?.firstObject as? WorkoutExercise,
              let set = (exercise.workoutSets?.array as? [WorkoutSet])?.last(where: \.isCompleted) else { return }
        set.weightValue += WeightUnit.convert(weight: 10, from: .imperial, to: .metric)
        context.saveOrCrash()
    }

    private static func seedActiveWorkoutNotes() {
        let context = WorkoutStore.shared.viewContext
        guard let workout = try? context.fetch(Workout.currentWorkoutFetchRequest).first,
              let exercise = workout.workoutExercises?.firstObject as? WorkoutExercise,
              let exerciseID = exercise.exerciseUuid, let loggedID = exercise.uuid else { return }

        // Use a real saved-plan row so the existing pinned-note resolver and
        // Watch snapshot include the plan cue and its stable source identity.
        let request: NSFetchRequest<TrainingPlan> = TrainingPlan.fetchRequest()
        let routines = (try? context.fetch(request)) ?? []
        guard let source = routines.compactMap({ routine in
            (routine.planExercises?.array as? [PlanExercise])?
                .first(where: { $0.exerciseUuid == exerciseID })
        }).first, let sourceID = source.uuid else { return }
        source.comment = "Superset with lateral raises"
        workout.plan = source.plan
        exercise.comment = "Controlled tempo today"
        context.saveOrCrash()
        WorkoutRoutineNoteLinks.setRoutineExerciseID(sourceID, for: loggedID)
        ExerciseNotes.setNote("Perform lateral flexion; keep elbows soft", for: exerciseID)
    }
}

/// `-liteweightLogHealthCopy` writes to the log for two minutes whether Apple Health has the last finished workout, under
/// its current name and with a heart rate. `-liteweightLogHealthCopyAgain` looks for that same workout after it was
/// deleted here, to see whether its recording is gone too.
enum HealthCopyLog {
    private static let workoutKey = "debugHealthCopyWorkout"

    @MainActor static func startIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        let looksAgain = arguments.contains("-liteweightLogHealthCopyAgain")
        guard looksAgain || arguments.contains("-liteweightLogHealthCopy") else { return }
        Task { @MainActor in
            for _ in 0..<24 {
                await note(looksAgain: looksAgain)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    @MainActor private static func note(looksAgain: Bool) async {
        var name: String?
        if !looksAgain {
            let request: NSFetchRequest<Workout> = Workout.fetchRequest()
            request.predicate = NSPredicate(format: "isCurrentWorkout == NO")
            request.sortDescriptors = [NSSortDescriptor(key: "start", ascending: false)]
            request.fetchLimit = 1
            guard let workout = try? WorkoutStore.shared.viewContext.fetch(request).first else { return }
            UserDefaults.standard.set(workout.uuid?.uuidString, forKey: workoutKey)
            BugRecorder.note(.mark, "Health state \(workout.healthExportState ?? "none"), "
                             + "messages waiting for the Watch: \(WCSession.default.outstandingUserInfoTransfers.count)")
            name = workout.optionalDisplayTitle(in: ExerciseStore.shared.exercises)
        }
        guard let id = UserDefaults.standard.string(forKey: workoutKey) else { return }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id])
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [])
        do {
            let copies = try await query.result(for: HealthManager.shared.healthStore)
            let details = copies.map { copy in
                // The bundle identifier says little here: Health can file the Watch app under its iPhone app.
                let isPhone = copy.sourceRevision.productType?.hasPrefix("iPhone") == true
                let savedName = copy.metadata?[HKMetadataKeyWorkoutBrandName] as? String
                let nameState = savedName == nil ? "MISSING" : savedName == name ? "right" : "ANOTHER"
                let hasHeartRate = copy.statistics(for: HKQuantityType(.heartRate)) != nil
                return "from \(isPhone ? "iPhone" : "Watch")\(looksAgain ? "" : ", name \(nameState)")"
                    + ", heart rate \(hasHeartRate ? "yes" : "no")"
            }
            BugRecorder.note(.mark, "Apple Health has \(copies.count) of the workout" + details.map { ": " + $0 }.joined())
        } catch {
            BugRecorder.note(.error, "could not read Apple Health: \(error.localizedDescription)")
        }
    }
}
#endif
