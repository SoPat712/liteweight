// A workout with its exercises, and the checks that keep the training history sound.

import CoreData

public class Workout: NSManagedObject {
    public static func create(context: NSManagedObjectContext) -> Workout {
        let workout = Workout(context: context)
        workout.uuid = UUID()
        return workout
    }

    /// The workout in progress, newest start first.
    public static var currentWorkoutFetchRequest: NSFetchRequest<Workout> {
        let request: NSFetchRequest<Workout> = Workout.fetchRequest()
        request.predicate = NSPredicate(format: "%K == YES", #keyPath(Workout.isCurrentWorkout))
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Workout.start, ascending: false)]
        return request
    }

    public var id: NSManagedObjectID { objectID }

    public var exercises: [WorkoutExercise] {
        workoutExercises?.array as? [WorkoutExercise] ?? []
    }

    public var isImported: Bool { importSource != nil }
}

// MARK: - Progress

extension Workout {
    public var isCompleted: Bool {
        exercises.allSatisfy(\.isCompleted)
    }

    public var hasCompletedSets: Bool {
        exercises.contains { $0.sets.contains(where: \.isCompleted) }
    }

    public var numberOfCompletedSets: Int {
        exercises.reduce(0) { $0 + $1.numberOfCompletedSets }
    }

    public var totalCompletedWeight: Double {
        exercises.reduce(0) { $0 + $1.totalCompletedWeight }
    }

    /// How hard the whole session felt, from 1 to 10.
    public var sessionEffortValue: Double? {
        get { (1...10).contains(sessionEffort) ? sessionEffort : nil }
        set { sessionEffort = newValue.map { min(10, max(1, $0)) } ?? 0 }
    }
}

// MARK: - Time

extension Workout {
    public var duration: TimeInterval? {
        guard let start, let end else { return nil }
        return end.timeIntervalSince(start)
    }

    public var safeStart: Date {
        get { Self.safeStart(start: start, end: end, now: Date()) }
        set {
            precondition(end.map { newValue <= $0 } ?? true, "A workout can't start after its end.")
            start = newValue
        }
    }

    public var safeEnd: Date {
        get { Self.safeEnd(start: start, end: end, now: Date()) }
        set {
            precondition(start.map { newValue >= $0 } ?? true, "A workout can't end before its start.")
            end = newValue
        }
    }

    public var safeDuration: TimeInterval {
        let now = Date()
        return Self.safeEnd(start: start, end: end, now: now)
            .timeIntervalSince(Self.safeStart(start: start, end: end, now: now))
    }

    static func safeStart(start: Date?, end: Date?, now: Date) -> Date {
        start ?? min(end ?? now, now)
    }

    static func safeEnd(start: Date?, end: Date?, now: Date) -> Date {
        end ?? max(start ?? now, now)
    }
}

// MARK: - Titles and text

extension Workout {
    /// The muscle groups trained, the one with the most sets first. An exercise without sets counts as one.
    public func muscleGroups(in exercises: [Exercise]) -> [String] {
        var setCounts: [String: Int] = [:]
        var lastPositions: [String: Int] = [:]
        for (position, workoutExercise) in self.exercises.enumerated() {
            guard let muscleGroup = workoutExercise.exercise(in: exercises)?.muscleGroup else { continue }
            setCounts[muscleGroup, default: 0] += max(workoutExercise.sets.count, 1)
            lastPositions[muscleGroup] = position
        }
        return setCounts
            .map { (name: $0.key, sets: $0.value, position: lastPositions[$0.key] ?? 0) }
            .sorted { ($0.sets, $0.position) > ($1.sets, $1.position) }
            .map(\.name)
    }

    public func optionalDisplayTitle(in exercises: [Exercise]) -> String? {
        if let title, !title.isEmpty { return title }
        return plan?.displayTitle ?? generatedTitle(in: exercises)
    }

    public func displayTitle(in exercises: [Exercise]) -> String {
        optionalDisplayTitle(in: exercises) ?? "Workout"
    }

    /// The workout as text to share. `weight` gets kilograms.
    public func summaryText(
        in exercises: [Exercise],
        dateAndTime: (Date) -> String,
        weight: (Double) -> String,
        set: (WorkoutSet) -> String
    ) -> String? {
        guard let start else { return nil }

        var header = [dateAndTime(start)]
        if let duration, let text = Self.durationText(duration) {
            header.append("Duration: \(text)")
        }
        header.append("Total weight: \(weight(totalCompletedWeight))")

        let paragraphs = self.exercises.compactMap { workoutExercise -> String? in
            let sets = workoutExercise.sets
            let completedSets = sets.filter(\.isCompleted)
            guard sets.isEmpty || !completedSets.isEmpty else { return nil }
            let title = workoutExercise.exercise(in: exercises)?.title ?? "Unknown Exercise"
            return ([title] + completedSets.map(set)).joined(separator: "\n")
        }
        return ([header.joined(separator: "\n")] + paragraphs).joined(separator: "\n\n")
    }

    private static func durationText(_ duration: TimeInterval) -> String? {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: duration)
    }
}

// MARK: - Finishing

extension Workout {
    /// Deletes the exercises that have sets but not one completed. Exercises without any set stay.
    public func removeUntouchedExercises() {
        let untouched = exercises.filter { !$0.sets.isEmpty && $0.numberOfCompletedSets == 0 }
        if !untouched.isEmpty {
            // Deleting alone would leave them in the relationship until the context processes its changes, and
            // without a context nothing keeps the other side of a relationship right.
            workoutExercises = NSOrderedSet(array: exercises.filter { !untouched.contains($0) })
            for exercise in untouched {
                exercise.workout = nil
                managedObjectContext?.delete(exercise)
            }
        }
        unlinkLoneSupersetExercises()
    }

    public func removeUncompletedSets() {
        for exercise in exercises where !exercise.isCompleted {
            let uncompleted = exercise.sets.filter { !$0.isCompleted }
            exercise.workoutSets = NSOrderedSet(array: exercise.sets.filter(\.isCompleted))
            for set in uncompleted {
                set.workoutExercise = nil
                managedObjectContext?.delete(set)
            }
        }
    }
}

// MARK: - Checks when saving

extension Workout {
    public override func validateForInsert() throws {
        try super.validateForInsert()
        try validateTimes()
        try validateSets()
        if isCurrentWorkout {
            try validateOnlyCurrentWorkout()
        }
    }

    public override func validateForUpdate() throws {
        try super.validateForUpdate()
        try validateTimes()
        let changes = changedValues()
        let becameCurrentOrFinished = changes[#keyPath(Workout.isCurrentWorkout)] != nil
        // A changed set checks itself. Looking at all of them after every change would load every workout of a plan
        // when that plan is deleted.
        if becameCurrentOrFinished || changes[#keyPath(Workout.workoutExercises)] != nil {
            try validateSets()
        }
        // This asks the database, and a workout in progress is saved every few seconds.
        if becameCurrentOrFinished, isCurrentWorkout {
            try validateOnlyCurrentWorkout()
        }
    }

    private func validateTimes() throws {
        guard let start else { throw WorkoutValidationError.workoutWithoutStart }
        if let end {
            guard end >= start else { throw WorkoutValidationError.workoutEndsBeforeStart }
        } else if !isCurrentWorkout {
            throw WorkoutValidationError.finishedWorkoutWithoutEnd
        }
    }

    private func validateSets() throws {
        guard isCurrentWorkout || isCompleted else { throw WorkoutValidationError.uncompletedSetInFinishedWorkout }
    }

    private func validateOnlyCurrentWorkout() throws {
        guard let managedObjectContext else { return }
        let others = try managedObjectContext.fetch(Workout.currentWorkoutFetchRequest).filter {
            $0 !== self && $0.isCurrentWorkout && !$0.isDeleted
        }
        guard others.isEmpty else { throw WorkoutValidationError.severalCurrentWorkouts }
    }
}

/// Why something in the training log can't be saved.
public enum WorkoutValidationError: LocalizedError {
    case workoutWithoutStart
    case finishedWorkoutWithoutEnd
    case workoutEndsBeforeStart
    case uncompletedSetInFinishedWorkout
    case severalCurrentWorkouts
    case exerciseWithoutWorkout
    case setWithoutExercise
    case planExerciseWithoutPlan
    case planSetWithoutExercise

    public var errorDescription: String? {
        switch self {
        case .workoutWithoutStart: "The workout has no start time."
        case .finishedWorkoutWithoutEnd: "The finished workout has no end time."
        case .workoutEndsBeforeStart: "The workout ends before it starts."
        case .uncompletedSetInFinishedWorkout: "The finished workout has a set that isn't completed."
        case .severalCurrentWorkouts: "Another workout is already in progress."
        case .exerciseWithoutWorkout: "The exercise doesn't belong to a workout."
        case .setWithoutExercise: "The set doesn't belong to an exercise."
        case .planExerciseWithoutPlan: "The planned exercise doesn't belong to a plan."
        case .planSetWithoutExercise: "The planned set doesn't belong to an exercise."
        }
    }
}
