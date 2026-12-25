// The values a planned or logged set starts with, looked up in the workout history.

import CoreData
import WorkoutDataKit

extension PlanWeightPrefill {
    static func latestHistory(for exerciseID: UUID?, excluding workout: Workout? = nil,
                              in context: NSManagedObjectContext) -> WorkoutExercise? {
        guard let exerciseID else { return nil }
        let request = WorkoutExercise.historyFetchRequest(of: exerciseID)
        var predicates = [request.predicate ?? NSPredicate(value: true),
                          NSPredicate(format: "%K != nil", #keyPath(WorkoutExercise.workout.end))]
        if let workout { predicates.append(NSPredicate(format: "workout != %@", workout)) }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        request.sortDescriptors = [NSSortDescriptor(keyPath: \WorkoutExercise.workout?.end, ascending: false)]
        request.fetchLimit = 1
        request.returnsObjectsAsFaults = false
        request.relationshipKeyPathsForPrefetching = ["workoutSets"]
        return (try? context.fetch(request))?.first
    }

    /// With Carry Over Last Values off, a plan's own weights stand even when a later lift differed.
    static func weights(for exercise: PlanExercise, type: SetTrackingType, excluding workout: Workout? = nil,
                        carryingOver: Bool = SettingsStore.shared.prefillPreviousValues,
                        defaults: UserDefaults = .standard) -> [Double?] {
        let history = !carryingOver ? nil : exercise.managedObjectContext.flatMap {
            latestHistory(for: exercise.exerciseUuid, excluding: workout, in: $0)
        }
        return weights(for: exercise, type: type, history: history, defaults: defaults)
    }

    static func weights(for exercise: PlanExercise, type: SetTrackingType, history: WorkoutExercise?,
                        defaults: UserDefaults = .standard) -> [Double?] {
        let sets = exercise.sets
        let last = lastWeights(planWarmups: sets.map { $0.tagValue == .warmUp }, history: history, type: type)
        return zip(sets, last).map { set, lastWeight in
            resolve(planWeight: set.weightValue, editedAt: PlanWeightEdits.editedAt(for: set.uuid, defaults: defaults),
                    lastWeight: lastWeight, lastEnd: history?.workout?.end)
        }
    }

    /// What each planned set weighed last time: warm-ups by warm-ups and working sets by working sets.
    static func lastWeights(planWarmups: [Bool], history: WorkoutExercise?, type: SetTrackingType) -> [Double?] {
        let previous = (history?.workoutSets?.array as? [WorkoutSet] ?? []).map {
            HistorySet(weight: $0.weight?.doubleValue, isWarmup: $0.tagValue == .warmUp)
        }
        return planWarmups.indices.map {
            matchingWeight(at: $0, planWarmups: planWarmups, history: previous, type: type)
        }
    }

    /// The heaviest working weight a workout from this plan starts with, in kilograms.
    static func startingWeight(of exercise: PlanExercise, type: SetTrackingType,
                               carryingOver: Bool = SettingsStore.shared.prefillPreviousValues,
                               defaults: UserDefaults = .standard) -> Double? {
        guard type.usesWeight else { return nil }
        let history = !carryingOver ? nil : exercise.managedObjectContext.flatMap {
            latestHistory(for: exercise.exerciseUuid, in: $0)
        }
        let warmups = exercise.sets.map { $0.tagValue == .warmUp }
        let planned = weights(for: exercise, type: type, history: history, defaults: defaults)
        let last = lastWeights(planWarmups: warmups, history: history, type: type)
        return zip(warmups, zip(planned, last))
            .compactMap { isWarmup, weights in isWarmup ? nil : weights.0 ?? weights.1 }
            .filter { $0 > 0 }
            .max()
    }
}

extension PlanExercise {
    /// Gives the sets without a weight the one of last time, which is what a workout from this plan starts them with.
    func fillOpenWeights(from history: WorkoutExercise?, type: SetTrackingType) {
        guard type.usesWeight else { return }
        let sets = sets
        let last = PlanWeightPrefill.lastWeights(
            planWarmups: sets.map { $0.tagValue == .warmUp }, history: history, type: type
        )
        for (set, weight) in zip(sets, last) where set.weightValue == nil {
            set.weightValue = weight
        }
    }
}

extension WorkoutSet {
    /// The stored measurements, with nil for anything not filled in yet.
    var prefillValues: SetValuePrefill.Values {
        .init(weight: weight?.doubleValue, repetitions: repetitions?.intValue,
              duration: durationValue, distance: distanceValue)
    }
}

extension WorkoutExercise {
    /// The values the logger shows for an unfinished set: typed ones, then what this workout, its plan or
    /// the last workout suggests. The set itself keeps only what was typed until it is logged, so every
    /// surface that shows or logs a set has to resolve them here.
    /// - Parameter trustsStoredValues: Use a set's stored values when the logger hasn't recorded yet
    ///   which ones were typed, as when the workout was started from the Watch.
    /// - Parameter carryingOver: Whether the last workout suggests anything at all.
    func prefilledValues(for set: WorkoutSet, previousSets: [WorkoutSet], trustsStoredValues: Bool = false,
                         carryingOver: Bool = SettingsStore.shared.prefillPreviousValues) -> SetValuePrefill.Values? {
        guard !set.isCompleted else { return nil }
        let sets = workoutSets?.array.compactMap { $0 as? WorkoutSet }.filter { !$0.isDeleted } ?? []
        guard let index = sets.firstIndex(of: set) else { return nil }
        let type = setTrackingType
        let hasPlan = workout?.plan != nil
        let ownership = SetTrackingPreferences.load().loggerFields ?? [:]
        let inputs = sets.map { row -> SetValuePrefill.SetInput in
            let entry = row.uuid.flatMap { ownership[$0.uuidString] }
            let values = row.prefillValues
            let stored = trustsStoredValues ? Set(type.columns.filter { (values[$0] ?? 0) != 0 }) : []
            let targets = entry?.targets
                ?? .init(repetitions: hasPlan
                    ? (row.maxTargetRepetitionsValue.map(Int.init) ?? row.minTargetRepetitionsValue.map(Int.init)) : nil)
            return .init(values: values, userEnteredFields: entry?.fields ?? stored, targets: targets,
                         isCompleted: row.isCompleted, isWarmup: row.tagValue == .warmUp)
        }
        return SetValuePrefill.resolve(
            currentSets: inputs,
            previousSets: !carryingOver ? [] : previousSets.map {
                .init(values: $0.prefillValues, isWarmup: $0.tagValue == .warmUp)
            },
            trackingType: type
        )[index]
    }

    /// The same values for surfaces outside the logger, which has its own cached history.
    func prefilledValues(for set: WorkoutSet) -> SetValuePrefill.Values? {
        guard !set.isCompleted else { return nil }
        let sets = workoutSets?.array.compactMap { $0 as? WorkoutSet } ?? []
        // Once a set of this kind is logged, the last workout no longer informs the ones after it.
        let isInformedByThisWorkout = sets.prefix { $0 != set }.contains {
            $0.isCompleted && ($0.tagValue == .warmUp) == (set.tagValue == .warmUp)
        }
        let history = isInformedByThisWorkout ? nil : managedObjectContext.flatMap {
            PlanWeightPrefill.latestHistory(for: exerciseUuid, excluding: workout, in: $0)
        }
        return prefilledValues(for: set, previousSets: history?.workoutSets?.array as? [WorkoutSet] ?? [],
                               trustsStoredValues: true)
    }
}
