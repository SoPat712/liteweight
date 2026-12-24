// Records one workout with HealthKit on the Watch: heart rate, energy, pauses and the saved workout.

import Combine
import Foundation
import HealthKit
import os

private let recorderLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "workout-recorder")

/// HealthKit is used on `queue` only, and unless noted otherwise the functions have to be called there.
/// The properties can be read from any thread.
final class WorkoutRecorder: NSObject, ObservableObject {
    static let healthStore = HKHealthStore()

    static let queue: DispatchQueue = {
        let queue = DispatchQueue(label: "liteweight.workout-recorder", qos: .userInitiated)
        queue.setSpecific(key: queueKey, value: true)
        return queue
    }()

    /// Marks recordings that debug builds once made in test mode.
    static let healthTestMetadataKey = "liteweight.healthTestMode"

    private static let queueKey = DispatchSpecificKey<Bool>()
    private static let heartRate = HKQuantityType(.heartRate)
    private static let activeEnergy = HKQuantityType(.activeEnergyBurned)

    /// What other threads read while the queue changes it.
    private struct Values {
        var uuid: UUID?
        var state = HKWorkoutSessionState.notStarted
        var startDate: Date?
        var isFinalizing = false
        var readings = Readings()
        #if DEBUG
        var healthTestMode = false
        #endif
    }

    private struct Readings {
        var burnedCalories: Double?
        var heartRate: Double?
        var heartRateDate: Date?
        var averageHeartRate: Double?
    }

    private struct Starting {
        let date: Date
        var completions: [(Result<Void, Error>) -> Void]
    }

    private struct Saving {
        let end: Date
        let completion: (Result<HKWorkout?, Error>) -> Void
        var isWaitingForStop = false
    }

    private let values = OSAllocatedUnfairLock(initialState: Values())

    // Only used on the queue. Both are let go of when they are no longer needed, and never replaced.
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var starting: Starting?
    private var saving: Saving?

    /// For a new session, or one that was recovered after the app was ended.
    init(session: HKWorkoutSession) {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        let builder = session.associatedWorkoutBuilder()
        self.session = session
        self.builder = builder
        super.init()
        session.delegate = self
        builder.delegate = self
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: Self.healthStore,
                                                     workoutConfiguration: session.workoutConfiguration)
        let state = session.state
        let startDate = builder.startDate ?? session.startDate
        values.withLock {
            $0.state = state
            $0.startDate = startDate
        }
        takeOverReadings(of: [Self.heartRate, Self.activeEnergy])
    }

    #if DEBUG
    /// A recorder in test mode, which plays the states without HealthKit.
    init(localWorkoutID: UUID? = nil, start: Date? = nil, state: HKWorkoutSessionState = .prepared) {
        super.init()
        values.withLock {
            $0.uuid = localWorkoutID
            $0.startDate = start
            $0.state = state
            $0.healthTestMode = true
        }
    }
    #endif

    /// Runs the work on the queue, later. From any thread.
    static func perform(_ work: @escaping () -> Void) {
        queue.async(execute: work)
    }

    // MARK: - What is being recorded

    /// The workout being recorded.
    var uuid: UUID? {
        if DispatchQueue.getSpecific(key: Self.queueKey) == true {
            lookForRecordedID()
        }
        return values.withLock { $0.uuid }
    }

    var state: HKWorkoutSessionState { values.withLock { $0.state } }

    /// When recording began.
    var startDate: Date? { values.withLock { $0.startDate } }

    /// From the call of `end` until its completion.
    var isFinalizingWorkout: Bool { values.withLock { $0.isFinalizing } }

    /// Active energy so far, in kilocalories.
    var burnedCalories: Double? { values.withLock { $0.readings.burnedCalories } }

    /// In beats per minute.
    var mostRecentHeartRate: Double? { values.withLock { $0.readings.heartRate } }

    var mostRecentHeartRateDate: Date? { values.withLock { $0.readings.heartRateDate } }

    /// In beats per minute.
    var averageHeartRate: Double? { values.withLock { $0.readings.averageHeartRate } }

    /// A test workout leaves nothing in Health. Only debug builds have them.
    var healthTestMode: Bool {
        #if DEBUG
        return values.withLock { $0.healthTestMode }
        #else
        return false
        #endif
    }

    func manages(_ session: HKWorkoutSession) -> Bool {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        return self.session == session
    }

    func assign(_ workoutID: UUID) {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        setID(workoutID)
        guard let builder else { return }
        write(workoutID, to: builder) { success, error in
            if !success {
                os_log("Couldn't add the workout's ID to the recording: %{public}@", log: recorderLog, type: .error,
                       String(describing: error))
            }
        }
    }

    /// For a recovered recording that shows no ID. Its metadata isn't touched: it can still appear, and writing the ID a
    /// second time fails.
    func associateRecoveredWorkout(_ workoutID: UUID) {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        guard uuid == nil, state == .running || state == .paused else {
            os_log("Not giving a recovered recording an ID: it is %{public}@ and has %{public}@", log: recorderLog,
                   type: .error, state.name, uuid?.uuidString ?? "no ID")
            return
        }
        setID(workoutID)
    }

    private func setID(_ workoutID: UUID) {
        values.withLock { $0.uuid = workoutID }
        announceChange()
    }

    /// The metadata of a recovered recording can appear a while after the recording itself.
    private func lookForRecordedID() {
        guard let builder, values.withLock({ $0.uuid }) == nil, let recordedID = Self.recordedID(in: builder) else { return }
        values.withLock { $0.uuid = recordedID }
    }

    private static func recordedID(in builder: HKLiveWorkoutBuilder) -> UUID? {
        (builder.metadata[HKMetadataKeyExternalUUID] as? String).flatMap(UUID.init(uuidString:))
    }

    private func write(_ workoutID: UUID, to builder: HKLiveWorkoutBuilder, completion: @escaping (Bool, Error?) -> Void) {
        if Self.recordedID(in: builder) == workoutID {
            completion(true, nil)
        } else {
            builder.addMetadata([HKMetadataKeyExternalUUID: workoutID.uuidString], completion: completion)
        }
    }

    // MARK: - Preparing, starting and pausing

    func prepare() {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        guard state == .notStarted else { return }
        #if DEBUG
        if healthTestMode {
            changeState(to: .prepared)
            return
        }
        #endif
        session?.prepare()
    }

    func togglePause() {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        guard !isFinalizingWorkout, state == .running || state == .paused else { return }
        let pauses = state == .running
        #if DEBUG
        if healthTestMode {
            changeState(to: pauses ? .paused : .running)
            return
        }
        #endif
        if pauses {
            session?.pause()
        } else {
            session?.resume()
        }
    }

    /// The completion runs on the queue. After a failure nothing is left of the recording.
    func start(workoutID: UUID, at date: Date, completion: @escaping (Result<Void, Error>) -> Void) {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        if uuid == workoutID {
            // A command can arrive twice, and the second one must not look like a failed recording.
            if starting != nil {
                starting?.completions.append(completion)
                return
            }
            if state == .running || state == .paused {
                completion(.success(()))
                return
            }
        }
        guard starting == nil, state == .notStarted || state == .prepared else {
            completion(.failure(GenericError(description: "This recording can't be started any more.")))
            return
        }
        setID(workoutID)
        starting = Starting(date: date, completions: [completion])
        #if DEBUG
        if healthTestMode {
            startLocally()
            return
        }
        #endif
        Self.requestAuthorization(completion: whileStarting { _, builder in
            self.write(workoutID, to: builder, completion: self.whileStarting { session, builder in
                self.values.withLock { $0.startDate = date }
                session.startActivity(with: date)
                builder.beginCollection(withStart: date, completion: self.whileStarting { session, _ in
                    // The session can report its new state later than this.
                    self.changeState(to: session.state)
                    self.finishStarting()
                })
            })
        })
    }

    /// Wraps a step of the start: it runs on the queue after the step before it succeeded, and not at all when the
    /// recording was discarded meanwhile.
    private func whileStarting(_ step: @escaping (HKWorkoutSession, HKLiveWorkoutBuilder) -> Void) -> (Bool, Error?) -> Void {
        return { success, error in
            Self.perform {
                guard self.starting != nil, let session = self.session, let builder = self.builder else { return }
                if success {
                    step(session, builder)
                } else {
                    self.giveUp(error ?? GenericError(description: "The recording couldn't be started."))
                }
            }
        }
    }

    private func finishStarting() {
        let completions = starting?.completions ?? []
        starting = nil
        completions.forEach { $0(.success(())) }
    }

    private static func requestAuthorization(completion: @escaping (Bool, Error?) -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else {
            completion(false, GenericError(description: "Apple Health isn't available on this device."))
            return
        }
        var types: Set<HKSampleType> = [.workoutType(), heartRate, activeEnergy, HKQuantityType(.basalEnergyBurned)]
        if #available(watchOS 11.0, *) {
            types.insert(HKQuantityType(.workoutEffortScore))
        }
        healthStore.requestAuthorization(toShare: types, read: types, completion: completion)
    }

    // MARK: - Ending

    /// Saves the recording. The completion runs once, on the queue.
    func end(at date: Date, title: String?, completion: @escaping (Result<HKWorkout?, Error>) -> Void) {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        guard !isFinalizingWorkout else {
            completion(.failure(GenericError(description: "The workout is already being saved.")))
            return
        }
        guard [.running, .paused, .stopped].contains(state) else {
            completion(.failure(GenericError(description: "There is no running recording to save.")))
            return
        }
        saving = Saving(end: date, completion: completion)
        values.withLock { $0.isFinalizing = true }
        announceChange()
        #if DEBUG
        if healthTestMode {
            finishSaving(.success(nil))
            return
        }
        #endif
        guard let title, !title.isEmpty, let builder else {
            stopActivity()
            return
        }
        builder.addMetadata([HKMetadataKeyWorkoutBrandName: title]) { success, error in
            Self.perform {
                guard self.saving != nil, self.builder != nil else { return }
                if !success {
                    os_log("Couldn't add the title to the recording: %{public}@", log: recorderLog, type: .error,
                           String(describing: error))
                }
                self.stopActivity()
            }
        }
    }

    private func stopActivity() {
        guard let saving else { return }
        if state == .stopped || state == .ended {
            collectLastSamples()
        } else {
            // The session has to live on until the builder has its last samples, so it is stopped here and ended later.
            self.saving?.isWaitingForStop = true
            session?.stopActivity(with: saving.end)
        }
    }

    private func collectLastSamples() {
        guard let saving, let builder else { return }
        builder.endCollection(withEnd: saving.end, completion: whileSaving { builder in
            self.takeOverReadings(of: [Self.heartRate, Self.activeEnergy])
            builder.finishWorkout { workout, error in
                // Without an error it was saved, even when there is no workout to show because the Watch is locked.
                let complete = self.whileSaving { _ in self.finishSaving(.success(workout)) }
                complete(error == nil, error)
            }
        })
    }

    /// Wraps a step of saving, like `whileStarting`.
    private func whileSaving(_ step: @escaping (HKLiveWorkoutBuilder) -> Void) -> (Bool, Error?) -> Void {
        return { success, error in
            Self.perform {
                guard self.saving != nil, let builder = self.builder else { return }
                if success {
                    step(builder)
                } else {
                    self.finishSaving(.failure(error ?? GenericError(description: "Apple Health couldn't save the workout.")))
                }
            }
        }
    }

    private func finishSaving(_ result: Result<HKWorkout?, Error>) {
        guard let saving else { return }
        self.saving = nil
        lookForRecordedID()
        session?.end()
        session = nil
        if case .success = result {
            // After a failure it stays, so that `discard` can throw its data away.
            builder = nil
        }
        values.withLock { $0.isFinalizing = false }
        changeState(to: .ended)
        announceChange()
        saving.completion(result)
    }

    /// Ends the session and throws the data away. A start or save in progress completes with a failure.
    func discard() {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        giveUp(GenericError(description: "The recording was discarded."))
    }

    private func giveUp(_ error: Error) {
        throwAwayHealthKitPart()
        let started = starting?.completions ?? []
        let saved = saving?.completion
        starting = nil
        saving = nil
        values.withLock { $0.isFinalizing = false }
        changeState(to: .ended)
        announceChange()
        // Not at once, so that whoever discards a recorder can also let go of it before hearing about the failure.
        Self.perform {
            started.forEach { $0(.failure(error)) }
            saved?(.failure(error))
        }
    }

    private func throwAwayHealthKitPart() {
        lookForRecordedID()
        session?.end()
        builder?.discardWorkout()
        session = nil
        builder = nil
    }

    // MARK: - Test mode

    #if DEBUG
    /// Turning it on throws away what HealthKit has and goes on without it. A test workout can't become a real one.
    func setHealthTestMode(_ enabled: Bool) {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        guard enabled, !healthTestMode else { return }
        throwAwayHealthKitPart()
        values.withLock {
            $0.healthTestMode = true
            $0.readings = Readings()
        }
        startLocally()
        finishSaving(.success(nil))
        announceChange()
        publishLiveMetrics()
    }

    private func startLocally() {
        guard let starting else { return }
        values.withLock { $0.startDate = starting.date }
        changeState(to: .running)
        finishStarting()
    }
    #endif

    // MARK: - Telling others

    private func announceChange() {
        DispatchQueue.main.async {
            self.objectWillChange.send()
        }
    }

    private func changeState(to newState: HKWorkoutSessionState) {
        let knownStart = builder?.startDate ?? session?.startDate
        let oldState = values.withLock { values in
            defer { values.state = newState }
            values.startDate = values.startDate ?? knownStart
            return values.state
        }
        guard newState != oldState else { return }
        os_log("The recording went from %{public}@ to %{public}@", log: recorderLog, type: .info, oldState.name, newState.name)
        announceChange()
        publishLiveMetrics()
        WatchTraining.shared.notifySyncStateChanged()
    }

    private func takeOverReadings(of types: Set<HKSampleType>) {
        guard let builder else { return }
        var readings = values.withLock { $0.readings }
        var isNew = false
        if types.contains(Self.activeEnergy), let energy = builder.statistics(for: Self.activeEnergy)?.sumQuantity() {
            readings.burnedCalories = energy.doubleValue(for: .kilocalorie())
            isNew = true
        }
        if types.contains(Self.heartRate), let statistics = builder.statistics(for: Self.heartRate) {
            let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())
            readings.heartRate = statistics.mostRecentQuantity()?.doubleValue(for: beatsPerMinute)
            readings.heartRateDate = statistics.mostRecentQuantityDateInterval()?.end
            readings.averageHeartRate = statistics.averageQuantity()?.doubleValue(for: beatsPerMinute)
            isNew = true
        }
        guard isNew else { return }
        values.withLock { [readings] in $0.readings = readings }
        announceChange()
        publishLiveMetrics()
    }

    /// Sends the phone the state and the latest readings, once recording has started.
    func publishLiveMetrics() {
        dispatchPrecondition(condition: .onQueue(Self.queue))
        guard let uuid, startDate != nil else { return }
        let current = values.withLock { $0 }
        let metrics = WatchWorkoutMetrics(
            workoutID: uuid,
            state: current.state == .running ? .running : current.state == .paused ? .paused : .ended,
            heartRate: current.readings.heartRate,
            heartRateDate: current.readings.heartRateDate,
            activeEnergyKilocalories: current.readings.burnedCalories
        )
        DispatchQueue.main.async {
            PhoneConnectionManager.shared.sendWorkoutMetrics(metrics)
        }
    }
}

extension WorkoutRecorder: HKWorkoutSessionDelegate {
    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {
        Self.perform {
            guard self.manages(workoutSession) else { return }
            self.changeState(to: toState)
            // A session that ended by itself won't report that it stopped, but its data can still be saved.
            if self.saving?.isWaitingForStop == true, toState == .stopped || toState == .ended {
                self.saving?.isWaitingForStop = false
                self.collectLastSamples()
            }
        }
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Self.perform {
            guard self.manages(workoutSession) else { return }
            os_log("The recording failed: %{public}@", log: recorderLog, type: .error, String(describing: error))
            if self.saving != nil {
                self.finishSaving(.failure(error))
                return
            }
            if let uuid = self.uuid {
                WatchTraining.shared.recordHealthKitFailure(uuid: uuid, message: error.localizedDescription)
            }
            self.giveUp(error)
        }
    }
}

extension WorkoutRecorder: HKLiveWorkoutBuilderDelegate {
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        Self.perform {
            guard self.builder === workoutBuilder else { return }
            self.takeOverReadings(of: collectedTypes)
        }
    }

    // The protocol requires it. Pauses already arrive as changes of the session's state.
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}

extension HKWorkoutSessionState {
    /// For logs.
    var name: String {
        switch self {
        case .notStarted: return "new"
        case .prepared: return "prepared"
        case .running: return "running"
        case .paused: return "paused"
        case .stopped: return "stopped"
        case .ended: return "ended"
        @unknown default: return "unknown"
        }
    }
}
