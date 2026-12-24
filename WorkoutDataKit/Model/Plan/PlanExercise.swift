// An exercise in a training plan, with its planned sets.

import CoreData

public class PlanExercise: NSManagedObject {
    public static func create(context: NSManagedObjectContext) -> PlanExercise {
        let exercise = PlanExercise(context: context)
        exercise.uuid = UUID()
        return exercise
    }

    public var id: NSManagedObjectID { objectID }

    public var sets: [PlanSet] {
        planSets?.array as? [PlanSet] ?? []
    }

    public func exercise(in exercises: [Exercise]) -> Exercise? {
        ExerciseStore.find(in: exercises, with: exerciseUuid)
    }

    /// The rest after a set in seconds, nil for the default.
    public var restTimerDurationValue: TimeInterval? {
        get { restTimerDuration > 0 ? restTimerDuration : nil }
        set { restTimerDuration = newValue.map { max(0, $0) } ?? 0 }
    }

    /// For example "3 sets of 8–12 reps", or just "3 sets" when they differ or have no targets.
    public var subtitle: String {
        let sets = self.sets
        let count = sets.count == 1 ? "1 set" : "\(sets.count) sets"
        guard let first = sets.first else { return count }
        let (minimum, maximum) = (first.minRepetitionsValue, first.maxRepetitionsValue)
        guard sets.allSatisfy({ $0.minRepetitionsValue == minimum && $0.maxRepetitionsValue == maximum }) else {
            return count
        }

        switch (minimum, maximum) {
        case let (minimum?, maximum?) where minimum == maximum:
            return "\(count) of \(Self.repetitions(minimum))"
        case let (minimum?, maximum?):
            return "\(count) of \(minimum)–\(maximum) reps"
        case let (minimum?, nil):
            return "\(count) of at least \(Self.repetitions(minimum))"
        case let (nil, maximum?):
            return "\(count) of up to \(Self.repetitions(maximum))"
        case (nil, nil):
            return count
        }
    }

    private static func repetitions(_ number: Int16) -> String {
        number == 1 ? "1 rep" : "\(number) reps"
    }
}

// MARK: - Checks when saving

extension PlanExercise {
    public override func validateForInsert() throws {
        try super.validateForInsert()
        try validateParent()
    }

    public override func validateForUpdate() throws {
        try super.validateForUpdate()
        try validateParent()
    }

    private func validateParent() throws {
        guard plan != nil else { throw WorkoutValidationError.planExerciseWithoutPlan }
    }
}
