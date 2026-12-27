// Gives workouts that this Watch saved to Apple Health the name and times they got on the iPhone.

import Foundation
import HealthKit
import os

private let editorLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "health-edit")

/// Only the app that saved a workout can delete it, so the iPhone can't do this. A saved workout can't be changed either:
/// a new one takes over its heart rate, energy and pauses, and the old one is deleted once all of that has arrived.
actor HealthWorkoutEditor {
    static let shared = HealthWorkoutEditor()

    private struct Pending: Codable {
        let edit: HealthWorkoutEdit
        let received: Date
    }

    private enum Outcome {
        case done
        /// The workout may not be saved yet, or the Watch is locked.
        case tryAgainLater
    }

    private struct ReadingsMissing: Error {}

    private static let pendingKey = "healthWorkoutEdits"
    private static let patience: TimeInterval = 7 * 24 * 3600
    private static let readings: [HKQuantityType] = [
        HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.basalEnergyBurned)
    ]

    private let healthStore = WorkoutRecorder.healthStore
    private let defaults = UserDefaults.standard
    private var isRunning = false

    /// Written down first, because the app may be ended before Health has answered.
    func add(_ edit: HealthWorkoutEdit) async {
        guard edit.end >= edit.start else { return }
        var pending = pending
        // Only the latest edit of a workout counts.
        pending.removeAll { $0.edit.workoutID == edit.workoutID }
        pending.append(Pending(edit: edit, received: Date()))
        self.pending = pending
        await runPending()
    }

    func runPending() async {
        guard !isRunning, HKHealthStore.isHealthDataAvailable() else { return }
        isRunning = true
        defer { isRunning = false }
        var tried: [HealthWorkoutEdit] = []
        // Another edit can arrive while Health works on this one.
        while let next = pending.first(where: { !tried.contains($0.edit) }) {
            tried.append(next.edit)
            var isOver = Date().timeIntervalSince(next.received) > Self.patience
            do {
                if case .done = try await apply(next.edit) { isOver = true }
                BugRecorder.note(.action, isOver ? "workout changed in Health" : "workout to change isn't in Health yet")
            } catch {
                BugRecorder.note(.error, "could not change a workout in Health: \(error)")
                os_log("Couldn't change a workout in Health: %{public}@", log: editorLog, type: .error, String(describing: error))
                if error is ReadingsMissing { isOver = true }
            }
            if isOver { pending.removeAll { $0.edit == next.edit } }
        }
    }

    /// Comes back when nothing is being written, at the latest after `limit`.
    func waitUntilIdle(limit: Duration) async {
        let end = ContinuousClock.now + limit
        while isRunning, ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private var pending: [Pending] {
        get { defaults.data(forKey: Self.pendingKey).flatMap { try? JSONDecoder().decode([Pending].self, from: $0) } ?? [] }
        set { defaults.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), forKey: Self.pendingKey) }
    }

    // MARK: - Health

    private func apply(_ edit: HealthWorkoutEdit) async throws -> Outcome {
        let saved = try await savedWorkouts(edit.workoutID)
        guard let original = saved.first(where: { !matches($0, edit) }) else {
            return saved.isEmpty ? .tryAgainLater : .done
        }
        var changed = saved.first { matches($0, edit) }
        if changed == nil {
            try await copy(original, as: edit)
            changed = try await savedWorkouts(edit.workoutID).first { matches($0, edit) }
        }
        // Health doesn't show a workout that was saved while the Watch was locked.
        guard let changed else { return .tryAgainLater }

        for type in Self.readings {
            let expected = try await readings(type, of: original).filter { belongs($0, to: edit) }
            let copied = try await readings(type, of: changed)
            guard Set(copied.map(\.uuid)).isSuperset(of: expected.map(\.uuid)) else {
                try await healthStore.delete(changed)
                throw ReadingsMissing()
            }
        }
        try await healthStore.delete(saved.filter { $0.uuid != changed.uuid })
        return .done
    }

    private func copy(_ original: HKWorkout, as edit: HealthWorkoutEdit) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = original.workoutActivityType
        if let isIndoor = original.metadata?[HKMetadataKeyIndoorWorkout] as? Bool {
            configuration.locationType = isIndoor ? .indoor : .outdoor
        }
        var samples: [HKSample] = []
        for type in Self.readings {
            let all = try await readings(type, of: original)
            // Without permission to read them, Health hands out nothing instead of an error.
            if all.isEmpty, original.statistics(for: type) != nil { throw ReadingsMissing() }
            samples += try await readings(type, of: original, as: edit)
        }
        let builder = HKWorkoutBuilder(healthStore: healthStore, configuration: configuration, device: original.device)
        do {
            try await builder.beginCollection(at: edit.start)
            if !samples.isEmpty { try await builder.addSamples(samples) }
            let events = (original.workoutEvents ?? []).filter {
                $0.dateInterval.start >= edit.start && $0.dateInterval.end <= edit.end
            }
            if !events.isEmpty { try await builder.addWorkoutEvents(events) }
            try await builder.addMetadata(metadata(of: original, as: edit))
            try await builder.endCollection(at: edit.end)
            _ = try await builder.finishWorkout()
        } catch {
            builder.discardWorkout()
            throw error
        }
    }

    private func metadata(of original: HKWorkout, as edit: HealthWorkoutEdit) -> [String: Any] {
        // Names with an underscore belong to Health itself. With the sync identifier it could take the new workout for
        // an old version of the original.
        var metadata = (original.metadata ?? [:]).filter { !$0.key.hasPrefix("_") }
        metadata[HKMetadataKeySyncIdentifier] = nil
        metadata[HKMetadataKeySyncVersion] = nil
        metadata[HKMetadataKeyExternalUUID] = edit.workoutID.uuidString
        metadata[HKMetadataKeyWorkoutBrandName] = edit.title
        return metadata
    }

    private func matches(_ workout: HKWorkout, _ edit: HealthWorkoutEdit) -> Bool {
        abs(workout.startDate.timeIntervalSince(edit.start)) < 1
            && abs(workout.endDate.timeIntervalSince(edit.end)) < 1
            && workout.metadata?[HKMetadataKeyWorkoutBrandName] as? String == edit.title
    }

    private func belongs(_ sample: HKSample, to edit: HealthWorkoutEdit) -> Bool {
        sample.startDate >= edit.start && sample.endDate <= edit.end
    }

    private func savedWorkouts(_ workoutID: UUID) async throws -> [HKWorkout] {
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [workoutID.uuidString])
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [])
        // The device tells whose workout it is, not the source: Health files the workouts this app saves on a Watch under
        // its iPhone app, so a search for `HKSource.default()` finds none of them.
        return try await query.result(for: healthStore).filter { $0.sourceRevision.productType?.hasPrefix("iPhone") != true }
    }

    /// The readings of a workout with its new times. If it gets longer, what the Watch measured in the added time is part
    /// of it too. That way, readings that an earlier edit cut off come back.
    private func readings(
        _ type: HKQuantityType, of original: HKWorkout, as edit: HealthWorkoutEdit
    ) async throws -> [HKQuantitySample] {
        let own = try await readings(type, of: original)
        let kept = own.filter { belongs($0, to: edit) }
        let startsEarlier = original.startDate.timeIntervalSince(edit.start) >= 1
        let endsLater = edit.end.timeIntervalSince(original.endDate) >= 1
        guard startsEarlier || endsLater else { return kept }

        let sources = Set(own.map(\.sourceRevision.source))
        let known = Set(own.map(\.uuid))
        let added = try await readings(type, matching: HKQuery.predicateForSamples(withStart: edit.start, end: edit.end))
        return kept + added.filter {
            belongs($0, to: edit) && sources.contains($0.sourceRevision.source) && !known.contains($0.uuid)
                && ($0.startDate < original.startDate || $0.endDate > original.endDate)
        }
    }

    private func readings(_ type: HKQuantityType, of workout: HKWorkout) async throws -> [HKQuantitySample] {
        try await readings(type, matching: HKQuery.predicateForObjects(from: workout))
    }

    private func readings(_ type: HKQuantityType, matching predicate: NSPredicate) async throws -> [HKQuantitySample] {
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: predicate)],
            sortDescriptors: []
        )
        return try await query.result(for: healthStore)
    }
}
