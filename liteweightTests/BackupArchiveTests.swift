// Tests that backup files of every version open, that a backup comes back complete, and that a failed restore changes nothing.

import CoreData
import WorkoutDataKit
import XCTest
@testable import liteweight

final class BackupArchiveTests: XCTestCase {
    /// Everything a backup is made of and restored into, new and empty.
    private struct Phone {
        let container: NSPersistentContainer
        let store: ExerciseStore
        let suites: [String]
        let shared, tracking, notes, settings: UserDefaults

        var context: NSManagedObjectContext { container.viewContext }

        func backup(includesBodyMeasurements: Bool = true, from context: NSManagedObjectContext? = nil) throws -> Data {
            try LiteweightBackup.createBackupData(
                managedObjectContext: context ?? self.context, exerciseStore: store,
                includesBodyMeasurements: includesBodyMeasurements, userDefaults: shared, trackingDefaults: tracking,
                notesDefaults: notes, settingsDefaults: settings)
        }

        func restore(_ data: Data, saveParent: ((NSManagedObjectContext) throws -> Void)? = nil) throws {
            try LiteweightBackup.restoreBackupData(
                data: data, managedObjectContext: context, exerciseStore: store, userDefaults: shared,
                trackingDefaults: tracking, notesDefaults: notes, settingsDefaults: settings, saveParent: saveParent)
        }
    }

    private struct Failure: Error {}

    private var suites: [String] = []
    private var folder: URL!
    /// Any exercise of the catalog, to make own ones from.
    private var sample: Exercise!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("BackupArchiveTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let catalog = try ExerciseStore(customExercisesURL: nil, userDefaults: makeDefaults("catalog")).exercisesByUUID.values
        sample = try XCTUnwrap(catalog.min { $0.uuid.uuidString < $1.uuid.uuidString })
    }

    override func tearDownWithError() throws {
        for suite in suites {
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        suites = []
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Versions

    func testVersion1GetsIdentifiers() throws {
        let phone = try makePhone()
        try phone.restore(Data("""
        {
            "version": 1,
            "date": "2020-03-01T18:30:00Z",
            "customExercises": [],
            "workouts": [{
                "start": "2020-02-29T17:00:00Z",
                "end": "2020-02-29T18:00:00Z",
                "exercises": [
                    {"exerciseUuid": "\(id(100))", "sets": [{"repetitions": 8, "weight": 60}, {"repetitions": 6, "weight": 62.5}]},
                    {"exerciseUuid": "\(id(101))", "sets": [{"repetitions": 12, "weight": 20}]}
                ]
            }]
        }
        """.utf8))

        let workout = try XCTUnwrap(finishedWorkouts(on: phone).first)
        XCTAssertEqual(workout.start, date("2020-02-29T17:00:00Z"))
        XCTAssertEqual(workout.end, date("2020-02-29T18:00:00Z"))
        XCTAssertFalse(workout.isCurrentWorkout)
        XCTAssertEqual(workout.exercises.map(\.exerciseUuid), [id(100), id(101)])
        XCTAssertEqual(workout.exercises.map { $0.sets.map(\.repetitionsValue) }, [[8, 6], [12]])
        XCTAssertEqual(workout.exercises.map { $0.sets.map(\.weightValue) }, [[60, 62.5], [20]])
        XCTAssertNotNil(workout.uuid)
        let identifiers = workout.exercises.map(\.uuid) + workout.exercises.flatMap { $0.sets.map(\.uuid) }
        XCTAssertEqual(Set(identifiers.compactMap { $0 }).count, 5)
    }

    func testVersion2KeepsWorkoutIdentifiers() throws {
        let phone = try makePhone()
        try phone.restore(Data("""
        {
            "version": 2,
            "date": "2020-05-01T18:30:00Z",
            "customExercises": [],
            "workouts": [
                {"uuid": "\(id(1))", "start": "2020-04-02T17:00:00Z", "end": "2020-04-02T18:00:00Z",
                 "exercises": [{"exerciseUuid": "\(id(100))", "sets": [{"repetitions": 8, "weight": 60}]}]},
                {"uuid": "\(id(2))", "start": "2020-04-01T17:00:00Z", "end": "2020-04-01T18:00:00Z", "exercises": []}
            ]
        }
        """.utf8))
        XCTAssertEqual(try finishedWorkouts(on: phone).map(\.uuid), [id(1), id(2)])
    }

    func testVersion3BringsPlansAndIdentifiersForEverything() throws {
        let phone = try makePhone()
        let own = try ownExercise(id(50), title: "Cable Twist")
        try phone.restore(Data("""
        {
            "version": 3,
            "date": "2020-08-01T18:30:00Z",
            "customExercises": [\(String(decoding: JSONEncoder().encode(own), as: UTF8.self))],
            "workoutPlans": [{
                "uuid": "\(id(60))",
                "title": "Spring",
                "routines": [
                    {"uuid": "\(id(61))", "title": "Legs", "exercises": [
                        {"uuid": "\(id(62))", "exerciseUuid": "\(id(100))", "sets": [{"uuid": "\(id(63))"}, {"uuid": "\(id(64))"}]}
                    ]},
                    {"uuid": "\(id(65))", "exercises": []}
                ]
            }],
            "workouts": [{
                "uuid": "\(id(1))",
                "start": "2020-07-01T17:00:00Z",
                "end": "2020-07-01T18:00:00Z",
                "routineUuid": "\(id(61))",
                "exercises": [
                    {"uuid": "\(id(2))", "exerciseUuid": "\(id(50))", "sets": [{"uuid": "\(id(3))", "repetitions": 5, "weight": 80}]}
                ]
            }]
        }
        """.utf8))

        XCTAssertEqual(phone.store.customExercises, [own])
        let plans = try self.plans(on: phone)
        XCTAssertEqual(plans.map(\.uuid), [id(61), id(65)])
        XCTAssertEqual(plans.map(\.title), ["Legs", "Workout B"])
        XCTAssertEqual(plans[0].exercises.map(\.uuid), [id(62)])
        XCTAssertEqual(plans[0].exercises[0].sets.map(\.uuid), [id(63), id(64)])
        let workout = try XCTUnwrap(finishedWorkouts(on: phone).first)
        XCTAssertEqual(workout.uuid, id(1))
        XCTAssertEqual(workout.plan?.uuid, id(61))
        XCTAssertEqual(workout.exercises.map(\.uuid), [id(2)])
        XCTAssertEqual(workout.exercises[0].sets.map(\.uuid), [id(3)])
    }

    func testVersion4CarriesBodyMeasurements() throws {
        let measurements = Data("measurements".utf8)
        let json = """
        {
            "version": 4,
            "date": "2021-01-01T18:30:00Z",
            "customExercises": [],
            "workoutPlans": [],
            "workouts": [],
            "bodyMeasurementsData": "\(measurements.base64EncodedString())"
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(BackupArchive.self, from: Data(json.utf8))
        XCTAssertEqual(archive.bodyMeasurementsData, measurements)
        XCTAssertFalse(archive.leavesOutBodyMeasurements)
        // Whatever these bytes are, they are not body measurements.
        assertRefused(Data(json.utf8), on: try makePhone(), as: .invalidBodyMeasurements)
    }

    func testFilesWithoutBodyMeasurementsLeaveThoseOnThePhone() throws {
        let phone = try makePhone()
        let measurements = Data("measurements".utf8)
        let fileURL = LiteweightBackup.BodyMeasurementStorage.fileURL(for: phone.shared)
        try LiteweightBackup.BodyMeasurementStorage.install(
            measurements, staged: LiteweightBackup.BodyMeasurementStorage.stage(measurements, fileURL: fileURL),
            defaults: phone.shared, fileURL: fileURL)

        for (version, more) in [(3, [:]), (4, [:]), (8, [:]), (8, ["leavesOutBodyMeasurements": true])] {
            let data = try file(version: version, more: more)
            XCTAssertFalse(try BackupArchive.read(data).replacesBodyMeasurements)
            try phone.restore(data)
            XCTAssertEqual(try LiteweightBackup.BodyMeasurementStorage.load(defaults: phone.shared, fileURL: fileURL), measurements)
        }
    }

    func testVersion8() throws {
        let archive = try BackupArchive.read(Data("""
        {
            "version": 8,
            "date": "2026-01-31T06:07:08Z",
            "customExercises": [],
            "workoutPlans": [{"uuid": "\(id(60))", "title": "Workouts", "routines": [{"uuid": "\(id(61))", "title": "Pull", "exercises": []}]}],
            "workouts": [{"uuid": "\(id(1))", "start": "2026-01-30T17:00:00Z", "end": "2026-01-30T18:00:00Z", "exercises": []}],
            "leavesOutBodyMeasurements": true
        }
        """.utf8))
        XCTAssertEqual(archive.version, 8)
        XCTAssertEqual(archive.date, date("2026-01-31T06:07:08Z"))
        XCTAssertEqual(archive.plans.map(\.title), ["Pull"])
        XCTAssertEqual(archive.workouts.map(\.uuid), [id(1)])
        XCTAssertTrue(archive.leavesOutBodyMeasurements)
        XCTAssertNil(archive.trackingPreferences)
        XCTAssertNil(archive.exerciseNotes)
        XCTAssertNil(archive.routineNoteLinks)
        XCTAssertNil(archive.appSettingsData)
    }

    func testUnsupportedVersionsAreNamed() throws {
        let phone = try makePhone()
        assertRefused(Data(#"{"version": 9, "date": 5, "contents": {"workouts": "elsewhere"}}"#.utf8),
                      on: phone, as: .unsupportedVersion(9))
        assertRefused(try file(version: 0), on: phone, as: .unsupportedVersion(0))
    }

    // MARK: Folders and titles

    func testFoldersAreOrderedByTitle() throws {
        let archive = try BackupArchive.read(file(folders: [
            folder("Winter", plans: [plan(1, "a"), plan(2, "b")]),
            folder("Autumn", plans: [plan(3, "c")]),
            folder(nil, plans: [plan(4, "d")]),
            ["uuid": id(90).uuidString, "title": "Bare"],
            folder("Winter", plans: [plan(5, "e")]),
            folder(nil, plans: [plan(6, "f")]),
            folder("", plans: [plan(7, "g")]),
        ]))
        XCTAssertEqual(archive.plans.map(\.uuid), [id(4), id(6), id(7), id(3), id(1), id(2), id(5)])
    }

    func testPlansWithoutTitleAreNamedByTheirPlace() throws {
        let many = (0..<54).map { plan($0 + 1, $0 == 1 ? "Arms" : nil) }
        let archive = try BackupArchive.read(file(folders: [
            folder("One", plans: many), folder("Two", plans: [plan(99, nil)]),
        ]))
        let titles = archive.plans.map(\.title)
        XCTAssertEqual(titles.prefix(3), ["Workout A", "Arms", "Workout C"])
        XCTAssertEqual(titles[25...27], ["Workout Z", "Workout AA", "Workout AB"])
        XCTAssertEqual(titles[51...], ["Workout AZ", "Workout BA", "Workout BB", "Workout A"])
    }

    // MARK: Damaged files

    func testUnreadablePartsMakeTheFileUnreadable() throws {
        let phone = try makePhone()
        var files = [Data(), Data("no backup".utf8), try file(more: ["version": "8"])]
        for key in ["version", "date", "customExercises", "workouts"] {
            files.append(try file(more: [key: NSNull()]))
        }
        for key in ["date", "customExercises", "workoutPlans", "workouts", "bodyMeasurementsData", "leavesOutBodyMeasurements",
                    "trackingPreferences", "exerciseNotes", "routineNoteLinks"] {
            files.append(try file(more: [key: 5]))
        }
        for data in files {
            try assertNothingChanges(on: phone) {
                XCTAssertThrowsError(try phone.restore(data)) { error in
                    XCTAssertFalse(error is LiteweightBackup.RestoreValidationError, "\(error)")
                }
            }
        }
    }

    func testUnreadableSettingsCountAsMissing() throws {
        for value: Any in [5, "not base64!", ["a": 1]] {
            XCTAssertNil(try BackupArchive.read(file(more: ["appSettingsData": value])).appSettingsData)
        }
    }

    func testIdentifiersAppearOnce() throws {
        let phone = try makePhone()
        let own = try json(ownExercise(id(1), title: "Cable Twist"))
        let twice: [[String: Any]] = [
            ["customExercises": [own, own]],
            ["customExercises": [own], "workouts": [workout(1)]],
            ["workouts": [workout(1), workout(1)]],
            ["workouts": [workout(1, exercises: [exercise(1)])]],
            ["workouts": [workout(2, exercises: [exercise(1)]), workout(3, exercises: [exercise(1)])]],
            ["workouts": [workout(2, exercises: [exercise(3, sets: [1, 1])])]],
            ["workouts": [workout(2, exercises: [exercise(1, sets: [4])]), workout(3, exercises: [exercise(5, sets: [1])])]],
            ["workoutPlans": [folder("One", plans: [plan(1, "a")]), folder("Two", plans: [plan(1, "b")])]],
            ["workoutPlans": [folder("One", plans: [plan(1, "a")])], "workouts": [workout(1)]],
            ["workoutPlans": [folder("One", plans: [plan(2, "a", exercises: [exercise(3, sets: [1])])])],
             "workouts": [workout(4, exercises: [exercise(5, sets: [1])])]],
        ]
        for parts in twice {
            assertRefused(try file(more: parts), on: phone, as: .duplicateIdentifier(id(1)))
        }
    }

    func testPlansOfWorkoutsAreInTheFile() throws {
        let data = try file(folders: [folder("One", plans: [plan(1, "a")])], workouts: [workout(2, plan: 1), workout(3, plan: 9)])
        assertRefused(data, on: try makePhone(), as: .unknownPlan(id(9)))
    }

    // MARK: Creating

    func testBackupHasFinishedWorkoutsNewestFirst() throws {
        let phone = try makePhone()
        let starts = ["2026-02-01T10:00:00Z", "2026-02-03T10:00:00Z", "2026-02-02T10:00:00Z"].map(date)
        let workouts = starts.map { start in
            let workout = addFinishedWorkout(to: phone.context)
            setTimes(of: workout, start: start)
            return workout
        }
        _ = addCurrentWorkout(to: phone.context)
        try phone.context.save()

        let archive = try BackupArchive.read(phone.backup())
        XCTAssertEqual(archive.workouts.map(\.uuid), [1, 2, 0].map { workouts[$0].uuid })
        XCTAssertEqual(archive.version, LiteweightBackup.currentVersion)
        XCTAssertEqual(archive.date.timeIntervalSinceNow, 0, accuracy: 60)
    }

    /// Earlier versions of the app read exactly these keys.
    func testWrittenKeys() throws {
        let phone = try makePhone()
        _ = addFinishedWorkout(to: phone.context)
        try phone.context.save()
        let settings: Set = ["appSettingsData"]
        let always: Set = ["version", "date", "customExercises", "workoutPlans", "workouts", "trackingPreferences",
                           "exerciseNotes", "routineNoteLinks"]

        var written = try object(phone.backup())
        XCTAssertEqual(Set(written.keys).subtracting(settings), always)
        XCTAssertEqual(written["version"] as? Int, 8)
        XCTAssertNotNil(ISO8601DateFormatter().date(from: try XCTUnwrap(written["date"] as? String)))
        XCTAssertEqual((written["workoutPlans"] as? [Any])?.count, 0)
        XCTAssertEqual((written["workouts"] as? [Any])?.count, 1)

        for number in 1...2 {
            let record = try JSONDecoder().decode(PlanRecord.self, from: JSONSerialization.data(withJSONObject: plan(number, "Plan \(number)")))
            _ = record.insert(into: phone.context, position: number - 1)
        }
        try phone.context.save()
        written = try object(phone.backup(includesBodyMeasurements: false))
        XCTAssertEqual(Set(written.keys).subtracting(settings), always.union(["leavesOutBodyMeasurements"]))
        XCTAssertEqual(written["leavesOutBodyMeasurements"] as? Bool, true)
        let folders = try XCTUnwrap(written["workoutPlans"] as? [[String: Any]])
        XCTAssertEqual(folders.count, 1)
        XCTAssertEqual(Set(folders[0].keys), ["uuid", "title", "routines"])
        XCTAssertNotNil(UUID(uuidString: try XCTUnwrap(folders[0]["uuid"] as? String)))
        XCTAssertEqual(folders[0]["title"] as? String, "Workouts")
        XCTAssertEqual((folders[0]["routines"] as? [[String: Any]])?.map { $0["title"] as? String }, ["Plan 1", "Plan 2"])
    }

    func testBodyMeasurementsAreWrittenUnlessLeftOut() throws {
        let phone = try makePhone()
        let measurements = Data("measurements".utf8)
        let fileURL = LiteweightBackup.BodyMeasurementStorage.fileURL(for: phone.shared)
        try LiteweightBackup.BodyMeasurementStorage.install(
            measurements, staged: LiteweightBackup.BodyMeasurementStorage.stage(measurements, fileURL: fileURL),
            defaults: phone.shared, fileURL: fileURL)
        XCTAssertEqual(try object(phone.backup())["bodyMeasurementsData"] as? String, measurements.base64EncodedString())
        XCTAssertNil(try object(phone.backup(includesBodyMeasurements: false))["bodyMeasurementsData"])
    }

    // MARK: There and back

    func testThereAndBack() throws {
        let old = try makePhone()
        try fill(old)
        // Two that started within the same second, for which the file has the same date.
        for (number, fraction) in [(90, 0.2), (91, 0.8)] {
            let workout = addFinishedWorkout(to: old.context)
            workout.uuid = id(number)
            setTimes(of: workout, start: date("2026-02-01T10:00:00Z").addingTimeInterval(fraction))
        }
        try old.context.save()

        let new = try makePhone()
        let data = try old.backup()
        try new.restore(data)
        XCTAssertFalse(new.context.hasChanges)
        XCTAssertEqual(try comparable(new.backup()), try comparable(data))
        XCTAssertEqual(try comparable(new.backup(from: secondContext(of: new))), try comparable(data))
        XCTAssertEqual(new.store.customExercises, old.store.customExercises)
        XCTAssertEqual(try finishedWorkouts(on: new).filter { $0.plan != nil }.count, 1)
    }

    func testRestoreReplacesWhatIsThere() throws {
        let phone = try makePhone()
        try fill(phone)
        let data = try file(workouts: [workout(1, exercises: [exercise(2, sets: [3])])])
        // Twice, since the second time the same identifiers are already there.
        for _ in 0..<2 {
            try phone.restore(data)
            XCTAssertEqual(try finishedWorkouts(on: phone).map(\.uuid), [id(1)])
            XCTAssertEqual(try plans(on: phone), [])
            XCTAssertEqual(phone.store.customExercises, [])
        }
    }

    // MARK: A workout in progress

    func testWorkoutInProgressStays() throws {
        let phone = try makePhone()
        let (current, own) = try startWorkout(on: phone)
        let before = WorkoutRecord(current, exerciseName: { _ in nil })
        let other = try ownExercise(id(51), title: "Sled Push")
        var flag = false

        try phone.restore(file(customExercises: [other], folders: [folder("One", plans: [plan(1, "New title")])],
                               workouts: [workout(2, plan: 1)])) { context in
            flag = LiteweightBackup.restoringBackupData
            try context.save()
        }

        XCTAssertTrue(flag)
        XCTAssertFalse(LiteweightBackup.restoringBackupData)
        XCTAssertEqual(try phone.context.fetch(Workout.currentWorkoutFetchRequest), [current])
        XCTAssertEqual(WorkoutRecord(current, exerciseName: { _ in nil }), before)
        XCTAssertEqual(current.plan?.uuid, id(1))
        XCTAssertEqual(try plans(on: phone).map(\.title), ["New title"])
        XCTAssertEqual(phone.store.customExercises, [other, own])
        XCTAssertEqual(try finishedWorkouts(on: phone).map(\.uuid), [id(2)])
        XCTAssertFalse(phone.context.hasChanges)

        // The same exercise in the file is no conflict, and is not added a second time.
        try phone.restore(file(customExercises: [own, other]))
        XCTAssertEqual(phone.store.customExercises, [own, other])
        XCTAssertNil(current.plan)
        XCTAssertEqual(current.exercises.count, before.exercises.count)
    }

    func testWorkoutInProgressMayBeUnsaved() throws {
        let phone = try makePhone()
        let current = addCurrentWorkout(to: phone.context)
        current.start = date("2026-02-01T10:00:00Z")
        let before = WorkoutRecord(current, exerciseName: { _ in nil })
        try assertNothingChanges(on: phone, storeIsUpToDate: false) {
            XCTAssertThrowsError(try phone.restore(file(workouts: [workout(2)])) { _ in throw Failure() })
        }
        XCTAssertTrue(current.hasChanges)
        try phone.restore(file(workouts: [workout(2)]))
        XCTAssertEqual(WorkoutRecord(current, exerciseName: { _ in nil }), before)
        XCTAssertFalse(current.hasChanges)
    }

    func testIdentifiersOfTheWorkoutInProgressAreTaken() throws {
        let phone = try makePhone()
        let (current, _) = try startWorkout(on: phone)
        let exerciseInProgress = try XCTUnwrap(current.exercises.first)
        let setInProgress = try XCTUnwrap(exerciseInProgress.sets.first)
        for taken in try [current.uuid, exerciseInProgress.uuid, setInProgress.uuid].map({ try XCTUnwrap($0) }) {
            var asWorkout = workout(2), asExercise = exercise(3), asSet = exercise(4)
            asWorkout["uuid"] = taken.uuidString
            asExercise["uuid"] = taken.uuidString
            asSet["sets"] = [["uuid": taken.uuidString, "repetitions": 5, "weight": 60]]
            for workouts in [[asWorkout], [workout(2, exercises: [asExercise])], [workout(2, exercises: [asSet])]] {
                assertRefused(try file(workouts: workouts), on: phone, as: .duplicateIdentifier(taken))
            }
        }
    }

    func testOwnExercisesOfTheWorkoutInProgressMayNotDiffer() throws {
        let phone = try makePhone()
        let (_, own) = try startWorkout(on: phone)
        let changed = try ownExercise(own.uuid, title: "Another Title")
        XCTAssertNotEqual(changed, own)
        assertRefused(try file(customExercises: [changed]), on: phone, as: .conflictingRetainedCustomExercise(own.uuid))
    }

    // MARK: Failures

    func testFailingSaveChangesNothing() throws {
        let phone = try makePhone()
        try fill(phone)
        _ = try startWorkout(on: phone)
        let data = try file(customExercises: [ownExercise(id(51), title: "Sled Push")],
                            folders: [folder("One", plans: [plan(1, "a")])], workouts: [workout(2, plan: 1)])
        try assertNothingChanges(on: phone) {
            XCTAssertThrowsError(try phone.restore(data) { _ in throw Failure() }) { XCTAssertTrue($0 is Failure) }
        }
        XCTAssertFalse(LiteweightBackup.restoringBackupData)
        // Nothing is left behind that would get in the way of the next try.
        try phone.restore(data)
        XCTAssertEqual(try finishedWorkouts(on: phone).map(\.uuid), [id(2)])
    }

    func testFailingToWriteOwnExercisesChangesNothing() throws {
        // Nothing can be written below something that is a file.
        let occupied = folder.appendingPathComponent("occupied")
        try Data("file".utf8).write(to: occupied)
        let phone = try makePhone(customExercisesURL: occupied.appendingPathComponent("exercises.json"))
        _ = addFinishedWorkout(to: phone.context)
        try phone.context.save()
        let data = try file(customExercises: [ownExercise(id(51), title: "Sled Push")], workouts: [workout(2)])
        try assertNothingChanges(on: phone) {
            XCTAssertThrowsError(try phone.restore(data))
        }
    }

    // MARK: Helpers

    private func makePhone(customExercisesURL: URL? = nil) throws -> Phone {
        let defaults = try ["shared", "tracking", "notes", "settings"].map(makeDefaults)
        let url = customExercisesURL ?? folder.appendingPathComponent("\(UUID().uuidString).json")
        return Phone(container: makeTestContainer(), store: ExerciseStore(customExercisesURL: url, userDefaults: defaults[0]),
                     suites: suites.suffix(defaults.count), shared: defaults[0], tracking: defaults[1], notes: defaults[2], settings: defaults[3])
    }

    private func makeDefaults(_ use: String) throws -> UserDefaults {
        let name = "BackupArchiveTests-\(use)-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    /// Two finished workouts, one of them from a plan and with an own exercise.
    private func fill(_ phone: Phone) throws {
        let own = try ownExercise(id(70), title: "Cable Twist")
        try phone.store.replaceCustomExercises(with: phone.store.customExercises + [own])
        let records = try JSONDecoder().decode([PlanRecord].self, from: JSONSerialization.data(withJSONObject: [
            plan(71, "Push", exercises: [exercise(72, sets: [73, 74])]), plan(75, "Pull"),
        ]))
        let plans = records.enumerated().map { $1.insert(into: phone.context, position: $0) }
        let first = addFinishedWorkout(to: phone.context), second = addFinishedWorkout(to: phone.context)
        setTimes(of: first, start: date("2026-01-05T10:00:00Z"))
        setTimes(of: second, start: date("2026-01-06T10:00:00Z"))
        second.plan = plans[1]
        second.exercises.first?.exerciseUuid = own.uuid
        try phone.context.save()
    }

    private func setTimes(of workout: Workout, start: Date) {
        workout.start = start
        workout.end = start.addingTimeInterval(1800)
    }

    /// Starts a workout from the plan `id(1)`, with an own exercise.
    private func startWorkout(on phone: Phone) throws -> (workout: Workout, own: Exercise) {
        let own = try ownExercise(id(80), title: "Rope Climb")
        try phone.store.replaceCustomExercises(with: phone.store.customExercises + [own])
        let record = try JSONDecoder().decode(PlanRecord.self, from: JSONSerialization.data(withJSONObject: plan(1, "Old title")))
        let current = addCurrentWorkout(to: phone.context)
        current.plan = record.insert(into: phone.context, position: 9)
        try XCTUnwrap(current.exercises.first).exerciseUuid = own.uuid
        try phone.context.save()
        return (current, own)
    }

    private func finishedWorkouts(on phone: Phone) throws -> [Workout] {
        try LiteweightBackup.allWorkouts(in: phone.context)
            .filter { !$0.isCurrentWorkout }
            .sorted { try XCTUnwrap($0.start) > XCTUnwrap($1.start) }
    }

    private func plans(on phone: Phone) throws -> [PlanRecord] {
        try phone.context.fetch(TrainingPlan.listFetchRequest).map { PlanRecord($0, exerciseName: { _ in nil }) }
    }

    /// Sees only what is really saved.
    private func secondContext(of phone: Phone) -> NSManagedObjectContext {
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = phone.container.persistentStoreCoordinator
        return context
    }

    // MARK: Assertions

    private func assertRefused(
        _ data: @autoclosure () throws -> Data, on phone: Phone, as reason: LiteweightBackup.RestoreValidationError,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        do {
            let data = try data()
            try assertNothingChanges(on: phone, file: file, line: line) {
                XCTAssertThrowsError(try phone.restore(data), file: file, line: line) { error in
                    XCTAssertEqual(String(describing: error), String(describing: reason), file: file, line: line)
                }
            }
        } catch {
            XCTFail("\(error)", file: file, line: line)
        }
    }

    private func assertNothingChanges(
        on phone: Phone, storeIsUpToDate: Bool = true, file: StaticString = #filePath, line: UInt = #line, _ action: () throws -> Void
    ) throws {
        func contents(of context: NSManagedObjectContext) throws -> NSDictionary {
            let inProgress = try context.fetch(Workout.currentWorkoutFetchRequest).map { workout in
                var record = WorkoutRecord(workout, exerciseName: { _ in nil })
                // Without an end, the time of writing would take its place and be another one each time.
                XCTAssertNil(record.end)
                record.end = record.start
                return record
            }
            return [
                "backup": try comparable(phone.backup(from: context)),
                "inProgress": try json(inProgress),
                "preferences": phone.suites.map { UserDefaults.standard.persistentDomain(forName: $0) ?? [:] },
            ]
        }
        let before = try contents(of: phone.context), changed = phone.context.hasChanges
        try action()
        XCTAssertEqual(try contents(of: phone.context), before, file: file, line: line)
        XCTAssertEqual(phone.context.hasChanges, changed, file: file, line: line)
        XCTAssertFalse(LiteweightBackup.restoringBackupData, file: file, line: line)
        if storeIsUpToDate {
            XCTAssertEqual(try contents(of: secondContext(of: phone)), before, file: file, line: line)
        }
    }

    /// The backup without what is different each time: the date, the folder's identifier, and the settings, whose bytes
    /// may be in another order.
    private func comparable(_ backup: Data) throws -> NSDictionary {
        var contents = try object(backup)
        contents["date"] = nil
        contents["appSettingsData"] = nil
        contents["workoutPlans"] = (contents["workoutPlans"] as? [[String: Any]])?.map { folder in
            folder.filter { $0.key != "uuid" }
        }
        return contents as NSDictionary
    }

    // MARK: Invented data

    private func id(_ number: Int) -> UUID {
        UUID(uuidString: "0000000A-0000-4000-8000-\(String(format: "%012d", number))")!
    }

    private func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func json(_ value: some Encodable) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }

    /// An exercise of the catalog with another identifier and title.
    private func ownExercise(_ identifier: UUID, title: String) throws -> Exercise {
        var contents = try XCTUnwrap(json(sample) as? [String: Any])
        contents["uuid"] = identifier.uuidString
        contents["title"] = title
        let exercise = try JSONDecoder().decode(Exercise.self, from: JSONSerialization.data(withJSONObject: contents))
        XCTAssertEqual(exercise.uuid, identifier)
        XCTAssertEqual(exercise.title, title)
        return exercise
    }

    private func file(
        version: Int = 8, customExercises: [Exercise] = [], folders: [[String: Any]] = [], workouts: [[String: Any]] = [],
        more: [String: Any] = [:]
    ) throws -> Data {
        let contents: [String: Any] = [
            "version": version, "date": "2026-02-03T04:05:06Z", "customExercises": try json(customExercises),
            "workoutPlans": folders, "workouts": workouts,
        ]
        return try JSONSerialization.data(withJSONObject: contents.merging(more) { $1 })
    }

    private func folder(_ title: String?, plans: [[String: Any]]) -> [String: Any] {
        var folder: [String: Any] = ["uuid": UUID().uuidString, "routines": plans]
        folder["title"] = title
        return folder
    }

    private func plan(_ number: Int, _ title: String?, exercises: [[String: Any]] = []) -> [String: Any] {
        var plan: [String: Any] = ["uuid": id(number).uuidString, "exercises": exercises]
        plan["title"] = title
        return plan
    }

    private func workout(_ number: Int, plan: Int? = nil, exercises: [[String: Any]] = []) -> [String: Any] {
        var workout: [String: Any] = [
            "uuid": id(number).uuidString, "start": "2026-01-02T17:00:00Z", "end": "2026-01-02T18:00:00Z", "exercises": exercises,
        ]
        workout["routineUuid"] = plan.map { id($0).uuidString }
        return workout
    }

    private func exercise(_ number: Int, sets: [Int] = []) -> [String: Any] {
        ["uuid": id(number).uuidString, "exerciseUuid": id(100).uuidString, "sets": sets.map { ["uuid": id($0).uuidString, "repetitions": 5, "weight": 60] }]
    }
}
