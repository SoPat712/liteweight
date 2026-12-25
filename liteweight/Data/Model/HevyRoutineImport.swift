// Turns a routine shared from Hevy into a saved workout, with the weights of the person who imports it.

import CoreData
import Foundation
import WorkoutDataKit

struct HevyRoutineImport {
    struct Item: Identifiable {
        /// The place in the routine: the same exercise can come up twice.
        let id: Int
        let planned: HevySharedRoutine.Exercise
        /// Nil when liteweight doesn't know the exercise. Saving adds it to the person's own ones.
        let exercise: Exercise?
        let trackingType: SetTrackingType
        /// Whether the person has ever finished a set of it.
        let isFirstTime: Bool
        /// The heaviest set of the last workout that had a weight for this exercise, in kilograms.
        let lastWeight: Double?
        /// What the person entered, in kilograms. Nil leaves it to the logger, which fills in the last weight.
        var weight: Double?

        var title: String { exercise?.title ?? planned.title }
        var asksForWeight: Bool { trackingType.usesWeight }
    }

    let title: String
    let note: String?
    var items: [Item]

    var numberOfSets: Int { items.reduce(0) { $0 + $1.planned.sets.count } }

    init(
        _ routine: HevySharedRoutine,
        exerciseStore: ExerciseStore,
        context: NSManagedObjectContext,
        defaults: UserDefaults = .standard
    ) throws {
        title = routine.title
        note = routine.note
        let matcher = HevyCSV.ExerciseMatcher(exerciseStore.exercises)
        items = try routine.exercises.enumerated().map { index, planned in
            let exercise = matcher.match(planned.title)
            return Item(
                id: index,
                planned: planned,
                exercise: exercise,
                trackingType: Self.trackingType(of: planned, exercise: exercise, defaults: defaults),
                isFirstTime: try exercise.map { try !Self.wasLogged($0.uuid, in: context) } ?? true,
                lastWeight: try exercise.flatMap { try Self.lastWeight(of: $0.uuid, in: context) }
            )
        }
    }

    /// Follows PlanExercise.trackingType, so the import asks for the values that the logger shows later.
    private static func trackingType(
        of planned: HevySharedRoutine.Exercise,
        exercise: Exercise?,
        defaults: UserDefaults
    ) -> SetTrackingType {
        guard let exercise else { return planned.trackingType ?? defaultType(of: planned) }
        if let chosen = SetTrackingPreferences.override(for: exercise.uuid, defaults: defaults) { return chosen }
        let usual = SetTrackingType.defaultType(
            name: exercise.title, equipment: exercise.equipment, category: exercise.muscleGroup
        )
        guard let timed = planned.sets.first(where: { $0.duration != nil || $0.distance != nil }) else { return usual }
        return SetTrackingType.resolved(usual, from: .init(duration: timed.duration, distance: timed.distance))
    }

    private static func defaultType(of planned: HevySharedRoutine.Exercise) -> SetTrackingType {
        let group = planned.primaryMuscles.first.flatMap(Exercise.muscleGroup(for:)) ?? ""
        let equipment = HevyCSV.inferredExerciseType(from: planned.title).equipment
        return .defaultType(name: planned.title, equipment: equipment.map { [$0] } ?? [], category: group)
    }

    private static func wasLogged(_ exerciseID: UUID, in context: NSManagedObjectContext) throws -> Bool {
        try context.count(for: finishedEntries(of: exerciseID, with: "$set.isCompleted == YES")) > 0
    }

    private static func finishedEntries(of exerciseID: UUID, with set: String) -> NSFetchRequest<WorkoutExercise> {
        let request: NSFetchRequest<WorkoutExercise> = WorkoutExercise.fetchRequest()
        request.predicate = NSPredicate(
            format: "exerciseUuid == %@ AND workout.isCurrentWorkout == NO "
                + "AND SUBQUERY(workoutSets, $set, \(set)).@count > 0",
            exerciseID as CVarArg
        )
        return request
    }

    private static func lastWeight(of exerciseID: UUID, in context: NSManagedObjectContext) throws -> Double? {
        let request = finishedEntries(of: exerciseID, with: "$set.isCompleted == YES AND $set.weight > 0")
        request.sortDescriptors = [NSSortDescriptor(key: "workout.start", ascending: false)]
        request.fetchLimit = 1
        return try context.fetch(request).first?.sets
            .filter { $0.isCompleted && $0.tagValue != .warmUp && $0.weightValue > 0 }
            .map(\.weightValue)
            .max()
    }
}

// MARK: - What the list shows

extension HevyRoutineImport.Item {
    /// The exercise, or the one that saving would add.
    var previewExercise: Exercise {
        exercise ?? Exercise(
            uuid: UUID(), catalogNumber: Exercise.customCatalogNumber, title: planned.title, alias: [], description: nil,
            primaryMuscle: planned.primaryMuscles, secondaryMuscle: planned.secondaryMuscles, equipment: [], steps: [],
            tips: [], references: [], pdfPaths: []
        )
    }

    /// "Warm-up + 3 × 5 · rest 3:00"
    func planTitle(unit: WeightUnit) -> String {
        let warmUps = planned.sets.filter { $0.tag == .warmUp }.count
        let working = planned.sets.filter { $0.tag != .warmUp }
        let sets = [
            warmUps == 0 ? nil : warmUps == 1 ? "Warm-up" : "\(warmUps) warm-ups",
            Self.title(of: working, unit: unit),
        ].compactMap { $0 }.joined(separator: " + ")
        let rest = planned.rest.map { "rest " + SetTrackingType.durationText($0) }
        return [sets, rest].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func title(of sets: [HevySharedRoutine.PlannedSet], unit: WeightUnit) -> String? {
        let targets = sets.compactMap { $0.target(unit: unit) }
        let open = sets.count - targets.count
        let openTitle = open == 0 ? nil : open == 1 ? "1 set" : "\(open) sets"
        guard let first = targets.first else { return openTitle }
        let onlyReps = sets.allSatisfy { $0.duration == nil && $0.distance == nil }
        if open == 0, targets.allSatisfy({ $0 == first }) {
            return targets.count == 1 && !onlyReps ? first : "\(targets.count) × \(first)"
        }
        let list = targets.joined(separator: ", ") + (onlyReps ? " reps" : "")
        return [list, openTitle].compactMap { $0 }.joined(separator: " + ")
    }

    /// Takes over what was typed. Nothing, zero and half a number leave the weight open.
    mutating func enterWeight(_ text: String, unit: WeightUnit) {
        let value = unit.numberFormatter.number(from: text)?.doubleValue ?? 0
        weight = value > 0
            ? min(WeightUnit.convert(weight: value, from: unit, to: .metric), WorkoutSet.maximumWeight)
            : nil
    }
}

extension HevySharedRoutine.PlannedSet {
    /// "5", "8–12", "0:45" or "0.25 mi in 3:00". Nil when the set only says that there is one.
    fileprivate func target(unit: WeightUnit) -> String? {
        let time = duration.map(SetTrackingType.durationText)
        if let distance {
            return [WorkoutSet.distanceTitle(distance, weightUnit: unit), time].compactMap { $0 }.joined(separator: " in ")
        }
        if let time { return time }
        guard let low = minRepetitions, let high = maxRepetitions else { return nil }
        return low == high ? "\(low)" : "\(low)–\(high)"
    }
}

// MARK: - Saving

extension HevyRoutineImport {
    /// Adds the saved workout, last in the list, and the exercises that liteweight doesn't have yet. Either
    /// everything is saved or nothing.
    func save(
        into context: NSManagedObjectContext,
        exerciseStore: ExerciseStore,
        defaults: UserDefaults = .standard,
        save: (() throws -> Void)? = nil
    ) throws {
        let newExercises = try exerciseStore.stageCreatingCustomExercises(missingExercises())
        let matcher = HevyCSV.ExerciseMatcher(
            exerciseStore.builtInExercises + (newExercises?.exercises ?? exerciseStore.customExercises)
        )
        let tracking = RoutineSetTrackingDraft(defaults: defaults)
        var supersets: [String: UUID] = [:]
        let plan = PlanRecord(title: title, comment: note, exercises: try items.map { item in
            guard let exercise = item.exercise ?? matcher.match(item.planned.title) else {
                throw HevyCSVError.couldNotCreateExercise(item.planned.title)
            }
            // Only a new exercise takes over how Hevy measures it. One that is already here keeps its own way.
            if item.exercise == nil, item.trackingType != Self.defaultType(of: item.planned) {
                tracking.setOverride(item.trackingType, for: exercise.uuid)
            }
            let superset = item.planned.superset.map { group in
                let id = supersets[group] ?? UUID()
                supersets[group] = id
                return id
            }
            return PlanExerciseRecord(
                exerciseUuid: exercise.uuid,
                comment: item.planned.note,
                sets: item.planned.sets.map { planned in
                    let set = PlanSetRecord(
                        minRepetitions: planned.minRepetitions,
                        maxRepetitions: planned.maxRepetitions,
                        weight: planned.tag == .warmUp || !item.asksForWeight ? nil : item.weight,
                        tag: planned.tag,
                        duration: planned.duration
                    )
                    if let distance = planned.distance { tracking.setDistance(distance, for: set.uuid) }
                    return set
                },
                restTimerDuration: item.planned.rest,
                supersetUuid: superset
            )
        })

        if let newExercises { try exerciseStore.write(newExercises) }
        do {
            try context.persistMutation(save: { try save?() ?? context.save() }) {
                let last = try context.fetch(TrainingPlan.listFetchRequest).last?.position
                plan.insert(into: context, position: last.map { Int($0) + 1 } ?? 0)
            }
        } catch {
            var rollbackErrors: [Error] = []
            if let newExercises {
                do { try exerciseStore.rollback(newExercises) } catch { rollbackErrors.append(error) }
            }
            throw HevyCSVImportTransactionError(primaryError: error, rollbackErrors: rollbackErrors)
        }
        if let newExercises { exerciseStore.publish(newExercises) }
        tracking.commit()
    }

    /// Each one once, also when the routine has it twice.
    private func missingExercises() -> [ExerciseStore.CustomExerciseDefinition] {
        var names = Set<[String]>()
        return items.compactMap { item in
            guard item.exercise == nil, names.insert(HevyCSV.normalizedTokens(item.planned.title)).inserted else {
                return nil
            }
            return .init(
                title: item.planned.title,
                type: HevyCSV.inferredExerciseType(from: item.planned.title),
                primaryMuscle: item.planned.primaryMuscles,
                secondaryMuscle: item.planned.secondaryMuscles
            )
        }
    }
}
