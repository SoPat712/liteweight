// The training log as plain values, for backups, exports and imports. Files of every version share this JSON format.

import CoreData

// MARK: - Workouts

public struct WorkoutRecord: Equatable, Codable, Sendable {
    public var uuid: UUID
    public var title: String?
    public var comment: String?
    public var start: Date?
    public var end: Date?
    public var exercises: [WorkoutExerciseRecord]
    public var planUuid: UUID?
    public var sessionEffort: Double?
    public var importSource: String?
    public var healthExportState: String?
    /// Not part of the JSON.
    public var isCurrentWorkout: Bool

    public init(
        uuid: UUID = UUID(),
        title: String? = nil,
        comment: String? = nil,
        start: Date? = nil,
        end: Date? = nil,
        exercises: [WorkoutExerciseRecord] = [],
        planUuid: UUID? = nil,
        sessionEffort: Double? = nil,
        importSource: String? = nil,
        healthExportState: String? = nil,
        isCurrentWorkout: Bool = false
    ) {
        self.uuid = uuid
        self.title = title
        self.comment = comment
        self.start = start
        self.end = end
        self.exercises = exercises
        self.planUuid = planUuid
        self.sessionEffort = sessionEffort
        self.importSource = importSource
        self.healthExportState = healthExportState
        self.isCurrentWorkout = isCurrentWorkout
    }

    private enum CodingKeys: String, CodingKey {
        case uuid, title, comment, start, end, exercises
        case planUuid = "routineUuid"
        case sessionEffort, importSource, healthExportState
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            uuid: try container.decodeIfPresent(UUID.self, forKey: .uuid) ?? UUID(),
            title: try container.decodeIfPresent(String.self, forKey: .title),
            comment: try container.decodeIfPresent(String.self, forKey: .comment),
            start: try container.decode(Date.self, forKey: .start),
            end: try container.decode(Date.self, forKey: .end),
            exercises: try container.decodeIfPresent([WorkoutExerciseRecord].self, forKey: .exercises) ?? [],
            planUuid: try container.decodeIfPresent(UUID.self, forKey: .planUuid),
            sessionEffort: RecordRules.sessionEffort(
                try container.decodeIfPresent(Double.self, forKey: .sessionEffort)
            ),
            importSource: try container.decodeIfPresent(String.self, forKey: .importSource),
            healthExportState: try container.decodeIfPresent(String.self, forKey: .healthExportState)
        )
    }

    public func encode(to encoder: Encoder) throws {
        let now = Date()
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(uuid, forKey: .uuid)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(comment, forKey: .comment)
        // Every version needs both times to read a workout.
        try container.encode(Workout.safeStart(start: start, end: end, now: now), forKey: .start)
        try container.encode(Workout.safeEnd(start: start, end: end, now: now), forKey: .end)
        try container.encode(exercises, forKey: .exercises)
        try container.encodeIfPresent(planUuid, forKey: .planUuid)
        try container.encodeIfPresent(sessionEffort, forKey: .sessionEffort)
        try container.encodeIfPresent(importSource, forKey: .importSource)
        try container.encodeIfPresent(healthExportState, forKey: .healthExportState)
    }
}

public struct WorkoutExerciseRecord: Codable, Sendable {
    public var uuid: UUID
    public var exerciseUuid: UUID?
    /// Only for people who look into a file: written, but neither read nor compared.
    public var exerciseName: String?
    public var comment: String?
    public var sets: [WorkoutSetRecord]
    public var restTimerDuration: TimeInterval?
    public var supersetUuid: UUID?

    public init(
        uuid: UUID = UUID(),
        exerciseUuid: UUID? = nil,
        exerciseName: String? = nil,
        comment: String? = nil,
        sets: [WorkoutSetRecord] = [],
        restTimerDuration: TimeInterval? = nil,
        supersetUuid: UUID? = nil
    ) {
        self.uuid = uuid
        self.exerciseUuid = exerciseUuid
        self.exerciseName = exerciseName
        self.comment = comment
        self.sets = sets
        self.restTimerDuration = restTimerDuration
        self.supersetUuid = supersetUuid
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            uuid: try container.decodeIfPresent(UUID.self, forKey: .uuid) ?? UUID(),
            exerciseUuid: try container.decodeIfPresent(UUID.self, forKey: .exerciseUuid),
            comment: try container.decodeIfPresent(String.self, forKey: .comment),
            sets: try container.decodeIfPresent([WorkoutSetRecord].self, forKey: .sets) ?? [],
            restTimerDuration: RecordRules.positive(
                try container.decodeIfPresent(Double.self, forKey: .restTimerDuration)
            ),
            supersetUuid: try container.decodeIfPresent(UUID.self, forKey: .supersetUuid)
        )
    }
}

extension WorkoutExerciseRecord: Equatable {
    public static func == (first: Self, second: Self) -> Bool {
        first.uuid == second.uuid
            && first.exerciseUuid == second.exerciseUuid
            && first.comment == second.comment
            && first.sets == second.sets
            && first.restTimerDuration == second.restTimerDuration
            && first.supersetUuid == second.supersetUuid
    }
}

public struct WorkoutSetRecord: Equatable, Codable, Sendable {
    public var uuid: UUID
    public var repetitions: Int16?
    public var minTargetRepetitions: Int16?
    public var maxTargetRepetitions: Int16?
    /// In kilograms.
    public var weight: Double?
    public var rpe: Double?
    public var tag: WorkoutSetTag?
    public var comment: String?
    /// In seconds.
    public var duration: TimeInterval?
    /// In metres.
    public var distance: Double?
    public var completedAt: Date?
    /// Not part of the JSON.
    public var isCompleted: Bool

    public init(
        uuid: UUID = UUID(),
        repetitions: Int16? = nil,
        minTargetRepetitions: Int16? = nil,
        maxTargetRepetitions: Int16? = nil,
        weight: Double? = nil,
        rpe: Double? = nil,
        tag: WorkoutSetTag? = nil,
        comment: String? = nil,
        duration: TimeInterval? = nil,
        distance: Double? = nil,
        completedAt: Date? = nil,
        isCompleted: Bool = true
    ) {
        self.uuid = uuid
        self.repetitions = repetitions
        self.minTargetRepetitions = minTargetRepetitions
        self.maxTargetRepetitions = maxTargetRepetitions
        self.weight = weight
        self.rpe = rpe
        self.tag = tag
        self.comment = comment
        self.duration = duration
        self.distance = distance
        self.completedAt = completedAt
        self.isCompleted = isCompleted
    }

    private enum CodingKeys: String, CodingKey {
        case uuid, repetitions, minTargetRepetitions, maxTargetRepetitions, weight, rpe, tag, comment, duration
        case distance, completedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            uuid: try container.decodeIfPresent(UUID.self, forKey: .uuid) ?? UUID(),
            repetitions: RecordRules.repetitions(try container.decode(Int16.self, forKey: .repetitions)),
            minTargetRepetitions: RecordRules.repetitions(
                try container.decodeIfPresent(Int16.self, forKey: .minTargetRepetitions)
            ),
            maxTargetRepetitions: RecordRules.repetitions(
                try container.decodeIfPresent(Int16.self, forKey: .maxTargetRepetitions)
            ),
            weight: RecordRules.finite(try container.decode(Double.self, forKey: .weight)),
            rpe: RecordRules.rpe(try container.decodeIfPresent(Double.self, forKey: .rpe)),
            tag: RecordRules.tag(try container.decodeIfPresent(String.self, forKey: .tag)),
            comment: try container.decodeIfPresent(String.self, forKey: .comment),
            duration: RecordRules.positive(try container.decodeIfPresent(Double.self, forKey: .duration)),
            distance: RecordRules.positive(try container.decodeIfPresent(Double.self, forKey: .distance)),
            completedAt: try container.decodeIfPresent(Date.self, forKey: .completedAt),
            isCompleted: true
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(uuid, forKey: .uuid)
        // Every version needs these two to read a set.
        try container.encode(repetitions ?? 0, forKey: .repetitions)
        try container.encodeIfPresent(minTargetRepetitions, forKey: .minTargetRepetitions)
        try container.encodeIfPresent(maxTargetRepetitions, forKey: .maxTargetRepetitions)
        try container.encode(weight ?? 0, forKey: .weight)
        try container.encodeIfPresent(rpe, forKey: .rpe)
        try container.encodeIfPresent(tag?.rawValue, forKey: .tag)
        try container.encodeIfPresent(comment, forKey: .comment)
        try container.encodeIfPresent(duration, forKey: .duration)
        try container.encodeIfPresent(distance, forKey: .distance)
        try container.encodeIfPresent(completedAt, forKey: .completedAt)
    }
}

// MARK: - Plans

public struct PlanRecord: Equatable, Codable, Sendable {
    public var uuid: UUID
    public var title: String?
    public var comment: String?
    public var exercises: [PlanExerciseRecord]

    public init(
        uuid: UUID = UUID(),
        title: String? = nil,
        comment: String? = nil,
        exercises: [PlanExerciseRecord] = []
    ) {
        self.uuid = uuid
        self.title = title
        self.comment = comment
        self.exercises = exercises
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            uuid: try container.decodeIfPresent(UUID.self, forKey: .uuid) ?? UUID(),
            title: try container.decodeIfPresent(String.self, forKey: .title),
            comment: try container.decodeIfPresent(String.self, forKey: .comment),
            exercises: try container.decodeIfPresent([PlanExerciseRecord].self, forKey: .exercises) ?? []
        )
    }
}

public struct PlanExerciseRecord: Codable, Sendable {
    public var uuid: UUID
    public var exerciseUuid: UUID?
    /// Only for people who look into a file: written, but neither read nor compared.
    public var exerciseName: String?
    public var comment: String?
    public var sets: [PlanSetRecord]
    public var restTimerDuration: TimeInterval?
    public var supersetUuid: UUID?

    public init(
        uuid: UUID = UUID(),
        exerciseUuid: UUID? = nil,
        exerciseName: String? = nil,
        comment: String? = nil,
        sets: [PlanSetRecord] = [],
        restTimerDuration: TimeInterval? = nil,
        supersetUuid: UUID? = nil
    ) {
        self.uuid = uuid
        self.exerciseUuid = exerciseUuid
        self.exerciseName = exerciseName
        self.comment = comment
        self.sets = sets
        self.restTimerDuration = restTimerDuration
        self.supersetUuid = supersetUuid
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            uuid: try container.decodeIfPresent(UUID.self, forKey: .uuid) ?? UUID(),
            exerciseUuid: try container.decodeIfPresent(UUID.self, forKey: .exerciseUuid),
            comment: try container.decodeIfPresent(String.self, forKey: .comment),
            sets: try container.decodeIfPresent([PlanSetRecord].self, forKey: .sets) ?? [],
            restTimerDuration: RecordRules.positive(
                try container.decodeIfPresent(Double.self, forKey: .restTimerDuration)
            ),
            supersetUuid: try container.decodeIfPresent(UUID.self, forKey: .supersetUuid)
        )
    }
}

extension PlanExerciseRecord: Equatable {
    public static func == (first: Self, second: Self) -> Bool {
        first.uuid == second.uuid
            && first.exerciseUuid == second.exerciseUuid
            && first.comment == second.comment
            && first.sets == second.sets
            && first.restTimerDuration == second.restTimerDuration
            && first.supersetUuid == second.supersetUuid
    }
}

public struct PlanSetRecord: Equatable, Codable, Sendable {
    public var uuid: UUID
    public var minRepetitions: Int16?
    public var maxRepetitions: Int16?
    /// In kilograms.
    public var weight: Double?
    public var tag: WorkoutSetTag?
    public var comment: String?
    /// In seconds.
    public var duration: TimeInterval?

    public init(
        uuid: UUID = UUID(),
        minRepetitions: Int16? = nil,
        maxRepetitions: Int16? = nil,
        weight: Double? = nil,
        tag: WorkoutSetTag? = nil,
        comment: String? = nil,
        duration: TimeInterval? = nil
    ) {
        self.uuid = uuid
        self.minRepetitions = minRepetitions
        self.maxRepetitions = maxRepetitions
        self.weight = weight
        self.tag = tag
        self.comment = comment
        self.duration = duration
    }

    private enum CodingKeys: String, CodingKey {
        case uuid, minRepetitions, maxRepetitions, weight, tag, comment, duration
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            uuid: try container.decodeIfPresent(UUID.self, forKey: .uuid) ?? UUID(),
            minRepetitions: RecordRules.repetitions(
                try container.decodeIfPresent(Int16.self, forKey: .minRepetitions)
            ),
            maxRepetitions: RecordRules.repetitions(
                try container.decodeIfPresent(Int16.self, forKey: .maxRepetitions)
            ),
            weight: RecordRules.positive(try container.decodeIfPresent(Double.self, forKey: .weight)),
            tag: RecordRules.planTag(try container.decodeIfPresent(String.self, forKey: .tag)),
            comment: try container.decodeIfPresent(String.self, forKey: .comment),
            duration: RecordRules.positive(try container.decodeIfPresent(Double.self, forKey: .duration))
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(uuid, forKey: .uuid)
        try container.encodeIfPresent(minRepetitions, forKey: .minRepetitions)
        try container.encodeIfPresent(maxRepetitions, forKey: .maxRepetitions)
        try container.encodeIfPresent(weight, forKey: .weight)
        try container.encodeIfPresent(tag?.rawValue, forKey: .tag)
        try container.encodeIfPresent(comment, forKey: .comment)
        try container.encodeIfPresent(duration, forKey: .duration)
    }
}

// MARK: - Rules for values that come from outside

/// Whatever a record is read from, JSON, Core Data or the old database, its values pass these.
enum RecordRules {
    static func finite(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }

    static func positive(_ value: Double?) -> Double? {
        guard let value = finite(value), value > 0 else { return nil }
        return value
    }

    static func sessionEffort(_ value: Double?) -> Double? {
        positive(value).map { min(10, max(1, $0)) }
    }

    /// The database refuses a negative number, and one bad number may not cost a whole backup.
    static func repetitions(_ value: Int16?) -> Int16? {
        guard let value, value >= 0 else { return nil }
        return value
    }

    static func rpe(_ value: Double?) -> Double? {
        guard let value, RPE.allowedValues.contains(value) else { return nil }
        return value
    }

    static func tag(_ value: String?) -> WorkoutSetTag? {
        value.flatMap(WorkoutSetTag.init(rawValue:))
    }

    static func planTag(_ value: String?) -> WorkoutSetTag? {
        guard let tag = tag(value), PlanSet.supportedTags.contains(tag) else { return nil }
        return tag
    }
}

// MARK: - From the database

extension WorkoutRecord {
    public init(_ workout: Workout, exerciseName: (UUID) -> String? = { _ in nil }) {
        self.init(
            uuid: workout.uuid ?? UUID(),
            title: workout.title,
            comment: workout.comment,
            start: workout.start,
            end: workout.end,
            exercises: workout.exercises.map { WorkoutExerciseRecord($0, exerciseName: exerciseName) },
            planUuid: workout.plan?.uuid,
            sessionEffort: RecordRules.sessionEffort(workout.sessionEffort),
            importSource: workout.importSource,
            healthExportState: workout.healthExportState,
            isCurrentWorkout: workout.isCurrentWorkout
        )
    }
}

extension WorkoutExerciseRecord {
    init(_ exercise: WorkoutExercise, exerciseName: (UUID) -> String?) {
        self.init(
            uuid: exercise.uuid ?? UUID(),
            exerciseUuid: exercise.exerciseUuid,
            exerciseName: exercise.exerciseUuid.flatMap(exerciseName),
            comment: exercise.comment,
            sets: exercise.sets.map { WorkoutSetRecord($0) },
            restTimerDuration: RecordRules.positive(exercise.restTimerDuration),
            supersetUuid: exercise.supersetUuid
        )
    }
}

extension WorkoutSetRecord {
    init(_ set: WorkoutSet) {
        self.init(
            uuid: set.uuid ?? UUID(),
            repetitions: RecordRules.repetitions(set.repetitions?.int16Value),
            minTargetRepetitions: RecordRules.repetitions(set.minTargetRepetitions?.int16Value),
            maxTargetRepetitions: RecordRules.repetitions(set.maxTargetRepetitions?.int16Value),
            weight: RecordRules.finite(set.weight?.doubleValue),
            rpe: RecordRules.rpe(set.rpe),
            tag: RecordRules.tag(set.tag),
            comment: set.comment,
            duration: RecordRules.positive(set.duration),
            distance: RecordRules.positive(set.distance),
            completedAt: set.completedAt,
            isCompleted: set.isCompleted
        )
    }
}

extension PlanRecord {
    public init(_ plan: TrainingPlan, exerciseName: (UUID) -> String? = { _ in nil }) {
        self.init(
            uuid: plan.uuid ?? UUID(),
            title: plan.title,
            comment: plan.comment,
            exercises: plan.exercises.map { PlanExerciseRecord($0, exerciseName: exerciseName) }
        )
    }
}

extension PlanExerciseRecord {
    init(_ exercise: PlanExercise, exerciseName: (UUID) -> String?) {
        self.init(
            uuid: exercise.uuid ?? UUID(),
            exerciseUuid: exercise.exerciseUuid,
            exerciseName: exercise.exerciseUuid.flatMap(exerciseName),
            comment: exercise.comment,
            sets: exercise.sets.map { PlanSetRecord($0) },
            restTimerDuration: RecordRules.positive(exercise.restTimerDuration),
            supersetUuid: exercise.supersetUuid
        )
    }
}

extension PlanSetRecord {
    init(_ set: PlanSet) {
        self.init(
            uuid: set.uuid ?? UUID(),
            minRepetitions: RecordRules.repetitions(set.minRepetitions?.int16Value),
            maxRepetitions: RecordRules.repetitions(set.maxRepetitions?.int16Value),
            weight: RecordRules.positive(set.weight),
            tag: RecordRules.planTag(set.tag),
            comment: set.comment,
            duration: RecordRules.positive(set.duration)
        )
    }
}

// MARK: - Into the database

extension WorkoutRecord {
    /// Creates the workout. `plan` is the one with `planUuid`, if it exists.
    @discardableResult
    public func insert(into context: NSManagedObjectContext, plan: TrainingPlan?) -> Workout {
        let workout = Workout(context: context)
        workout.uuid = uuid
        workout.title = title
        workout.comment = comment
        workout.start = start
        workout.end = end
        workout.sessionEffortValue = RecordRules.sessionEffort(sessionEffort)
        workout.importSource = importSource
        workout.healthExportState = healthExportState
        workout.isCurrentWorkout = isCurrentWorkout
        workout.plan = plan
        workout.workoutExercises = NSOrderedSet(array: exercises.map { $0.insert(into: context) })
        return workout
    }
}

extension WorkoutExerciseRecord {
    fileprivate func insert(into context: NSManagedObjectContext) -> WorkoutExercise {
        let exercise = WorkoutExercise(context: context)
        exercise.uuid = uuid
        exercise.exerciseUuid = exerciseUuid
        exercise.comment = comment
        exercise.restTimerDurationValue = restTimerDuration
        exercise.supersetUuid = supersetUuid
        exercise.workoutSets = NSOrderedSet(array: sets.map { $0.insert(into: context) })
        return exercise
    }
}

extension WorkoutSetRecord {
    fileprivate func insert(into context: NSManagedObjectContext) -> WorkoutSet {
        let set = WorkoutSet(context: context)
        set.uuid = uuid
        set.repetitions = RecordRules.repetitions(repetitions).map(NSNumber.init(value:))
        set.minTargetRepetitionsValue = RecordRules.repetitions(minTargetRepetitions)
        set.maxTargetRepetitionsValue = RecordRules.repetitions(maxTargetRepetitions)
        set.weight = weight.map(NSNumber.init(value:))
        set.rpeValue = rpe
        set.tagValue = tag
        set.comment = comment
        set.durationValue = duration
        set.distanceValue = distance
        set.completedAt = completedAt
        set.isCompleted = isCompleted
        return set
    }
}

extension PlanRecord {
    /// Creates the plan at `position` in the list.
    @discardableResult
    public func insert(into context: NSManagedObjectContext, position: Int) -> TrainingPlan {
        let plan = TrainingPlan(context: context)
        plan.uuid = uuid
        plan.title = title
        plan.comment = comment
        plan.position = Int32(clamping: position)
        plan.planExercises = NSOrderedSet(array: exercises.map { $0.insert(into: context) })
        return plan
    }
}

extension PlanExerciseRecord {
    fileprivate func insert(into context: NSManagedObjectContext) -> PlanExercise {
        let exercise = PlanExercise(context: context)
        exercise.uuid = uuid
        exercise.exerciseUuid = exerciseUuid
        exercise.comment = comment
        exercise.restTimerDurationValue = restTimerDuration
        exercise.supersetUuid = supersetUuid
        exercise.planSets = NSOrderedSet(array: sets.map { $0.insert(into: context) })
        return exercise
    }
}

extension PlanSetRecord {
    fileprivate func insert(into context: NSManagedObjectContext) -> PlanSet {
        let set = PlanSet(context: context)
        set.uuid = uuid
        set.minRepetitionsValue = RecordRules.repetitions(minRepetitions)
        set.maxRepetitionsValue = RecordRules.repetitions(maxRepetitions)
        set.weightValue = weight
        set.tagValue = tag
        set.comment = comment
        set.durationValue = duration
        return set
    }
}
