// Tests of the JSON format of backups and exports, and of records going into and out of the database.

import CoreData
import WorkoutDataKit
import XCTest
@testable import liteweight

final class WorkoutRecordTests: XCTestCase {
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private func read<Record: Decodable>(_ type: Record.Type, _ json: String) throws -> Record {
        try decoder.decode(type, from: Data(json.utf8))
    }

    private func written(_ record: some Encodable) throws -> NSDictionary {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: encoder.encode(record)) as? NSDictionary)
    }

    private func uuid(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
    }

    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    // MARK: Workouts

    private let workoutJSON = """
    {
      "uuid": "00000000-0000-0000-0000-000000000001",
      "title": "Morning",
      "comment": "Felt good",
      "start": "2025-03-01T08:00:00Z",
      "end": "2025-03-01T09:10:00Z",
      "routineUuid": "00000000-0000-0000-0000-000000000002",
      "sessionEffort": 7.5,
      "importSource": "Another app",
      "healthExportState": "exported",
      "exercises": [
        {
          "uuid": "00000000-0000-0000-0000-000000000003",
          "exerciseUuid": "00000000-0000-0000-0000-000000000004",
          "exerciseName": "Bench Press",
          "comment": "Narrow grip",
          "restTimerDuration": 90,
          "supersetUuid": "00000000-0000-0000-0000-000000000005",
          "sets": [
            {
              "uuid": "00000000-0000-0000-0000-000000000006",
              "repetitions": 8,
              "minTargetRepetitions": 6,
              "maxTargetRepetitions": 10,
              "weight": 62.5,
              "rpe": 8.5,
              "tag": "dropSet",
              "comment": "Slow",
              "duration": 40.5,
              "distance": 12.25,
              "completedAt": "2025-03-01T08:05:00Z"
            }
          ]
        }
      ]
    }
    """

    private var workoutRecord: WorkoutRecord {
        WorkoutRecord(
            uuid: uuid(1),
            title: "Morning",
            comment: "Felt good",
            start: date("2025-03-01T08:00:00Z"),
            end: date("2025-03-01T09:10:00Z"),
            exercises: [
                WorkoutExerciseRecord(
                    uuid: uuid(3),
                    exerciseUuid: uuid(4),
                    exerciseName: "Bench Press",
                    comment: "Narrow grip",
                    sets: [
                        WorkoutSetRecord(
                            uuid: uuid(6),
                            repetitions: 8,
                            minTargetRepetitions: 6,
                            maxTargetRepetitions: 10,
                            weight: 62.5,
                            rpe: 8.5,
                            tag: .dropSet,
                            comment: "Slow",
                            duration: 40.5,
                            distance: 12.25,
                            completedAt: date("2025-03-01T08:05:00Z"),
                            isCompleted: true
                        ),
                    ],
                    restTimerDuration: 90,
                    supersetUuid: uuid(5)
                ),
            ],
            planUuid: uuid(2),
            sessionEffort: 7.5,
            importSource: "Another app",
            healthExportState: "exported"
        )
    }

    func testReadingAWorkout() throws {
        let workout = try read(WorkoutRecord.self, workoutJSON)
        XCTAssertEqual(workout, workoutRecord)
        XCTAssertFalse(workout.isCurrentWorkout)
        XCTAssertNil(workout.exercises[0].exerciseName)
    }

    func testWritingAWorkout() throws {
        let expected = try JSONSerialization.jsonObject(with: Data(workoutJSON.utf8)) as? NSDictionary
        XCTAssertEqual(try written(workoutRecord), expected)
    }

    func testMissingAndNullValues() throws {
        for json in [
            #"{"start": "2025-03-01T08:00:00Z", "end": "2025-03-01T09:00:00Z"}"#,
            """
            {"start": "2025-03-01T08:00:00Z", "end": "2025-03-01T09:00:00Z", "uuid": null, "title": null,
             "comment": null, "exercises": null, "routineUuid": null, "sessionEffort": null, "importSource": null,
             "healthExportState": null, "somethingNew": [1, 2]}
            """,
        ] {
            let workout = try read(WorkoutRecord.self, json)
            XCTAssertEqual(workout, WorkoutRecord(uuid: workout.uuid, start: workout.start, end: workout.end))
            XCTAssertNotEqual(workout.uuid, try read(WorkoutRecord.self, json).uuid)
        }

        let exercise = try read(WorkoutExerciseRecord.self, "{}")
        XCTAssertEqual(exercise, WorkoutExerciseRecord(uuid: exercise.uuid))
        let set = try read(WorkoutSetRecord.self, #"{"repetitions": 0, "weight": 0, "rpe": null, "tag": null}"#)
        XCTAssertEqual(set, WorkoutSetRecord(uuid: set.uuid, repetitions: 0, weight: 0))
        XCTAssertTrue(set.isCompleted)
    }

    func testRequiredValues() {
        XCTAssertThrowsError(try read(WorkoutRecord.self, #"{"end": "2025-03-01T09:00:00Z"}"#))
        XCTAssertThrowsError(try read(WorkoutRecord.self, #"{"start": "2025-03-01T09:00:00Z"}"#))
        XCTAssertThrowsError(try read(WorkoutRecord.self, #"{"start": "2025-03-01T09:00:00Z", "end": null}"#))
        XCTAssertThrowsError(try read(WorkoutSetRecord.self, #"{"repetitions": 8}"#))
        XCTAssertThrowsError(try read(WorkoutSetRecord.self, #"{"weight": 8}"#))
    }

    func testValuesOutsideTheirLimits() throws {
        func effort(_ value: Double) throws -> Double? {
            try read(
                WorkoutRecord.self,
                #"{"start": "2025-03-01T08:00:00Z", "end": "2025-03-01T09:00:00Z", "sessionEffort": \#(value)}"#
            ).sessionEffort
        }
        XCTAssertEqual(try effort(0.5), 1)
        XCTAssertEqual(try effort(14), 10)
        XCTAssertNil(try effort(0))
        XCTAssertNil(try effort(-2))

        let set = try read(WorkoutSetRecord.self, """
        {"repetitions": -1, "weight": 20, "rpe": 7.2, "tag": "cooldown", "duration": 0, "distance": -4}
        """)
        XCTAssertEqual(set, WorkoutSetRecord(uuid: set.uuid, weight: 20))

        XCTAssertNil(try read(WorkoutExerciseRecord.self, #"{"restTimerDuration": 0}"#).restTimerDuration)
        XCTAssertNil(try read(PlanExerciseRecord.self, #"{"restTimerDuration": -1}"#).restTimerDuration)

        let planSet = try read(PlanSetRecord.self, #"{"weight": 0, "duration": 0, "tag": "failure"}"#)
        XCTAssertEqual(planSet, PlanSetRecord(uuid: planSet.uuid))
        XCTAssertEqual(try read(PlanSetRecord.self, #"{"tag": "warmUp"}"#).tag, .warmUp)
        XCTAssertEqual(
            try read(WorkoutSetRecord.self, #"{"repetitions": 1, "weight": 1, "tag": "failure"}"#).tag,
            .failure
        )
    }

    func testNilIsNotWritten() throws {
        let set = WorkoutSetRecord(uuid: uuid(3))
        let exercise = WorkoutExerciseRecord(uuid: uuid(2), sets: [set])
        let start = date("2025-03-01T08:00:00Z")
        let workout = WorkoutRecord(uuid: uuid(1), start: start, end: start, exercises: [exercise])
        XCTAssertEqual(try written(workout), [
            "uuid": uuid(1).uuidString,
            "start": "2025-03-01T08:00:00Z",
            "end": "2025-03-01T08:00:00Z",
            "exercises": [
                ["uuid": uuid(2).uuidString, "sets": [["uuid": uuid(3).uuidString, "repetitions": 0, "weight": 0]]],
            ],
        ] as NSDictionary)
    }

    func testMissingTimesAreWrittenLikeTheSafeOnes() throws {
        let past = date("2025-03-01T08:00:00Z")
        let withoutStart = try written(WorkoutRecord(end: past))
        XCTAssertEqual(withoutStart["start"] as? String, "2025-03-01T08:00:00Z")
        XCTAssertEqual(withoutStart["end"] as? String, "2025-03-01T08:00:00Z")

        let before = Date(timeIntervalSinceNow: -1)
        let withoutEnd = try written(WorkoutRecord(start: past))
        XCTAssertEqual(withoutEnd["start"] as? String, "2025-03-01T08:00:00Z")
        XCTAssertGreaterThan(date(try XCTUnwrap(withoutEnd["end"] as? String)), before)

        let withoutBoth = try written(WorkoutRecord())
        XCTAssertNotNil(withoutBoth["start"])
        XCTAssertEqual(withoutBoth["start"] as? String, withoutBoth["end"] as? String)
    }

    func testTheExerciseNameIsNotCompared() {
        XCTAssertEqual(
            WorkoutExerciseRecord(uuid: uuid(1), exerciseName: "Squat"),
            WorkoutExerciseRecord(uuid: uuid(1), exerciseName: nil)
        )
        XCTAssertEqual(
            PlanExerciseRecord(uuid: uuid(1), exerciseName: "Squat"),
            PlanExerciseRecord(uuid: uuid(1), exerciseName: "Kniebeuge")
        )
    }

    func testEverythingElseOfAnExerciseIsCompared() {
        let workoutExercise = WorkoutExerciseRecord(uuid: uuid(1))
        let changesOfWorkoutExercise: [(inout WorkoutExerciseRecord) -> Void] = [
            { $0.uuid = UUID() }, { $0.exerciseUuid = UUID() }, { $0.comment = "" },
            { $0.sets = [WorkoutSetRecord()] }, { $0.restTimerDuration = 1 }, { $0.supersetUuid = UUID() },
        ]
        for change in changesOfWorkoutExercise {
            var changed = workoutExercise
            change(&changed)
            XCTAssertNotEqual(changed, workoutExercise)
        }

        let planExercise = PlanExerciseRecord(uuid: uuid(1))
        let changesOfPlanExercise: [(inout PlanExerciseRecord) -> Void] = [
            { $0.uuid = UUID() }, { $0.exerciseUuid = UUID() }, { $0.comment = "" },
            { $0.sets = [PlanSetRecord()] }, { $0.restTimerDuration = 1 }, { $0.supersetUuid = UUID() },
        ]
        for change in changesOfPlanExercise {
            var changed = planExercise
            change(&changed)
            XCTAssertNotEqual(changed, planExercise)
        }
    }

    // MARK: Plans

    private let planJSON = """
    {
      "uuid": "00000000-0000-0000-0000-000000000001",
      "title": "Upper Body",
      "comment": "Twice a week",
      "exercises": [
        {
          "uuid": "00000000-0000-0000-0000-000000000002",
          "exerciseUuid": "00000000-0000-0000-0000-000000000003",
          "exerciseName": "Bench Press",
          "comment": "Warm up first",
          "restTimerDuration": 120,
          "supersetUuid": "00000000-0000-0000-0000-000000000004",
          "sets": [
            {
              "uuid": "00000000-0000-0000-0000-000000000005",
              "minRepetitions": 8,
              "maxRepetitions": 12,
              "weight": 40,
              "tag": "warmUp",
              "comment": "Light",
              "duration": 30
            },
            { "uuid": "00000000-0000-0000-0000-000000000006" }
          ]
        }
      ]
    }
    """

    private var planRecord: PlanRecord {
        PlanRecord(uuid: uuid(1), title: "Upper Body", comment: "Twice a week", exercises: [
            PlanExerciseRecord(
                uuid: uuid(2),
                exerciseUuid: uuid(3),
                exerciseName: "Bench Press",
                comment: "Warm up first",
                sets: [
                    PlanSetRecord(
                        uuid: uuid(5),
                        minRepetitions: 8,
                        maxRepetitions: 12,
                        weight: 40,
                        tag: .warmUp,
                        comment: "Light",
                        duration: 30
                    ),
                    PlanSetRecord(uuid: uuid(6)),
                ],
                restTimerDuration: 120,
                supersetUuid: uuid(4)
            ),
        ])
    }

    func testReadingAndWritingAPlan() throws {
        XCTAssertEqual(try read(PlanRecord.self, planJSON), planRecord)
        let expected = try JSONSerialization.jsonObject(with: Data(planJSON.utf8)) as? NSDictionary
        XCTAssertEqual(try written(planRecord), expected)

        let empty = try read(PlanRecord.self, "{}")
        XCTAssertEqual(empty, PlanRecord(uuid: empty.uuid))
        XCTAssertEqual(try written(empty), ["uuid": empty.uuid.uuidString, "exercises": []] as NSDictionary)
    }

    // MARK: The database

    func testThroughTheDatabaseAndBack() throws {
        let context = makeTestContainer().newBackgroundContext()
        try context.performAndWait {
            var plan = planRecord
            plan.uuid = uuid(2)
            var current = workoutRecord
            current.uuid = uuid(100)
            current.end = nil
            current.planUuid = nil
            current.isCurrentWorkout = true
            current.exercises[0].sets.append(WorkoutSetRecord(repetitions: 0, weight: 0, isCompleted: false))
            current.exercises[0].sets.append(WorkoutSetRecord(isCompleted: false))

            let insertedPlan = plan.insert(into: context, position: 3)
            workoutRecord.insert(into: context, plan: insertedPlan)
            current.insert(into: context, plan: nil)
            try context.save()
            context.reset()

            let plans = try context.fetch(TrainingPlan.listFetchRequest)
            XCTAssertEqual(plans.map(\.position), [3])
            XCTAssertEqual(plans.map { PlanRecord($0) }, [plan])
            let request: NSFetchRequest<Workout> = Workout.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(keyPath: \Workout.isCurrentWorkout, ascending: true)]
            XCTAssertEqual(try context.fetch(request).map { WorkoutRecord($0) }, [workoutRecord, current])
        }
    }

    func testExerciseNamesFromTheDatabase() throws {
        let context = makeTestContainer().viewContext
        let workout = workoutRecord.insert(into: context, plan: nil)
        let plan = planRecord.insert(into: context, position: 0)
        XCTAssertNil(WorkoutRecord(workout).exercises[0].exerciseName)
        XCTAssertEqual(
            WorkoutRecord(workout) { $0 == self.uuid(4) ? "Bench Press" : nil }.exercises[0].exerciseName,
            "Bench Press"
        )
        XCTAssertEqual(PlanRecord(plan) { _ in "Any" }.exercises[0].exerciseName, "Any")
    }

    func testTheDatabaseFollowsTheSameRules() {
        let context = makeTestContainer().viewContext
        let workout = Workout.create(context: context)
        XCTAssertEqual(WorkoutRecord(workout), WorkoutRecord(uuid: workout.uuid!))

        workout.sessionEffort = 0.5
        let exercise = addExercise(ExerciseStore.shared.exercises[0], to: workout, context: context)
        let set = WorkoutSet.create(context: context)
        set.rpe = 3
        set.tag = "cooldown"
        set.workoutExercise = exercise
        let record = WorkoutRecord(workout)
        XCTAssertEqual(record.sessionEffort, 1)
        XCTAssertNil(record.exercises[0].restTimerDuration)
        XCTAssertEqual(record.exercises[0].sets, [WorkoutSetRecord(uuid: set.uuid!, isCompleted: false)])
    }

    func testRecordsWithImpossibleValuesCanStillBeSaved() throws {
        let context = makeTestContainer().viewContext
        var workout = workoutRecord
        workout.sessionEffort = 20
        workout.exercises[0].restTimerDuration = -1
        workout.exercises[0].sets = [
            WorkoutSetRecord(repetitions: -1, minTargetRepetitions: -1, rpe: 1, duration: -1, distance: -1),
        ]
        var plan = planRecord
        plan.exercises[0].sets = [PlanSetRecord(minRepetitions: -1, weight: -1, tag: .failure, duration: -1)]
        let insertedWorkout = workout.insert(into: context, plan: nil)
        let insertedPlan = plan.insert(into: context, position: 0)
        try context.save()

        workout.planUuid = nil
        workout.sessionEffort = 10
        workout.exercises[0].restTimerDuration = nil
        workout.exercises[0].sets = [WorkoutSetRecord(uuid: workout.exercises[0].sets[0].uuid)]
        plan.exercises[0].sets = [PlanSetRecord(uuid: plan.exercises[0].sets[0].uuid)]
        XCTAssertEqual(WorkoutRecord(insertedWorkout), workout)
        XCTAssertEqual(PlanRecord(insertedPlan), plan)
    }
}
