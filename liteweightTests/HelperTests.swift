// Tests for the small helpers that work without a screen.

import Combine
import CoreData
import XCTest
@testable import liteweight
@testable import WorkoutDataKit

final class HelperTests: XCTestCase {
    private let suiteName = "HelperTests.\(UUID().uuidString)"
    private var suite: UserDefaults!

    override func setUpWithError() throws {
        suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() {
        suite.removePersistentDomain(forName: suiteName)
        suite = nil
    }

    // MARK: App group

    func testAppGroupPaths() {
        let container = AppGroup.containerURL.path
        XCTAssertEqual(AppGroup.supportURL.path, container + "/Library/Application Support")
        XCTAssertEqual(AppGroup.workoutStoreURL.path, container + "/Library/Application Support/TrainingLog.sqlite")
        XCTAssertEqual(AppGroup.oldWorkoutStoreURL.path, container + "/Library/Application Support/WorkoutData.sqlite")
        XCTAssertEqual(
            AppGroup.customExercisesURL.path,
            container + "/Library/Application Support/custom_exercises.json"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: AppGroup.supportURL.path))
    }

    // MARK: Arrays

    func testUniqedKeepsTheFirstOfEach() {
        XCTAssertEqual([3, 1, 3, 2, 1].uniqed(), [3, 1, 2])
        XCTAssertEqual([Int]().uniqed(), [])
    }

    // MARK: Rest timer

    func testRestTimerStart() {
        XCTAssertNil(suite.restTimerStart)

        let start = Date(timeIntervalSinceNow: -30)
        suite.restTimerStart = start
        XCTAssertEqual(suite.restTimerStart, start)
        XCTAssertEqual(suite.object(forKey: "restTimerStart") as? Date, start)

        suite.restTimerStart = Date(timeIntervalSinceNow: 3600)
        XCTAssertNil(suite.restTimerStart)

        suite.restTimerStart = nil
        XCTAssertNil(suite.object(forKey: "restTimerStart"))
    }

    func testRestTimerIntervals() throws {
        let suite = try XCTUnwrap(self.suite)
        let intervals: [(key: String, property: ReferenceWritableKeyPath<UserDefaults, TimeInterval?>)] = [
            ("restTimerDuration", \.restTimerDuration),
            ("restTimerPausedRemaining", \.restTimerPausedRemaining),
        ]
        for (key, property) in intervals {
            XCTAssertNil(suite[keyPath: property], key)

            suite[keyPath: property] = 90
            XCTAssertEqual(suite[keyPath: property], 90, key)
            XCTAssertEqual(suite.double(forKey: key), 90, key)

            suite[keyPath: property] = 0
            XCTAssertNil(suite[keyPath: property], key)
            suite[keyPath: property] = -5
            XCTAssertNil(suite[keyPath: property], key)

            suite[keyPath: property] = nil
            XCTAssertNil(suite.object(forKey: key), key)
        }
    }

    func testRecentRestTimes() {
        XCTAssertEqual(suite.recentRestTimes, [])

        suite.recentRestTimes = [90, 60, 90, 120, 30, 45, 180]
        XCTAssertEqual(suite.recentRestTimes, [90, 60, 120, 30, 45])
        XCTAssertEqual(suite.array(forKey: "recentRestTimes") as? [TimeInterval], [90, 60, 120, 30, 45])

        suite.set("not a list", forKey: "recentRestTimes")
        XCTAssertEqual(suite.recentRestTimes, [])
    }

    // MARK: App defaults

    func testFinishedWorkoutsCount() {
        XCTAssertEqual(suite.finishedWorkoutsCount, 0)
        suite.finishedWorkoutsCount += 1
        XCTAssertEqual(suite.finishedWorkoutsCount, 1)
        XCTAssertEqual(suite.integer(forKey: "finishedWorkoutsCount"), 1)
    }

    func testWatchWorkoutUuid() {
        XCTAssertNil(suite.watchWorkoutUuid)

        let uuid = UUID()
        suite.watchWorkoutUuid = uuid
        XCTAssertEqual(suite.watchWorkoutUuid, uuid)
        XCTAssertEqual(suite.string(forKey: "watchWorkoutUuid"), uuid.uuidString)

        suite.set("not a UUID", forKey: "watchWorkoutUuid")
        XCTAssertNil(suite.watchWorkoutUuid)

        suite.watchWorkoutUuid = nil
        XCTAssertNil(suite.object(forKey: "watchWorkoutUuid"))
    }

    // MARK: Core Data errors

    func testErrorDescriptionWithoutDetails() {
        let error = NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "The disk is full."])
        XCTAssertEqual(NSManagedObjectContext.descriptionWithDetailedErrors(error: error), "The disk is full.")
    }

    func testErrorDescriptionNamesTheEntityOfEachDetailedError() {
        let entity = NSEntityDescription()
        entity.name = "Plan"
        entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        let plan = NSManagedObject(entity: entity, insertInto: nil)

        let error = NSError(domain: "Test", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Two things are wrong.",
            NSManagedObjectContext.detailedErrorsKey: [
                NSError(domain: "Test", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "The title is missing.",
                    NSValidationObjectErrorKey: plan,
                ]),
                NSError(domain: "Test", code: 3, userInfo: [NSLocalizedDescriptionKey: "The date is missing."]),
            ],
        ])
        XCTAssertEqual(
            NSManagedObjectContext.descriptionWithDetailedErrors(error: error),
            """
            Two things are wrong.
            Plan: The title is missing.
            The date is missing.
            """
        )
    }

    func testErrorDescriptionTellsWhatARealSaveRefused() {
        let context = makeTestContainer().viewContext
        for _ in 0..<2 { _ = WorkoutSet.create(context: context) }

        XCTAssertThrowsError(try context.save()) { error in
            let lines = NSManagedObjectContext.descriptionWithDetailedErrors(error: error as NSError)
                .components(separatedBy: "\n")
            let reason = "The set doesn't belong to an exercise."
            XCTAssertEqual(Array(lines.dropFirst()), [reason, reason])
        }
    }

    // MARK: Exercise search

    func testSearchShowsOneGroupWithoutTitleAndClearingBringsTheGroupsBack() {
        let store = ExerciseStore(customExercisesURL: nil, userDefaults: suite)
        let filter = ExerciseListFilter(groups: exerciseGroups, store: store)
        XCTAssertEqual(filter.groups.map(\.title), ["Back", "Legs"])

        let matches = ExerciseStore.filter(
            exercises: exerciseGroups.flatMap(\.exercises),
            using: "row",
            lastPerformedDates: store.lastPerformedDates
        )
        XCTAssertFalse(matches.isEmpty)
        filter.query = "row"
        waitForGroups(of: filter) { $0.map(\.title) == [""] }
        XCTAssertEqual(filter.groups.first?.exercises.map(\.title), matches.map(\.title))

        filter.query = "  "
        waitForGroups(of: filter) { $0.map(\.title) == ["Back", "Legs"] }
        XCTAssertEqual(filter.groups.map { $0.exercises.count }, exerciseGroups.map { $0.exercises.count })
    }

    func testSearchOnlyShowsTheLastQuery() {
        let store = ExerciseStore(customExercisesURL: nil, userDefaults: suite)
        let filter = ExerciseListFilter(groups: exerciseGroups, store: store)
        var results = [[String]]()
        let subscription = filter.$groups.dropFirst().sink { groups in
            XCTAssertTrue(Thread.isMainThread)
            results.append(groups.flatMap(\.exercises).map(\.title))
        }

        filter.query = "row"
        filter.query = "squat"
        waitForGroups(of: filter) { $0.map(\.title) == [""] }
        XCTAssertEqual(results, [["Squat"]])
        subscription.cancel()
    }

    func testSearchGoesAwayWhenNothingUsesIt() {
        let store = ExerciseStore(customExercisesURL: nil, userDefaults: suite)
        weak var weakFilter: ExerciseListFilter?
        autoreleasepool {
            let filter = ExerciseListFilter(groups: exerciseGroups, store: store)
            filter.query = "row"
            weakFilter = filter
        }
        XCTAssertNil(weakFilter)
    }

    private let exerciseGroups = [
        ExerciseGroup(title: "Back", exercises: [HelperTests.exercise("Row"), HelperTests.exercise("Pulldown")]),
        ExerciseGroup(title: "Legs", exercises: [HelperTests.exercise("Squat")]),
    ]

    private static func exercise(_ title: String) -> Exercise {
        Exercise(
            uuid: UUID(), catalogNumber: 10_000, title: title, alias: [], description: nil, primaryMuscle: [],
            secondaryMuscle: [], equipment: [], steps: [], tips: [], references: [], pdfPaths: []
        )
    }

    /// Returns once the groups shown satisfy the condition. Slow machines run these tests too, hence the long limit.
    private func waitForGroups(
        of filter: ExerciseListFilter,
        toSatisfy condition: @escaping ([ExerciseGroup]) -> Bool
    ) {
        let satisfied = expectation(description: "The groups are as expected")
        // Delivered in a later pass of the main queue, when the property already has its new value.
        let subscription = filter.$groups
            .receive(on: DispatchQueue.main)
            .first(where: condition)
            .sink { _ in satisfied.fulfill() }
        wait(for: [satisfied], timeout: 10)
        subscription.cancel()
    }

    // MARK: Deep links

    func testDeepLinkRoundTrip() {
        let url = DeepLink.url(for: .startWorkout)
        XCTAssertEqual(url.absoluteString, "liteweight://startWorkout")
        XCTAssertEqual(DeepLink(url: url), .startWorkout)
    }

    func testDeepLinkIgnoresCase() throws {
        let url = try XCTUnwrap(URL(string: "LiteWeight://startworkout"))
        XCTAssertTrue(url.isDeepLinkURL)
        XCTAssertEqual(DeepLink(url: url), .startWorkout)
    }

    func testDeepLinkRefusesOtherLinks() throws {
        let otherScheme = try XCTUnwrap(URL(string: "https://startWorkout"))
        XCTAssertFalse(otherScheme.isDeepLinkURL)
        XCTAssertNil(DeepLink(url: otherScheme))

        let unknownHost = try XCTUnwrap(URL(string: "liteweight://somethingElse"))
        XCTAssertTrue(unknownHost.isDeepLinkURL)
        XCTAssertNil(DeepLink(url: unknownHost))
    }

    // MARK: Small types

    func testGenericErrorDescription() {
        let error: Error = GenericError(description: "The file is empty.")
        XCTAssertEqual(error.localizedDescription, "The file is empty.")
        XCTAssertEqual((error as NSError).localizedDescription, "The file is empty.")
    }

    func testSheetItemsAreAllDifferent() {
        let first = SheetItem(value: 5)
        let second = SheetItem(value: 5)
        XCTAssertEqual(first.value, second.value)
        XCTAssertNotEqual(first.id, second.id)
    }
}
