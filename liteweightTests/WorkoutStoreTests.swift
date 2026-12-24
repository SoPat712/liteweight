// Tests of opening the workout database, and of telling the views about changes.

import Combine
import CoreData
import WorkoutDataKit
import XCTest
@testable import liteweight

final class WorkoutStoreTests: XCTestCase {
    private var folder: URL!
    private var onLoadFailure: ((Error) -> Bool)?
    private var url: URL { folder.appendingPathComponent("Data/Workouts.sqlite") }

    override func setUpWithError() throws {
        onLoadFailure = WorkoutStore.onLoadFailure
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        WorkoutStore.onLoadFailure = onLoadFailure
        try FileManager.default.removeItem(at: folder)
    }

    private func close(_ store: WorkoutStore) throws {
        let coordinator = store.persistentContainer.persistentStoreCoordinator
        store.viewContext.reset()
        try coordinator.persistentStores.forEach(coordinator.remove)
    }

    // MARK: Opening

    func testCreatesTheDatabaseAndOpensItAgain() throws {
        let store = WorkoutStore(url: url)
        XCTAssertTrue(store.isLoaded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try store.viewContext.count(for: Workout.currentWorkoutFetchRequest), 0)
        addCurrentWorkout(to: store.viewContext)
        try store.viewContext.save()
        try close(store)
        XCTAssertFalse(store.isLoaded)

        let again = WorkoutStore(url: url, importingFrom: folder.appendingPathComponent("Missing.sqlite"))
        XCTAssertEqual(try again.viewContext.count(for: Workout.currentWorkoutFetchRequest), 1)
        try close(again)
    }

    func testADamagedDatabaseIsReportedAndLeftAlone() throws {
        let damaged = Data("This is not a database.".utf8) + Data(count: 5000)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try damaged.write(to: url)
        var errors: [Error] = []
        WorkoutStore.onLoadFailure = { error in
            errors.append(error)
            return true
        }
        XCTAssertFalse(WorkoutStore(url: url).isLoaded)
        XCTAssertFalse(WorkoutStore.openForReading(url: url).isLoaded)
        XCTAssertEqual(errors.count, 2)
        XCTAssertEqual(try Data(contentsOf: url), damaged)
    }

    func testAFailedImportLeavesNoDatabase() throws {
        let oldURL = folder.appendingPathComponent("Old.sqlite")
        try Data(repeating: 1, count: 5000).write(to: oldURL)
        var errors: [Error] = []
        WorkoutStore.onLoadFailure = { error in
            errors.append(error)
            return true
        }
        let store = WorkoutStore(url: url, importingFrom: oldURL)
        XCTAssertFalse(store.isLoaded)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), [])
    }

    func testWidgetsNeverCreateTheDatabase() throws {
        let empty = WorkoutStore.openForReading(url: url)
        XCTAssertTrue(empty.isLoaded)
        XCTAssertEqual(try empty.viewContext.count(for: Workout.currentWorkoutFetchRequest), 0)
        addFinishedWorkout(to: empty.viewContext)
        try empty.viewContext.save()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])

        let app = WorkoutStore(url: url)
        addCurrentWorkout(to: app.viewContext)
        try app.viewContext.save()
        let widget = WorkoutStore.openForReading(url: url)
        XCTAssertEqual(try widget.viewContext.count(for: Workout.currentWorkoutFetchRequest), 1)
        try close(widget)
        try close(app)
    }

    // MARK: Changes

    func testChangesPublisher() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let otherContext = container.newBackgroundContext()
        var changes: [NSManagedObjectContext.ObjectChanges] = []
        let subscription = context.changesPublisher.sink { changes.append($0) }
        defer { subscription.cancel() }

        let workout = Workout.create(context: context)
        workout.start = Date()
        workout.end = workout.start
        context.processPendingChanges()
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.last?.inserted, [workout])
        XCTAssertEqual(changes.last?.updated, [])
        try context.save()

        changes = []
        workout.title = "New"
        XCTAssertEqual(changes.count, 0)
        context.processPendingChanges()
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.last?.updated, [workout])
        try context.save()

        changes = []
        context.delete(workout)
        context.processPendingChanges()
        XCTAssertEqual(changes.last?.deleted, [workout])

        changes = []
        otherContext.performAndWait {
            _ = Workout.create(context: otherContext)
            otherContext.processPendingChanges()
        }
        XCTAssertEqual(changes.count, 0)
    }

    func testChangesMergedFromAnotherContextAreUpdates() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        context.automaticallyMergesChangesFromParent = false
        let workout = addFinishedWorkout(to: context)
        try context.save()

        let otherContext = container.newBackgroundContext()
        var notification: Notification?
        let observer = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextDidSave, object: otherContext, queue: nil
        ) { notification = $0 }
        defer { NotificationCenter.default.removeObserver(observer) }
        let id = workout.objectID
        try otherContext.performAndWait {
            (otherContext.object(with: id) as? Workout)?.title = "New"
            try otherContext.save()
        }

        var updated: Set<NSManagedObject> = []
        let subscription = context.changesPublisher.sink { updated.formUnion($0.updated) }
        defer { subscription.cancel() }
        context.mergeChanges(fromContextDidSave: try XCTUnwrap(notification))
        context.processPendingChanges()
        XCTAssertEqual(updated, [workout])
        XCTAssertEqual(workout.title, "New")
    }

    /// Announces the changes, and returns how often each object told its observers.
    private func announcements(
        _ changes: NSManagedObjectContext.ObjectChanges,
        observing objects: [NSManagedObject]
    ) -> [NSManagedObject: Int] {
        var counts: [NSManagedObject: Int] = [:]
        let subscriptions = objects.map { object in
            object.objectWillChange.sink { _ in counts[object, default: 0] += 1 }
        }
        WorkoutStore.announce(changes)
        subscriptions.forEach { $0.cancel() }
        return counts
    }

    private func once(_ objects: [NSManagedObject]) -> [NSManagedObject: Int] {
        Dictionary(uniqueKeysWithValues: objects.map { ($0, 1) })
    }

    func testAnnouncingChangesOfAWorkout() {
        let context = makeTestContainer().viewContext
        let workout = addCurrentWorkout(to: context)
        let other = addFinishedWorkout(to: context)
        context.processPendingChanges()
        let exercises = workout.exercises
        let sets = exercises.flatMap(\.sets)
        let everything = [workout, other] + exercises + sets + other.exercises + other.exercises.flatMap(\.sets)

        XCTAssertEqual(announcements(.init(), observing: everything), [:])
        XCTAssertEqual(
            announcements(.init(updated: [workout]), observing: everything),
            once([workout] + exercises + sets)
        )
        XCTAssertEqual(
            announcements(.init(inserted: [exercises[1]]), observing: everything),
            once([workout, exercises[1]] + exercises[1].sets)
        )
        XCTAssertEqual(
            announcements(.init(deleted: [sets[0]]), observing: everything),
            once([workout, exercises[0], sets[0]])
        )
        XCTAssertEqual(
            announcements(
                .init(inserted: [sets[0], sets[1]], updated: [workout, exercises[0], sets[5]], deleted: [sets[0]]),
                observing: everything
            ),
            once([workout] + exercises + sets)
        )
    }

    func testAnnouncingChangesOfAPlan() {
        let context = makeTestContainer().viewContext
        let plan = TrainingPlan.create(context: context)
        for _ in 0..<2 {
            let exercise = PlanExercise.create(context: context)
            exercise.plan = plan
            for _ in 0..<2 {
                PlanSet.create(context: context).planExercise = exercise
            }
        }
        context.processPendingChanges()
        let exercises = plan.exercises
        let sets = exercises.flatMap(\.sets)
        let everything = [plan] + exercises + sets
        XCTAssertEqual(announcements(.init(updated: [plan]), observing: everything), once(everything))
        XCTAssertEqual(
            announcements(.init(updated: [exercises[0]]), observing: everything),
            once([plan, exercises[0], sets[0], sets[1]])
        )
        XCTAssertEqual(
            announcements(.init(updated: [sets[3]]), observing: everything),
            once([plan, exercises[1], sets[3]])
        )
    }

    func testAnnouncingLoadsNothing() throws {
        let context = makeTestContainer().viewContext
        let saved = addFinishedWorkout(to: context)
        try context.save()
        let id = saved.objectID
        context.reset()

        let workout = try XCTUnwrap(context.object(with: id) as? Workout)
        XCTAssertTrue(workout.isFault)
        XCTAssertEqual(announcements(.init(updated: [workout]), observing: [workout]), [:])
        XCTAssertTrue(workout.isFault)

        XCTAssertNil(workout.title)
        XCTAssertEqual(announcements(.init(updated: [workout]), observing: [workout]), once([workout]))
        XCTAssertTrue(workout.hasFault(forRelationshipNamed: "workoutExercises"))

        let exercises = workout.exercises
        XCTAssertNotNil(exercises[0].exerciseUuid)
        context.refresh(exercises[1], mergeChanges: false)
        XCTAssertTrue(exercises[1].isFault)
        XCTAssertEqual(
            announcements(.init(updated: [workout]), observing: [workout, exercises[0], exercises[1]]),
            once([workout, exercises[0]])
        )
        XCTAssertTrue(exercises[1].isFault)
        XCTAssertTrue(exercises[0].hasFault(forRelationshipNamed: "workoutSets"))
    }

    func testChangesReachTheRelatives() throws {
        let context = makeTestContainer().viewContext
        let workout = addCurrentWorkout(to: context)
        try context.save()
        let exercise = workout.exercises[2]
        let set = exercise.sets[3]
        let neighbour = exercise.sets[0]

        var announced: [NSManagedObject] = []
        let subscriptions = [workout, exercise, neighbour].map { object in
            object.objectWillChange.sink { _ in announced.append(object) }
        } + [context.changesPublisher.sink(receiveValue: WorkoutStore.announce)]
        defer { subscriptions.forEach { $0.cancel() } }

        set.comment = "Heavy"
        context.processPendingChanges()
        XCTAssertEqual(Set(announced), [workout, exercise])
        XCTAssertEqual(announced.count, 2)

        announced = []
        context.delete(set)
        context.processPendingChanges()
        XCTAssertEqual(Set(announced), [workout, exercise, neighbour])
        try context.save()
    }
}
