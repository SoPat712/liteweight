// One set of an exercise in a workout: what was planned and what was done.

import CoreData

public class WorkoutSet: NSManagedObject {
    public static let maximumRepetitions: Int16 = 9999
    /// In kilograms.
    public static let maximumWeight: Double = 99999

    public static func create(context: NSManagedObjectContext) -> WorkoutSet {
        let set = WorkoutSet(context: context)
        set.uuid = UUID()
        return set
    }

    public var id: NSManagedObjectID { objectID }
}

// MARK: - Values

extension WorkoutSet {
    /// In kilograms.
    public var weightValue: Double {
        get { weight?.doubleValue ?? 0 }
        set { weight = NSNumber(value: newValue) }
    }

    public var repetitionsValue: Int16 {
        get { repetitions?.int16Value ?? 0 }
        set { repetitions = NSNumber(value: max(0, newValue)) }
    }

    public var minTargetRepetitionsValue: Int16? {
        get { minTargetRepetitions?.int16Value }
        set { minTargetRepetitions = newValue.map { NSNumber(value: max(0, $0)) } }
    }

    public var maxTargetRepetitionsValue: Int16? {
        get { maxTargetRepetitions?.int16Value }
        set { maxTargetRepetitions = newValue.map { NSNumber(value: max(0, $0)) } }
    }

    public var tagValue: WorkoutSetTag? {
        get { tag.flatMap(WorkoutSetTag.init(rawValue:)) }
        set { tag = newValue?.rawValue }
    }

    public var rpeValue: Double? {
        get { RPE.allowedValues.contains(rpe) ? rpe : nil }
        set { rpe = newValue.flatMap { RPE.allowedValues.contains($0) ? $0 : nil } ?? 0 }
    }

    /// In seconds.
    public var durationValue: TimeInterval? {
        get { duration > 0 ? duration : nil }
        set { duration = newValue.map { max(0, $0) } ?? 0 }
    }

    /// In metres.
    public var distanceValue: Double? {
        get { distance > 0 ? distance : nil }
        set { distance = newValue.map { max(0, $0) } ?? 0 }
    }
}

// MARK: - Derived

extension WorkoutSet {
    /// The weight for a single repetition by Epley's formula, in kilograms.
    public func estimatedOneRepMax() -> Double? {
        let repetitions = repetitionsValue
        guard repetitions > 0 else { return nil }
        return repetitions == 1 ? weightValue : weightValue * (1 + Double(repetitions) / 30)
    }

    /// For example "60 kg × 8". `weight` gets kilograms.
    public func title(weight: (Double) -> String) -> String {
        "\(weight(weightValue)) × \(repetitionsValue)"
    }
}

// MARK: - Checks when saving

extension WorkoutSet {
    public override func validateForInsert() throws {
        try super.validateForInsert()
        try validateParentAndCompletion()
    }

    public override func validateForUpdate() throws {
        try super.validateForUpdate()
        try validateParentAndCompletion()
    }

    private func validateParentAndCompletion() throws {
        guard let workoutExercise else { throw WorkoutValidationError.setWithoutExercise }
        if !isCompleted, let workout = workoutExercise.workout, !workout.isCurrentWorkout {
            throw WorkoutValidationError.uncompletedSetInFinishedWorkout
        }
    }
}
