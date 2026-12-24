// Tests of the exercise model: its JSON, muscle names, sections, files, and hidden and restored exercises.

import Combine
import WorkoutDataKit
import XCTest

final class ExerciseModelTests: XCTestCase {
    private var folder: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suiteName = "ExerciseModelTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: - The exercise

    func testInitializerDefaults() {
        let uuid = UUID()
        let exercise = Exercise(uuid: uuid, catalogNumber: 7, title: "Plank")

        XCTAssertEqual(exercise.id, uuid)
        XCTAssertEqual(exercise.originalTitle, "Plank")
        XCTAssertNil(exercise.description)
        XCTAssertNil(exercise.imageFilename)
        XCTAssertNil(exercise.animationFilename)
        let lists = [
            exercise.alias, exercise.primaryMuscle, exercise.secondaryMuscle, exercise.equipment,
            exercise.steps, exercise.tips, exercise.references, exercise.pdfPaths,
        ]
        XCTAssertEqual(lists, Array(repeating: [], count: 8))
    }

    func testExercisesDifferInAnyField() {
        let uuid = UUID()
        let exercise = Exercise(uuid: uuid, catalogNumber: 7, title: "Plank")

        XCTAssertEqual(exercise, Exercise(uuid: uuid, catalogNumber: 7, title: "Plank"))
        XCTAssertNotEqual(exercise, Exercise(uuid: uuid, catalogNumber: 7, title: "Plank", tips: ["Breathe"]))
        XCTAssertNotEqual(exercise, Exercise(uuid: uuid, catalogNumber: 7, title: "Plank", originalTitle: "Front Plank"))
        XCTAssertNotEqual(exercise, Exercise(uuid: UUID(), catalogNumber: 7, title: "Plank"))
    }

    func testCustomExercisesStartAtTheirNumber() {
        XCTAssertEqual(Exercise.customCatalogNumber, 10_000)
        XCTAssertFalse(makeExercise(number: 9_999).isCustom)
        XCTAssertTrue(makeExercise(number: 10_000).isCustom)
        XCTAssertTrue(makeExercise(number: 10_001).isCustom)
    }

    // MARK: - JSON

    private let fullJSON = #"""
    {"alias":["Flat Press"],"animation":"press.gif","equipment":["barbell","bench"],"id":12,"image":"press.png",\#
    "pdf":["press.pdf"],"primary":["pectorals"],"primer":"Press the bar.","references":["A book"],\#
    "secondary":["triceps","delts"],"steps":["Lie down","Press"],"tips":["Feet on the floor"],\#
    "title":"Bench Press","uuid":"0B7E0A52-6C1D-4B0F-9C43-3D5A1F2E4C01"}
    """#

    private let shortJSON = #"""
    {"alias":[],"equipment":[],"id":10000,"pdf":[],"primary":[],"references":[],"secondary":[],"steps":[],\#
    "tips":[],"title":"My Curl","uuid":"0B7E0A52-6C1D-4B0F-9C43-3D5A1F2E4C02"}
    """#

    private func fullExercise(title: String, originalTitle: String? = nil) throws -> Exercise {
        Exercise(
            uuid: try XCTUnwrap(UUID(uuidString: "0B7E0A52-6C1D-4B0F-9C43-3D5A1F2E4C01")),
            catalogNumber: 12,
            title: title,
            alias: ["Flat Press"],
            description: "Press the bar.",
            primaryMuscle: ["pectorals"],
            secondaryMuscle: ["triceps", "delts"],
            equipment: ["barbell", "bench"],
            steps: ["Lie down", "Press"],
            tips: ["Feet on the floor"],
            references: ["A book"],
            pdfPaths: ["press.pdf"],
            imageFilename: "press.png",
            animationFilename: "press.gif",
            originalTitle: originalTitle
        )
    }

    func testReadsEveryKey() throws {
        XCTAssertEqual(try decode(fullJSON), try fullExercise(title: "Bench Press"))
    }

    func testWritesEveryKeyAndTheOriginalTitle() throws {
        XCTAssertEqual(try encode(fullExercise(title: "Bench Press")), fullJSON)
        XCTAssertEqual(try encode(fullExercise(title: "Barbell Bench", originalTitle: "Bench Press")), fullJSON)
    }

    func testWritesEmptyListsButNoMissingTexts() throws {
        let uuid = try XCTUnwrap(UUID(uuidString: "0B7E0A52-6C1D-4B0F-9C43-3D5A1F2E4C02"))
        let exercise = Exercise(uuid: uuid, catalogNumber: 10_000, title: "My Curl")

        XCTAssertEqual(try encode(exercise), shortJSON)
        XCTAssertEqual(try decode(shortJSON), exercise)
    }

    func testMissingAndNullOptionalKeys() throws {
        let required = #""uuid":"0B7E0A52-6C1D-4B0F-9C43-3D5A1F2E4C02","id":10000,"title":"My Curl","# +
            #""primary":[],"secondary":[],"equipment":[]"#
        let nulls = ["alias", "primer", "steps", "tips", "references", "pdf", "image", "animation"]
            .map { "\"\($0)\":null" }
            .joined(separator: ",")
        let expected = try decode(shortJSON)

        XCTAssertEqual(try decode("{\(required)}"), expected)
        XCTAssertEqual(try decode("{\(required),\(nulls)}"), expected)
        XCTAssertEqual(try decode("{\(required),\"something new\":1}"), expected)
    }

    func testRequiredKeys() throws {
        for key in ["uuid", "id", "title", "primary", "secondary", "equipment"] {
            var object = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(fullJSON.utf8)) as? [String: Any]
            )
            XCTAssertNotNil(object.removeValue(forKey: key), key)
            let data = try JSONSerialization.data(withJSONObject: object)

            XCTAssertThrowsError(try JSONDecoder().decode(Exercise.self, from: data), key) { error in
                guard case DecodingError.keyNotFound(let missing, _) = error else {
                    return XCTFail("\(key): \(error)")
                }
                XCTAssertEqual(missing.stringValue, key)
            }
        }
    }

    // MARK: - Equipment

    func testTypeFromEquipment() {
        let expected: [([String], Exercise.ExerciseType)] = [
            (["barbell"], .barbell),
            (["olympic barbell"], .barbell),
            (["bench", "trap bar"], .barbell),
            (["ez bar"], .barbell),
            (["dumbbell", "barbell"], .barbell),
            (["dumbbell"], .dumbbell),
            (["bench", "dumbbells"], .dumbbell),
            (["pull-up bar"], .other),
            (["cable"], .other),
            ([], .other),
        ]
        for (equipment, type) in expected {
            XCTAssertEqual(makeExercise(equipment: equipment).type, type, "\(equipment)")
        }
    }

    func testTypeTexts() {
        let types = Exercise.ExerciseType.allCases
        XCTAssertEqual(types, [.barbell, .dumbbell, .other])
        XCTAssertEqual(types.map(\.title), ["barbell based", "dumbbell based", "other"])
        XCTAssertEqual(types.map(\.equipment), ["barbell", "dumbbell", nil])
    }

    // MARK: - Muscle names

    func testMuscleNames() {
        let names = Exercise.muscleNames
        XCTAssertEqual(names.count, 34)
        XCTAssertEqual(names, Set(names).sorted())
        XCTAssertEqual(names.first, "abdominals")
        XCTAssertEqual(names.last, "upper back")
    }

    func testPlainNamesAndGroupsAgree() throws {
        let names = Exercise.muscleNames
        var groupOfPlainName: [String: String] = [:]
        for name in names {
            let plainName = try XCTUnwrap(Exercise.commonMuscleName(for: name), name)
            let group = try XCTUnwrap(Exercise.muscleGroup(for: name), name)
            if names.contains(plainName) {
                XCTAssertEqual(Exercise.commonMuscleName(for: plainName), plainName)
                XCTAssertEqual(Exercise.muscleGroup(for: plainName), group)
            }
            XCTAssertEqual(groupOfPlainName[plainName, default: group], group, name)
            groupOfPlainName[plainName] = group
        }
        XCTAssertEqual(
            Set(groupOfPlainName.values),
            ["abdominals", "arms", "back", "cardio", "chest", "legs", "shoulders"]
        )
    }

    func testMuscleLookups() {
        XCTAssertEqual(Exercise.commonMuscleName(for: "ischiocrural muscles"), "hamstrings")
        XCTAssertEqual(Exercise.muscleGroup(for: "ischiocrural muscles"), "legs")
        XCTAssertEqual(Exercise.commonMuscleName(for: "levator scapulae"), "trapezius")
        XCTAssertEqual(Exercise.muscleGroup(for: "serratus anterior"), "chest")
        XCTAssertEqual(Exercise.commonMuscleName(for: "cardiovascular system"), "cardio")
        XCTAssertNil(Exercise.commonMuscleName(for: "wings"))
        XCTAssertNil(Exercise.muscleGroup(for: "wings"))
    }

    func testMusclesOfAnExercise() {
        let exercise = makeExercise(
            primary: ["quads", "quadriceps", "wings", "glutes"],
            secondary: ["soleus", "gastrocnemius", "wings", "wings"]
        )
        XCTAssertEqual(exercise.muscleGroup, "legs")
        XCTAssertEqual(exercise.primaryMuscleCommonName, ["quadriceps", "wings", "glutes"])
        XCTAssertEqual(exercise.secondaryMuscleCommonName, ["calves", "wings"])

        XCTAssertEqual(makeExercise(primary: []).muscleGroup, "other")
        XCTAssertEqual(makeExercise(primary: ["wings", "glutes"]).muscleGroup, "other")
        XCTAssertEqual(makeExercise(primary: []).primaryMuscleCommonName, [])
    }

    // MARK: - Sections

    func testSectionsByMuscle() {
        let squat = makeExercise(title: "Squat", primary: ["quads"])
        let firstCurl = makeExercise(title: "Curl", primary: ["biceps"])
        let mystery = makeExercise(title: "Mystery", primary: ["wings"])
        let secondCurl = makeExercise(title: "Curl", primary: ["triceps"])
        let calfRaise = makeExercise(title: "Calf Raise", primary: ["calves"])
        let thirdCurl = makeExercise(title: "Curl", primary: ["forearms"])
        let armCircle = makeExercise(title: "Arm Circle", primary: ["biceps brachii"])

        let sections = ExerciseGroup.byMuscle(
            [squat, firstCurl, mystery, secondCurl, calfRaise, thirdCurl, armCircle]
        )

        XCTAssertEqual(sections.map(\.title), ["arms", "legs", "other"])
        XCTAssertEqual(sections.map(\.id), ["arms", "legs", "other"])
        XCTAssertEqual(sections.map(\.exercises), [
            [armCircle, firstCurl, secondCurl, thirdCurl],
            [calfRaise, squat],
            [mystery],
        ])
        XCTAssertTrue(ExerciseGroup.byMuscle([]).isEmpty)
    }

    func testEqualTitlesKeepTheirOrderInLongLists() {
        let exercises = (0..<600).map { makeExercise(title: "Title \($0 % 3)", number: $0, primary: ["lats"]) }
        let sections = ExerciseGroup.byMuscle(exercises)

        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(
            sections.first?.exercises.map(\.catalogNumber),
            (0..<3).flatMap { Array(stride(from: $0, to: 600, by: 3)) }
        )
    }

    // MARK: - Ratings and tags

    func testRatings() {
        XCTAssertEqual(RPE.allowedValues, [5, 5.5, 6, 6.5, 7, 7.5, 8, 8.5, 9, 9.5, 10])
    }

    func testSetTags() throws {
        XCTAssertEqual(WorkoutSetTag.allCases.map(\.rawValue), ["warmUp", "dropSet", "failure"])
        XCTAssertEqual(WorkoutSetTag.allCases.map(\.title), ["warm up", "drop set", "failure"])
        XCTAssertEqual(
            try JSONDecoder().decode([WorkoutSetTag].self, from: Data(#"["failure","warmUp"]"#.utf8)),
            [.failure, .warmUp]
        )
    }

    // MARK: - Files

    func testOwnExercisesWithoutAFile() {
        XCTAssertEqual(ExerciseFiles.readOwn(nil), [])
        let url = folder.appendingPathComponent("own.json")
        XCTAssertEqual(ExerciseFiles.readOwn(url), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertThrowsError(try ExerciseFiles.read(url))
    }

    func testDamagedFileStaysAsItIs() throws {
        let url = folder.appendingPathComponent("own.json")
        for text in ["", "[\(shortJSON),", "[{}]", shortJSON] {
            let data = Data(text.utf8)
            try data.write(to: url)

            XCTAssertEqual(ExerciseFiles.readOwn(url), [])
            XCTAssertThrowsError(try ExerciseFiles.read(url))
            XCTAssertEqual(try Data(contentsOf: url), data)
        }
    }

    func testWrittenExercisesAreReadAgain() throws {
        let url = folder.appendingPathComponent("own.json")
        let nicer = try fullExercise(title: "Barbell Bench", originalTitle: "Bench Press")
        let curl = try decode(shortJSON)

        try ExerciseFiles.write([curl, nicer], to: url)

        let expected = [curl, try fullExercise(title: "Bench Press")]
        XCTAssertEqual(try ExerciseFiles.read(url), expected)
        XCTAssertEqual(ExerciseFiles.readOwn(url), expected)

        try ExerciseFiles.write([], to: url)
        XCTAssertEqual(try ExerciseFiles.read(url), [])
    }

    func testFailedWriteKeepsTheFile() throws {
        let locked = folder.appendingPathComponent("locked", isDirectory: true)
        let url = locked.appendingPathComponent("own.json")
        let curl = try decode(shortJSON)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try ExerciseFiles.write([curl], to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        XCTAssertThrowsError(try ExerciseFiles.write([], to: url))
        XCTAssertEqual(try ExerciseFiles.read(url), [curl])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: locked.path), ["own.json"])
    }

    func testBuiltInListAndItsPDFs() throws {
        XCTAssertEqual(ExerciseFiles.folder.lastPathComponent, "everkinetic-data")
        XCTAssertEqual(ExerciseFiles.catalog, ExerciseFiles.folder.appendingPathComponent("exercises.json"))

        let exercises = try ExerciseFiles.read(ExerciseFiles.catalog)
        XCTAssertFalse(exercises.isEmpty)

        // Compared with a listing: a phone tells upper and lower case in file names apart, a Mac with its
        // simulators usually doesn't.
        let files = Set(try FileManager.default.subpathsOfDirectory(atPath: ExerciseFiles.folder.path))
        for exercise in exercises {
            for path in exercise.pdfPaths {
                XCTAssertTrue(files.contains(path), "\(exercise.title): \(path)")
            }
        }
    }

    // MARK: - The store

    func testFind() {
        let uuid = UUID()
        let first = Exercise(uuid: uuid, catalogNumber: 1, title: "First")
        let second = Exercise(uuid: uuid, catalogNumber: 2, title: "Second")
        let exercises = [makeExercise(), first, second]

        XCTAssertEqual(ExerciseStore.find(in: exercises, with: uuid), first)
        XCTAssertNil(ExerciseStore.find(in: exercises, with: UUID()))
        XCTAssertNil(ExerciseStore.find(in: exercises, with: nil))
        XCTAssertNil(ExerciseStore.find(in: [], with: uuid))
    }

    func testHideAndShow() {
        let store = ExerciseStore(customExercisesURL: nil, userDefaults: defaults)
        let squat = makeExercise(title: "Squat", number: 1)
        let curl = makeExercise(title: "Curl", number: 2)
        var hiddenAtAnnouncement: [Bool] = []
        let subscription = store.objectWillChange.sink { _ in
            hiddenAtAnnouncement.append(store.isHidden(exercise: squat))
        }
        defer { subscription.cancel() }

        store.show(exercise: squat)
        XCTAssertFalse(store.isHidden(exercise: squat))
        XCTAssertEqual(hiddenAtAnnouncement, [])

        store.hide(exercise: squat)
        XCTAssertTrue(store.isHidden(exercise: squat))
        XCTAssertFalse(store.isHidden(exercise: curl))
        XCTAssertEqual(hiddenAtAnnouncement, [false])

        let saved = savedDefaults()
        XCTAssertNotEqual(saved, [:])
        store.hide(exercise: squat)
        XCTAssertEqual(savedDefaults(), saved)
        XCTAssertEqual(hiddenAtAnnouncement, [false])

        store.show(exercise: squat)
        XCTAssertFalse(store.isHidden(exercise: squat))
        XCTAssertEqual(hiddenAtAnnouncement, [false, true])
    }

    func testHiddenExercisesAreRemembered() {
        let squat = makeExercise(title: "Squat", number: 1)
        let curl = makeExercise(title: "Curl", number: 2)
        let store = ExerciseStore(customExercisesURL: nil, userDefaults: defaults)
        store.hide(exercise: squat)
        store.hide(exercise: curl)
        store.show(exercise: squat)

        let nextStore = ExerciseStore(customExercisesURL: nil, userDefaults: defaults)
        XCTAssertFalse(nextStore.isHidden(exercise: squat))
        XCTAssertTrue(nextStore.isHidden(exercise: curl))
    }

    func testReplacingOwnExercises() throws {
        let url = folder.appendingPathComponent("own.json")
        try ExerciseFiles.write([makeExercise(title: "Old", number: 10_000)], to: url)
        let store = ExerciseStore(customExercisesURL: url, userDefaults: defaults)
        var announcements = 0
        let subscription = store.objectWillChange.sink { _ in announcements += 1 }
        defer { subscription.cancel() }

        let restored = [makeExercise(title: "New", number: 10_000), makeExercise(title: "Newer", number: 10_000)]
        try store.replaceCustomExercises(with: restored)

        XCTAssertEqual(try ExerciseFiles.read(url), restored)
        XCTAssertGreaterThan(announcements, 0)
    }

    func testReplacingWithoutAPlaceToWrite() {
        let missingFolder = folder.appendingPathComponent("missing", isDirectory: true)
        for url in [nil, missingFolder.appendingPathComponent("own.json")] {
            let store = ExerciseStore(customExercisesURL: url, userDefaults: defaults)
            var announcements = 0
            let subscription = store.objectWillChange.sink { _ in announcements += 1 }
            defer { subscription.cancel() }

            XCTAssertThrowsError(try store.replaceCustomExercises(with: [makeExercise(number: 10_000)]))
            XCTAssertEqual(announcements, 0)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingFolder.path))
    }

    // MARK: - Helpers

    private func makeExercise(
        title: String = "Exercise",
        number: Int = 1,
        primary: [String] = [],
        secondary: [String] = [],
        equipment: [String] = []
    ) -> Exercise {
        Exercise(
            uuid: UUID(),
            catalogNumber: number,
            title: title,
            primaryMuscle: primary,
            secondaryMuscle: secondary,
            equipment: equipment
        )
    }

    private func decode(_ text: String) throws -> Exercise {
        try JSONDecoder().decode(Exercise.self, from: Data(text.utf8))
    }

    private func encode(_ exercise: Exercise) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try XCTUnwrap(String(data: encoder.encode(exercise), encoding: .utf8))
    }

    private func savedDefaults() -> NSDictionary {
        (defaults.persistentDomain(forName: suiteName) ?? [:]) as NSDictionary
    }
}
