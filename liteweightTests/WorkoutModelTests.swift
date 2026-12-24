// Tests of the classes of the workout database and their checks when saving.

import CoreData
import WorkoutDataKit
import XCTest
@testable import liteweight

final class WorkoutModelTests: XCTestCase {
    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private let exercises = ExerciseStore.shared.exercises

    override func setUp() {
        container = makeTestContainer()
    }

    override func tearDown() {
        container = nil
    }

    // MARK: Workout

    func testCreateGivesEveryObjectItsOwnIdentifier() {
        let identifiers = [
            Workout.create(context: context).uuid, Workout.create(context: context).uuid,
            WorkoutExercise.create(context: context).uuid, WorkoutSet.create(context: context).uuid,
            TrainingPlan.create(context: context).uuid, PlanExercise.create(context: context).uuid,
            PlanSet.create(context: context).uuid,
        ]
        XCTAssertFalse(identifiers.contains(nil))
        XCTAssertEqual(Set(identifiers).count, identifiers.count)
    }

    func testIdIsTheObjectID() {
        let workout = addFinishedWorkout(to: context)
        XCTAssertEqual(workout.id, workout.objectID)
        XCTAssertEqual(workout.exercises[0].id, workout.exercises[0].objectID)
        XCTAssertEqual(workout.exercises[0].sets[0].id, workout.exercises[0].sets[0].objectID)
    }

    func testListsKeepTheirOrder() throws {
        let workout = addFinishedWorkout(to: context)
        try context.save()
        context.reset()
        let saved = try XCTUnwrap(try context.existingObject(with: workout.objectID) as? Workout)
        XCTAssertEqual(saved.exercises.map(\.exerciseUuid), exercises.prefix(9).map(\.uuid))
        XCTAssertEqual(saved.exercises.map(\.sets.count), Array(repeating: 5, count: 9))
        for exercise in saved.exercises {
            let completions = exercise.sets.compactMap(\.completedAt)
            XCTAssertEqual(completions, completions.sorted())
        }
        XCTAssertEqual(Workout.create(context: context).exercises, [])
        XCTAssertEqual(PlanExercise.create(context: context).sets, [])
    }

    func testCurrentWorkoutFetchRequest() throws {
        addFinishedWorkout(to: context)
        XCTAssertEqual(try context.fetch(Workout.currentWorkoutFetchRequest), [])
        let current = addCurrentWorkout(to: context)
        XCTAssertEqual(try context.fetch(Workout.currentWorkoutFetchRequest), [current])
        try context.save()
        XCTAssertEqual(try context.fetch(Workout.currentWorkoutFetchRequest), [current])
    }

    func testIsImported() {
        let workout = Workout.create(context: context)
        XCTAssertFalse(workout.isImported)
        workout.importSource = "Another app"
        XCTAssertTrue(workout.isImported)
    }

    func testProgress() {
        let finished = addFinishedWorkout(to: context)
        XCTAssertTrue(finished.isCompleted)
        XCTAssertTrue(finished.hasCompletedSets)
        XCTAssertEqual(finished.numberOfCompletedSets, 45)
        XCTAssertEqual(finished.exercises[0].numberOfCompletedRepetitions, 40)

        let current = addCurrentWorkout(to: context)
        XCTAssertFalse(current.isCompleted)
        XCTAssertTrue(current.hasCompletedSets)
        XCTAssertEqual(current.numberOfCompletedSets, 12)
        XCTAssertEqual(current.exercises.map(\.isCompleted), [true, true, false, false, false, false])
        XCTAssertEqual(current.exercises.map(\.numberOfCompletedSets), [4, 4, 2, 2, 0, 0])
        XCTAssertEqual(current.exercises.map(\.numberOfCompletedRepetitions), [32, 32, 16, 16, 0, 0])
        XCTAssertEqual(
            current.totalCompletedWeight,
            current.exercises.reduce(0) { $0 + $1.totalCompletedWeight }
        )

        let empty = Workout.create(context: context)
        XCTAssertTrue(empty.isCompleted)
        XCTAssertFalse(empty.hasCompletedSets)
        XCTAssertEqual(empty.totalCompletedWeight, 0)
    }

    func testSessionEffort() {
        let workout = Workout.create(context: context)
        XCTAssertNil(workout.sessionEffortValue)
        for (written, stored) in [(7.5, 7.5), (0, 1), (-3, 1), (12, 10), (1, 1), (10, 10)] {
            workout.sessionEffortValue = written
            XCTAssertEqual(workout.sessionEffort, stored)
            XCTAssertEqual(workout.sessionEffortValue, stored)
        }
        workout.sessionEffortValue = nil
        XCTAssertEqual(workout.sessionEffort, 0)
        workout.sessionEffort = 11
        XCTAssertNil(workout.sessionEffortValue)
        workout.sessionEffort = 0.5
        XCTAssertNil(workout.sessionEffortValue)
    }

    func testTimes() {
        let workout = Workout.create(context: context)
        let before = Date()
        XCTAssertNil(workout.duration)
        XCTAssertGreaterThanOrEqual(workout.safeStart, before)
        XCTAssertGreaterThanOrEqual(workout.safeEnd, before)
        XCTAssertEqual(workout.safeDuration, 0)

        let past = Date(timeIntervalSinceReferenceDate: 1000)
        workout.end = past
        XCTAssertEqual(workout.safeStart, past)
        XCTAssertEqual(workout.safeDuration, 0)
        workout.end = .distantFuture
        XCTAssertLessThanOrEqual(workout.safeStart, Date())

        workout.end = nil
        workout.start = past
        XCTAssertNil(workout.duration)
        XCTAssertGreaterThanOrEqual(workout.safeEnd, before)
        workout.start = .distantFuture
        XCTAssertEqual(workout.safeEnd, .distantFuture)

        workout.safeStart = past
        workout.safeEnd = past + 90
        XCTAssertEqual(workout.start, past)
        XCTAssertEqual(workout.end, past + 90)
        XCTAssertEqual(workout.duration, 90)
        XCTAssertEqual(workout.safeDuration, 90)
        workout.safeStart = past + 90
        XCTAssertEqual(workout.duration, 0)
    }

    func testMuscleGroups() throws {
        let groups = Dictionary(grouping: exercises, by: \.muscleGroup)
            .sorted { $0.key < $1.key }
            .compactMap(\.value.first)
        XCTAssertGreaterThanOrEqual(groups.count, 3)
        let (first, second, third) = (groups[0], groups[1], groups[2])
        let workout = Workout.create(context: context)
        XCTAssertEqual(workout.muscleGroups(in: exercises), [])

        let firstExercise = addExercise(first, to: workout, context: context)
        addSet(to: firstExercise, context: context)
        addSet(to: firstExercise, context: context)
        addExercise(second, to: workout, context: context)
        addSet(to: addExercise(third, to: workout, context: context), context: context)
        // One without sets counts like one set, and the later one of two equals comes first.
        XCTAssertEqual(
            workout.muscleGroups(in: exercises),
            [first.muscleGroup, third.muscleGroup, second.muscleGroup]
        )

        addExercise(second, to: workout, context: context)
        XCTAssertEqual(
            workout.muscleGroups(in: exercises),
            [second.muscleGroup, first.muscleGroup, third.muscleGroup]
        )
        XCTAssertEqual(workout.muscleGroups(in: [third]), [third.muscleGroup])
    }

    func testDisplayTitle() {
        let workout = Workout.create(context: context)
        XCTAssertEqual(workout.displayTitle(in: []), "Workout")
        let plan = TrainingPlan.create(context: context)
        workout.plan = plan
        XCTAssertEqual(workout.optionalDisplayTitle(in: []), "Workout")
        plan.title = "Upper Body"
        XCTAssertEqual(workout.displayTitle(in: []), "Upper Body")
        workout.title = "Morning"
        XCTAssertEqual(workout.optionalDisplayTitle(in: []), "Morning")
        workout.title = ""
        XCTAssertEqual(workout.displayTitle(in: []), "Upper Body")
    }

    func testSummaryText() {
        let workout = Workout.create(context: context)
        func summary() -> String? {
            workout.summaryText(
                in: Array(exercises.prefix(2)),
                dateAndTime: { "Date \(Int($0.timeIntervalSinceReferenceDate))" },
                weight: { _ in "much" },
                set: { $0.title { "\(Int($0)) kg" } }
            )
        }
        XCTAssertNil(summary())

        workout.start = Date(timeIntervalSinceReferenceDate: 5)
        XCTAssertEqual(summary(), "Date 5\nTotal weight: much")

        let known = addExercise(exercises[0], to: workout, context: context)
        addSet(to: known, context: context).isCompleted = true
        addSet(to: known, context: context)
        let untouched = addExercise(exercises[1], to: workout, context: context)
        addSet(to: untouched, context: context)
        addExercise(exercises[2], to: workout, context: context)
        workout.end = workout.start! + 72 * 60 + 59

        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        let duration = formatter.string(from: 72 * 60)!
        XCTAssertEqual(summary(), """
        Date 5
        Duration: \(duration)
        Total weight: much

        \(exercises[0].title)
        60 kg × 8

        Unknown Exercise
        """)
    }

    func testRemoveUntouchedExercises() throws {
        let workout = addCurrentWorkout(to: context)
        let withoutSets = addExercise(exercises[6], to: workout, context: context)
        let superset = UUID()
        workout.exercises[3].supersetUuid = superset
        workout.exercises[4].supersetUuid = superset
        let kept = Array(workout.exercises[..<4]) + [withoutSets]
        let removed = Array(workout.exercises[4..<6])

        workout.removeUntouchedExercises()
        XCTAssertEqual(workout.exercises, kept)
        XCTAssertEqual(removed.map(\.workout), [nil, nil])
        XCTAssertNil(kept[3].supersetUuid)

        try context.save()
        XCTAssertEqual(try context.count(for: NSFetchRequest<WorkoutExercise>(entityName: "WorkoutExercise")), 5)
        XCTAssertEqual(try context.count(for: NSFetchRequest<WorkoutSet>(entityName: "WorkoutSet")), 16)
    }

    func testRemoveUncompletedSets() throws {
        let workout = addCurrentWorkout(to: context)
        try context.save()
        let removed = workout.exercises[2].sets.filter { !$0.isCompleted }
        workout.removeUncompletedSets()
        XCTAssertEqual(workout.exercises.map(\.sets.count), [4, 4, 2, 2, 0, 0])
        XCTAssertTrue(workout.isCompleted)
        XCTAssertEqual(removed.map(\.workoutExercise), [nil, nil])

        workout.isCurrentWorkout = false
        workout.end = workout.safeStart + 60
        try context.save()
        XCTAssertEqual(try context.count(for: NSFetchRequest<WorkoutSet>(entityName: "WorkoutSet")), 12)
    }

    func testRemovingWorksWithoutAContext() {
        func make<Object: NSManagedObject>(_ entity: String) -> Object {
            Object(entity: WorkoutStore.model.entitiesByName[entity]!, insertInto: nil)
        }
        let workout: Workout = make("Workout")
        let touched: WorkoutExercise = make("WorkoutExercise")
        let untouched: WorkoutExercise = make("WorkoutExercise")
        let sets: [WorkoutSet] = (0..<3).map { _ in make("WorkoutSet") }
        sets[0].isCompleted = true
        touched.workoutSets = [sets[0], sets[1]]
        untouched.workoutSets = [sets[2]]
        workout.workoutExercises = [touched, untouched]
        touched.workout = workout
        untouched.workout = workout
        sets[1].workoutExercise = touched

        workout.removeUntouchedExercises()
        XCTAssertEqual(workout.exercises, [touched])
        XCTAssertNil(untouched.workout)
        workout.removeUncompletedSets()
        XCTAssertEqual(touched.sets, [sets[0]])
        XCTAssertNil(sets[1].workoutExercise)
    }

    // MARK: Exercises and sets of a workout

    func testHistory() throws {
        let workouts = (0..<4).map { number in
            let workout = Workout.create(context: context)
            workout.start = Date(timeIntervalSinceReferenceDate: Double(number) * 1000)
            workout.end = workout.start! + 10
            addExercise(exercises[0], to: workout, context: context)
            addExercise(exercises[1], to: workout, context: context)
            return workout
        }
        workouts[3].isCurrentWorkout = true
        let lost = addExercise(exercises[0], to: workouts[0], context: context)
        lost.exerciseUuid = nil

        func history(from: Date? = nil, until: Date? = nil) throws -> [Workout?] {
            try context.fetch(WorkoutExercise.historyFetchRequest(of: exercises[0].uuid, from: from, until: until))
                .map(\.workout)
        }
        for isSaved in [false, true] {
            if isSaved { try context.save() }
            XCTAssertEqual(try history(), [workouts[2], workouts[1], workouts[0]])
            XCTAssertEqual(try history(from: workouts[1].start), [workouts[2], workouts[1]])
            XCTAssertEqual(try history(until: workouts[1].start), [workouts[0]])
            XCTAssertEqual(try history(from: workouts[1].start, until: workouts[2].start), [workouts[1]])
            XCTAssertEqual(try context.fetch(WorkoutExercise.historyFetchRequest(of: nil)), [])
            XCTAssertEqual(
                try context.fetch(workouts[2].exercises[0].historyFetchRequest).map(\.workout),
                [workouts[1], workouts[0]]
            )
            XCTAssertEqual(try context.fetch(workouts[3].exercises[0].historyFetchRequest).count, 3)
        }
    }

    func testExerciseLookup() {
        let exercise = WorkoutExercise.create(context: context)
        XCTAssertNil(exercise.exercise(in: exercises))
        exercise.exerciseUuid = exercises[3].uuid
        XCTAssertEqual(exercise.exercise(in: exercises)?.uuid, exercises[3].uuid)
        XCTAssertNil(exercise.exercise(in: []))
    }

    func testRestTimerDuration() {
        let exercise = WorkoutExercise.create(context: context)
        let planExercise = PlanExercise.create(context: context)
        XCTAssertNil(exercise.restTimerDurationValue)
        XCTAssertNil(planExercise.restTimerDurationValue)
        for (written, read) in [(90, 90), (0, nil), (-5, nil), (nil, nil)] as [(Double?, Double?)] {
            exercise.restTimerDurationValue = written
            planExercise.restTimerDurationValue = written
            XCTAssertEqual(exercise.restTimerDurationValue, read)
            XCTAssertEqual(exercise.restTimerDuration, read ?? 0)
            XCTAssertEqual(planExercise.restTimerDurationValue, read)
            XCTAssertEqual(planExercise.restTimerDuration, read ?? 0)
        }
    }

    func testSetValues() {
        let set = WorkoutSet.create(context: context)
        XCTAssertEqual(set.weightValue, 0)
        XCTAssertEqual(set.repetitionsValue, 0)
        XCTAssertNil(set.minTargetRepetitionsValue)
        XCTAssertNil(set.maxTargetRepetitionsValue)
        XCTAssertNil(set.tagValue)
        XCTAssertNil(set.rpeValue)
        XCTAssertNil(set.durationValue)
        XCTAssertNil(set.distanceValue)
        XCTAssertNil(set.weight)
        XCTAssertNil(set.repetitions)

        set.weightValue = 82.5
        set.repetitionsValue = WorkoutSet.maximumRepetitions
        set.minTargetRepetitionsValue = 0
        set.maxTargetRepetitionsValue = 12
        XCTAssertEqual(set.weight, 82.5)
        XCTAssertEqual(set.repetitions, 9999)
        XCTAssertEqual(set.minTargetRepetitionsValue, 0)
        XCTAssertEqual(set.maxTargetRepetitions, 12)
        set.maxTargetRepetitionsValue = nil
        XCTAssertNil(set.maxTargetRepetitions)

        set.tagValue = .failure
        XCTAssertEqual(set.tag, "failure")
        set.tag = "something"
        XCTAssertNil(set.tagValue)

        for (written, stored) in [(8.5, 8.5), (8.3, 0), (4, 0), (10, 10), (nil, 0)] as [(Double?, Double)] {
            set.rpeValue = written
            XCTAssertEqual(set.rpe, stored)
        }
        set.rpe = 3
        XCTAssertNil(set.rpeValue)

        set.durationValue = 45
        set.distanceValue = 1500
        XCTAssertEqual(set.duration, 45)
        XCTAssertEqual(set.distanceValue, 1500)
        set.durationValue = -1
        set.distanceValue = nil
        XCTAssertEqual(set.duration, 0)
        XCTAssertNil(set.durationValue)
        XCTAssertEqual(set.distance, 0)
    }

    func testOneRepMaxAndTitle() throws {
        let set = WorkoutSet.create(context: context)
        set.weightValue = 60
        XCTAssertNil(set.estimatedOneRepMax())
        set.repetitionsValue = 1
        XCTAssertEqual(set.estimatedOneRepMax(), 60)
        set.repetitionsValue = 15
        XCTAssertEqual(try XCTUnwrap(set.estimatedOneRepMax()), 90, accuracy: 0.0001)
        XCTAssertEqual(set.title { "\(Int($0)) kg" }, "60 kg × 15")
    }

    // MARK: Plans

    func testNewPlansComeLast() throws {
        XCTAssertEqual(TrainingPlan.create(context: context).position, 0)
        XCTAssertEqual(TrainingPlan.create(context: context).position, 1)
        try context.save()
        let highest = TrainingPlan.create(context: context)
        highest.position = 7
        XCTAssertEqual(TrainingPlan.create(context: context).position, 8)
    }

    func testPlanListOrder() throws {
        let titles = ["b", nil, "a", "c"]
        let plans = titles.map { title in
            let plan = TrainingPlan.create(context: context)
            plan.title = title
            plan.position = 1
            return plan
        }
        plans[3].position = 0
        try context.save()
        XCTAssertEqual(
            try context.fetch(TrainingPlan.listFetchRequest),
            [plans[3], plans[1], plans[2], plans[0]]
        )
    }

    func testPlanTitles() {
        let plan = TrainingPlan.create(context: context)
        XCTAssertEqual(plan.displayTitle, "Workout")
        XCTAssertEqual(plan.subtitle(in: exercises), "No exercises")
        plan.title = "Legs"
        XCTAssertEqual(plan.displayTitle, "Legs")
        for exercise in exercises[..<3] {
            let planExercise = PlanExercise.create(context: context)
            planExercise.exerciseUuid = exercise.uuid
            planExercise.plan = plan
        }
        XCTAssertEqual(
            plan.subtitle(in: [exercises[2], exercises[0]]),
            "\(exercises[0].title), \(exercises[2].title)"
        )
        XCTAssertEqual(plan.subtitle(in: []), "No exercises")
    }

    /// Three exercises, the first two a superset, with two sets each.
    private func addPlan(title: String?) -> TrainingPlan {
        let plan = TrainingPlan.create(context: context)
        plan.title = title
        plan.comment = "Slowly"
        let superset = UUID()
        for (position, exercise) in exercises[..<3].enumerated() {
            let planExercise = PlanExercise.create(context: context)
            planExercise.exerciseUuid = exercise.uuid
            planExercise.comment = "Exercise \(position)"
            planExercise.restTimerDuration = 30 * Double(position)
            planExercise.supersetUuid = position < 2 ? superset : nil
            planExercise.plan = plan
            for number in 0..<2 {
                let set = PlanSet.create(context: context)
                set.minRepetitionsValue = 8
                set.maxRepetitionsValue = number == 0 ? 12 : nil
                set.weight = number == 0 ? 40 : 0
                set.duration = number == 0 ? 0 : 60
                set.tag = number == 0 ? "warmUp" : nil
                set.comment = "Set \(number)"
                set.planExercise = planExercise
            }
        }
        return plan
    }

    func testDuplicatingAPlan() throws {
        let plans = [addPlan(title: "First"), addPlan(title: nil), addPlan(title: "Last")]
        plans.forEach { $0.position = 3 }
        try context.save()
        let list = try context.fetch(TrainingPlan.listFetchRequest)
        let original = try XCTUnwrap(list.first { $0.title == "First" })
        let place = try XCTUnwrap(list.firstIndex(of: original))

        let copy = original.duplicate(context: context)
        XCTAssertEqual(copy.title, "First Copy")
        var expected = list
        expected.insert(copy, at: place + 1)
        XCTAssertEqual(try context.fetch(TrainingPlan.listFetchRequest), expected)
        try context.save()
        XCTAssertEqual(try context.fetch(TrainingPlan.listFetchRequest), expected)

        let (old, new) = (PlanRecord(original), PlanRecord(copy))
        func identifiers(_ plan: PlanRecord) -> [UUID] {
            [plan.uuid] + plan.exercises.flatMap { [$0.uuid] + $0.sets.map(\.uuid) }
        }
        XCTAssertEqual(identifiers(new).count, 10)
        XCTAssertEqual(Set(identifiers(old) + identifiers(new)).count, 20)
        XCTAssertNotNil(new.exercises[0].supersetUuid)
        XCTAssertEqual(new.exercises[0].supersetUuid, new.exercises[1].supersetUuid)
        XCTAssertNotEqual(new.exercises[0].supersetUuid, old.exercises[0].supersetUuid)
        XCTAssertNil(new.exercises[2].supersetUuid)

        var expectedRecord = old
        expectedRecord.uuid = new.uuid
        expectedRecord.title = "First Copy"
        for (position, exercise) in new.exercises.enumerated() {
            expectedRecord.exercises[position].uuid = exercise.uuid
            expectedRecord.exercises[position].supersetUuid = exercise.supersetUuid
            for (number, set) in exercise.sets.enumerated() {
                expectedRecord.exercises[position].sets[number].uuid = set.uuid
            }
        }
        XCTAssertEqual(new, expectedRecord)

        let untitled = try XCTUnwrap(plans.first { $0.title == nil })
        XCTAssertEqual(untitled.duplicate(context: context).title, "Workout Copy")
    }

    func testStartingAWorkoutFromAPlan() throws {
        let plan = addPlan(title: nil)
        let workout = plan.createWorkout(context: context)
        XCTAssertEqual(workout.title, "Workout")
        XCTAssertEqual(workout.comment, "Slowly")
        XCTAssertEqual(workout.plan, plan)
        XCTAssertNil(workout.start)
        XCTAssertFalse(workout.isCurrentWorkout)
        XCTAssertEqual(workout.exercises.map(\.exerciseUuid), exercises[..<3].map(\.uuid))
        XCTAssertEqual(workout.exercises.map(\.comment), ["Exercise 0", "Exercise 1", "Exercise 2"])
        XCTAssertEqual(workout.exercises.map(\.restTimerDuration), [0, 30, 60])
        XCTAssertNotNil(workout.exercises[0].supersetUuid)
        XCTAssertEqual(workout.exercises[0].supersetUuid, workout.exercises[1].supersetUuid)
        XCTAssertNil(workout.exercises[2].supersetUuid)
        for exercise in workout.exercises {
            XCTAssertEqual(exercise.sets.map(\.isCompleted), [false, false])
            XCTAssertEqual(exercise.sets.map(\.repetitions), [nil, nil])
            XCTAssertEqual(exercise.sets.map(\.minTargetRepetitionsValue), [8, 8])
            XCTAssertEqual(exercise.sets.map(\.maxTargetRepetitionsValue), [12, nil])
            XCTAssertEqual(exercise.sets.map(\.weight), [40, 0])
            XCTAssertEqual(exercise.sets.map(\.durationValue), [nil, 60])
            XCTAssertEqual(exercise.sets.map(\.tagValue), [.warmUp, nil])
            XCTAssertEqual(exercise.sets.map(\.comment), ["Set 0", "Set 1"])
        }

        workout.start = Date()
        workout.isCurrentWorkout = true
        try context.save()
        context.delete(plan)
        try context.save()
        XCTAssertFalse(workout.isDeleted)
        XCTAssertNil(workout.plan)
        XCTAssertEqual(try context.count(for: NSFetchRequest<PlanSet>(entityName: "PlanSet")), 0)
    }

    func testPlansWorkInAChildContext() throws {
        let plan = addPlan(title: "Unsaved")
        let later = TrainingPlan.create(context: context)
        let child = NSManagedObjectContext(.mainQueue)
        child.parent = context

        let workout = plan.createWorkout(context: child)
        XCTAssertEqual(workout.plan?.managedObjectContext, child)
        XCTAssertEqual(workout.plan?.objectID, plan.objectID)
        workout.start = Date()
        workout.isCurrentWorkout = true
        _ = plan.duplicate(context: child)
        try child.save()
        XCTAssertEqual(plan.workouts?.count, 1)
        let list = try context.fetch(TrainingPlan.listFetchRequest)
        XCTAssertEqual(list.map(\.title), ["Unsaved", "Unsaved Copy", nil])
        XCTAssertEqual(list.last, later)
        try context.save()
    }

    func testPlanExerciseSubtitle() {
        func subtitle(_ targets: [(Int16?, Int16?)]) -> String {
            let exercise = PlanExercise.create(context: context)
            for (minimum, maximum) in targets {
                let set = PlanSet.create(context: context)
                set.minRepetitionsValue = minimum
                set.maxRepetitionsValue = maximum
                set.planExercise = exercise
            }
            return exercise.subtitle
        }
        XCTAssertEqual(subtitle([(8, 12), (8, 12), (8, 12)]), "3 sets of 8–12 reps")
        XCTAssertEqual(subtitle([(8, 8), (8, 8), (8, 8)]), "3 sets of 8 reps")
        XCTAssertEqual(subtitle([(8, nil), (8, nil), (8, nil)]), "3 sets of at least 8 reps")
        XCTAssertEqual(subtitle([(nil, 12), (nil, 12), (nil, 12)]), "3 sets of up to 12 reps")
        XCTAssertEqual(subtitle([(8, 12), (8, 12), (8, 10)]), "3 sets")
        XCTAssertEqual(subtitle([(nil, nil), (nil, nil), (nil, nil)]), "3 sets")
        XCTAssertEqual(subtitle([(8, 12)]), "1 set of 8–12 reps")
        XCTAssertEqual(subtitle([(nil, nil)]), "1 set")
        XCTAssertEqual(subtitle([(1, 1), (1, 1)]), "2 sets of 1 rep")
        XCTAssertEqual(subtitle([]), "0 sets")
    }

    func testPlanSetValues() {
        let set = PlanSet.create(context: context)
        XCTAssertNil(set.tagValue)
        XCTAssertNil(set.weightValue)
        XCTAssertNil(set.durationValue)
        set.tagValue = .dropSet
        XCTAssertEqual(set.tag, "dropSet")
        set.tagValue = .failure
        XCTAssertEqual(set.tagValue, .dropSet)
        set.tag = "failure"
        XCTAssertNil(set.tagValue)
        set.tagValue = nil
        XCTAssertNil(set.tag)
        set.weightValue = 50
        set.durationValue = 30
        XCTAssertEqual(set.weight, 50)
        XCTAssertEqual(set.duration, 30)
        set.weightValue = -1
        set.durationValue = nil
        XCTAssertEqual(set.weight, 0)
        XCTAssertNil(set.durationValue)
    }

    // MARK: Checks when saving

    private func assertSaveFails(
        _ expected: WorkoutValidationError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try context.save(), file: file, line: line) { error in
            XCTAssertEqual(error as? WorkoutValidationError, expected, file: file, line: line)
            XCTAssertNotNil((error as? WorkoutValidationError)?.errorDescription, file: file, line: line)
        }
        context.rollback()
    }

    func testWorkoutTimesAreChecked() throws {
        let workout = addFinishedWorkout(to: context)
        try context.save()
        workout.start = nil
        assertSaveFails(.workoutWithoutStart)
        workout.end = nil
        assertSaveFails(.finishedWorkoutWithoutEnd)
        workout.end = workout.start! - 1
        assertSaveFails(.workoutEndsBeforeStart)
        workout.end = workout.start
        try context.save()

        let new = Workout.create(context: context)
        new.start = Date()
        assertSaveFails(.finishedWorkoutWithoutEnd)
        let current = Workout.create(context: context)
        current.isCurrentWorkout = true
        assertSaveFails(.workoutWithoutStart)
        addCurrentWorkout(to: context)
        try context.save()
    }

    func testFinishedWorkoutsHaveNoUncompletedSets() throws {
        let workout = addFinishedWorkout(to: context)
        workout.exercises[0].sets[0].isCompleted = false
        XCTAssertThrowsError(try context.save())
        workout.exercises[0].sets[0].isCompleted = true
        try context.save()

        workout.exercises[8].sets[4].isCompleted = false
        assertSaveFails(.uncompletedSetInFinishedWorkout)
        addSet(to: workout.exercises[0], context: context)
        assertSaveFails(.uncompletedSetInFinishedWorkout)

        let current = addCurrentWorkout(to: context)
        try context.save()
        current.isCurrentWorkout = false
        current.end = current.safeStart + 60
        assertSaveFails(.uncompletedSetInFinishedWorkout)
        current.exercises[5].workout = workout
        assertSaveFails(.uncompletedSetInFinishedWorkout)
    }

    func testOnlyOneWorkoutIsCurrent() throws {
        let finished = addFinishedWorkout(to: context)
        let first = addCurrentWorkout(to: context)
        try context.save()

        addCurrentWorkout(to: context)
        assertSaveFails(.severalCurrentWorkouts)
        finished.isCurrentWorkout = true
        assertSaveFails(.severalCurrentWorkouts)

        first.removeUncompletedSets()
        first.isCurrentWorkout = false
        first.end = first.safeStart + 60
        let second = addCurrentWorkout(to: context)
        try context.save()
        context.delete(second)
        addCurrentWorkout(to: context)
        try context.save()
    }

    func testEveryPartNeedsItsParent() throws {
        WorkoutExercise.create(context: context).exerciseUuid = exercises[0].uuid
        assertSaveFails(.exerciseWithoutWorkout)
        _ = WorkoutSet.create(context: context)
        assertSaveFails(.setWithoutExercise)
        _ = PlanExercise.create(context: context)
        assertSaveFails(.planExerciseWithoutPlan)
        _ = PlanSet.create(context: context)
        assertSaveFails(.planSetWithoutExercise)

        let workout = addFinishedWorkout(to: context)
        try context.save()
        workout.exercises[0].workout = nil
        assertSaveFails(.exerciseWithoutWorkout)
        workout.exercises[0].sets[0].workoutExercise = nil
        assertSaveFails(.setWithoutExercise)

        context.delete(workout)
        try context.save()
        XCTAssertEqual(try context.count(for: NSFetchRequest<WorkoutSet>(entityName: "WorkoutSet")), 0)
    }

    func testNegativeNumbersAreRefused() throws {
        let workout = addFinishedWorkout(to: context)
        try context.save()
        workout.exercises[0].sets[0].repetitions = -1
        XCTAssertThrowsError(try context.save())
        context.rollback()
        workout.exercises[0].sets[0].duration = -1
        XCTAssertThrowsError(try context.save())
    }
}
