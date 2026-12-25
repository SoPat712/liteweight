// Routines shared from Hevy: the link, the answer, and the saved workout they become.

import CoreData
import WorkoutDataKit
import XCTest
@testable import liteweight

final class HevyRoutineTests: XCTestCase {
    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private var folder: URL!
    private var defaults: UserDefaults!
    private var store: ExerciseStore!
    private let suite = "HevyRoutineTests"

    override func setUpWithError() throws {
        try super.setUpWithError()
        container = makeTestContainer()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        store = ExerciseStore(
            customExercisesURL: folder.appendingPathComponent("custom_exercises.json"), userDefaults: defaults
        )
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: folder)
        container = nil
        store = nil
        try super.tearDownWithError()
    }

    // MARK: Links

    func testFindsTheRoutineInWhatWasPasted() throws {
        for text in [
            "https://hevy.com/routine/Ab3dE5fG7h9",
            "http://www.hevy.com/routine/Ab3dE5fG7h9?utm_source=share#top",
            "hevy.com/routine/Ab3dE5fG7h9",
            "HTTPS://HEVY.COM/routine/Ab3dE5fG7h9/",
            "https://link.hevy.com/routine/Ab3dE5fG7h9",
            "  Try my push day: https://hevy.com/routine/Ab3dE5fG7h9 💪\n",
            "(https://hevy.com/routine/Ab3dE5fG7h9)",
        ] {
            XCTAssertEqual(try HevyRoutineLink(text).routineID, "Ab3dE5fG7h9", text)
        }
    }

    func testSaysWhatIsWrongWithOtherLinks() {
        for (text, problem) in [
            ("", HevyRoutineError.notALink),
            ("Ab3dE5fG7h9", .notALink),
            ("https://hevy.com", .notALink),
            ("https://hevy.com/routine/abc", .notALink),
            ("https://hevy.com/user/somebody", .notALink),
            ("https://nothevy.com/routine/Ab3dE5fG7h9", .notALink),
            ("https://hevy.com.example.com/routine/Ab3dE5fG7h9", .notALink),
            ("https://example.com/routine/Ab3dE5fG7h9", .notALink),
            ("https://hevy.com/folder/Ab3dE5fG7h9", .folder),
            ("https://hevy.com/workout/Ab3dE5fG7h9", .finishedWorkout),
        ] {
            XCTAssertThrowsError(try HevyRoutineLink(text), text) {
                XCTAssertEqual($0 as? HevyRoutineError, problem, text)
            }
        }
    }

    // MARK: Answers

    /// Made up, in the format of a real answer.
    private let answer = Data("""
    {"routine": {"id": "1", "title": " Example Day ", "username": "somebody", "profile_pic": "https://example.com/a.jpg",
      "notes": "Twice a week", "short_id": "Ab3dE5fG7h9", "exercises": [
      {"title": "Bench Press (Barbell)", "exercise_type": "weight_reps", "muscle_group": "chest",
       "other_muscles": ["triceps", "shoulders"], "equipment_category": "barbell", "notes": "Pause at the chest",
       "rest_seconds": 120, "superset_id": null, "sets": [
         {"index": 1, "indicator": "normal", "weight_kg": 71.5, "reps": 5, "duration_seconds": null, "rpe": null},
         {"index": 0, "indicator": "warmup", "weight_kg": 31.5, "reps": 10},
         {"index": 2, "indicator": "dropset", "weight_kg": 51.5, "reps": null, "rep_range": {"start": 8, "end": 12}},
         {"index": 3, "indicator": "failure", "weight_kg": 51.5, "reps": null}]},
      {"title": "Example Pulley Twist", "exercise_type": "weight_reps", "muscle_group": "abdominals",
       "other_muscles": ["lats", "abdominals", "something_new"], "notes": "", "rest_seconds": 0, "superset_id": 0,
       "sets": [{"index": 0, "indicator": "normal", "weight_kg": 21.5, "reps": 15}]},
      {"title": "Example Sled Walk", "exercise_type": "distance_duration", "muscle_group": "full_body",
       "other_muscles": [], "rest_seconds": null, "superset_id": 0,
       "sets": [{"index": 0, "indicator": "normal", "weight_kg": null, "reps": null,
                 "distance_meters": 400, "duration_seconds": 180}]},
      {"title": "Plank", "exercise_type": "duration", "muscle_group": "abdominals", "other_muscles": [],
       "rest_seconds": 60, "superset_id": 7, "sets": [{"index": 0, "indicator": "normal", "duration_seconds": 45}]}
    ]}}
    """.utf8)

    func testReadsWhatIsPlanned() throws {
        let routine = try HevySharedRoutine(answer: answer)
        XCTAssertEqual(routine.title, "Example Day")
        XCTAssertEqual(routine.note, "Twice a week")
        XCTAssertEqual(routine.exercises.map(\.title), [
            "Bench Press (Barbell)", "Example Pulley Twist", "Example Sled Walk", "Plank",
        ])

        let bench = routine.exercises[0]
        XCTAssertEqual(bench.trackingType, .weightReps)
        XCTAssertEqual(bench.primaryMuscles, ["pectorals"])
        XCTAssertEqual(bench.secondaryMuscles, ["triceps", "delts"])
        XCTAssertEqual(bench.note, "Pause at the chest")
        XCTAssertEqual(bench.rest, 120)
        XCTAssertEqual(bench.sets, [
            .init(tag: .warmUp, minRepetitions: 10, maxRepetitions: 10),
            .init(minRepetitions: 5, maxRepetitions: 5),
            .init(tag: .dropSet, minRepetitions: 8, maxRepetitions: 12),
            .init(),
        ], "In Hevy's order. A failure set can't be planned")

        let twist = routine.exercises[1]
        XCTAssertEqual(twist.secondaryMuscles, ["lats"], "Neither the main muscle again nor an unknown one")
        XCTAssertNil(twist.note)
        XCTAssertNil(twist.rest)
        XCTAssertNotNil(twist.superset)
        XCTAssertEqual(twist.superset, routine.exercises[2].superset)

        XCTAssertEqual(routine.exercises[2].sets, [.init(duration: 180, distance: 400)])
        XCTAssertNil(routine.exercises[3].superset, "One exercise isn't a superset")
    }

    func testEveryMuscleNameIsOneThatTheListsKnow() throws {
        let hevy = [
            "abdominals", "abductors", "adductors", "biceps", "calves", "cardio", "chest", "forearms", "glutes",
            "hamstrings", "lats", "lower_back", "quadriceps", "shoulders", "traps", "triceps", "upper_back",
        ]
        for muscle in hevy {
            let routine = try HevySharedRoutine(answer: Data("""
            {"routine": {"title": "A", "exercises": [{"title": "B", "muscle_group": "\(muscle)", "sets": []}]}}
            """.utf8))
            let name = try XCTUnwrap(routine.exercises[0].primaryMuscles.first, muscle)
            XCTAssertNotNil(Exercise.muscleGroup(for: name), muscle)
        }
    }

    func testRefusesAnswersWithoutARoutine() {
        for (text, problem) in [
            ("", HevyRoutineError.unreadable),
            ("<html></html>", .unreadable),
            (#"{"error": "x"}"#, .unreadable),
            (#"{"routine": {"title": "A", "exercises": []}}"#, .noExercises),
        ] {
            XCTAssertThrowsError(try HevySharedRoutine(answer: Data(text.utf8)), text) {
                XCTAssertEqual($0 as? HevyRoutineError, problem, text)
            }
        }
    }

    // MARK: Loading

    func testAsksOnlyForTheRoutine() async throws {
        var requests: [URLRequest] = []
        let answer = answer
        let loader = HevyRoutineLoader(key: "example-key") { request in
            requests.append(request)
            return (answer, try XCTUnwrap(Self.response(200)))
        }
        let routine = try await loader.routine(for: HevyRoutineLink("https://hevy.com/routine/Ab3dE5fG7h9?from=me"))
        XCTAssertEqual(routine.title, "Example Day")
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.url?.path, "/routine_with_short_id/Ab3dE5fG7h9")
        XCTAssertNil(requests.first?.url?.query)
        XCTAssertNil(requests.first?.httpBody)
        XCTAssertEqual(requests.first?.allHTTPHeaderFields, ["x-api-key": "example-key", "Accept": "application/json"])
    }

    func testSaysWhyARoutineDoesNotLoad() async throws {
        let link = try HevyRoutineLink("https://hevy.com/routine/Ab3dE5fG7h9")
        for (status, problem) in [
            (404, HevyRoutineError.notFound), (401, .unreadable), (403, .unreadable), (429, .noAnswer), (503, .noAnswer),
        ] {
            let loader = HevyRoutineLoader(key: "example-key") { _ in (Data(), try XCTUnwrap(Self.response(status))) }
            do {
                _ = try await loader.routine(for: link)
                XCTFail("\(status) has to fail")
            } catch {
                XCTAssertEqual(error as? HevyRoutineError, problem, "\(status)")
            }
        }
        for (code, problem) in [
            (URLError.notConnectedToInternet, HevyRoutineError.offline), (.timedOut, .noAnswer), (.cannotFindHost, .noAnswer),
        ] {
            let loader = HevyRoutineLoader(key: "example-key") { _ in throw URLError(code) }
            do {
                _ = try await loader.routine(for: link)
                XCTFail("\(code) has to fail")
            } catch {
                XCTAssertEqual(error as? HevyRoutineError, problem, "\(code)")
            }
        }
    }

    private static func response(_ status: Int) -> URLResponse? {
        URL(string: "https://example.com").flatMap {
            HTTPURLResponse(url: $0, statusCode: status, httpVersion: nil, headerFields: nil)
        }
    }

    // MARK: Saving

    private func makeImport() throws -> HevyRoutineImport {
        try HevyRoutineImport(
            HevySharedRoutine(answer: answer), exerciseStore: store, context: context, defaults: defaults
        )
    }

    /// A finished workout. Its warm-up has twice the weight, so it would show if it counted.
    private func logBench(_ weights: [Double], daysAgo: Double, exercise: Exercise) {
        let workout = Workout.create(context: context)
        workout.start = Date(timeIntervalSinceReferenceDate: 780_000_000 - daysAgo * 86_400)
        workout.end = workout.start
        let entry = WorkoutExercise.create(context: context)
        entry.exerciseUuid = exercise.uuid
        workout.addToWorkoutExercises(entry)
        for (index, weight) in ([(weights.max() ?? 0) * 2] + weights).enumerated() {
            let set = WorkoutSet.create(context: context)
            set.weightValue = weight
            set.repetitionsValue = 5
            set.tagValue = index == 0 ? .warmUp : nil
            set.isCompleted = true
            entry.addToWorkoutSets(set)
        }
    }

    func testAsksForWeightsAndKnowsTheLastOnes() throws {
        var routine = try makeImport()
        XCTAssertEqual(routine.numberOfSets, 7)
        XCTAssertEqual(routine.items.map(\.asksForWeight), [true, true, false, false])
        XCTAssertEqual(routine.items.map(\.lastWeight), [nil, nil, nil, nil], "Never the weights of the other person")
        XCTAssertEqual(routine.items.map { $0.exercise == nil }, [false, true, true, false])

        let bench = try XCTUnwrap(routine.items[0].exercise)
        logBench([90], daysAgo: 9, exercise: bench)
        logBench([70, 72.5, 60], daysAgo: 2, exercise: bench)
        try context.save()
        routine = try makeImport()
        XCTAssertEqual(routine.items[0].lastWeight, 72.5)
        XCTAssertNil(routine.items[0].weight)
        XCTAssertEqual(routine.items.map(\.isFirstTime), [false, true, true, true])
    }

    func testAnExerciseDoneWithoutWeightIsNotNew() throws {
        let bench = try XCTUnwrap(makeImport().items[0].exercise)
        logBench([0], daysAgo: 1, exercise: bench)
        try context.save()
        let item = try makeImport().items[0]
        XCTAssertNil(item.lastWeight)
        XCTAssertFalse(item.isFirstTime)
    }

    func testReadsTypedWeights() throws {
        var item = try makeImport().items[0]
        item.enterWeight("80", unit: .metric)
        XCTAssertEqual(try XCTUnwrap(item.weight), 80, accuracy: 0.0001)
        item.enterWeight("225", unit: .imperial)
        XCTAssertEqual(try XCTUnwrap(item.weight), 102.058, accuracy: 0.001)
        item.enterWeight("1000000000000000", unit: .metric)
        XCTAssertEqual(item.weight, WorkoutSet.maximumWeight)
        for text in ["", "0", "-5", "abc"] {
            item.enterWeight(text, unit: .metric)
            XCTAssertNil(item.weight, text)
        }
    }

    func testDescribesThePlan() {
        func title(_ sets: [PlannedSet], rest: TimeInterval? = nil) -> String {
            sets.summary(rest: rest, unit: .metric)
        }
        func reps(_ low: Int16, _ high: Int16? = nil) -> PlannedSet {
            .init(minRepetitions: low, maxRepetitions: high ?? low)
        }
        let warmUp = PlannedSet(tag: .warmUp, minRepetitions: 10, maxRepetitions: 10)

        XCTAssertEqual(title([warmUp, reps(5), reps(5), reps(5)], rest: 180), "Warm-up + 3 × 5 · rest 3:00")
        XCTAssertEqual(title([warmUp, warmUp, reps(8, 12)]), "2 warm-ups + 1 × 8–12")
        XCTAssertEqual(title([reps(8), reps(10), reps(12)], rest: 90), "8, 10, 12 reps · rest 1:30")
        XCTAssertEqual(title([reps(8), reps(8), .init()]), "8, 8 reps + 1 set")
        XCTAssertEqual(title([.init(), .init(), .init()], rest: 60), "3 sets · rest 1:00")
        XCTAssertEqual(title([warmUp]), "Warm-up")
        XCTAssertEqual(title([], rest: 60), "rest 1:00")
        XCTAssertEqual(title([.init(minRepetitions: 5)]), "1 × 5+")
        XCTAssertEqual(title([.init(maxRepetitions: 5)]), "1 × up to 5")
        XCTAssertEqual(title([.init(duration: 1_200)]), "20:00")
        XCTAssertEqual(title([.init(duration: 45), .init(duration: 45)]), "2 × 0:45")
        XCTAssertEqual(title([.init(duration: 30), .init(duration: 45)]), "0:30, 0:45")
        XCTAssertEqual(title([.init(duration: 180, distance: 400)]),
                       WorkoutSet.distanceTitle(400, weightUnit: .metric) + " in 3:00")
    }

    func testSavesAWorkoutWithTheEnteredWeights() throws {
        TrainingPlan.create(context: context).title = "Already Here"
        var routine = try makeImport()
        routine.items[0].weight = 80
        try routine.save(into: context, exerciseStore: store, defaults: defaults)

        let plans = try context.fetch(TrainingPlan.listFetchRequest)
        XCTAssertEqual(plans.map(\.displayTitle), ["Already Here", "Example Day"])
        let plan = try XCTUnwrap(plans.last)
        XCTAssertEqual(plan.comment, "Twice a week")
        XCTAssertEqual(plan.exercises.map { $0.exercise(in: store.exercises)?.title }, [
            routine.items[0].title, "Example Pulley Twist", "Example Sled Walk", routine.items[3].title,
        ])

        let bench = plan.exercises[0]
        XCTAssertEqual(bench.comment, "Pause at the chest")
        XCTAssertEqual(bench.restTimerDurationValue, 120)
        XCTAssertEqual(bench.sets.map(\.tagValue), [.warmUp, nil, .dropSet, nil])
        XCTAssertEqual(bench.sets.map(\.weightValue), [nil, 80, 80, 80], "A warm-up doesn't get the working weight")
        XCTAssertEqual(bench.sets.map(\.minRepetitionsValue), [10, 5, 8, nil])
        XCTAssertEqual(bench.sets.map(\.maxRepetitionsValue), [10, 5, 12, nil])
        XCTAssertNil(bench.supersetUuid)

        XCTAssertEqual(plan.exercises[1].sets.map(\.weightValue), [nil], "Left empty, so nothing is made up")
        XCTAssertNil(plan.exercises[1].restTimerDurationValue)
        XCTAssertNotNil(plan.exercises[1].supersetUuid)
        XCTAssertEqual(plan.exercises[1].supersetUuid, plan.exercises[2].supersetUuid)
        XCTAssertNil(plan.exercises[3].supersetUuid)
        XCTAssertEqual(plan.exercises[3].sets.map(\.durationValue), [45])
    }

    func testSavesTheWeightsOfLastTime() throws {
        let bench = try XCTUnwrap(makeImport().items[0].exercise)
        logBench([70, 72.5, 60], daysAgo: 2, exercise: bench)
        try context.save()
        func savedWeights(_ change: (inout HevyRoutineImport) -> Void) throws -> [Double?] {
            var routine = try makeImport()
            change(&routine)
            try routine.save(into: context, exerciseStore: store, defaults: defaults)
            let plan = try XCTUnwrap(context.fetch(TrainingPlan.listFetchRequest).last)
            return plan.exercises[0].sets.map(\.weightValue)
        }
        XCTAssertEqual(try savedWeights { _ in }, [145, 70, 72.5, 60], "Set by set, warm-ups too")
        XCTAssertEqual(try savedWeights { $0.items[0].enterWeight("80", unit: .metric) }, [145, 80, 80, 80])
        XCTAssertEqual(try savedWeights { $0.items[0].enterWeight("", unit: .metric) }, [nil, nil, nil, nil])
    }

    func testKnowsTheWeightAPlanStartsWith() throws {
        let bench = try XCTUnwrap(makeImport().items[0].exercise)
        func startingWeight(carryingOver: Bool = true) throws -> Double? {
            let exercise = try XCTUnwrap(context.fetch(TrainingPlan.listFetchRequest).first?.exercises.first)
            return PlanWeightPrefill.startingWeight(
                of: exercise, type: .weightReps, carryingOver: carryingOver, defaults: defaults
            )
        }
        try makeImport().save(into: context, exerciseStore: store, defaults: defaults)
        XCTAssertNil(try startingWeight())
        logBench([70, 72.5, 60], daysAgo: 2, exercise: bench)
        try context.save()
        XCTAssertEqual(try startingWeight(), 72.5, "Left open, so the last workout fills it in. The warm-up doesn't count")
        XCTAssertNil(try startingWeight(carryingOver: false))
    }

    func testEditorFillsOpenWeightsFromLastTime() throws {
        let bench = try XCTUnwrap(makeImport().items[0].exercise)
        try makeImport().save(into: context, exerciseStore: store, defaults: defaults)
        let plan = try XCTUnwrap(context.fetch(TrainingPlan.listFetchRequest).first?.exercises.first)
        plan.fillOpenWeights(from: nil, type: .weightReps)
        XCTAssertEqual(plan.sets.map(\.weightValue), [nil, nil, nil, nil], "Nothing to go by")

        logBench([70, 72.5, 60], daysAgo: 2, exercise: bench)
        try context.save()
        let last = PlanWeightPrefill.latestHistory(for: bench.uuid, in: context)
        plan.fillOpenWeights(from: last, type: .bodyweightReps)
        XCTAssertEqual(plan.sets.map(\.weightValue), [nil, nil, nil, nil])
        plan.sets[2].weightValue = 90
        plan.fillOpenWeights(from: last, type: .weightReps)
        XCTAssertEqual(plan.sets.map(\.weightValue), [145, 70, 90, 60], "A weight that is already there stays")
    }

    func testAddsExercisesItDoesNotKnow() throws {
        try makeImport().save(into: context, exerciseStore: store, defaults: defaults)
        XCTAssertEqual(store.customExercises.map(\.title), ["Example Pulley Twist", "Example Sled Walk"])
        let twist = try XCTUnwrap(store.customExercises.first)
        XCTAssertEqual(twist.primaryMuscle, ["abs"])
        XCTAssertEqual(twist.secondaryMuscle, ["lats"])

        let plan = try XCTUnwrap(context.fetch(TrainingPlan.listFetchRequest).first)
        let walk = plan.exercises[2]
        XCTAssertEqual(walk.trackingType(catalogExercise: store.customExercises.last, defaults: defaults), .distanceDuration)
        XCTAssertEqual(walk.sets.map(\.durationValue), [180])
        XCTAssertEqual(walk.sets.map { SetTrackingPreferences.routineDistance(for: $0.uuid, defaults: defaults) }, [400])

        // The second time they are there.
        try makeImport().save(into: context, exerciseStore: store, defaults: defaults)
        XCTAssertEqual(store.customExercises.count, 2)
        XCTAssertEqual(try context.fetch(TrainingPlan.listFetchRequest).count, 2)
    }

    func testAFailedSaveLeavesNothingBehind() throws {
        struct Refused: Error {}
        let routine = try makeImport()
        XCTAssertThrowsError(
            try routine.save(into: context, exerciseStore: store, defaults: defaults, save: { throw Refused() })
        )
        XCTAssertEqual(try context.fetch(TrainingPlan.listFetchRequest).count, 0)
        XCTAssertEqual(store.customExercises.count, 0)
        XCTAssertEqual(
            ExerciseStore(customExercisesURL: folder.appendingPathComponent("custom_exercises.json"), userDefaults: defaults)
                .customExercises.count,
            0
        )
        XCTAssertTrue(SetTrackingPreferences.load(defaults: defaults).routineDistances.isEmpty)
    }
}
