// The workout the Watch is showing: every change to it, its recording, and what the phone sends about it.

import Combine
import Foundation
import HealthKit
import os.log
import WatchConnectivity
import WatchKit

class WatchTraining: ObservableObject {
    static let shared = WatchTraining()

    struct PersistenceFailure: Identifiable, Equatable {
        let id = UUID()
        let message: String
    }
    
    let objectWillChange = ObservableObjectPublisher()
    private var automaticRecordingAttemptedFor: UUID?
    private var finishedRecoveryLookupID: UUID?
    private var restExpiry: DispatchWorkItem?
    private var lastRestAlertEnd: Date?
    /// The set whose logging started the current rest. Used only on the session queue.
    private var restSetID: UUID?

    private func syncTrackingPreferences() {
        // Local editor compatibility only. The connection manager is the sole
        // preference sender; receive/apply paths never call this method.
        PhoneConnectionManager.shared.syncPreferences()
    }

    private(set) var recordingError: String? {
        didSet { DispatchQueue.main.async { self.objectWillChange.send() } }
    }
    private(set) var isRecoveringRecording = true {
        didSet { DispatchQueue.main.async { self.objectWillChange.send() } }
    }
    private(set) var isStartingRecording = false {
        didSet { DispatchQueue.main.async { self.objectWillChange.send() } }
    }

    /// Main-thread presentation value. SwiftUI never enters the durable store
    /// or its lock when reading this property from a body.
    @Published private(set) var library: WatchWorkoutLibrary
    private var historyIndex: WatchWorkoutHistoryIndex
    private var presentedLibraryVersion: UInt64
    private var previousHistoryContext: (workoutID: UUID, startDate: Date)?
    private var previousExercises: [UUID: WatchWorkoutHistoryIndex.Entry] = [:]
    private var libraryObserver: AnyCancellable?
    private var persistenceObserver: AnyCancellable?
    private var prefillObserver: AnyCancellable?

    init() {
        let cached = WatchWorkoutStore.shared.libraryPresentation()
        let current = WatchWorkoutStore.shared.snapshot()
        if let current, !current.isFinishedRecord {
            SetTrackingPreferences.beginLoggerSession(workoutID: current.workoutID, startedAt: current.startDate)
        }
        library = cached.library
        historyIndex = cached.historyIndex
        presentedLibraryVersion = cached.version
        libraryObserver = NotificationCenter.default.publisher(for: WatchWorkoutStore.libraryDidChange,
            object: WatchWorkoutStore.shared)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshLibraryPresentation() }
        persistenceObserver = NotificationCenter.default.publisher(for: WatchWorkoutStore.persistenceDidFail,
            object: WatchWorkoutStore.shared)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                if let error = notification.userInfo?["error"] as? Error { self?.recordPersistenceFailure(error) }
            }
        prefillObserver = SetTrackingPreferences.cache.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
        // Covers a library mutation between the initial read and subscription.
        DispatchQueue.main.async { self.refreshLibraryPresentation() }
    }

    private func refreshLibraryPresentation() {
        dispatchPrecondition(condition: .onQueue(.main))
        let cached = WatchWorkoutStore.shared.libraryPresentation()
        guard presentedLibraryVersion != cached.version else { return }
        objectWillChange.send()
        presentedLibraryVersion = cached.version
        historyIndex = cached.historyIndex
        previousHistoryContext = nil
        library = cached.library
    }

    /// O(1) per row after selecting the prior exercises for this workout/date.
    /// UI callers can use this directly without passing or scanning history.
    @MainActor
    func previousSetText(set: WatchWorkoutSet, exercise: WatchWorkoutExercise,
                         snapshot: WatchWorkoutSnapshot? = nil, includesRPE: Bool = true) -> String? {
        guard let snapshot = snapshot ?? workoutSnapshot else { return nil }
        if previousHistoryContext?.workoutID != snapshot.workoutID || previousHistoryContext?.startDate != snapshot.startDate {
            previousExercises = historyIndex.previousExercises(for: snapshot)
            previousHistoryContext = (snapshot.workoutID, snapshot.startDate)
        }
        let entry = exercise.exerciseUuid.flatMap { previousExercises[$0] }
        var previous = entry?.completedSets[set.order]
        let targetUnit = snapshot.weightUnit ?? .kilogram
        if let from = entry?.weightUnit, from != targetUnit {
            let weight = previous?.weight
            previous?.weight = weight.map { $0 * (targetUnit == .pound ? 2.2046226218487757 : 1 / 2.2046226218487757) }
        }
        let weight = set.previousWeight ?? previous?.weight
        let reps = set.previousReps ?? previous?.reps
        guard weight != nil || reps != nil || previous?.duration != nil || previous?.distance != nil else { return nil }
        let prior = WatchWorkoutSet(order: 1, weight: weight, reps: reps, completed: true,
                                   duration: previous?.duration, distance: previous?.distance)
        let type = previous.flatMap { entry?.exercise.effectiveTrackingType(for: $0) } ?? exercise.effectiveTrackingType
        var text = prior.displayText(weightUnit: snapshot.weightUnit ?? .kilogram, trackingType: type)
        guard text != "—" else { return nil }
        if includesRPE, let previous, let rpe = previous.rpe, previous.weight == weight, previous.reps == reps {
            text += " · RPE " + WatchNumber.format(rpe)
        }
        return text
    }

    var preferredWeightUnit: WatchWorkoutWeightUnit {
        UserDefaults.standard.string(forKey: "watch.preferredWeightUnit")
            .flatMap(WatchWorkoutWeightUnit.init(rawValue:)) ?? WatchWorkoutStore.shared.library().weightUnit
    }

    var isHealthTestWorkout: Bool {
        #if DEBUG
        workoutSnapshot?.isHealthTestWorkout == true ||
            (recorder?.healthTestMode == true && recorder?.uuid != nil)
        #else
        false
        #endif
    }

    #if DEBUG
    private static let retiredTestWorkoutKey = "watch.retiredHealthTestWorkoutDuringRecovery"

    private func preserveTestIdentityDuringRecovery(_ snapshot: WatchWorkoutSnapshot?) {
        if isRecoveringRecording, let snapshot, snapshot.isHealthTestWorkout {
            // Finish/Discard may archive the snapshot before HealthKit returns
            // an older build's session. Retain its identity across another exit.
            UserDefaults.standard.set(snapshot.workoutID.uuidString, forKey: Self.retiredTestWorkoutKey)
        }
    }

    /// Keep the last phone preference for workouts started without the phone.
    /// Once a workout becomes local-only, never re-enable HealthKit for it.
    func setHealthTestMode(_ enabled: Bool, persistPreference: Bool = true) {
        WorkoutRecorder.perform {
            self.setHealthTestModeOnQueue(enabled, persistPreference: persistPreference)
        }
    }

    private func setHealthTestModeOnQueue(_ enabled: Bool, persistPreference: Bool) {
        dispatchPrecondition(condition: .onQueue(WorkoutRecorder.queue))
        let preferenceChanged = persistPreference && UserDefaults.standard.healthTestMode != enabled
        let needsProvenance = enabled && workoutSnapshot.map {
            (!$0.isFinishedRecord || !persistPreference) && !$0.isHealthTestWorkout
        } == true
        let useLocalWorkout = isHealthTestWorkout || (enabled && workoutSnapshot?.isFinishedRecord != true)
        let needsManagerChange = useLocalWorkout && recorder?.healthTestMode == false
        guard preferenceChanged || needsProvenance || needsManagerChange else { return }
        if persistPreference, UserDefaults.standard.healthTestMode != enabled {
            UserDefaults.standard.healthTestMode = enabled
        }
        if enabled, var snapshot = workoutSnapshot, (!snapshot.isFinishedRecord || !persistPreference),
           !snapshot.isHealthTestWorkout {
            snapshot.healthTestMode = true
            snapshot.healthTestWorkoutPaused = recorder?.state == .paused
            snapshot.activeEnergyKilocalories = nil
            if advanceRevision(&snapshot) {
                snapshot.updatedAt = Date()
                persistSnapshot(snapshot)
            }
        }
        // A preference for future tests must not cancel a normal workout that
        // was already finished and is only awaiting its HealthKit save.
        recorder?.setHealthTestMode(useLocalWorkout)
        if isHealthTestWorkout {
            isStartingRecording = false
            recordingError = nil
            ensureAutomaticRecording()
        }
        notifySyncStateChanged()
    }

    /// Rehydrates the manager facade from durable app data, without HealthKit.
    private func restoreLocalWorkout(_ snapshot: WatchWorkoutSnapshot) {
        dispatchPrecondition(condition: .onQueue(WorkoutRecorder.queue))
        if let manager = recorder,
           manager.uuid != nil, manager.uuid != snapshot.workoutID,
           manager.state == .running || manager.state == .paused || manager.isFinalizingWorkout {
            recordingError = "Another Watch recording is still running. Finish it before starting this workout."
            return
        }
        if let manager = recorder,
           manager.state == .running || manager.state == .paused {
            manager.setHealthTestMode(true)
        } else {
            recorder?.discard()
            recorder = WorkoutRecorder(localWorkoutID: snapshot.workoutID,
                start: snapshot.startDate, state: snapshot.healthTestWorkoutPaused == true ? .paused : .running)
            WatchFeedback.play(.start)
        }
        if let manager = recorder {
            // Recovered metadata can be absent even though the snapshot is durable.
            if manager.uuid == nil { manager.assign(snapshot.workoutID) }
            applyLocalRest(snapshot)
            manager.publishLiveMetrics()
        }
        automaticRecordingAttemptedFor = snapshot.workoutID
        isStartingRecording = false
        recordingError = nil
        notifySyncStateChanged()
    }
    #endif

    func finishRecordingRecovery() {
        WorkoutRecorder.perform {
            self.isRecoveringRecording = false
            #if DEBUG
            UserDefaults.standard.removeObject(forKey: Self.retiredTestWorkoutKey)
            #endif
            if let snapshot = self.workoutSnapshot { self.applyLocalRest(snapshot) }
            self.reconcileFinishedWorkoutAfterRecovery()
            self.ensureAutomaticRecording()
        }
    }

    private func reconcileFinishedWorkoutAfterRecovery() {
        dispatchPrecondition(condition: .onQueue(WorkoutRecorder.queue))
        guard !isRecoveringRecording, let snapshot = workoutSnapshot, snapshot.isFinishedRecord else { return }
        let manager = recorder
        let canResume = manager.map { $0.state == .running || $0.state == .paused || $0.state == .stopped } ?? false
        switch WatchWorkoutFinalization.recoveryAction(snapshot: snapshot, recordingWorkoutID: manager?.uuid,
                                                       isFinalizing: manager?.isFinalizingWorkout ?? false,
                                                       canResume: canResume) {
        case .none, .waitForSave:
            return
        case .resume:
            endWorkoutSession(start: snapshot.startDate, end: snapshot.endDate ?? snapshot.updatedAt,
                              title: snapshot.title, uuid: snapshot.workoutID,
                              sessionEffort: snapshot.sessionEffort, notifyPhone: false)
        case .verifySavedWorkout:
            if snapshot.isHealthTestWorkout {
                completeFinishedRecovery(workoutID: snapshot.workoutID, healthWorkoutSaved: true)
                return
            }
            guard finishedRecoveryLookupID != snapshot.workoutID else { return }
            finishedRecoveryLookupID = snapshot.workoutID
            // A crash may happen after HealthKit saved but before archiving.
            // Check this app's external identity before requesting phone fallback.
            let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID,
                                            allowedValues: [snapshot.workoutID.uuidString]),
                HKQuery.predicateForObjects(from: .default())
            ])
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: 1,
                                      sortDescriptors: nil) { _, samples, error in
                WorkoutRecorder.perform {
                    guard self.finishedRecoveryLookupID == snapshot.workoutID else { return }
                    self.finishedRecoveryLookupID = nil
                    self.completeFinishedRecovery(workoutID: snapshot.workoutID,
                        healthWorkoutSaved: samples?.isEmpty == false,
                        failureMessage: error?.localizedDescription)
                }
            }
            WorkoutRecorder.healthStore.execute(query)
        }
    }

    private func completeFinishedRecovery(workoutID: UUID, healthWorkoutSaved: Bool,
                                          failureMessage: String? = nil) {
        dispatchPrecondition(condition: .onQueue(WorkoutRecorder.queue))
        guard workoutSnapshot?.workoutID == workoutID, workoutSnapshot?.isFinishedRecord == true else { return }
        if let manager = recorder, manager.uuid == workoutID,
           manager.isFinalizingWorkout { return }
        do {
            guard try WatchWorkoutStore.shared.reconcileFinishedSnapshot(workoutID: workoutID,
                healthWorkoutSaved: healthWorkoutSaved,
                failureMessage: failureMessage ?? "Not saved to Apple Health. The workout is still saved in liteweight.") else { return }
            if let manager = recorder, manager.uuid == workoutID { recorder = nil }
            publishSnapshot(nil)
            if let manager = recorder, let recoveredID = manager.uuid, recoveredID != workoutID,
               manager.state == .running || manager.state == .paused || manager.state == .stopped {
                // A different recovered recording still needs an editable
                // projection after the older finished workout is archived.
                if WatchWorkoutStore.shared.shouldDiscardRecoveredWorkout(recoveredID) {
                    manager.discard()
                    recorder = nil
                } else {
                    persistSnapshot(.placeholder(workoutID: recoveredID, startDate: manager.startDate ?? Date()))
                }
            }
            recordingError = healthWorkoutSaved ? nil : (failureMessage ?? "Not saved to Apple Health. The workout is still saved in liteweight.")
            DispatchQueue.main.async {
                PhoneConnectionManager.shared.flushEventOutbox()
                PhoneConnectionManager.shared.requestCurrentSnapshotIfReady()
            }
        } catch { recordPersistenceFailure(error) }
    }

    func applyLibrary(_ library: WatchWorkoutLibrary) {
        WorkoutRecorder.perform {
            do {
                try WatchWorkoutStore.shared.replaceLibrary(library)
            } catch { self.recordPersistenceFailure(error) }
        }
    }

    private(set) var persistenceFailure: PersistenceFailure? {
        didSet {
            DispatchQueue.main.async { self.objectWillChange.send() }
        }
    }

    func clearRecordingError() {
        WorkoutRecorder.perform { self.recordingError = nil }
    }

    func clearPersistenceFailure() {
        DispatchQueue.main.async { self.persistenceFailure = nil }
    }

    func reportPersistenceFailure(_ error: Error) {
        recordPersistenceFailure(error)
    }

    private func recordPersistenceFailure(_ error: Error) {
        os_log("Could not persist watch workout change: %@", type: .error, error.localizedDescription)
        BugRecorder.note(.error, "could not save a workout change: \(error.localizedDescription)")
        DispatchQueue.main.async {
            self.persistenceFailure = PersistenceFailure(message: error.localizedDescription)
        }
    }

    private func advanceRevision(_ snapshot: inout WatchWorkoutSnapshot) -> Bool {
        do {
            try WatchWorkoutPersistence.incrementRevision(&snapshot)
            return true
        } catch {
            recordPersistenceFailure(error)
            return false
        }
    }
    
    /// The recording that belongs to the current workout. Changed on the recorder's queue only.
    var recorder: WorkoutRecorder? {
        didSet {
            dispatchPrecondition(condition: .onQueue(WorkoutRecorder.queue))
            // The answer to a start is ignored once its recorder is gone, so the wait for it ends here.
            if recorder == nil { isStartingRecording = false }
            DispatchQueue.main.async {
                self.objectWillChange.send()
            }
        }
    }

    /// The scheduled end of a prepared recording that no workout has used yet.
    var unusedRecordingCheck: DispatchWorkItem?

    private var _workoutSnapshot: WatchWorkoutSnapshot? = WatchWorkoutStore.shared.snapshot() {
        didSet {
            guard oldValue.map(WatchSyncContent.workoutContent) != _workoutSnapshot.map(WatchSyncContent.workoutContent) else { return }
            DispatchQueue.main.async {
                self.objectWillChange.send()
            }
        }
    }

    var workoutSnapshot: WatchWorkoutSnapshot? {
        _workoutSnapshot.map { fillingSetValues(in: $0) }
    }

    /// Both presentation and Log Set read this projection. Filled fields never
    /// become overrides merely because a structure/sync event stores the values.
    private func fillingSetValues(in original: WatchWorkoutSnapshot) -> WatchWorkoutSnapshot {
        guard !original.isFinishedRecord else { return original }
        var snapshot = original
        let presentation = WatchWorkoutStore.shared.libraryPresentation()
        let previous = presentation.historyIndex.latestFinishedExercises(excluding: snapshot.workoutID)
        let unit = snapshot.weightUnit ?? preferredWeightUnit
        let saved = presentation.library.savedWorkouts.first { $0.id == snapshot.sourceSavedWorkoutID }
        let ownership = SetTrackingPreferences.load().loggerFields ?? [:]
        let carriesOver = LoggingSetting.prefillPreviousValues.isOn()
        for index in snapshot.exercises.indices {
            let exercise = snapshot.exercises[index]
            let type = exercise.effectiveTrackingType
            let entry = exercise.exerciseUuid.flatMap { previous[$0] }
            let factor = entry?.weightUnit == nil || entry?.weightUnit == unit
                ? 1 : (unit == .pound ? 2.2046226218487757 : 1 / 2.2046226218487757)
            let prior = !carriesOver ? [] : entry?.exercise.sets.sorted { $0.order < $1.order }.map { set in
                SetValuePrefill.SetInput(values: .init(weight: set.weight.map { $0 * factor },
                    repetitions: set.reps, duration: set.duration, distance: set.distance), isWarmup: set.tag == "warmUp")
            } ?? []
            let plan = saved?.exercises.first { $0.id == exercise.routineExerciseID }
                ?? saved?.exercises.first { $0.order == exercise.order && $0.exerciseUuid == exercise.exerciseUuid }
            let inputs = exercise.sets.map { set -> SetValuePrefill.SetInput in
                let ownershipEntry = ownership[set.id.uuidString]
                let fields = ownershipEntry?.fields
                let rawValues = SetValuePrefill.Values(weight: set.weight, repetitions: set.reps,
                                                       duration: set.duration, distance: set.distance)
                // A recovered Watch session from before provenance existed
                // may contain real edits. Keep those stored measurements;
                // every newly created row now has an explicit ownership entry.
                let entered = fields ?? (original.startedOnWatch == true
                    ? Set(type.columns.filter { rawValues[$0] != nil }) : [])
                let target = fields == nil ? plan?.sets.first { $0.order == set.order } : nil
                let targetFactor = saved?.weightUnit == nil || saved?.weightUnit == unit
                    ? 1 : (unit == .pound ? 2.2046226218487757 : 1 / 2.2046226218487757)
                var targets = ownershipEntry?.targets
                if var existing = targets {
                    existing.weight = existing.weight.map { $0 * (unit == .pound ? 2.2046226218487757 : 1) }
                    targets = existing
                } else {
                    targets = .init(weight: target?.weight.map { $0 * targetFactor },
                        repetitions: target?.reps ?? target?.maxTargetReps ?? target?.minTargetReps
                            ?? (fields == nil && snapshot.sourceSavedWorkoutID != nil ? set.maxTargetReps ?? set.minTargetReps : nil),
                        duration: target?.duration, distance: target?.distance)
                }
                return .init(values: rawValues, userEnteredFields: entered,
                    targets: targets ?? .init(),
                    isCompleted: set.completed, isWarmup: set.tag == "warmUp")
            }
            let values = SetValuePrefill.resolve(currentSets: inputs, previousSets: prior, trackingType: type)
            for row in exercise.sets.indices where !exercise.sets[row].completed {
                snapshot.exercises[index].sets[row].weight = values[row].weight
                snapshot.exercises[index].sets[row].reps = values[row].repetitions
                snapshot.exercises[index].sets[row].duration = values[row].duration
                snapshot.exercises[index].sets[row].distance = values[row].distance
            }
        }
        snapshot.selectedSetText = snapshot.trackedSelectedSetText
        return snapshot
    }

    private func targetsCurrentWorkout(_ uuid: UUID) -> Bool {
        dispatchPrecondition(condition: .onQueue(WorkoutRecorder.queue))
        return (workoutSnapshot?.workoutID == uuid || recorder?.uuid == uuid) &&
            (workoutSnapshot == nil || workoutSnapshot?.workoutID == uuid) &&
            (recorder?.uuid == nil || recorder?.uuid == uuid)
    }

    private func publishSnapshot(_ snapshot: WatchWorkoutSnapshot?) {
        if let snapshot, !snapshot.isFinishedRecord {
            SetTrackingPreferences.beginLoggerSession(workoutID: snapshot.workoutID, startedAt: snapshot.startDate)
        }
        _workoutSnapshot = snapshot
        NotificationManager.shared.syncRestNotification(snapshot)
    }

    /// Refreshes UI that derives its state from the durable event outbox.
    /// The outbox intentionally lives outside the published snapshot so it
    /// survives archiving a finished workout.
    func notifySyncStateChanged() {
        DispatchQueue.main.async {
            self.objectWillChange.send()
        }
        refreshRecordingDiagnostic()
    }

    /// A read-only support snapshot for development builds. This never starts,
    /// stops or changes a HealthKit session, and contains no workout notes.
    func refreshRecordingDiagnostic() {
        #if DEBUG && !targetEnvironment(simulator)
        WorkoutRecorder.perform {
            let manager = self.recorder
            var state: [String: Any] = [
                "capturedAt": Date().timeIntervalSince1970,
                "recovering": self.isRecoveringRecording,
                "starting": self.isStartingRecording,
                "hasSnapshot": self.workoutSnapshot != nil,
                "isFinished": self.workoutSnapshot?.isFinishedRecord ?? false
            ]
            state["workoutID"] = self.workoutSnapshot?.workoutID.uuidString
            state["sessionWorkoutID"] = manager?.uuid?.uuidString
            state["sessionState"] = manager?.state.name
            state["recordingError"] = self.recordingError
            state["heartRate"] = manager?.mostRecentHeartRate
            state["heartRateDate"] = manager?.mostRecentHeartRateDate?.timeIntervalSince1970
            state["activeEnergyKilocalories"] = manager?.burnedCalories
            state["healthTestMode"] = self.isHealthTestWorkout
            guard let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
                  let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) else { return }
            try? data.write(to: directory.appendingPathComponent("LiteweightRecordingState.json"), options: .atomic)
        }
        #endif
    }

    @discardableResult
    func archiveSnapshot(workoutID: UUID) -> Bool {
        guard self.workoutSnapshot?.workoutID == workoutID else { return true }
        #if DEBUG
        preserveTestIdentityDuringRecovery(workoutSnapshot)
        #endif
        do {
            try WatchWorkoutStore.shared.clearSnapshot()
            publishSnapshot(nil)
            return true
        } catch {
            recordPersistenceFailure(error)
            return false
        }
    }

    @discardableResult
    private func persistSnapshot(_ snapshot: WatchWorkoutSnapshot) -> Bool {
        do {
            switch try WatchWorkoutStore.shared.replaceSnapshot(snapshot) {
            case .rejected: return false
            case .unchanged:
                _workoutSnapshot = snapshot
                return true
            case .changed:
                publishSnapshot(snapshot)
                return true
            }
        } catch {
            recordPersistenceFailure(error)
            return false
        }
    }

    @discardableResult
    private func commitEvent(
        snapshotChange: WatchWorkoutSnapshotChange = .keep,
        workoutID: UUID,
        kind: WatchWorkoutEventKind,
        exerciseID: UUID? = nil,
        setID: UUID? = nil,
        weight: Double? = nil,
        reps: Int? = nil,
        rpe: Double? = nil,
        completed: Bool? = nil,
        restTimerEnd: Date? = nil,
        keepRestTimerRunning: Bool? = nil,
        startDate: Date? = nil,
        endDate: Date? = nil,
        title: String? = nil,
        sessionEffort: Double? = nil,
        eventSnapshot: WatchWorkoutSnapshot? = nil,
        tag: String? = nil,
        catalogExerciseUuid: UUID? = nil,
        afterExerciseID: UUID? = nil,
        savedWorkout: WatchSavedWorkout? = nil,
        removedExerciseIDs: [UUID]? = nil, removedSetIDs: [UUID]? = nil,
        fieldChanges: WatchWorkoutFieldChanges? = WatchWorkoutFieldChanges(),
        requiresImmediatePersistence: Bool = false
    ) -> Bool {
        #if DEBUG
        if case .replace(nil) = snapshotChange {
            preserveTestIdentityDuringRecovery(workoutSnapshot)
        }
        #endif
        do {
            if kind == .workoutFinished, let history = eventSnapshot ?? workoutSnapshot {
                // Preserve bundled stills before the compact finish enters the
                // outbox. This job precedes the durable terminal checkpoint on
                // the same writer queue, so history can immediately use it.
                WatchWorkoutStore.shared.cacheHistoryMedia(from: history)
            }
            _ = try WatchWorkoutStore.shared.commitEvent(
                snapshotChange: snapshotChange,
                requiresImmediatePersistence: requiresImmediatePersistence
            ) { sequence, persistedSnapshot in
                self.makeEvent(
                    sequence: sequence,
                    weightUnit: persistedSnapshot?.weightUnit,
                    workoutID: workoutID,
                    kind: kind,
                    exerciseID: exerciseID,
                    setID: setID,
                    weight: weight,
                    reps: reps,
                    rpe: rpe,
                    completed: completed,
                    restTimerEnd: restTimerEnd,
                    keepRestTimerRunning: keepRestTimerRunning,
                    startDate: startDate,
                    endDate: endDate,
                    title: title,
                    sessionEffort: sessionEffort,
                    snapshot: (eventSnapshot ?? ([.savedWorkoutUpserted, .savedWorkoutDeleted].contains(kind) ? nil : persistedSnapshot)).map(WatchWorkoutStore.compactSnapshot),
                    tag: tag,
                    catalogExerciseUuid: catalogExerciseUuid,
                    afterExerciseID: afterExerciseID,
                    savedWorkout: savedWorkout,
                    removedExerciseIDs: removedExerciseIDs, removedSetIDs: removedSetIDs,
                    fieldChanges: fieldChanges
                )
            }
            if case .replace(let snapshot) = snapshotChange {
                publishSnapshot(snapshot)
            }
            DispatchQueue.main.async {
                PhoneConnectionManager.shared.flushEventOutbox()
            }
            return true
        } catch {
            recordPersistenceFailure(error)
            return false
        }
    }

    private func makeEvent(sequence: Int64, weightUnit: WatchWorkoutWeightUnit?,
                           workoutID: UUID, kind: WatchWorkoutEventKind,
                           exerciseID: UUID? = nil, setID: UUID? = nil,
                           weight: Double? = nil, reps: Int? = nil,
                           rpe: Double? = nil, completed: Bool? = nil,
                           restTimerEnd: Date? = nil,
                           keepRestTimerRunning: Bool? = nil,
                           startDate: Date? = nil, endDate: Date? = nil,
                           title: String? = nil,
                           sessionEffort: Double? = nil,
                           snapshot: WatchWorkoutSnapshot? = nil,
                           tag: String? = nil,
                           catalogExerciseUuid: UUID? = nil,
                           afterExerciseID: UUID? = nil,
                           savedWorkout: WatchSavedWorkout? = nil,
                           removedExerciseIDs: [UUID]? = nil, removedSetIDs: [UUID]? = nil,
                           fieldChanges: WatchWorkoutFieldChanges? = WatchWorkoutFieldChanges()) -> WatchWorkoutEvent {
        WatchWorkoutEvent(workoutID: workoutID,
                          sequence: sequence,
                          kind: kind, exerciseID: exerciseID, setID: setID,
                          weight: weight, reps: reps, rpe: rpe,
                          completed: completed, restTimerEnd: restTimerEnd,
                          keepRestTimerRunning: keepRestTimerRunning,
                          startDate: startDate, endDate: endDate, title: title,
                          weightUnit: weightUnit,
                          sessionEffort: sessionEffort,
                          snapshot: snapshot,
                          tag: tag,
                          catalogExerciseUuid: catalogExerciseUuid,
                          afterExerciseID: afterExerciseID,
                          savedWorkout: savedWorkout,
                          removedExerciseIDs: removedExerciseIDs, removedSetIDs: removedSetIDs,
                          fieldChanges: fieldChanges)
    }

}

extension WatchTraining {
    func applyWorkoutSnapshot(_ snapshot: WatchWorkoutSnapshot, healthTestModePreference: Bool? = nil) {
        WorkoutRecorder.perform {
            guard snapshot.schemaVersion <= WatchWorkoutWire.schemaVersion else {
                os_log("Ignoring unsupported workout snapshot version=%d", type: .error, snapshot.schemaVersion)
                return
            }
            if let manager = self.recorder, manager.isFinalizingWorkout, manager.uuid != snapshot.workoutID { return }
            let pending = WatchWorkoutStore.shared.pendingEvents().filter { $0.workoutID == snapshot.workoutID }
            guard !pending.contains(where: { $0.kind == .workoutFinished || $0.kind == .workoutDiscarded }) else { return }
            if let current = self.workoutSnapshot, !current.isFinishedRecord {
                guard current.workoutID == snapshot.workoutID, pending.isEmpty else { return }
            }
            let explicitUnit = UserDefaults.standard.string(forKey: "watch.preferredWeightUnit")
                .flatMap(WatchWorkoutWeightUnit.init(rawValue:))
            var snapshot = WatchWorkoutEditing.converting(snapshot, to: explicitUnit ?? snapshot.weightUnit ?? self.preferredWeightUnit)
            // Legacy phone snapshots on this path describe the current workout;
            // terminal intent arrives through the explicit finish/discard path.
            if snapshot.isFinished == nil { snapshot.isFinished = false }
            snapshot.selectedSetText = snapshot.trackedSelectedSetText ?? snapshot.selectedSetText
            if let current = self.workoutSnapshot, current.workoutID == snapshot.workoutID {
                if current.startedOnWatch == true { snapshot.startedOnWatch = true }
                snapshot.healthTestMode = snapshot.isHealthTestWorkout || current.isHealthTestWorkout
                // A compact live message can precede the full artwork file.
                let previous = Dictionary(uniqueKeysWithValues: current.exercises.map { ($0.id, $0) })
                for index in snapshot.exercises.indices where snapshot.exercises[index].imageData == nil {
                    let exercise = snapshot.exercises[index]
                    if let old = previous[exercise.id], old.exerciseUuid == exercise.exerciseUuid {
                        snapshot.exercises[index].imageData = old.imageData
                    }
                }
            }
            #if DEBUG
            snapshot.healthTestMode = snapshot.isHealthTestWorkout || healthTestModePreference == true
            // A newer phone projection must not erase test provenance already
            // persisted on the Watch, including after a preference change.
            if self.workoutSnapshot?.workoutID == snapshot.workoutID,
               self.isHealthTestWorkout {
                snapshot.healthTestMode = true
                snapshot.healthTestWorkoutPaused = self.workoutSnapshot?.healthTestWorkoutPaused
            }
            if snapshot.isHealthTestWorkout {
                snapshot.activeEnergyKilocalories = nil
                if let manager = self.recorder, manager.uuid == snapshot.workoutID {
                    snapshot.healthTestWorkoutPaused = snapshot.healthTestWorkoutPaused ?? (manager.state == .paused)
                }
            }
            #endif
            let receipt: WatchWorkoutStore.SnapshotReceipt
            do {
                receipt = try WatchWorkoutStore.shared.replaceSnapshot(snapshot, fromPhone: true)
            } catch {
                self.recordPersistenceFailure(error)
                return
            }
            guard receipt != .rejected else { return }
            #if DEBUG
            // Preference bundled with a stale/different workout must not alter
            // the current workout before the projection passes validation.
            if let healthTestModePreference, UserDefaults.standard.healthTestMode != healthTestModePreference {
                UserDefaults.standard.healthTestMode = healthTestModePreference
            }
            #endif
            if receipt == .unchanged {
                if !snapshot.isFinishedRecord {
                    SetTrackingPreferences.beginLoggerSession(workoutID: snapshot.workoutID, startedAt: snapshot.startDate)
                }
                self._workoutSnapshot = snapshot
                self.reconcileFinishedWorkoutAfterRecovery()
                if self.recorder == nil { self.ensureAutomaticRecording() }
                return
            }
            self.publishSnapshot(snapshot)
            self.applyLocalRest(snapshot)

            if let manager = self.recorder,
               manager.uuid == snapshot.workoutID {
                #if DEBUG
                manager.setHealthTestMode(snapshot.isHealthTestWorkout)
                #endif
            }
            self.reconcileFinishedWorkoutAfterRecovery()
            self.ensureAutomaticRecording()
        }
    }

    func updateSet(workoutID: UUID, exerciseID: UUID, setID: UUID,
                   weight: Double?, reps: Int?, rpe: Double?) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot,
                  snapshot.workoutID == workoutID,
                  let exerciseIndex = snapshot.exercises.firstIndex(where: { $0.id == exerciseID }),
                  let setIndex = snapshot.exercises[exerciseIndex].sets.firstIndex(where: { $0.id == setID }) else { return }

            var set = snapshot.exercises[exerciseIndex].sets[setIndex]
            guard set.weight != weight || set.reps != reps || set.rpe != rpe else {
                return
            }
            if set.weight != weight { SetTrackingPreferences.markLoggerField(.weight, for: setID) }
            if set.reps != reps { SetTrackingPreferences.markLoggerField(.reps, for: setID) }
            set.weight = weight
            set.reps = reps
            set.rpe = rpe
            snapshot.exercises[exerciseIndex].sets[setIndex] = set
            snapshot = self.fillingSetValues(in: snapshot)
            snapshot.selectedSetID = setID
            snapshot.selectedSetText = snapshot.trackedSelectedSetText
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            self.commitEvent(snapshotChange: .replace(snapshot),
                             workoutID: workoutID, kind: .setUpdated,
                             exerciseID: exerciseID, setID: setID,
                             weight: weight, reps: reps, rpe: rpe)
        }
    }

    func toggleSet(workoutID: UUID, exerciseID: UUID, setID: UUID) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot,
                  snapshot.workoutID == workoutID,
                  let exerciseIndex = snapshot.exercises.firstIndex(where: { $0.id == exerciseID }),
                  let setIndex = snapshot.exercises[exerciseIndex].sets.firstIndex(where: { $0.id == setID }) else { return }

            var set = snapshot.exercises[exerciseIndex].sets[setIndex]
            if !set.completed {
                guard self.persistDisplayedSetValues(&snapshot, setID: setID) else { return }
            }
            set.completed.toggle()
            snapshot.exercises[exerciseIndex].sets[setIndex] = set
            snapshot = self.fillingSetValues(in: snapshot)
            snapshot.selectedSetID = setID
            snapshot.selectedSetText = snapshot.trackedSelectedSetText
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            self.commitEvent(snapshotChange: .replace(snapshot),
                             workoutID: workoutID, kind: .setCompletionChanged,
                             exerciseID: exerciseID, setID: setID,
                             completed: set.completed)
        }
    }

    func addSet(workoutID: UUID, exerciseID: UUID) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot,
                  snapshot.workoutID == workoutID,
                  let exerciseIndex = snapshot.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            let source = snapshot.exercises[exerciseIndex].sets.last
            let set = WatchWorkoutSet(
                order: snapshot.exercises[exerciseIndex].sets.count + 1,
                previousWeight: source?.previousWeight ?? source?.weight,
                previousReps: source?.previousReps ?? source?.reps
            )
            SetTrackingPreferences.setLoggerFields([], for: set.id)
            snapshot.exercises[exerciseIndex].sets.append(set)
            snapshot = self.fillingSetValues(in: snapshot)
            snapshot.selectedSetID = set.id
            snapshot.selectedSetText = snapshot.trackedSelectedSetText
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            self.commitEvent(snapshotChange: .replace(snapshot),
                             workoutID: workoutID, kind: .setAdded,
                             exerciseID: exerciseID, setID: set.id,
                             weight: snapshot.exercises[exerciseIndex].sets.last?.weight,
                             reps: snapshot.exercises[exerciseIndex].sets.last?.reps, rpe: nil)
        }
    }

    func deleteSet(workoutID: UUID, exerciseID: UUID, setID: UUID) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot,
                  snapshot.workoutID == workoutID,
                  let exerciseIndex = snapshot.exercises.firstIndex(where: { $0.id == exerciseID }),
                  snapshot.exercises[exerciseIndex].sets.count > 1,
                  let setIndex = snapshot.exercises[exerciseIndex].sets.firstIndex(where: { $0.id == setID }) else { return }
            snapshot.exercises[exerciseIndex].sets.remove(at: setIndex)
            for index in snapshot.exercises[exerciseIndex].sets.indices {
                snapshot.exercises[exerciseIndex].sets[index].order = index + 1
            }
            let remaining = snapshot.exercises[exerciseIndex].sets
            snapshot.selectedSetID = remaining[min(setIndex, remaining.count - 1)].id
            snapshot.selectedSetText = remaining.first { $0.id == snapshot.selectedSetID }
                .map { $0.displayText(weightUnit: snapshot.weightUnit ?? .kilogram, trackingType: snapshot.exercises[exerciseIndex].effectiveTrackingType(for: $0)) }
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            self.commitEvent(snapshotChange: .replace(snapshot),
                             workoutID: workoutID, kind: .setDeleted,
                             exerciseID: exerciseID, setID: setID)
        }
    }

    func updateSetTag(workoutID: UUID, exerciseID: UUID, setID: UUID, tag: String?) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot,
                  snapshot.workoutID == workoutID,
                  let exerciseIndex = snapshot.exercises.firstIndex(where: { $0.id == exerciseID }),
                  let setIndex = snapshot.exercises[exerciseIndex].sets.firstIndex(where: { $0.id == setID }) else { return }
            snapshot.exercises[exerciseIndex].sets[setIndex].tag = tag
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            self.commitEvent(snapshotChange: .replace(snapshot),
                             workoutID: workoutID, kind: .setTagChanged,
                             exerciseID: exerciseID, setID: setID, tag: tag)
        }
    }

    func addExercise(workoutID: UUID, afterExerciseID: UUID, catalogExerciseUuid: UUID, name: String, muscleGroup: String?, imageURL: String?) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot,
                  snapshot.workoutID == workoutID,
                  let exerciseIndex = snapshot.exercises.firstIndex(where: { $0.id == afterExerciseID }) else { return }
            let set = WatchWorkoutSet(order: 1)
            let exercise = WatchWorkoutExercise(
                order: exerciseIndex + 2,
                name: name,
                sets: [set],
                restTimerDuration: snapshot.exercises[exerciseIndex].restTimerDuration,
                muscleGroup: muscleGroup,
                exerciseUuid: catalogExerciseUuid,
                imageURL: imageURL
            )
            SetTrackingPreferences.setLoggerFields([], for: set.id)
            snapshot.exercises.insert(exercise, at: exerciseIndex + 1)
            snapshot = self.fillingSetValues(in: snapshot)
            for index in snapshot.exercises.indices {
                snapshot.exercises[index].order = index + 1
            }
            snapshot.selectedSetID = set.id
            snapshot.selectedSetText = snapshot.trackedSelectedSetText
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            self.commitEvent(snapshotChange: .replace(snapshot),
                             workoutID: workoutID, kind: .exerciseAdded,
                             exerciseID: exercise.id, setID: set.id,
                             catalogExerciseUuid: catalogExerciseUuid,
                             afterExerciseID: afterExerciseID)
        }
    }

    func replaceExercise(workoutID: UUID, exerciseID: UUID, catalogExerciseUuid: UUID, name: String, muscleGroup: String?, imageURL: String?) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot,
                  snapshot.workoutID == workoutID,
                  let exerciseIndex = snapshot.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            snapshot.exercises[exerciseIndex].exerciseUuid = catalogExerciseUuid
            snapshot.exercises[exerciseIndex].name = name
            snapshot.exercises[exerciseIndex].muscleGroup = muscleGroup
            snapshot.exercises[exerciseIndex].imageURL = imageURL
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            self.commitEvent(snapshotChange: .replace(snapshot),
                             workoutID: workoutID, kind: .exerciseReplaced,
                             exerciseID: exerciseID,
                             catalogExerciseUuid: catalogExerciseUuid)
        }
    }

    func deleteExercise(workoutID: UUID, exerciseID: UUID) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot,
                  snapshot.workoutID == workoutID,
                  snapshot.exercises.count > 1,
                  let exerciseIndex = snapshot.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            snapshot.exercises.remove(at: exerciseIndex)
            for index in snapshot.exercises.indices {
                snapshot.exercises[index].order = index + 1
            }
            let fallback = snapshot.exercises[min(exerciseIndex, snapshot.exercises.count - 1)]
            snapshot.selectedSetID = fallback.sets.first?.id
            snapshot.selectedSetText = fallback.sets.first
                .map { $0.displayText(weightUnit: snapshot.weightUnit ?? .kilogram, trackingType: fallback.effectiveTrackingType(for: $0)) }
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            self.commitEvent(snapshotChange: .replace(snapshot),
                             workoutID: workoutID, kind: .exerciseDeleted,
                             exerciseID: exerciseID)
        }
    }

    func startRestTimer(workoutID: UUID, duration: TimeInterval = 60) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot, snapshot.workoutID == workoutID else { return }
            snapshot.restTimerEnd = Date().addingTimeInterval(duration)
            snapshot.keepRestTimerRunning = true
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            guard self.commitEvent(snapshotChange: .replace(snapshot),
                                   workoutID: workoutID, kind: .restTimerUpdated,
                                   restTimerEnd: snapshot.restTimerEnd,
                                   keepRestTimerRunning: true) else { return }
        }
    }

    func stopRestTimer(workoutID: UUID) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot, snapshot.workoutID == workoutID else { return }
            snapshot.restTimerEnd = nil
            snapshot.keepRestTimerRunning = false
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            guard self.commitEvent(snapshotChange: .replace(snapshot),
                                   workoutID: workoutID, kind: .restTimerUpdated,
                                   restTimerEnd: nil,
                                   keepRestTimerRunning: false) else { return }
        }
    }

    func finishPersistedWorkout(start: Date, end: Date, title: String?, uuid: UUID,
                                sessionEffort: Double? = nil) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot, snapshot.workoutID == uuid else { return }
            snapshot.startDate = start
            snapshot.endDate = end
            snapshot.isFinished = true
            snapshot.title = title ?? snapshot.title
            snapshot.sessionEffort = sessionEffort.map { min(max($0, 1), 10) }
                ?? snapshot.sessionEffort
            snapshot.activeEnergyKilocalories = self.recorder?.burnedCalories
            snapshot.updatedAt = Date()
            guard self.advanceRevision(&snapshot) else { return }
            self.commitEvent(snapshotChange: .replace(snapshot),
                             workoutID: uuid, kind: .workoutFinished,
                             startDate: start, endDate: end, title: title,
                             sessionEffort: snapshot.sessionEffort,
                             eventSnapshot: snapshot)
        }
    }

    func discardPersistedWorkout(uuid: UUID) {
        WorkoutRecorder.perform {
            guard let snapshot = self.workoutSnapshot, snapshot.workoutID == uuid else { return }
            self.commitEvent(snapshotChange: .replace(nil),
                             workoutID: uuid, kind: .workoutDiscarded,
                             startDate: snapshot.startDate,
                             endDate: snapshot.endDate,
                             title: snapshot.title)
        }
    }

    func recordHealthKitFailure(uuid: UUID, message: String) {
        WorkoutRecorder.perform {
            self.recordHealthKitFailureOnQueue(uuid: uuid, message: message)
        }
    }

    @discardableResult
    func recordHealthKitFailureOnQueue(uuid: UUID, message: String) -> Bool {
        guard let snapshot = workoutSnapshot, snapshot.workoutID == uuid else { return false }
        #if DEBUG
        // End/discard callbacks from a session retired by a preference change
        // must never turn a local test workout into a recording failure.
        if isHealthTestWorkout { return true }
        #endif
        recordingError = message
        return commitEvent(workoutID: uuid, kind: .workoutFailed,
                           startDate: snapshot.startDate, endDate: snapshot.endDate,
                           title: message, eventSnapshot: snapshot)
    }

    func ensureWorkoutProjection(uuid: UUID, start: Date) {
        WorkoutRecorder.perform {
            guard !WatchWorkoutStore.shared.isTerminalWorkout(uuid) else { return }
            var snapshot = self.workoutSnapshot
            if snapshot?.workoutID != uuid {
                snapshot = WatchWorkoutSnapshot.placeholder(workoutID: uuid, startDate: start)
            } else {
                snapshot?.startDate = start
                snapshot?.endDate = nil
                snapshot?.isFinished = false
                snapshot?.updatedAt = Date()
            }
            if let snapshot = snapshot {
                self.persistSnapshot(snapshot)
            }
        }
    }

    func recoverWorkoutSession(workoutSession: HKWorkoutSession,
                               completion: (() -> Void)? = nil) {
        WorkoutRecorder.perform {
            #if DEBUG
            if let manager = self.recorder,
               manager.healthTestMode || (manager.uuid == nil && (manager.state == .prepared || manager.state == .notStarted)) {
                manager.discard()
                self.recorder = nil
            }
            #endif
            if let manager = self.recorder {
                // Recovery and prepare/start callbacks can race. A duplicate
                // recovery must not trap on the session queue or install a
                // second facade over a live/finalizing recording.
                if manager.manages(workoutSession) || manager.state == .running ||
                    manager.state == .paused || manager.isFinalizingWorkout {
                    if let snapshot = self.workoutSnapshot {
                        manager.associateRecoveredWorkout(snapshot.workoutID)
                    }
                    if let id = manager.uuid, WatchWorkoutStore.shared.shouldDiscardRecoveredWorkout(id),
                       !manager.isFinalizingWorkout {
                        manager.discard()
                        self.recorder = nil
                    }
                    self.isRecoveringRecording = false
                    self.reconcileFinishedWorkoutAfterRecovery()
                    self.ensureAutomaticRecording()
                    DispatchQueue.main.async { completion?() }
                    return
                }
                manager.discard()
                self.recorder = nil
            }
            #if DEBUG
            let builder = workoutSession.associatedWorkoutBuilder()
            let recoveredID = (builder.metadata[HKMetadataKeyExternalUUID] as? String).flatMap(UUID.init(uuidString:))
            let snapshot = self.workoutSnapshot
            let matchesSnapshot = recoveredID == nil || recoveredID == snapshot?.workoutID
            let retiredTestID = UserDefaults.standard.string(forKey: Self.retiredTestWorkoutKey).flatMap(UUID.init(uuidString:))
            let matchesRetiredTest = retiredTestID != nil && (recoveredID == nil || recoveredID == retiredTestID)
            if UserDefaults.standard.healthTestMode ||
                builder.metadata[WorkoutRecorder.healthTestMetadataKey] as? Bool == true ||
                (matchesSnapshot && snapshot?.isHealthTestWorkout == true) || matchesRetiredTest {
                let recoveredStart = builder.startDate ?? Date()
                let wasPaused = workoutSession.state == .paused
                // Do this before any manager/data source is attached. These are
                // already-running sessions from an older debug build.
                workoutSession.delegate = nil
                builder.delegate = nil
                workoutSession.end()
                builder.discardWorkout()
                self.isRecoveringRecording = false
                UserDefaults.standard.removeObject(forKey: Self.retiredTestWorkoutKey)
                if var local = snapshot, matchesSnapshot {
                    local.healthTestMode = true
                    local.healthTestWorkoutPaused = local.healthTestWorkoutPaused ?? wasPaused
                    local.activeEnergyKilocalories = nil
                    if self.advanceRevision(&local) {
                        local.updatedAt = Date()
                        self.persistSnapshot(local)
                    }
                } else if snapshot == nil, let recoveredID, !matchesRetiredTest,
                          !WatchWorkoutStore.shared.shouldDiscardRecoveredWorkout(recoveredID) {
                    var local = WatchWorkoutSnapshot.placeholder(workoutID: recoveredID, startDate: recoveredStart)
                    local.healthTestMode = true
                    local.healthTestWorkoutPaused = wasPaused
                    self.persistSnapshot(local)
                }
                self.reconcileFinishedWorkoutAfterRecovery()
                self.ensureAutomaticRecording()
                DispatchQueue.main.async { completion?() }
                return
            }
            UserDefaults.standard.removeObject(forKey: Self.retiredTestWorkoutKey)
            #endif
            // HealthKit wants its delegate back at once, before anything else is looked at.
            let recorder = WorkoutRecorder(session: workoutSession)
            if let snapshot = self.workoutSnapshot {
                recorder.associateRecoveredWorkout(snapshot.workoutID)
            }
            if let id = recorder.uuid, WatchWorkoutStore.shared.shouldDiscardRecoveredWorkout(id) {
                recorder.discard()
                self.isRecoveringRecording = false
                self.reconcileFinishedWorkoutAfterRecovery()
                self.ensureAutomaticRecording()
                DispatchQueue.main.async { completion?() }
                return
            }
            self.recorder = recorder
            self.isRecoveringRecording = false
            if let uuid = recorder.uuid {
                if let snapshot = self.workoutSnapshot,
                   snapshot.workoutID == uuid {
                    self.applyLocalRest(snapshot)
                } else if self.workoutSnapshot?.isFinishedRecord != true {
                    // HealthKit can restore a valid session after the durable
                    // projection was lost or replaced. Always synthesize a
                    // minimal editable projection so Finish and Discard remain
                    // available instead of stranding the workout.
                    let recovered = WatchWorkoutSnapshot.placeholder(
                        workoutID: uuid,
                        startDate: recorder.startDate ?? Date())
                    self.persistSnapshot(recovered)
                }
            }
            self.reconcileFinishedWorkoutAfterRecovery()
            DispatchQueue.main.async { completion?() }
        }
    }
    
    
    /// - Parameters:
    ///   - completion: Normal workouts prepare/reuse HealthKit; debug tests
    ///                 acknowledge readiness locally, including during recovery.
    func ensurePreparedWorkoutSession(configuration: HKWorkoutConfiguration, completion: @escaping (Result<Void, Error>) -> Void) {
        WorkoutRecorder.perform {
            #if DEBUG
            if let manager = self.recorder, manager.isFinalizingWorkout,
               !self.isHealthTestWorkout {
                DispatchQueue.main.async { completion(.success(())) }
                return
            }
            if self.isRecoveringRecording,
               UserDefaults.standard.string(forKey: Self.retiredTestWorkoutKey) != nil {
                // A normal workout may follow a test discarded during recovery.
                // Retire the old session before preparing its replacement.
                DispatchQueue.main.async { completion(.success(())) }
                return
            }
            if UserDefaults.standard.healthTestMode || self.isHealthTestWorkout {
                // Recovery must inspect/retire any legacy session before a
                // manager is installed; the prepared reply needs no session.
                if self.isRecoveringRecording {
                    DispatchQueue.main.async { completion(.success(())) }
                    return
                }
                if let manager = self.recorder {
                    manager.setHealthTestMode(true)
                } else {
                    self.recorder = WorkoutRecorder(localWorkoutID: nil)
                }
                self.recordingError = nil
                DispatchQueue.main.async { completion(.success(())) }
                return
            }
            // A prepared local facade has no recording to reuse for a normal start.
            if let manager = self.recorder, manager.healthTestMode,
               manager.uuid == nil {
                self.recorder = nil
            }
            #endif
            self.prepareRecording(configuration: configuration, completion: completion)
        }
    }
    
    /// Starts recording this workout, with the prepared recording when there is one. When that fails, `recordingError` says
    /// why and there is no recorder.
    func startWorkoutSession(start: Date, uuid: UUID, healthTestMode: Bool? = nil,
                             isHealthTestWorkout: Bool = false) {
        WorkoutRecorder.perform {
            defer { self.refreshRecordingDiagnostic() }
            guard !WatchWorkoutStore.shared.isTerminalWorkout(uuid) else { return }
            guard !self.isStartingRecording else { return }
            guard self.workoutSnapshot == nil || self.workoutSnapshot?.workoutID == uuid else {
                self.recordingError = "Finish the workout already on this Watch before starting another."
                return
            }
            guard self.workoutSnapshot?.isFinishedRecord != true else { return }
            if let manager = self.recorder,
               let managerID = manager.uuid, managerID != uuid,
               manager.state == .running || manager.state == .paused || manager.isFinalizingWorkout {
                self.recordingError = "Another Watch recording is still running. Finish it before starting this workout."
                return
            }
            if self.workoutSnapshot == nil {
                guard self.persistSnapshot(.placeholder(workoutID: uuid, startDate: start)) else { return }
            }
            #if DEBUG
            // Apply start preferences only after UUID validation on this queue.
            if let healthTestMode, UserDefaults.standard.healthTestMode != healthTestMode {
                UserDefaults.standard.healthTestMode = healthTestMode
            }
            if var snapshot = self.workoutSnapshot,
               snapshot.healthTestMode == nil || isHealthTestWorkout || healthTestMode == true || self.isHealthTestWorkout {
                snapshot.healthTestMode = snapshot.isHealthTestWorkout || isHealthTestWorkout || UserDefaults.standard.healthTestMode || self.isHealthTestWorkout
                guard self.persistSnapshot(snapshot) else { return }
            }
            #endif
            guard !self.isRecoveringRecording else { return }
            #if DEBUG
            if let snapshot = self.workoutSnapshot, snapshot.isHealthTestWorkout {
                self.restoreLocalWorkout(snapshot)
                return
            }
            if let manager = self.recorder, manager.healthTestMode {
                manager.discard()
                self.recorder = nil
            }
            #endif
            self.automaticRecordingAttemptedFor = uuid
            if let recorder = self.recorder,
               recorder.state == .running || recorder.state == .paused {
                // A recording of another workout was refused above, so this one is either ours or has no ID yet.
                if recorder.uuid == nil { recorder.assign(uuid) }
                self.recordingError = nil
                recorder.publishLiveMetrics()
                return
            }
            if let recorder = self.recorder, recorder.state == .stopped {
                if recorder.isFinalizingWorkout {
                    self.recordingError = "Your previous recording is still being saved."
                    return
                }
                recorder.discard()
                self.recorder = nil
            }
            self.isStartingRecording = true
            self.recordingError = nil
            let recorder: WorkoutRecorder
            if let prepared = self.recorder, prepared.state == .prepared || prepared.state == .notStarted {
                recorder = prepared
            } else {
                do {
                    let configuration = HKWorkoutConfiguration()
                    configuration.activityType = .traditionalStrengthTraining
                    recorder = WorkoutRecorder(session: try HKWorkoutSession(healthStore: WorkoutRecorder.healthStore,
                                                                             configuration: configuration))
                } catch {
                    self.recordingError = error.localizedDescription
                    self.recorder = nil
                    return
                }
                self.recorder = recorder
            }
            // Keep liteweight's display start, but never invent sensor data for the
            // time before this Watch actually begins recording.
            recorder.start(workoutID: uuid, at: max(start, Date())) { result in
                guard self.recorder === recorder else { return }
                defer { self.refreshRecordingDiagnostic() }
                self.isStartingRecording = false
                switch result {
                case .success:
                    recorder.publishLiveMetrics()
                    if !recorder.healthTestMode { WatchFeedback.play(.start) }
                case .failure(let error):
                    self.recordingError = error.localizedDescription
                    self.recorder = nil
                }
            }
        }
    }

    func endWorkoutSession(start: Date, end: Date, title: String?, uuid: UUID,
                           sessionEffort: Double? = nil,
                           notifyPhone: Bool = true,
                           savesToHealth: Bool = true,
                           healthTestMode: Bool? = nil) {
        WorkoutRecorder.perform {
            if !notifyPhone { WatchWorkoutStore.shared.rememberTerminalWorkout(uuid) }
            // A delayed finish for A must have no effect on active workout B,
            // including preference/provenance changes and HealthKit teardown.
            guard self.targetsCurrentWorkout(uuid) else { return }
            // A phone finish can race the Watch's own finish. The original
            // HealthKit completion owns archiving and any failure handling.
            guard !WatchWorkoutFinalization.isDuplicateFinish(workoutID: uuid,
                recordingWorkoutID: self.recorder?.uuid,
                isFinalizing: self.recorder?.isFinalizingWorkout ?? false) else { return }
            #if DEBUG
            if healthTestMode == true {
                self.setHealthTestModeOnQueue(true, persistPreference: false)
            }
            #endif

            if notifyPhone, self.workoutSnapshot?.isFinishedRecord == true { return }

            // Queue the finish before HealthKit finalization so a process
            // termination cannot lose the explicit user action.
            var finishSnapshot = self.workoutSnapshot
            if notifyPhone,
               finishSnapshot == nil,
               self.recorder?.uuid == uuid {
                finishSnapshot = WatchWorkoutSnapshot.placeholder(
                    workoutID: uuid,
                    startDate: self.recorder?.startDate ?? start
                )
            }
            if notifyPhone,
               finishSnapshot?.workoutID != uuid {
                self.recordPersistenceFailure(WatchWorkoutPersistenceError.missingProjection)
                return
            }
            if var snapshot = finishSnapshot, snapshot.workoutID == uuid {
                #if DEBUG
                if self.isHealthTestWorkout {
                    snapshot.healthTestMode = true
                    self.recorder?.setHealthTestMode(true)
                }
                #endif
                snapshot.startDate = start
                snapshot.endDate = end
                snapshot.isFinished = true
                snapshot.activeEnergyKilocalories = self.recorder?.burnedCalories
                snapshot.title = title ?? snapshot.title
                snapshot.sessionEffort = sessionEffort.map { min(max($0, 1), 10) }
                    ?? snapshot.sessionEffort
                guard self.advanceRevision(&snapshot) else { return }
                snapshot.updatedAt = Date()
                let persisted = notifyPhone
                    ? self.commitEvent(snapshotChange: .replace(snapshot),
                                       workoutID: uuid, kind: .workoutFinished,
                                       startDate: start, endDate: end, title: title,
                                       sessionEffort: snapshot.sessionEffort,
                                       eventSnapshot: snapshot)
                    : self.persistSnapshot(snapshot)
                guard persisted else { return }
            }
            
            if !savesToHealth {
                // Finished on the iPhone with Apple Health off for this workout.
                if let manager = self.recorder, manager.uuid == nil || manager.uuid == uuid {
                    manager.discard()
                    self.recorder = nil
                }
                self.archiveSnapshot(workoutID: uuid)
                DispatchQueue.main.async { PhoneConnectionManager.shared.requestCurrentSnapshotIfReady() }
                return
            }

            guard let recorder = self.recorder, recorder.uuid == uuid || recorder.healthTestMode else {
                os_log("No recording of the finished workout", type: .info)
                self.discardUnusedRecording()
                #if DEBUG
                if self.workoutSnapshot?.isHealthTestWorkout == true {
                    self.archiveSnapshot(workoutID: uuid)
                    return
                }
                #endif
                // Queue the existing failure event before removing its snapshot.
                guard self.recordHealthKitFailureOnQueue(uuid: uuid, message: "Not saved to Apple Health. The workout is still saved in liteweight.") else { return }
                self.archiveSnapshot(workoutID: uuid)
                return
            }
            self.saveRecording(of: uuid, end: end, title: title)
        }
    }

    
    func discardWorkoutSession(uuid: UUID, notifyPhone: Bool = true) {
        WorkoutRecorder.perform {
            if !notifyPhone { WatchWorkoutStore.shared.rememberTerminalWorkout(uuid) }
            guard self.targetsCurrentWorkout(uuid) else { return }
            var discardSnapshot = self.workoutSnapshot
            if notifyPhone,
               discardSnapshot == nil,
               self.recorder?.uuid == uuid {
                discardSnapshot = WatchWorkoutSnapshot.placeholder(
                    workoutID: uuid,
                    startDate: self.recorder?.startDate ?? Date()
                )
            }
            if notifyPhone,
               discardSnapshot?.workoutID != uuid {
                self.recordPersistenceFailure(WatchWorkoutPersistenceError.missingProjection)
                return
            }
            if let snapshot = discardSnapshot, snapshot.workoutID == uuid {
                let persisted = notifyPhone
                    ? self.commitEvent(snapshotChange: .replace(nil),
                                       workoutID: uuid, kind: .workoutDiscarded,
                                       startDate: snapshot.startDate,
                                       endDate: snapshot.endDate,
                                       title: snapshot.title)
                    : self.archiveSnapshot(workoutID: uuid)
                guard persisted else { return }
            }
            // Without a recording there is nothing left to do.
            if self.recorder != nil { self.dropRecording(of: uuid) }
        }
    }
    
    func discardWorkoutSession() {
        WorkoutRecorder.perform {
            let recordedID = self.recorder?.uuid
            var discardSnapshot = self.workoutSnapshot
            if let snapshotID = discardSnapshot?.workoutID,
               let recordedID,
               snapshotID != recordedID {
                self.recordPersistenceFailure(WatchWorkoutPersistenceError.missingProjection)
                return
            }
            if discardSnapshot == nil, let recordedID {
                discardSnapshot = WatchWorkoutSnapshot.placeholder(
                    workoutID: recordedID,
                    startDate: self.recorder?.startDate ?? Date()
                )
            }
            guard let snapshot = discardSnapshot else {
                self.recordPersistenceFailure(WatchWorkoutPersistenceError.missingProjection)
                return
            }
            guard self.commitEvent(snapshotChange: .replace(nil),
                                   workoutID: snapshot.workoutID, kind: .workoutDiscarded,
                                   startDate: snapshot.startDate,
                                   endDate: snapshot.endDate,
                                   title: snapshot.title) else { return }
            self.recorder?.discard()
            self.recorder = nil
        }
    }
}

// MARK: - Watch-first training
extension WatchTraining {
    /// A completion requests the durable boundary for a discrete structural
    /// action. Continuous Crown edits omit it and retain their debounced writes.
    func updateCurrent(persistenceCompletion: ((Bool) -> Void)? = nil,
                       _ mutation: @escaping (inout WatchWorkoutSnapshot) -> Void) {
        WorkoutRecorder.perform {
            var persisted = false
            defer {
                if let persistenceCompletion {
                    let success = persisted
                    DispatchQueue.main.async { persistenceCompletion(success) }
                }
            }
            guard var snapshot = self.workoutSnapshot, !snapshot.isFinishedRecord else { return }
            let previous = snapshot
            // SwiftUI callers can capture main-actor bindings/state in this
            // closure. Keep session edit ordering, but execute the UI closure
            // on main, with no durable-store lock held during the hop.
            DispatchQueue.main.sync { mutation(&snapshot) }
            WatchWorkoutEditing.normalize(&snapshot)
            snapshot = self.fillingSetValues(in: snapshot)
            guard snapshot != previous, self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            snapshot.selectedSetText = snapshot.trackedSelectedSetText
            guard self.commitEvent(snapshotChange: .replace(snapshot), workoutID: snapshot.workoutID,
                                   kind: .workoutStructureUpdated, eventSnapshot: snapshot,
                                   removedExerciseIDs: previous.exercises.map(\.id).filter { oldID in
                                       !snapshot.exercises.contains { $0.id == oldID }
                                   },
                                   removedSetIDs: previous.exercises.flatMap(\.sets).map(\.id).filter { oldID in
                                       !snapshot.exercises.flatMap(\.sets).contains { $0.id == oldID }
                                   }, fieldChanges: .between(previous: previous, next: snapshot),
                                   requiresImmediatePersistence: persistenceCompletion != nil) else { return }
            var trackingChanges: [(UUID, SetTrackingType)] = []
            for exercise in snapshot.exercises {
                guard let old = previous.exercises.first(where: { $0.id == exercise.id }),
                      old.trackingType != exercise.trackingType,
                      let type = exercise.trackingType.flatMap(SetTrackingType.init(rawValue:)),
                      let catalogID = exercise.exerciseUuid else { continue }
                trackingChanges.append((catalogID, type))
            }
            if !trackingChanges.isEmpty {
                let changes = trackingChanges
                DispatchQueue.main.async {
                    for (id, type) in changes { SetTrackingPreferences.setOverride(type, for: id) }
                    self.syncTrackingPreferences()
                }
            }
            self.applyLocalRest(snapshot)
            persisted = true
        }
    }

    func setTrackingType(_ type: SetTrackingType, exerciseID: UUID) {
        updateCurrent { snapshot in
            guard let index = snapshot.exercises.firstIndex(where: { $0.id == exerciseID }),
                  snapshot.exercises[index].effectiveTrackingType != type else { return }
            snapshot.exercises[index].trackingType = type.rawValue
            for set in snapshot.exercises[index].sets.indices where !snapshot.exercises[index].sets[set].completed {
                snapshot.exercises[index].sets[set].prepareForTracking(type)
            }
        }
    }

    func selectSet(_ id: UUID) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot, snapshot.selectedSetID != id,
                  snapshot.exercises.flatMap(\.sets).contains(where: { $0.id == id }) else { return }
            snapshot.selectedSetID = id
            snapshot.selectedSetText = snapshot.trackedSelectedSetText
            snapshot.updatedAt = Date()
            guard self.advanceRevision(&snapshot) else { return }
            self.persistSnapshot(snapshot)
        }
    }

    /// The phone's completion event changes completion/rest only. Queue the
    /// displayed measurements first so a no-edit Log Set also records its fills
    /// on the phone. The following immediate completion checkpoint durably
    /// contains both events, retaining the existing rest/Live Activity behavior.
    private func persistDisplayedSetValues(_ snapshot: inout WatchWorkoutSnapshot, setID: UUID) -> Bool {
        guard advanceRevision(&snapshot) else { return false }
        snapshot.updatedAt = Date()
        var fields = WatchWorkoutFieldChanges()
        fields.sets[setID.uuidString] = ["weight", "reps", "duration", "distance"]
        return commitEvent(snapshotChange: .replace(snapshot), workoutID: snapshot.workoutID,
                           kind: .workoutStructureUpdated, eventSnapshot: snapshot, fieldChanges: fields)
    }

    /// Without `completed`, the set's state is switched. Log Set asks for true, so a set the iPhone checked off a
    /// moment earlier stays checked.
    func completeSet(exerciseID: UUID, setID: UUID, completed target: Bool? = nil) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot, !snapshot.isFinishedRecord,
                  let exercise = snapshot.exercises.firstIndex(where: { $0.id == exerciseID }),
                  let set = snapshot.exercises[exercise].sets.firstIndex(where: { $0.id == setID }),
                  snapshot.exercises[exercise].sets[set].completed != target else { return }
            if !snapshot.exercises[exercise].sets[set].completed {
                guard self.persistDisplayedSetValues(&snapshot, setID: setID) else { return }
            }
            snapshot.exercises[exercise].sets[set].completed.toggle()
            let completed = snapshot.exercises[exercise].sets[set].completed
            snapshot.selectedSetID = completed ? WatchWorkoutEditing.nextSet(in: snapshot, after: setID) : setID
            if completed, LoggingSetting.autoStartRestTimer.isOn() {
                snapshot.restTimerEnd = Date().addingTimeInterval(snapshot.exercises[exercise].restTimerDuration ?? 60)
                snapshot.pausedRestRemaining = nil
                self.restSetID = setID
            } else if completed {
                // As on the iPhone: a rest started by hand keeps running, and one that is over is done.
                if snapshot.pausedRestRemaining == nil, let end = snapshot.restTimerEnd, end <= Date() {
                    snapshot.restTimerEnd = nil
                }
            } else if self.restSetID == nil || self.restSetID == setID {
                // The rest belongs to the last set logged. Unchecking an older one leaves it running.
                snapshot.restTimerEnd = nil
                snapshot.pausedRestRemaining = nil
            }
            snapshot.updatedAt = Date()
            snapshot.selectedSetText = snapshot.trackedSelectedSetText
            guard self.advanceRevision(&snapshot),
                  self.commitEvent(snapshotChange: .replace(snapshot), workoutID: snapshot.workoutID,
                                   kind: .setCompletionChanged, exerciseID: exerciseID, setID: setID,
                                   completed: completed, eventSnapshot: snapshot) else { return }
            self.applyLocalRest(snapshot)
            // Only a committed local log announces completion. Phone snapshot
            // delivery uses applyLocalRest and never replays this cue.
            let isRecord = completed && LoggingSetting.personalRecordAlerts.isOn() && WatchWorkoutSummary.recordSetIDs(in: snapshot, history: WatchWorkoutStore.shared.library().history).contains(setID)
            WatchFeedback.play(completed ? (isRecord ? .directionUp : .success) : .click)
        }
    }

    func addExercise(_ pick: WatchExercisePick, after: UUID? = nil) {
        updateCurrent { snapshot in
            let index = after.flatMap { id in snapshot.exercises.firstIndex { $0.id == id } }.map { $0 + 1 }
                ?? snapshot.exercises.count
            let type = SetTrackingPreferences.override(for: pick.id)
                ?? SetTrackingType.defaultType(name: pick.name, equipment: WatchWorkoutSummary.equipment(pick.name).map { [$0] } ?? [])
            let set = WatchWorkoutSet(order: 1)
            SetTrackingPreferences.setLoggerFields([], for: set.id)
            let exercise = WatchWorkoutExercise(order: index + 1, name: pick.name, sets: [set],
                                               restTimerDuration: 90, muscleGroup: pick.muscle,
                                               exerciseUuid: pick.id, imageURL: pick.imageURL, trackingType: type.rawValue)
            snapshot.exercises.insert(exercise, at: index)
            if snapshot.selectedSetID == nil { snapshot.selectedSetID = set.id }
        }
    }

    func startBlankWorkout(title: String = "Workout") {
        begin(WatchWorkoutEditing.newWorkout(exercises: [], title: title, unit: preferredWeightUnit))
    }

    func startWorkout(from saved: WatchSavedWorkout) {
        var snapshot = WatchWorkoutEditing.newWorkout(exercises: saved.exercises, title: saved.title,
                                                      unit: saved.weightUnit, sourceSavedWorkoutID: saved.id)
        copyNotes(from: saved.exercises, into: &snapshot, sourceIsSavedWorkout: true)
        snapshot.comment = saved.comment
        copyTrackingTypes(from: saved.exercises, into: &snapshot)
        begin(WatchWorkoutEditing.converting(snapshot, to: preferredWeightUnit), source: saved.exercises, isPlan: true)
    }

    func repeatWorkout(_ history: WatchWorkoutSnapshot) {
        var snapshot = WatchWorkoutEditing.newWorkout(exercises: history.exercises,
                                                      title: history.title ?? "Workout",
                                                      unit: history.weightUnit ?? preferredWeightUnit)
        copyNotes(from: history.exercises, into: &snapshot)
        copyTrackingTypes(from: history.exercises, into: &snapshot)
        begin(WatchWorkoutEditing.converting(snapshot, to: preferredWeightUnit), source: history.exercises)
    }

    private func registerSetFields(in snapshot: WatchWorkoutSnapshot, source: [WatchWorkoutExercise], isPlan: Bool) {
        SetTrackingPreferences.beginLoggerSession(workoutID: snapshot.workoutID, startedAt: snapshot.startDate)
        for (exercise, original) in zip(snapshot.exercises, source) {
            for (set, target) in zip(exercise.sets, original.sets) {
                var fields = Set<SetTrackingType.Column>()
                if isPlan {
                    if target.weight != nil { fields.insert(.weight) }
                    if target.reps != nil || target.maxTargetReps != nil || target.minTargetReps != nil { fields.insert(.reps) }
                    if target.duration != nil { fields.insert(.duration) }
                    if target.distance != nil { fields.insert(.distance) }
                }
                // Repeating asks for these reps, so they stay when nothing carries over from last time.
                let targets: SetValuePrefill.Values? = isPlan || LoggingSetting.prefillPreviousValues.isOn() ? nil
                    : .init(repetitions: target.reps, duration: target.duration, distance: target.distance)
                SetTrackingPreferences.setLoggerFields(fields, for: set.id, targets: targets)
            }
        }
    }

    private func copyTrackingTypes(from source: [WatchWorkoutExercise], into snapshot: inout WatchWorkoutSnapshot) {
        for (index, exercise) in source.enumerated() where snapshot.exercises.indices.contains(index) {
            let type = SetTrackingPreferences.override(for: exercise.exerciseUuid) ?? exercise.effectiveTrackingType
            snapshot.exercises[index].trackingType = type.rawValue
            for set in snapshot.exercises[index].sets.indices {
                snapshot.exercises[index].sets[set].prepareForTracking(type)
            }
        }
    }

    /// Logged comments belong to one session. Pinned cues and their exact
    /// plan-row link survive the fresh logging identities created above.
    private func copyNotes(from source: [WatchWorkoutExercise], into snapshot: inout WatchWorkoutSnapshot,
                           sourceIsSavedWorkout: Bool = false) {
        snapshot.comment = nil
        let preferences = ExerciseNotes.load()
        for (index, exercise) in source.enumerated() where snapshot.exercises.indices.contains(index) {
            snapshot.exercises[index].comment = nil
            if let id = exercise.exerciseUuid, let entry = preferences.entries[id.uuidString] {
                snapshot.exercises[index].exerciseNote = entry.text
            } else {
                snapshot.exercises[index].exerciseNote = exercise.exerciseNote
            }
            // Older saved workouts carried their plan cue in comment. Never
            // promote a logged session's transient comment into a plan cue.
            snapshot.exercises[index].routineNote = exercise.routineNote
                ?? (sourceIsSavedWorkout ? exercise.comment : nil)
            // A saved copy has its own plan rows even when it retains the
            // originating plan's metadata. Launches link to those current rows.
            snapshot.exercises[index].routineExerciseID = sourceIsSavedWorkout ? exercise.id : exercise.routineExerciseID
            if !sourceIsSavedWorkout {
                for set in snapshot.exercises[index].sets.indices {
                    snapshot.exercises[index].sets[set].comment = nil
                }
            }
        }
    }

    private func begin(_ snapshot: WatchWorkoutSnapshot, source: [WatchWorkoutExercise]? = nil, isPlan: Bool = false) {
        WorkoutRecorder.perform {
            guard self.workoutSnapshot == nil else {
                self.recordingError = "Finish your current workout first."
                return
            }
            var snapshot = snapshot
            SetTrackingPreferences.beginLoggerSession(workoutID: snapshot.workoutID, startedAt: snapshot.startDate)
            if let source { self.registerSetFields(in: snapshot, source: source, isPlan: isPlan) }
            snapshot.startedOnWatch = true
            snapshot = self.fillingSetValues(in: snapshot)
            snapshot.selectedSetText = snapshot.trackedSelectedSetText
            #if DEBUG
            snapshot.healthTestMode = UserDefaults.standard.healthTestMode
            #endif
            guard self.commitEvent(snapshotChange: .replace(snapshot), workoutID: snapshot.workoutID,
                                   kind: .workoutCreated, eventSnapshot: snapshot) else { return }
            self.startWorkoutSession(start: snapshot.startDate, uuid: snapshot.workoutID)
        }
    }

    /// A live normal workout owns HealthKit recording; a test uses local state.
    /// Recovery gets first chance before either manager is created.
    /// A failed automatic attempt stays visible and requires an explicit retry.
    func ensureAutomaticRecording() {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--liteweight-watch-demo") { return }
        #endif
        WorkoutRecorder.perform {
            defer { self.refreshRecordingDiagnostic() }
            guard !self.isRecoveringRecording, !self.isStartingRecording,
                  let snapshot = self.workoutSnapshot, !snapshot.isFinishedRecord else { return }
            #if DEBUG
            if self.isHealthTestWorkout {
                self.restoreLocalWorkout(snapshot)
                return
            }
            #endif
            if let manager = self.recorder {
                if manager.state == .running || manager.state == .paused {
                    if manager.uuid == snapshot.workoutID { return }
                    if manager.uuid != nil {
                        self.recordingError = "A different Watch recording is still running. Finish it before starting another."
                        return
                    }
                }
                if manager.state == .stopped && manager.isFinalizingWorkout { return }
            }
            guard self.automaticRecordingAttemptedFor != snapshot.workoutID else { return }
            self.automaticRecordingAttemptedFor = snapshot.workoutID
            self.startWorkoutSession(start: snapshot.startDate, uuid: snapshot.workoutID)
        }
    }

    func startRecording() {
        WorkoutRecorder.perform {
            guard !self.isRecoveringRecording, let snapshot = self.workoutSnapshot,
                  !snapshot.isFinishedRecord else { return }
            self.automaticRecordingAttemptedFor = snapshot.workoutID
            self.startWorkoutSession(start: snapshot.startDate, uuid: snapshot.workoutID)
        }
    }

    func toggleWorkoutPause() {
        WorkoutRecorder.perform {
            #if DEBUG
            if let manager = self.recorder, manager.healthTestMode,
               var snapshot = self.workoutSnapshot, snapshot.workoutID == manager.uuid {
                snapshot.healthTestWorkoutPaused = manager.state == .running
                guard self.advanceRevision(&snapshot) else { return }
                snapshot.updatedAt = Date()
                guard self.persistSnapshot(snapshot) else { return }
            }
            #endif
            guard let recorder = self.recorder, recorder.state == .running || recorder.state == .paused else { return }
            let pauses = recorder.state == .running
            recorder.togglePause()
            WatchFeedback.play(pauses ? .stop : .start)
        }
    }

    func setPreferredWeightUnit(_ unit: WatchWorkoutWeightUnit) {
        UserDefaults.standard.set(unit.rawValue, forKey: "watch.preferredWeightUnit")
        updateCurrent { $0 = WatchWorkoutEditing.converting($0, to: unit) }
        notifySyncStateChanged()
    }

    func saveWorkout(_ saved: WatchSavedWorkout, completion: @escaping (Bool) -> Void = { _ in }) {
        WorkoutRecorder.perform {
            guard !saved.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                DispatchQueue.main.async { completion(false) }; return
            }
            let success = self.commitEvent(workoutID: saved.id, kind: .savedWorkoutUpserted, savedWorkout: saved)
            self.notifySyncStateChanged()
            self.completeLibraryEdit(success: success, completion: completion)
        }
    }

    func deleteSavedWorkout(id: UUID, completion: @escaping (Bool) -> Void = { _ in }) {
        WorkoutRecorder.perform {
            let success = self.commitEvent(workoutID: id, kind: .savedWorkoutDeleted)
            self.notifySyncStateChanged()
            self.completeLibraryEdit(success: success, completion: completion)
        }
    }

    private func completeLibraryEdit(success: Bool, completion: @escaping (Bool) -> Void) {
        guard success else { DispatchQueue.main.async { completion(false) }; return }
        WatchWorkoutStore.shared.flushPersistence { result in
            DispatchQueue.main.async {
                switch result {
                case .success: completion(true)
                case .failure: completion(false)
                }
            }
        }
    }

    func saveCurrentAsWorkout(completion: @escaping (Bool) -> Void = { _ in }) {
        guard let snapshot = workoutSnapshot else { completion(false); return }
        saveAsWorkout(snapshot, completion: completion)
    }

    func saveAsWorkout(_ snapshot: WatchWorkoutSnapshot, completion: @escaping (Bool) -> Void = { _ in }) {
        var template = WatchWorkoutEditing.newWorkout(exercises: snapshot.exercises,
            title: snapshot.title ?? "Workout", unit: snapshot.weightUnit ?? preferredWeightUnit)
        copyNotes(from: snapshot.exercises, into: &template)
        saveWorkout(WatchSavedWorkout(id: UUID(), title: template.title ?? "Workout",
            exercises: template.exercises, weightUnit: template.weightUnit ?? preferredWeightUnit,
            comment: nil, updatedAt: Date()), completion: completion)
    }

    func finishWorkout(effort: Double?) {
        WorkoutRecorder.perform {
            guard let snapshot = self.workoutSnapshot, !snapshot.isFinishedRecord,
                  snapshot.exercises.flatMap(\.sets).contains(where: \.completed) else { return }
            self.endWorkoutSession(start: snapshot.startDate, end: Date(), title: snapshot.title,
                                   uuid: snapshot.workoutID, sessionEffort: effort)
        }
    }

    func discardWorkout() {
        guard let snapshot = workoutSnapshot else { return }
        discardWorkoutSession(uuid: snapshot.workoutID)
    }

    func adjustRest(by interval: TimeInterval) {
        changeRest { snapshot in
            if let paused = snapshot.pausedRestRemaining {
                snapshot.pausedRestRemaining = max(0, paused + interval)
            } else if let end = snapshot.restTimerEnd {
                snapshot.restTimerEnd = max(end, Date()).addingTimeInterval(interval)
            }
        }
    }

    func toggleRestPause() {
        changeRest { snapshot in
            if let paused = snapshot.pausedRestRemaining {
                snapshot.restTimerEnd = Date().addingTimeInterval(paused)
                snapshot.pausedRestRemaining = nil
            } else if let end = snapshot.restTimerEnd {
                snapshot.pausedRestRemaining = max(0, end.timeIntervalSinceNow)
                snapshot.restTimerEnd = nil
            }
        }
    }

    func skipRest() {
        changeRest { $0.restTimerEnd = nil; $0.pausedRestRemaining = nil }
    }

    private func changeRest(feedback: Bool = true, _ mutation: @escaping (inout WatchWorkoutSnapshot) -> Void) {
        WorkoutRecorder.perform {
            guard var snapshot = self.workoutSnapshot, !snapshot.isFinishedRecord else { return }
            mutation(&snapshot)
            if let paused = snapshot.pausedRestRemaining, paused <= 0 { snapshot.pausedRestRemaining = nil }
            if let end = snapshot.restTimerEnd, end <= Date() { snapshot.restTimerEnd = nil }
            guard self.advanceRevision(&snapshot) else { return }
            snapshot.updatedAt = Date()
            guard self.commitEvent(snapshotChange: .replace(snapshot), workoutID: snapshot.workoutID,
                                   kind: .restTimerUpdated, restTimerEnd: snapshot.restTimerEnd,
                                   keepRestTimerRunning: snapshot.keepRestTimerRunning,
                                   eventSnapshot: snapshot) else { return }
            self.applyLocalRest(snapshot)
            if feedback { WatchFeedback.play(.click) }
        }
    }

    private func applyLocalRest(_ snapshot: WatchWorkoutSnapshot) {
        restExpiry?.cancel()
        NotificationManager.shared.syncRestNotification(snapshot)
        guard !snapshot.isFinishedRecord, snapshot.pausedRestRemaining == nil,
              let end = snapshot.restTimerEnd else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, let current = self.workoutSnapshot,
                  current.workoutID == snapshot.workoutID, current.restTimerEnd == end,
                  current.pausedRestRemaining == nil, !current.isFinishedRecord else { return }
            if self.lastRestAlertEnd != end {
                self.lastRestAlertEnd = end
                NotificationManager.shared.restDidFinish(workoutID: snapshot.workoutID, end: end)
            }
            if current.keepRestTimerRunning { self.notifySyncStateChanged() }
            else {
                // Expiry already owns the notification-style cue. Clearing the
                // timer is not another user adjustment and must not click.
                self.changeRest(feedback: false) { $0.restTimerEnd = nil; $0.pausedRestRemaining = nil }
            }
        }
        restExpiry = work
        WorkoutRecorder.queue.asyncAfter(deadline: .now() + max(0, end.timeIntervalSinceNow), execute: work)
    }
}

/// The Watch keeps its own copy of the iPhone's Health test mode preference
/// (same key as `AppSettings`, which isn't compiled into the Watch).
extension UserDefaults {
    var healthTestMode: Bool {
        get {
            #if DEBUG
            object(forKey: "healthTestMode") as? Bool ?? true
            #else
            false
            #endif
        }
        set {
            #if DEBUG
            set(newValue, forKey: "healthTestMode")
            #endif
        }
    }
}

// MARK: - Watch tracking presentation (no persistence schema changes)
extension WatchWorkoutExercise {
    var effectiveTrackingType: SetTrackingType {
        if let type = trackingType.flatMap(SetTrackingType.init(rawValue:)) { return type }
        if let type = SetTrackingPreferences.override(for: exerciseUuid) { return type }
        let fallback = SetTrackingType.defaultType(name: name,
            equipment: WatchWorkoutSummary.equipment(name).map { [$0] } ?? [])
        if let timed = sets.first(where: { ($0.duration ?? 0) > 0 || ($0.distance ?? 0) > 0 }) {
            return SetTrackingType.resolved(fallback, from: timed.trackingData)
        }
        if fallback == .bodyweightReps, sets.contains(where: { ($0.weight ?? 0) > 0 }) { return .weightedBodyweight }
        return fallback
    }

    func effectiveTrackingType(for set: WatchWorkoutSet) -> SetTrackingType {
        set.completed ? SetTrackingType.resolved(effectiveTrackingType, from: set.trackingData) : effectiveTrackingType
    }
}

extension WatchWorkoutSet {
    var trackingData: SetTrackingType.SetData {
        .init(weight: weight ?? 0, reps: reps ?? 0, duration: duration, distance: distance)
    }

    mutating func prepareForTracking(_ type: SetTrackingType) {
        if !type.usesWeight { weight = nil }
        if !type.usesReps {
            reps = nil; minTargetReps = nil; maxTargetReps = nil
        }
        if !type.usesDuration { duration = nil }
        if !type.usesDistance { distance = nil }
    }

    func displayText(weightUnit: WatchWorkoutWeightUnit, trackingType type: SetTrackingType) -> String {
        var parts: [String] = []
        if type.usesWeight {
            parts.append(type.weightPrefix + WatchNumber.format(max(0, weight ?? 0)) + " " + weightUnit.symbol)
        }
        if type.usesReps {
            let reps = reps ?? (completed ? nil : maxTargetReps ?? minTargetReps) ?? 0
            if type.usesWeight, let weight = parts.first { return weight + " × \(reps)" }
            parts.append(WatchNumber.count(reps, "rep"))
        }
        if type.usesDistance, let distance, distance.isFinite, distance >= 0 {
            let value = distance / (weightUnit == .pound ? 1_609.344 : 1_000)
            parts.append(value.formatted(.number.precision(.fractionLength(2))) + " " + (weightUnit == .pound ? "mi" : "km"))
        }
        if type.usesDuration, let duration { parts.append(SetTrackingType.durationText(duration)) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }
}

extension WatchWorkoutSnapshot {
    var trackedSelectedSetText: String? {
        selectedSet.map { $0.set.displayText(weightUnit: weightUnit ?? .kilogram,
                                            trackingType: $0.exercise.effectiveTrackingType(for: $0.set)) }
    }
    var trackedVolume: Double {
        exercises.reduce(0) { total, exercise in
            total + exercise.sets.filter(\.completed).reduce(0) {
                $0 + exercise.effectiveTrackingType(for: $1).volume(weight: $1.weight ?? 0, reps: $1.reps ?? 0)
            }
        }
    }
    private var completedTrackingTypes: [SetTrackingType] {
        exercises.flatMap { exercise in exercise.sets.filter(\.completed).map { exercise.effectiveTrackingType(for: $0) } }
    }
    var trackingMetricTitle: String {
        if trackedVolume > 0 || completedSets.isEmpty { return "Volume" }
        if completedTrackingTypes.contains(where: \.usesDistance) { return "Distance" }
        if completedTrackingTypes.contains(where: \.usesDuration) { return "Set Time" }
        return "Reps"
    }
    func trackingMetricUnit(unit: WatchWorkoutWeightUnit) -> String {
        switch trackingMetricTitle {
        case "Volume": return unit.symbol
        case "Distance": return unit == .pound ? "mi" : "km"
        case "Reps": return "reps"
        default: return ""
        }
    }
    func trackingMetricValue(unit: WatchWorkoutWeightUnit) -> String {
        switch trackingMetricTitle {
        case "Distance":
            let meters = completedSets.compactMap(\.distance).filter { $0.isFinite && $0 >= 0 }.reduce(0, +)
            return (meters / (unit == .pound ? 1_609.344 : 1_000)).formatted(.number.precision(.fractionLength(2)))
        case "Set Time": return SetTrackingType.durationText(completedSets.compactMap(\.duration).filter { $0.isFinite && $0 >= 0 }.reduce(0, +))
        case "Reps": return String(completedSets.reduce(0) { $0 + max(0, $1.reps ?? 0) })
        default: return WatchNumber.format(trackedVolume)
        }
    }
}
