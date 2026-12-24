// Starting, cancelling, finishing, deleting and repeating a workout, with everything that follows outside the database.

import CoreData
import os.log
import WorkoutDataKit

// MARK: - Start

extension Workout {
    func start(
        startWatchCompanionErrorHandler: WatchConnectionManager.StartWatchCompanionErrorHandler? = nil,
        save: (() throws -> Void)? = nil
    ) throws {
        guard let context = contextForSessionChange() else { return }
        try context.persistMutation(save: save ?? context.save) {
            self.start = Date()
            isCurrentWorkout = true
            if !isImported, SettingsStore.shared.healthTestMode {
                healthExportState = HealthState.test
            }
        }
        didStart(startWatchCompanionErrorHandler: startWatchCompanionErrorHandler)
    }

    /// What follows once a started workout is saved. Code that creates and starts a workout in one save calls this itself.
    func didStart(startWatchCompanionErrorHandler: WatchConnectionManager.StartWatchCompanionErrorHandler? = nil) {
        guard contextForSessionChange() != nil else { return }
        WorkoutLiveActivityManager.shared.startOrUpdate(for: self)
        if SettingsStore.shared.watchCompanion {
            WatchConnectionManager.shared.prepareAndStartWatchWorkout(
                workout: self,
                startWatchCompanionErrorHandler: startWatchCompanionErrorHandler
            )
        }
        // Rest alerts need the permission, and at this moment it is clear what it is for.
        NotificationManager.shared.requestAuthorization()
        // Siri's own action can only start an empty workout, so only those are worth suggesting.
        if let uuid, workoutRoutine == nil, exercisesInOrder.isEmpty {
            SiriShortcuts.workoutStarted(id: uuid)
        }
    }
}

// MARK: - Cancel and delete

extension Workout {
    /// Discards the workout that is in progress.
    func cancel(save: (() throws -> Void)? = nil) throws {
        guard let context = contextForSessionChange() else { return }
        let workoutID = uuid
        let liveActivitySnapshot = WorkoutLiveActivityManager.shared.endSnapshot(for: self)

        try context.persistMutation(save: save ?? context.save) {
            context.delete(self)
        }

        RestTimerStore.shared.cancel()
        WorkoutLiveActivityManager.shared.end(using: liveActivitySnapshot, completed: false)
        guard let workoutID else { return }
        if WatchConnectionManager.shared.currentWatchWorkoutUuid != nil {
            WatchConnectionManager.shared.discardWatchWorkout(uuid: workoutID)
        }
        SiriShortcuts.workoutDiscarded(id: workoutID)
    }

    /// Deletes a workout from the history.
    func delete(save: (() throws -> Void)? = nil) throws {
        guard let context = contextForSessionChange() else { return }
        let workoutID = uuid
        let eligibility = healthExportEligibility

        try context.persistMutation(save: save ?? context.save) {
            context.delete(self)
        }

        guard let workoutID else { return }
        FinishWorkoutMediaStore.remove(for: workoutID)
        HealthManager.shared.deleteWorkout(uuid: workoutID, eligibility: eligibility)
        SiriShortcuts.workoutDiscarded(id: workoutID)
    }
}

// MARK: - Finish

extension Workout {
    func finish() throws {
        try finish(syncToHealth: UserDefaults.standard.syncFinishedWorkoutsWithHealth)
    }

    /// - Parameter updatingValues: last edits to the workout, saved together with finishing it.
    func finish(
        syncToHealth: Bool,
        save: (() throws -> Void)? = nil,
        healthManager: HealthManager = .shared,
        updatingValues: () -> Void = {}
    ) throws {
        guard let context = contextForSessionChange() else { return }
        let watchWorkoutID = WatchConnectionManager.shared.currentWatchWorkoutUuid

        let result = try context.persistMutation(save: save ?? context.save) {
            updatingValues()
            return closeSession(isOnWatch: watchWorkoutID != nil, syncToHealth: syncToHealth)
        }

        if watchWorkoutID != nil, let uuid {
            WatchConnectionManager.recordDroppedSets(result.droppedSetIDs, workoutID: uuid)
        }
        RestTimerStore.shared.cancel()
        WorkoutLiveActivityManager.shared.end(for: self, completed: true)

        // Anything else, an imported workout for one, must reach neither Health nor the Watch.
        guard result.isEligibleForHealth else { return }

        if let watchWorkoutID {
            // The Watch owns the Health recording, so there is never a phone copy next to it, not even when the ids differ.
            finishOnWatch(watchWorkoutID: watchWorkoutID, savesToHealth: syncToHealth, isTest: result.isTest)
        } else if healthExportState == HealthState.pending {
            healthManager.saveWorkout(workout: self, exerciseStore: ExerciseStore.shared)
        }
    }

    /// The `healthExportState` a workout is finished with. It is saved with the workout, so the export survives a crash.
    static func healthStateWhenFinishing(isTest: Bool, isEligible: Bool, isOnWatch: Bool, syncToHealth: Bool) -> String? {
        // A test stays one even while it isn't eligible: once its times are repaired it could be.
        if isTest { return HealthState.test }
        guard isEligible else { return nil }
        if isOnWatch {
            return syncToHealth ? HealthState.watch : HealthState.watchWithoutHealth
        }
        return syncToHealth ? HealthState.pending : nil
    }

    private enum HealthState {
        static let test = "test"
        static let pending = "pending"
        static let watch = "watch"
        static let watchWithoutHealth = "watch-off"
    }

    private struct FinishResult {
        let droppedSetIDs: [UUID]
        let isEligibleForHealth: Bool
        let isTest: Bool
    }

    /// Turns the workout in progress into a finished one. Runs inside the saved change.
    private func closeSession(isOnWatch: Bool, syncToHealth: Bool) -> FinishResult {
        let droppedSetIDs = dropUncompletedSets()
        storeRepairedTimes()
        isCurrentWorkout = false

        let isTest = !isImported && (healthExportState == HealthState.test || SettingsStore.shared.healthTestMode)
        var isEligible = false
        if case .eligible = healthExportEligibility {
            isEligible = true
        }
        healthExportState = Self.healthStateWhenFinishing(
            isTest: isTest,
            isEligible: isEligible,
            isOnWatch: isOnWatch,
            syncToHealth: syncToHealth
        )
        return FinishResult(droppedSetIDs: droppedSetIDs, isEligibleForHealth: isEligible, isTest: isTest)
    }

    /// Returns the ids of all sets that weren't completed, also of those that go together with their exercise.
    private func dropUncompletedSets() -> [UUID] {
        let droppedSetIDs = exercisesInOrder
            .flatMap(\.setsInOrder)
            .filter { !$0.isCompleted }
            .compactMap(\.uuid)
        deleteExercisesWhereAllSetsAreUncompleted()
        deleteUncompletedSets()
        return droppedSetIDs
    }

    private func storeRepairedTimes() {
        // Each is worked out from both stored times, so read the two before changing either.
        let (repairedStart, repairedEnd) = (safeStart, safeEnd)
        self.start = repairedStart
        self.end = repairedEnd
    }

    private func finishOnWatch(watchWorkoutID: UUID, savesToHealth: Bool, isTest: Bool) {
        let times: (start: Date?, end: Date?) = (self.start, self.end)
        guard let uuid, let start = times.start, let end = times.end else {
            os_log("A finished workout has no id, start or end; the Watch wasn't told", log: .watch, type: .error)
            return
        }
        if watchWorkoutID != uuid {
            os_log(
                "The Watch runs workout %{public}@, but %{public}@ was finished",
                log: .watch, type: .error, watchWorkoutID.uuidString, uuid.uuidString
            )
        }
        WatchConnectionManager.shared.finishWatchWorkout(
            start: start,
            end: end,
            title: optionalDisplayTitle(in: ExerciseStore.shared.exercises),
            uuid: uuid,
            savesToHealth: savesToHealth,
            healthTestMode: isTest
        )
    }
}

// MARK: - Repeat

extension Workout {
    /// A new workout with the same exercises and as many sets, none of them completed. It isn't started yet.
    /// - Parameter blank: false makes every set aim at what was done last time.
    func copyForRepeat(blank: Bool) -> Workout? {
        guard let context = contextForSessionChange() else { return nil }
        let copy = Workout.create(context: context)
        copy.workoutExercises = NSOrderedSet(array: exercisesInOrder.map { exercise in
            let exerciseCopy = WorkoutExercise.create(context: context)
            exerciseCopy.exerciseUuid = exercise.exerciseUuid
            exerciseCopy.workoutSets = NSOrderedSet(array: exercise.setsInOrder.map { set in
                let setCopy = WorkoutSet.create(context: context)
                if !blank {
                    setCopy.aim(at: set)
                }
                return setCopy
            })
            return exerciseCopy
        })
        return copy
    }
}

private extension WorkoutSet {
    func aim(at source: WorkoutSet) {
        minTargetRepetitionsValue = source.repetitionsValue
        maxTargetRepetitionsValue = source.repetitionsValue
        // Time and distance have no separate target fields.
        durationValue = source.durationValue
        distanceValue = source.distanceValue
    }
}

// MARK: - Helpers

private extension Workout {
    /// The context to change this workout in, or nil when it no longer has one, which is a mistake of the caller.
    func contextForSessionChange(function: String = #function) -> NSManagedObjectContext? {
        if let managedObjectContext { return managedObjectContext }
        os_log("%{public}@ called on a workout without a context", log: .workoutData, type: .fault, function)
        assertionFailure("\(function) called on a workout without a context")
        return nil
    }

    var exercisesInOrder: [WorkoutExercise] {
        workoutExercises?.array as? [WorkoutExercise] ?? []
    }
}

private extension WorkoutExercise {
    var setsInOrder: [WorkoutSet] {
        workoutSets?.array as? [WorkoutSet] ?? []
    }
}
