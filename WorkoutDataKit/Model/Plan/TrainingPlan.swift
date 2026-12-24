// A training plan: the exercises and sets a workout can be started from.

import CoreData

public class TrainingPlan: NSManagedObject {
    /// A new plan, last in the list.
    public static func create(context: NSManagedObjectContext) -> TrainingPlan {
        let highestPosition = list(in: context).map(\.position).max()
        let plan = TrainingPlan(context: context)
        plan.uuid = UUID()
        plan.position = highestPosition.map(position(after:)) ?? 0
        return plan
    }

    public static var listFetchRequest: NSFetchRequest<TrainingPlan> {
        let request: NSFetchRequest<TrainingPlan> = TrainingPlan.fetchRequest()
        request.sortDescriptors = [
            NSSortDescriptor(keyPath: \TrainingPlan.position, ascending: true),
            NSSortDescriptor(keyPath: \TrainingPlan.title, ascending: true),
            NSSortDescriptor(keyPath: \TrainingPlan.uuid, ascending: true),
        ]
        return request
    }

    public var id: NSManagedObjectID { objectID }

    public var exercises: [PlanExercise] {
        planExercises?.array as? [PlanExercise] ?? []
    }

    public var displayTitle: String {
        if let title, !title.isEmpty { return title }
        return "Workout"
    }

    public func subtitle(in exercises: [Exercise]) -> String {
        let titles = self.exercises.compactMap { $0.exercise(in: exercises)?.title }
        return titles.isEmpty ? "No exercises" : titles.joined(separator: ", ")
    }

    private static func list(in context: NSManagedObjectContext) -> [TrainingPlan] {
        (try? context.fetch(listFetchRequest)) ?? []
    }

    private static func position(after position: Int32) -> Int32 {
        position < .max ? position + 1 : position
    }
}

// MARK: - Copies

extension TrainingPlan {
    /// A copy with new identifiers, right after this plan in the list.
    public func duplicate(context: NSManagedObjectContext) -> TrainingPlan {
        let original = counterpart(in: context) ?? self
        let list = Self.list(in: context)
        let laterPlans = if let index = list.firstIndex(of: original) {
            list[(index + 1)...]
        } else {
            list.drop { $0.position <= original.position }
        }

        let copy = TrainingPlan(context: context)
        copy.uuid = UUID()
        copy.title = "\(displayTitle) Copy"
        copy.comment = comment
        copy.position = Self.position(after: original.position)

        // Positions can have gaps or occur twice, so only the plans that would come before the copy move.
        var previousPosition = copy.position
        for plan in laterPlans {
            if plan.position <= previousPosition {
                plan.position = Self.position(after: previousPosition)
            }
            previousPosition = plan.position
        }

        var newSupersets: [UUID: UUID] = [:]
        copy.planExercises = NSOrderedSet(array: exercises.map { exercise in
            let exerciseCopy = PlanExercise.create(context: context)
            exerciseCopy.exerciseUuid = exercise.exerciseUuid
            exerciseCopy.comment = exercise.comment
            exerciseCopy.restTimerDuration = exercise.restTimerDuration
            if let superset = exercise.supersetUuid {
                let newSuperset = newSupersets[superset] ?? UUID()
                newSupersets[superset] = newSuperset
                exerciseCopy.supersetUuid = newSuperset
            }
            exerciseCopy.planSets = NSOrderedSet(array: exercise.sets.map { set in
                let setCopy = PlanSet.create(context: context)
                setCopy.minRepetitions = set.minRepetitions
                setCopy.maxRepetitions = set.maxRepetitions
                setCopy.weight = set.weight
                setCopy.duration = set.duration
                setCopy.tag = set.tag
                setCopy.comment = set.comment
                return setCopy
            })
            return exerciseCopy
        })
        return copy
    }

    /// A new workout with everything planned still to do. It has no start and isn't the current workout yet.
    public func createWorkout(context: NSManagedObjectContext) -> Workout {
        let workout = Workout.create(context: context)
        workout.title = displayTitle
        workout.comment = comment
        workout.plan = counterpart(in: context)
        workout.workoutExercises = NSOrderedSet(array: exercises.map { planExercise in
            let exercise = WorkoutExercise.create(context: context)
            exercise.exerciseUuid = planExercise.exerciseUuid
            exercise.comment = planExercise.comment
            exercise.restTimerDuration = planExercise.restTimerDuration
            exercise.supersetUuid = planExercise.supersetUuid
            exercise.workoutSets = NSOrderedSet(array: planExercise.sets.map { planSet in
                let set = WorkoutSet.create(context: context)
                set.minTargetRepetitionsValue = planSet.minRepetitionsValue
                set.maxTargetRepetitionsValue = planSet.maxRepetitionsValue
                set.weightValue = planSet.weightValue ?? 0
                set.durationValue = planSet.durationValue
                set.tagValue = planSet.tagValue
                set.comment = planSet.comment
                return set
            })
            return exercise
        })
        return workout
    }

    /// This plan as an object of `context`. Nil when that context can't know it.
    private func counterpart(in context: NSManagedObjectContext) -> TrainingPlan? {
        guard let managedObjectContext, managedObjectContext !== context else { return self }
        // A child context doesn't find an unsaved object of its parent by a temporary identifier.
        try? managedObjectContext.obtainPermanentIDs(for: [self])
        return try? context.existingObject(with: objectID) as? TrainingPlan
    }
}
