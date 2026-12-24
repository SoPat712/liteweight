// An exercise done in a workout, with its sets.

import CoreData

public class WorkoutExercise: NSManagedObject {
    public static func create(context: NSManagedObjectContext) -> WorkoutExercise {
        let exercise = WorkoutExercise(context: context)
        exercise.uuid = UUID()
        return exercise
    }

    public var id: NSManagedObjectID { objectID }

    public var sets: [WorkoutSet] {
        workoutSets?.array as? [WorkoutSet] ?? []
    }

    public func exercise(in exercises: [Exercise]) -> Exercise? {
        ExerciseStore.find(in: exercises, with: exerciseUuid)
    }

    /// The rest after a set in seconds, nil for the default.
    public var restTimerDurationValue: TimeInterval? {
        get { restTimerDuration > 0 ? restTimerDuration : nil }
        set { restTimerDuration = newValue.map { max(0, $0) } ?? 0 }
    }
}

// MARK: - History

extension WorkoutExercise {
    /// An exercise in finished workouts, newest workout first. `from` is included, `until` isn't.
    public static func historyFetchRequest(
        of exerciseUuid: UUID?,
        from: Date? = nil,
        until: Date? = nil
    ) -> NSFetchRequest<WorkoutExercise> {
        let request: NSFetchRequest<WorkoutExercise> = WorkoutExercise.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(keyPath: \WorkoutExercise.workout?.start, ascending: false)]
        guard let exerciseUuid else {
            // Comparing with nil would find the exercises that lost their identifier.
            request.predicate = NSPredicate(value: false)
            return request
        }

        let start = #keyPath(WorkoutExercise.workout.start)
        var predicates = [
            NSPredicate(format: "%K == %@", #keyPath(WorkoutExercise.exerciseUuid), exerciseUuid as NSUUID),
            NSPredicate(format: "%K == NO", #keyPath(WorkoutExercise.workout.isCurrentWorkout)),
        ]
        if let from {
            predicates.append(NSPredicate(format: "%K >= %@", start, from as NSDate))
        }
        if let until {
            predicates.append(NSPredicate(format: "%K < %@", start, until as NSDate))
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        return request
    }

    /// The same exercise in the finished workouts before this one.
    public var historyFetchRequest: NSFetchRequest<WorkoutExercise> {
        Self.historyFetchRequest(of: exerciseUuid, until: workout?.start)
    }
}

// MARK: - Progress

extension WorkoutExercise {
    public var isCompleted: Bool {
        sets.allSatisfy(\.isCompleted)
    }

    public var numberOfCompletedSets: Int {
        sets.reduce(0) { $0 + ($1.isCompleted ? 1 : 0) }
    }

    public var numberOfCompletedRepetitions: Int {
        sets.reduce(0) { $0 + ($1.isCompleted ? Int($1.repetitionsValue) : 0) }
    }
}

// MARK: - Checks when saving

extension WorkoutExercise {
    public override func validateForInsert() throws {
        try super.validateForInsert()
        try validateParent()
    }

    public override func validateForUpdate() throws {
        try super.validateForUpdate()
        try validateParent()
    }

    private func validateParent() throws {
        guard workout != nil else { throw WorkoutValidationError.exerciseWithoutWorkout }
    }
}
