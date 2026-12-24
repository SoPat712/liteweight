// Tests of bringing the training history over from the old database, whose files are made here with plain SQL.

import CoreData
import SQLite3
import WorkoutDataKit
import XCTest
@testable import liteweight

final class WorkoutImportTests: XCTestCase {
    private var folder: URL!
    private var onLoadFailure: ((Error) -> Bool)?
    private var oldFolder: URL { folder.appendingPathComponent("Old") }
    private var newFolder: URL { folder.appendingPathComponent("New") }
    private var oldURL: URL { oldFolder.appendingPathComponent("Old.sqlite") }
    private var url: URL { newFolder.appendingPathComponent("Workouts.sqlite") }

    override func setUpWithError() throws {
        onLoadFailure = WorkoutStore.onLoadFailure
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        WorkoutStore.onLoadFailure = onLoadFailure
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Helpers

    private func uuid(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
    }

    private func date(_ seconds: Double) -> Date {
        Date(timeIntervalSinceReferenceDate: seconds)
    }

    /// Every file in a folder with its bytes.
    private func files(in folder: URL) throws -> [String: Data] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).reduce(into: [:]) { files, name in
            files[name] = try Data(contentsOf: folder.appendingPathComponent(name))
        }
    }

    /// The contents of the new database.
    private func imported() throws -> (plans: [PlanRecord], workouts: [WorkoutRecord]) {
        let store = WorkoutStore(url: url)
        let context = store.viewContext
        let request: NSFetchRequest<Workout> = Workout.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Workout.start, ascending: true)]
        let plans = try context.fetch(TrainingPlan.listFetchRequest).map { PlanRecord($0) }
        let workouts = try context.fetch(request).map { WorkoutRecord($0) }
        context.reset()
        let coordinator = store.persistentContainer.persistentStoreCoordinator
        try coordinator.persistentStores.forEach(coordinator.remove)
        return (plans, workouts)
    }

    /// A finished workout with an exercise and one completed set, the numbers of all three being `number`.
    private func insertWorkout(_ number: Int, start: Double, into old: OldDatabaseFile) throws {
        try old.insert("ZWORKOUT", [
            "Z_PK": number, "ZUUID": uuid(number), "ZISCURRENTWORKOUT": 0, "ZSTART": date(start),
            "ZEND": date(start + 600), "ZSESSIONEFFORT": 0.0,
        ])
        try old.insert("ZWORKOUTEXERCISE", [
            "Z_PK": number, "ZUUID": uuid(number), "ZWORKOUT": number, "Z_FOK_WORKOUT": 1024,
            "ZEXERCISEUUID": uuid(500), "ZRESTTIMERDURATION": 0.0,
        ])
        try insertSet(number, of: number, order: 1024, completedAt: start + 60, into: old)
    }

    private func insertSet(
        _ number: Int,
        of exercise: Int,
        order: Int,
        completedAt: Double? = nil,
        into old: OldDatabaseFile
    ) throws {
        try old.insert("ZWORKOUTSET", [
            "Z_PK": number, "ZUUID": uuid(number), "ZWORKOUTEXERCISE": exercise, "Z_FOK_WORKOUTEXERCISE": order,
            "ZISCOMPLETED": completedAt == nil ? 0 : 1, "ZCOMPLETEDAT": completedAt.map(date),
            "ZREPETITIONS": 8, "ZWEIGHT": 60.0,
        ])
    }

    /// Records of `insertWorkout`.
    private func workout(_ number: Int, start: Double) -> WorkoutRecord {
        WorkoutRecord(uuid: uuid(number), start: date(start), end: date(start + 600), exercises: [
            WorkoutExerciseRecord(uuid: uuid(number), exerciseUuid: uuid(500), sets: [
                WorkoutSetRecord(uuid: uuid(number), repetitions: 8, weight: 60, completedAt: date(start + 60)),
            ]),
        ])
    }

    /// One of everything, with a value in every column.
    private func insertExample(into old: OldDatabaseFile) throws {
        try old.insert("ZWORKOUTPLAN", ["Z_PK": 1, "ZTITLE": "Strength", "ZUUID": uuid(1)])
        try old.insert("ZWORKOUTROUTINE", [
            "Z_PK": 7, "ZWORKOUTPLAN": 1, "Z_FOK_WORKOUTPLAN": 1024, "ZCOMMENT": "Twice a week",
            "ZTITLE": "Upper Body", "ZUUID": uuid(2),
        ])
        try old.insert("ZWORKOUTROUTINEEXERCISE", [
            "Z_PK": 8, "ZWORKOUTROUTINE": 7, "Z_FOK_WORKOUTROUTINE": 1024, "ZRESTTIMERDURATION": 75.5,
            "ZCOMMENT": "Slowly", "ZEXERCISEUUID": uuid(3), "ZSUPERSETUUID": uuid(4), "ZUUID": uuid(5),
        ])
        try old.insert("ZWORKOUTROUTINESET", [
            "Z_PK": 9, "ZMAXREPETITIONS": 12, "ZMINREPETITIONS": 8, "ZWORKOUTROUTINEEXERCISE": 8,
            "Z_FOK_WORKOUTROUTINEEXERCISE": 1024, "ZDURATION": 30.5, "ZWEIGHT": 42.5, "ZCOMMENT": "Light",
            "ZTAG": "warmUp", "ZUUID": uuid(6),
        ])
        try old.insert("ZWORKOUT", [
            "Z_PK": 10, "ZISCURRENTWORKOUT": 0, "ZWORKOUTROUTINE": 7, "ZEND": date(700_003_600.123456),
            "ZSESSIONEFFORT": 7.5, "ZSTART": date(700_000_000.654321), "ZCOMMENT": "Felt good 💪",
            "ZHEALTHEXPORTSTATE": "exported", "ZIMPORTSOURCE": "Another app", "ZTITLE": "Morning",
            "ZUUID": uuid(7),
        ])
        try old.insert("ZWORKOUTEXERCISE", [
            "Z_PK": 11, "ZWORKOUT": 10, "Z_FOK_WORKOUT": 1024, "ZRESTTIMERDURATION": 90.25, "ZCOMMENT": "Narrow",
            "ZEXERCISEUUID": uuid(8), "ZSUPERSETUUID": uuid(9), "ZUUID": uuid(10),
        ])
        try old.insert("ZWORKOUTSET", [
            "Z_PK": 12, "ZISCOMPLETED": 1, "ZMAXTARGETREPETITIONS": 10, "ZMINTARGETREPETITIONS": 6,
            "ZREPETITIONS": 9, "ZWORKOUTEXERCISE": 11, "Z_FOK_WORKOUTEXERCISE": 1024,
            "ZCOMPLETEDAT": date(700_000_300.987654), "ZDISTANCE": 1200.75, "ZDURATION": 45.125, "ZRPE": 8.5,
            "ZWEIGHT": 61.234_969_95, "ZCOMMENT": "Hard", "ZTAG": "dropSet", "ZUUID": uuid(11),
        ])
    }

    private var examplePlan: PlanRecord {
        PlanRecord(uuid: uuid(2), title: "Upper Body", comment: "Twice a week", exercises: [
            PlanExerciseRecord(
                uuid: uuid(5),
                exerciseUuid: uuid(3),
                comment: "Slowly",
                sets: [
                    PlanSetRecord(
                        uuid: uuid(6),
                        minRepetitions: 8,
                        maxRepetitions: 12,
                        weight: 42.5,
                        tag: .warmUp,
                        comment: "Light",
                        duration: 30.5
                    ),
                ],
                restTimerDuration: 75.5,
                supersetUuid: uuid(4)
            ),
        ])
    }

    private var exampleWorkout: WorkoutRecord {
        WorkoutRecord(
            uuid: uuid(7),
            title: "Morning",
            comment: "Felt good 💪",
            start: date(700_000_000.654321),
            end: date(700_003_600.123456),
            exercises: [
                WorkoutExerciseRecord(
                    uuid: uuid(10),
                    exerciseUuid: uuid(8),
                    comment: "Narrow",
                    sets: [
                        WorkoutSetRecord(
                            uuid: uuid(11),
                            repetitions: 9,
                            minTargetRepetitions: 6,
                            maxTargetRepetitions: 10,
                            weight: 61.234_969_95,
                            rpe: 8.5,
                            tag: .dropSet,
                            comment: "Hard",
                            duration: 45.125,
                            distance: 1200.75,
                            completedAt: date(700_000_300.987654),
                            isCompleted: true
                        ),
                    ],
                    restTimerDuration: 90.25,
                    supersetUuid: uuid(9)
                ),
            ],
            planUuid: uuid(2),
            sessionEffort: 7.5,
            importSource: "Another app",
            healthExportState: "exported"
        )
    }

    // MARK: Reading

    func testReadingEveryValue() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertExample(into: old)
        old.close()
        let contents = try OldWorkoutDatabase.read(oldURL)
        XCTAssertEqual(contents.plans, [examplePlan])
        XCTAssertEqual(contents.workouts, [exampleWorkout])
        XCTAssertEqual(contents.repairs, [])
    }

    func testNullStaysDifferentFromZero() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertWorkout(1, start: 0, into: old)
        try old.insert("ZWORKOUTSET", [
            "Z_PK": 2, "ZUUID": uuid(2), "ZWORKOUTEXERCISE": 1, "Z_FOK_WORKOUTEXERCISE": 2048, "ZISCOMPLETED": 1,
            "ZREPETITIONS": 0, "ZWEIGHT": 0.0, "ZMINTARGETREPETITIONS": 0, "ZDURATION": 0.0, "ZDISTANCE": 0.0,
            "ZRPE": 0.0, "ZCOMMENT": "",
        ])
        try old.insert("ZWORKOUTSET", [
            "Z_PK": 3, "ZUUID": uuid(3), "ZWORKOUTEXERCISE": 1, "Z_FOK_WORKOUTEXERCISE": 3072, "ZISCOMPLETED": 1,
            "ZRPE": 7.2, "ZTAG": "cooldown",
        ])
        old.close()
        let contents = try OldWorkoutDatabase.read(oldURL)
        XCTAssertEqual(contents.workouts[0].sessionEffort, nil)
        XCTAssertEqual(Array(contents.workouts[0].exercises[0].sets[1...]), [
            WorkoutSetRecord(uuid: uuid(2), repetitions: 0, minTargetRepetitions: 0, weight: 0, comment: ""),
            WorkoutSetRecord(uuid: uuid(3)),
        ])
        XCTAssertEqual(contents.repairs, [])
    }

    func testChildrenAreInTheirOrder() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertWorkout(1, start: 5000, into: old)
        for (key, order) in [(2, 4096), (3, 512), (4, 2048), (5, 2048)] {
            try old.insert("ZWORKOUTEXERCISE", [
                "Z_PK": key, "ZUUID": uuid(key), "ZWORKOUT": 1, "Z_FOK_WORKOUT": order, "ZEXERCISEUUID": uuid(500),
            ])
            try insertSet(key, of: 1, order: order, completedAt: 5100, into: old)
        }
        try insertWorkout(6, start: 1000, into: old)
        old.close()
        let workouts = try OldWorkoutDatabase.read(oldURL).workouts
        XCTAssertEqual(workouts.map(\.uuid), [uuid(6), uuid(1)])
        XCTAssertEqual(workouts[1].exercises.map(\.uuid), [3, 1, 4, 5, 2].map(uuid))
        XCTAssertEqual(workouts[1].exercises[1].sets.map(\.uuid), [3, 1, 4, 5, 2].map(uuid))
    }

    func testPlansComeInTheOrderOfTheirFolders() throws {
        let old = try OldDatabaseFile(at: oldURL)
        for (key, title) in [(1, "b"), (2, nil), (3, "B"), (4, "a"), (5, "a"), (6, nil)] as [(Int, String?)] {
            try old.insert("ZWORKOUTPLAN", ["Z_PK": key, "ZTITLE": title, "ZUUID": uuid(key)])
        }
        let plans: [(key: Int, folder: Int?, order: Int, title: String?)] = [
            (1, 1, 2048, nil), (2, 1, 1024, "In b"), (3, 2, 1024, nil), (4, 3, 1024, "In B"), (5, 4, 1024, nil),
            (6, 5, 1024, nil), (7, nil, 0, "Without a folder"), (8, 99, 0, "In a missing folder"),
            (9, 6, 1024, "In 6"), (10, 6, 3072, nil), (11, 6, 2048, ""),
        ]
        for plan in plans {
            try old.insert("ZWORKOUTROUTINE", [
                "Z_PK": plan.key, "ZUUID": uuid(plan.key), "ZWORKOUTPLAN": plan.folder,
                "Z_FOK_WORKOUTPLAN": plan.order, "ZTITLE": plan.title,
            ])
        }
        old.close()
        let contents = try OldWorkoutDatabase.read(oldURL)
        XCTAssertEqual(contents.plans.map(\.uuid), [3, 9, 11, 10, 4, 5, 6, 2, 1, 7, 8].map(uuid))
        XCTAssertEqual(contents.plans.map(\.title), [
            "Workout A", "In 6", "", "Workout C", "In B", "Workout A", "Workout A", "In b", "Workout B",
            "Without a folder", "In a missing folder",
        ])

        try WorkoutImport.run(from: oldURL, to: url)
        XCTAssertEqual(try imported().plans, contents.plans)
    }

    func testPlansWithoutATitleGetTheirLetters() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try old.insert("ZWORKOUTPLAN", ["Z_PK": 1])
        for number in 1...54 {
            try old.insert("ZWORKOUTROUTINE", [
                "Z_PK": number, "ZUUID": uuid(number), "ZWORKOUTPLAN": 1, "Z_FOK_WORKOUTPLAN": number,
            ])
        }
        old.close()
        let titles = try OldWorkoutDatabase.read(oldURL).plans.map(\.title)
        XCTAssertEqual(titles[0], "Workout A")
        XCTAssertEqual(titles[1], "Workout B")
        XCTAssertEqual(titles[25], "Workout Z")
        XCTAssertEqual(titles[26], "Workout AA")
        XCTAssertEqual(titles[51], "Workout AZ")
        XCTAssertEqual(titles[52], "Workout BA")
    }

    // MARK: Versions and damage

    func testMissingColumnsReadAsNil() throws {
        let old = try OldDatabaseFile(at: oldURL, without: [
            "ZWORKOUT.ZSESSIONEFFORT", "ZWORKOUT.ZHEALTHEXPORTSTATE", "ZWORKOUT.ZIMPORTSOURCE",
            "ZWORKOUT.ZWORKOUTROUTINE", "ZWORKOUTEXERCISE.ZSUPERSETUUID", "ZWORKOUTEXERCISE.ZRESTTIMERDURATION",
            "ZWORKOUTSET.ZDISTANCE", "ZWORKOUTSET.ZCOMPLETEDAT", "ZWORKOUTPLAN.ZTITLE",
            "ZWORKOUTROUTINESET.ZDURATION",
        ])
        try insertExample(into: old)
        old.close()

        var plan = examplePlan
        plan.exercises[0].sets[0].duration = nil
        var workout = exampleWorkout
        workout.sessionEffort = nil
        workout.healthExportState = nil
        workout.importSource = nil
        workout.planUuid = nil
        workout.exercises[0].supersetUuid = nil
        workout.exercises[0].restTimerDuration = nil
        workout.exercises[0].sets[0].distance = nil
        workout.exercises[0].sets[0].completedAt = nil

        try WorkoutImport.run(from: oldURL, to: url)
        XCTAssertEqual(try imported().plans, [plan])
        XCTAssertEqual(try imported().workouts, [workout])
    }

    func testVersionsThatAreTooOld() throws {
        for missing in [
            "ZWORKOUT", "ZWORKOUTEXERCISE", "ZWORKOUTSET", "ZWORKOUTPLAN", "ZWORKOUTROUTINE",
            "ZWORKOUTROUTINEEXERCISE", "ZWORKOUTROUTINESET", "ZWORKOUT.ZUUID", "ZWORKOUTEXERCISE.ZEXERCISEUUID",
            "ZWORKOUTSET.ZWORKOUTEXERCISE",
        ] {
            try? FileManager.default.removeItem(at: oldURL)
            try OldDatabaseFile(at: oldURL, without: [missing]).close()
            XCTAssertThrowsError(try WorkoutImport.run(from: oldURL, to: url), missing) { error in
                guard case OldWorkoutDatabase.Failure.unsupportedVersion = error else {
                    return XCTFail("\(missing): \(error)")
                }
                XCTAssertTrue(error.localizedDescription.contains("version"))
            }
            XCTAssertEqual(try files(in: newFolder), [:])
        }
    }

    func testDataOnlyInTheWalFile() throws {
        let open = try OldDatabaseFile(at: folder.appendingPathComponent("Open.sqlite"), keepsDataInWal: true)
        try insertExample(into: open)
        for number in 20..<60 {
            try insertWorkout(number, start: Double(number) * 1000, into: open)
        }
        // Closing it would move the data into the main file.
        for suffix in ["", "-wal", "-shm"] {
            try FileManager.default.copyItem(atPath: open.url.path + suffix, toPath: oldURL.path + suffix)
        }
        open.close()

        let before = try files(in: oldFolder)
        XCTAssertEqual(before.count, 3)
        try WorkoutImport.run(from: oldURL, to: url)
        XCTAssertEqual(try files(in: oldFolder), before)

        XCTAssertEqual(Array(try files(in: newFolder).keys), ["Workouts.sqlite"])
        let (plans, workouts) = try imported()
        XCTAssertEqual(plans, [examplePlan])
        XCTAssertEqual(workouts, (20..<60).map { workout($0, start: Double($0) * 1000) } + [exampleWorkout])

        try FileManager.default.removeItem(atPath: oldURL.path + "-wal")
        XCTAssertEqual(try OldWorkoutDatabase.read(oldURL).workouts, [])
    }

    func testADamagedFileThrows() throws {
        let old = try OldDatabaseFile(at: oldURL)
        for number in 1...200 {
            try insertWorkout(number, start: Double(number) * 1000, into: old)
        }
        old.close()
        var before = try files(in: oldFolder)
        let intact = try Data(contentsOf: oldURL)
        let pageSize = 4096
        XCTAssertGreaterThan(intact.count, 10 * pageSize)

        var damaged = intact
        let middle = intact.count / pageSize / 2 * pageSize
        damaged.replaceSubrange(middle..<(middle + pageSize), with: Data(repeating: 0x5A, count: pageSize))
        for bytes in [damaged, intact.prefix(6 * pageSize), Data(repeating: 0x5A, count: 100)] {
            try bytes.write(to: oldURL)
            XCTAssertThrowsError(try OldWorkoutDatabase.read(oldURL)) { error in
                guard case OldWorkoutDatabase.Failure.damaged = error else { return XCTFail("\(error)") }
            }
            XCTAssertThrowsError(try WorkoutImport.run(from: oldURL, to: url))
            XCTAssertEqual(try files(in: newFolder), [:])
            before["Old.sqlite"] = bytes
            XCTAssertEqual(try files(in: oldFolder), before)
        }

        try intact.write(to: oldURL)
        try WorkoutImport.run(from: oldURL, to: url)
        XCTAssertEqual(try imported().workouts, (1...200).map { workout($0, start: Double($0) * 1000) })
    }

    // MARK: Repairs

    /// Reads and imports the file, and returns its workouts. All of them have to arrive.
    private func repairedWorkouts(_ old: OldDatabaseFile, repairs: Int = 1) throws -> [WorkoutRecord] {
        old.close()
        let contents = try OldWorkoutDatabase.read(oldURL)
        XCTAssertEqual(contents.repairs.count, repairs, "\(contents.repairs)")
        try WorkoutImport.run(from: oldURL, to: url)
        return try imported().workouts
    }

    func testMissingAndRepeatedIdentifiersAreReplaced() throws {
        let old = try OldDatabaseFile(at: oldURL)
        for number in 1...4 {
            try insertWorkout(number, start: Double(number) * 1000, into: old)
        }
        for table in ["ZWORKOUT", "ZWORKOUTEXERCISE", "ZWORKOUTSET"] {
            try old.execute("UPDATE \(table) SET ZUUID = NULL WHERE Z_PK = 2")
            try old.execute("UPDATE \(table) SET ZUUID = (SELECT ZUUID FROM \(table) WHERE Z_PK = 1) WHERE Z_PK = 3")
        }
        for number in 1...3 {
            try old.insert("ZWORKOUTROUTINE", [
                "Z_PK": number, "ZUUID": number == 2 ? nil : uuid(1), "Z_FOK_WORKOUTPLAN": 0, "ZTITLE": "\(number)",
            ])
            try old.insert("ZWORKOUTROUTINEEXERCISE", [
                "Z_PK": number, "ZUUID": number == 2 ? nil : uuid(1), "ZWORKOUTROUTINE": number,
            ])
            try old.insert("ZWORKOUTROUTINESET", [
                "Z_PK": number, "ZUUID": number == 2 ? nil : uuid(1), "ZWORKOUTROUTINEEXERCISE": number,
            ])
        }
        try old.execute("UPDATE ZWORKOUT SET ZWORKOUTROUTINE = 3 WHERE Z_PK = 4")

        let workouts = try repairedWorkouts(old, repairs: 2)
        let plans = try imported().plans
        XCTAssertEqual(plans.map(\.title), ["1", "2", "3"])
        XCTAssertEqual(workouts[3].planUuid, plans[2].uuid)
        let identifiers = [
            workouts.map(\.uuid),
            workouts.flatMap(\.exercises).map(\.uuid),
            workouts.flatMap(\.exercises).flatMap(\.sets).map(\.uuid),
        ]
        for identifiers in identifiers {
            XCTAssertEqual(identifiers[0], uuid(1))
            XCTAssertEqual(identifiers[3], uuid(4))
            XCTAssertEqual(Set(identifiers).count, 4)
        }
        let planIdentifiers = [
            plans.map(\.uuid),
            plans.flatMap(\.exercises).map(\.uuid),
            plans.flatMap(\.exercises).flatMap(\.sets).map(\.uuid),
        ]
        for identifiers in planIdentifiers {
            XCTAssertEqual(identifiers[0], uuid(1))
            XCTAssertEqual(Set(identifiers).count, 3)
        }
        XCTAssertEqual(workouts.map(\.start), (1...4).map { date(Double($0) * 1000) })
    }

    func testPartsWithoutAParentAreLeftOut() throws {
        let old = try OldDatabaseFile(at: oldURL)
        for number in 1...3 {
            try insertWorkout(number, start: Double(number) * 1000, into: old)
            try old.insert("ZWORKOUTROUTINE", ["Z_PK": number, "ZUUID": uuid(number), "ZTITLE": "\(number)"])
            try old.insert("ZWORKOUTROUTINEEXERCISE", [
                "Z_PK": number, "ZUUID": uuid(number), "ZWORKOUTROUTINE": number,
            ])
            try old.insert("ZWORKOUTROUTINESET", [
                "Z_PK": number, "ZUUID": uuid(number), "ZWORKOUTROUTINEEXERCISE": number,
            ])
        }
        try old.execute("UPDATE ZWORKOUTEXERCISE SET ZWORKOUT = 99 WHERE Z_PK = 2")
        try old.execute("UPDATE ZWORKOUTSET SET ZWORKOUTEXERCISE = NULL WHERE Z_PK = 3")
        try old.execute("UPDATE ZWORKOUTROUTINEEXERCISE SET ZWORKOUTROUTINE = NULL WHERE Z_PK = 2")
        try old.execute("UPDATE ZWORKOUTROUTINESET SET ZWORKOUTROUTINEEXERCISE = 99 WHERE Z_PK = 3")

        let workouts = try repairedWorkouts(old, repairs: 4)
        XCTAssertEqual(workouts.map(\.exercises.count), [1, 0, 1])
        XCTAssertEqual(workouts[0], workout(1, start: 1000))
        XCTAssertEqual(workouts[2].exercises[0].sets, [])
        let plans = try imported().plans
        XCTAssertEqual(plans.map(\.exercises.count), [1, 0, 1])
        XCTAssertEqual(plans[0].exercises[0].sets.count, 1)
        XCTAssertEqual(plans[2].exercises[0].sets.count, 0)
    }

    func testWorkoutsWithoutAStart() throws {
        let old = try OldDatabaseFile(at: oldURL)
        for number in 1...3 {
            try insertWorkout(number, start: Double(number) * 1000, into: old)
        }
        try old.execute("UPDATE ZWORKOUT SET ZSTART = NULL WHERE Z_PK = 1")
        try old.execute("UPDATE ZWORKOUT SET ZSTART = NULL, ZEND = NULL WHERE Z_PK = 2")

        // The exercise and the set of the workout that is left out count too.
        let workouts = try repairedWorkouts(old, repairs: 4)
        var first = workout(1, start: 1000)
        first.start = first.end
        XCTAssertEqual(workouts, [first, workout(3, start: 3000)])
    }

    func testFinishedWorkoutsWithAWrongEnd() throws {
        let old = try OldDatabaseFile(at: oldURL)
        for number in 1...4 {
            try insertWorkout(number, start: Double(number) * 1000, into: old)
        }
        try insertSet(11, of: 1, order: 2048, completedAt: 1400, into: old)
        try insertSet(12, of: 1, order: 3072, completedAt: 1200, into: old)
        try old.execute("UPDATE ZWORKOUT SET ZEND = NULL WHERE Z_PK IN (1, 2)")
        try old.execute("UPDATE ZWORKOUTSET SET ZCOMPLETEDAT = NULL WHERE Z_PK = 2")
        try old.execute("UPDATE ZWORKOUT SET ZEND = 2999 WHERE Z_PK = 3")
        try old.execute("UPDATE ZWORKOUT SET ZEND = 3999 WHERE Z_PK = 4")
        try old.execute("UPDATE ZWORKOUTSET SET ZCOMPLETEDAT = 3500 WHERE Z_PK = 4")

        let workouts = try repairedWorkouts(old, repairs: 2)
        XCTAssertEqual(workouts.map(\.end), [date(1400), date(2000), date(3060), date(4000)])
        XCTAssertEqual(workouts.map(\.start), [date(1000), date(2000), date(3000), date(4000)])
    }

    func testUncompletedSetsOfFinishedWorkoutsAreLeftOut() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertWorkout(1, start: 1000, into: old)
        try insertSet(2, of: 1, order: 2048, into: old)
        try insertSet(3, of: 1, order: 3072, into: old)
        XCTAssertEqual(try repairedWorkouts(old), [workout(1, start: 1000)])
    }

    func testOnlyTheNewestCurrentWorkoutStaysCurrent() throws {
        let old = try OldDatabaseFile(at: oldURL)
        for number in 1...4 {
            try insertWorkout(number, start: Double(5 - number) * 1000, into: old)
            try insertSet(number + 10, of: number, order: 2048, into: old)
        }
        try old.execute("DELETE FROM ZWORKOUTSET WHERE Z_PK = 11")
        try old.execute("UPDATE ZWORKOUT SET ZISCURRENTWORKOUT = 1, ZEND = NULL WHERE Z_PK > 1")

        let workouts = try repairedWorkouts(old, repairs: 3)
        XCTAssertEqual(workouts.map(\.uuid), [4, 3, 2, 1].map(uuid))
        XCTAssertEqual(workouts.map(\.isCurrentWorkout), [false, false, true, false])
        XCTAssertEqual(workouts.map(\.end), [date(1060), date(2060), nil, date(4600)])
        XCTAssertEqual(
            workouts.map { $0.exercises[0].sets.map(\.isCompleted) },
            [[true], [true], [true, false], [true]]
        )
    }

    func testACurrentWorkoutThatEndsBeforeItsStart() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertWorkout(1, start: 1000, into: old)
        try old.execute("UPDATE ZWORKOUT SET ZISCURRENTWORKOUT = 1, ZEND = 900")
        let workouts = try repairedWorkouts(old)
        XCTAssertEqual(workouts.map(\.isCurrentWorkout), [true])
        XCTAssertEqual(workouts.map(\.end), [nil])
    }

    func testValuesThatCannotBeReadDoNotStopTheImport() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertWorkout(1, start: 1000, into: old)
        try insertWorkout(2, start: 2000, into: old)
        try old.execute("UPDATE ZWORKOUTSET SET ZREPETITIONS = -5, ZMAXTARGETREPETITIONS = 40000 WHERE Z_PK = 1")
        try old.execute("UPDATE ZWORKOUTSET SET ZWEIGHT = 'heavy', ZDURATION = 9e999 WHERE Z_PK = 1")
        try old.execute("UPDATE ZWORKOUTEXERCISE SET ZEXERCISEUUID = x'0102' WHERE Z_PK = 1")
        try old.execute("UPDATE ZWORKOUT SET ZWORKOUTROUTINE = 99, ZTITLE = CAST(x'41FF00420A' AS TEXT) WHERE Z_PK = 1")

        let workouts = try repairedWorkouts(old, repairs: 2)
        XCTAssertEqual(workouts[0].title, "A\u{FFFD}B\n")
        XCTAssertNil(workouts[0].planUuid)
        XCTAssertNil(workouts[0].exercises[0].exerciseUuid)
        XCTAssertEqual(workouts[0].exercises[0].sets, [WorkoutSetRecord(uuid: uuid(1), completedAt: date(1060))])
        XCTAssertEqual(workouts[1], workout(2, start: 2000))
    }

    func testRepairsTellNothingAPersonTyped() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertExample(into: old)
        try old.execute("UPDATE ZWORKOUT SET ZTITLE = 'Private', ZCOMMENT = 'Private', ZEND = NULL")
        try old.execute("UPDATE ZWORKOUTSET SET ZISCOMPLETED = 0, ZCOMMENT = 'Private', ZWEIGHT = 7777")
        old.close()
        let repairs = try OldWorkoutDatabase.read(oldURL).repairs.joined()
        XCTAssertFalse(repairs.isEmpty)
        XCTAssertFalse(repairs.contains("Private"))
        XCTAssertFalse(repairs.contains("7777"))
    }

    // MARK: Importing

    func testAnEmptyDatabase() throws {
        try OldDatabaseFile(at: oldURL).close()
        try WorkoutImport.run(from: oldURL, to: url)
        XCTAssertEqual(try imported().plans, [])
        XCTAssertEqual(try imported().workouts, [])
    }

    func testMoreThanOnePortion() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertExample(into: old)
        for number in 100..<350 {
            try insertWorkout(number, start: Double(number) * 1000, into: old)
        }
        try old.execute("UPDATE ZWORKOUT SET ZWORKOUTROUTINE = 7")
        old.close()
        let before = try files(in: oldFolder)

        try WorkoutImport.run(from: oldURL, to: url)
        XCTAssertEqual(try files(in: oldFolder), before)
        XCTAssertEqual(Array(try files(in: newFolder).keys), ["Workouts.sqlite"])
        let expected = (100..<350).map { number in
            var workout = workout(number, start: Double(number) * 1000)
            workout.planUuid = uuid(2)
            return workout
        }
        XCTAssertEqual(try imported().workouts, expected + [exampleWorkout])
    }

    func testAnInterruptedAttemptStartsOver() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertExample(into: old)
        old.close()
        for suffix in ["", "-journal", "-wal", "-shm"] {
            try Data("Half a database".utf8).write(to: URL(fileURLWithPath: url.path + ".import" + suffix))
        }
        let copyFolder = URL(fileURLWithPath: url.path + ".import-copy")
        try FileManager.default.createDirectory(at: copyFolder, withIntermediateDirectories: true)
        try Data("Half a copy".utf8).write(to: copyFolder.appendingPathComponent("workouts.sqlite"))

        try WorkoutImport.run(from: oldURL, to: url)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: newFolder.path), ["Workouts.sqlite"])
        XCTAssertEqual(try imported().workouts, [exampleWorkout])
    }

    func testStrayFilesOfAMissingDatabaseDoNoHarm() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertExample(into: old)
        old.close()
        for suffix in ["-wal", "-shm", "-journal"] {
            try Data(repeating: 7, count: 10000).write(to: URL(fileURLWithPath: url.path + suffix))
        }
        try WorkoutImport.run(from: oldURL, to: url)
        XCTAssertEqual(try imported().workouts, [exampleWorkout])
    }

    func testAnExistingDatabaseIsNeverReplaced() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertExample(into: old)
        old.close()
        try Data("Something else".utf8).write(to: url)
        let before = try files(in: newFolder)
        XCTAssertThrowsError(try WorkoutImport.run(from: oldURL, to: url)) { error in
            guard case WorkoutImport.Failure.destinationExists = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try files(in: newFolder), before)
    }

    func testAMissingOldDatabase() throws {
        XCTAssertThrowsError(try WorkoutImport.run(from: oldURL, to: url))
        XCTAssertEqual(try files(in: newFolder), [:])
    }

    func testTheStoreImportsOnce() throws {
        let old = try OldDatabaseFile(at: oldURL)
        try insertExample(into: old)
        old.close()
        let before = try files(in: oldFolder)

        let store = WorkoutStore(url: url, importingFrom: oldURL)
        let context = store.viewContext
        let request: NSFetchRequest<Workout> = Workout.fetchRequest()
        let workout = try XCTUnwrap(try context.fetch(request).first)
        XCTAssertEqual(WorkoutRecord(workout), exampleWorkout)
        XCTAssertEqual(workout.plan.map { PlanRecord($0) }, examplePlan)
        context.delete(workout)
        try context.save()

        let again = WorkoutStore(url: url, importingFrom: oldURL)
        XCTAssertEqual(try again.viewContext.count(for: request), 0)
        XCTAssertEqual(try files(in: oldFolder), before)
        for store in [store, again] {
            store.viewContext.reset()
            let coordinator = store.persistentContainer.persistentStoreCoordinator
            try coordinator.persistentStores.forEach(coordinator.remove)
        }
    }
}

/// A database file of the old app.
private final class OldDatabaseFile {
    struct SQLError: Error {
        let message: String
    }

    let url: URL
    private var handle: OpaquePointer?
    private var columns: [String: Set<String>] = [:]

    private static let tables: [(name: String, columns: [String])] = [
        ("ZWORKOUT", [
            "Z_PK INTEGER PRIMARY KEY", "Z_ENT INTEGER", "Z_OPT INTEGER", "ZISCURRENTWORKOUT INTEGER",
            "ZWORKOUTROUTINE INTEGER", "ZEND TIMESTAMP", "ZSESSIONEFFORT FLOAT", "ZSTART TIMESTAMP",
            "ZCOMMENT VARCHAR", "ZHEALTHEXPORTSTATE VARCHAR", "ZIMPORTSOURCE VARCHAR", "ZTITLE VARCHAR", "ZUUID BLOB",
        ]),
        ("ZWORKOUTEXERCISE", [
            "Z_PK INTEGER PRIMARY KEY", "Z_ENT INTEGER", "Z_OPT INTEGER", "ZWORKOUT INTEGER", "Z_FOK_WORKOUT INTEGER",
            "ZRESTTIMERDURATION FLOAT", "ZCOMMENT VARCHAR", "ZEXERCISEUUID BLOB", "ZSUPERSETUUID BLOB", "ZUUID BLOB",
        ]),
        ("ZWORKOUTSET", [
            "Z_PK INTEGER PRIMARY KEY", "Z_ENT INTEGER", "Z_OPT INTEGER", "ZISCOMPLETED INTEGER",
            "ZMAXTARGETREPETITIONS INTEGER", "ZMINTARGETREPETITIONS INTEGER", "ZREPETITIONS INTEGER",
            "ZWORKOUTEXERCISE INTEGER", "Z_FOK_WORKOUTEXERCISE INTEGER", "ZCOMPLETEDAT TIMESTAMP", "ZDISTANCE FLOAT",
            "ZDURATION FLOAT", "ZRPE FLOAT", "ZWEIGHT FLOAT", "ZCOMMENT VARCHAR", "ZTAG VARCHAR", "ZUUID BLOB",
        ]),
        ("ZWORKOUTPLAN", [
            "Z_PK INTEGER PRIMARY KEY", "Z_ENT INTEGER", "Z_OPT INTEGER", "ZTITLE VARCHAR", "ZUUID BLOB",
        ]),
        ("ZWORKOUTROUTINE", [
            "Z_PK INTEGER PRIMARY KEY", "Z_ENT INTEGER", "Z_OPT INTEGER", "ZWORKOUTPLAN INTEGER",
            "Z_FOK_WORKOUTPLAN INTEGER", "ZCOMMENT VARCHAR", "ZTITLE VARCHAR", "ZUUID BLOB",
        ]),
        ("ZWORKOUTROUTINEEXERCISE", [
            "Z_PK INTEGER PRIMARY KEY", "Z_ENT INTEGER", "Z_OPT INTEGER", "ZWORKOUTROUTINE INTEGER",
            "Z_FOK_WORKOUTROUTINE INTEGER", "ZRESTTIMERDURATION FLOAT", "ZCOMMENT VARCHAR", "ZEXERCISEUUID BLOB",
            "ZSUPERSETUUID BLOB", "ZUUID BLOB",
        ]),
        ("ZWORKOUTROUTINESET", [
            "Z_PK INTEGER PRIMARY KEY", "Z_ENT INTEGER", "Z_OPT INTEGER", "ZMAXREPETITIONS INTEGER",
            "ZMINREPETITIONS INTEGER", "ZWORKOUTROUTINEEXERCISE INTEGER", "Z_FOK_WORKOUTROUTINEEXERCISE INTEGER",
            "ZDURATION FLOAT", "ZWEIGHT FLOAT", "ZCOMMENT VARCHAR", "ZTAG VARCHAR", "ZUUID BLOB",
        ]),
    ]

    /// `missing` has names of tables, and of columns like "ZWORKOUT.ZTITLE".
    init(at url: URL, without missing: Set<String> = [], keepsDataInWal: Bool = false) throws {
        self.url = url
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else { throw error() }
        try execute("PRAGMA page_size = 4096")
        try execute("PRAGMA journal_mode = WAL")
        for table in Self.tables where !missing.contains(table.name) {
            let definitions = table.columns.filter { definition in
                !missing.contains("\(table.name).\(definition.prefix { $0 != " " })")
            }
            columns[table.name] = Set(definitions.map { String($0.prefix { $0 != " " }) })
            try execute("CREATE TABLE \(table.name) (\(definitions.joined(separator: ", ")))")
        }
        if keepsDataInWal {
            try execute("PRAGMA wal_checkpoint(TRUNCATE)")
            try execute("PRAGMA wal_autocheckpoint = 0")
        }
    }

    deinit {
        close()
    }

    func close() {
        sqlite3_close(handle)
        handle = nil
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    /// Values for columns that this file doesn't have are left out.
    func insert(_ table: String, _ values: [String: Any?]) throws {
        let values = values.filter { columns[table]?.contains($0.key) == true }
        let marks = Array(repeating: "?", count: values.count).joined(separator: ", ")
        let sql = "INSERT INTO \(table) (\(values.keys.joined(separator: ", "))) VALUES (\(marks))"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw error() }
        defer { sqlite3_finalize(statement) }
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in zip(Int32(1)..., values.values) {
            switch value {
            case let value as Int: sqlite3_bind_int64(statement, index, Int64(value))
            case let value as Double: sqlite3_bind_double(statement, index, value)
            case let value as Date: sqlite3_bind_double(statement, index, value.timeIntervalSinceReferenceDate)
            case let value as String: sqlite3_bind_text(statement, index, value, -1, copied)
            case let value as UUID:
                _ = withUnsafeBytes(of: value.uuid) { sqlite3_bind_blob(statement, index, $0.baseAddress, 16, copied) }
            default: sqlite3_bind_null(statement, index)
            }
        }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw error() }
    }

    private func error() -> SQLError {
        SQLError(message: String(cString: sqlite3_errmsg(handle)))
    }
}
