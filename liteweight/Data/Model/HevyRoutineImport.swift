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
        /// Whether the exercise has never been in a finished workout.
        let isFirstTime: Bool
        /// What each planned set weighed last time, in kilograms.
        let lastWeights: [Double?]
        /// What the person entered for the working sets, in kilograms. Nil leaves them open.
        var weight: Double? {
            didSet { keepsLastWeights = false }
        }
        private(set) var keepsLastWeights = true

        var title: String { exercise?.title ?? planned.title }
        var asksForWeight: Bool { trackingType.usesWeight }

        /// The heaviest working set of last time.
        var lastWeight: Double? {
            zip(planned.sets, lastWeights).compactMap { $0.tag == .warmUp ? nil : $1 }.filter { $0 > 0 }.max()
        }

        /// The weight that is saved for a set. An entered one counts for the working sets, warm-ups keep theirs.
        func weight(ofSetAt index: Int) -> Double? {
            guard asksForWeight else { return nil }
            if keepsLastWeights { return lastWeights[index] }
            return planned.sets[index].tag == .warmUp ? weight.flatMap { _ in lastWeights[index] } : weight
        }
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
    ) {
        title = routine.title
        note = routine.note
        let matcher = HevyCSV.ExerciseMatcher(exerciseStore.exercises)
        items = routine.exercises.enumerated().map { index, planned in
            let exercise = matcher.match(planned.title)
            let type = Self.trackingType(of: planned, exercise: exercise, defaults: defaults)
            let last = PlanWeightPrefill.latestHistory(for: exercise?.uuid, in: context)
            return Item(
                id: index,
                planned: planned,
                exercise: exercise,
                trackingType: type,
                isFirstTime: last == nil,
                lastWeights: PlanWeightPrefill.lastWeights(
                    planWarmups: planned.sets.map { $0.tag == .warmUp }, history: last, type: type
                )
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

    /// Takes over what was typed. Nothing, zero and half a number leave the weight open.
    mutating func enterWeight(_ text: String, unit: WeightUnit) {
        let value = unit.numberFormatter.number(from: text)?.doubleValue ?? 0
        weight = value > 0
            ? min(WeightUnit.convert(weight: value, from: unit, to: .metric), WorkoutSet.maximumWeight)
            : nil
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
                sets: item.planned.sets.enumerated().map { index, planned in
                    let set = PlanSetRecord(
                        minRepetitions: planned.minRepetitions,
                        maxRepetitions: planned.maxRepetitions,
                        weight: item.weight(ofSetAt: index),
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
