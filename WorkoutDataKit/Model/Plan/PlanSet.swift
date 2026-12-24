// One planned set of an exercise in a training plan.

import CoreData

public class PlanSet: NSManagedObject {
    /// "Failure" describes how a set went, so it can't be planned.
    public static let supportedTags: [WorkoutSetTag] = [.warmUp, .dropSet]

    public static func create(context: NSManagedObjectContext) -> PlanSet {
        let set = PlanSet(context: context)
        set.uuid = UUID()
        return set
    }

    public var id: NSManagedObjectID { objectID }
}

// MARK: - Values

extension PlanSet {
    /// Setting a tag that can't be planned changes nothing.
    public var tagValue: WorkoutSetTag? {
        get { tag.flatMap(WorkoutSetTag.init(rawValue:)).flatMap { Self.supportedTags.contains($0) ? $0 : nil } }
        set {
            if let newValue, !Self.supportedTags.contains(newValue) { return }
            tag = newValue?.rawValue
        }
    }

    public var minRepetitionsValue: Int16? {
        get { minRepetitions?.int16Value }
        set { minRepetitions = newValue.map { NSNumber(value: max(0, $0)) } }
    }

    public var maxRepetitionsValue: Int16? {
        get { maxRepetitions?.int16Value }
        set { maxRepetitions = newValue.map { NSNumber(value: max(0, $0)) } }
    }

    /// In kilograms.
    public var weightValue: Double? {
        get { weight > 0 ? weight : nil }
        set { weight = newValue.map { max(0, $0) } ?? 0 }
    }

    /// In seconds.
    public var durationValue: Double? {
        get { duration > 0 ? duration : nil }
        set { duration = newValue.map { max(0, $0) } ?? 0 }
    }
}

// MARK: - Checks when saving

extension PlanSet {
    public override func validateForInsert() throws {
        try super.validateForInsert()
        try validateParent()
    }

    public override func validateForUpdate() throws {
        try super.validateForUpdate()
        try validateParent()
    }

    private func validateParent() throws {
        guard planExercise != nil else { throw WorkoutValidationError.planSetWithoutExercise }
    }
}
