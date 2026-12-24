// Checks that deleting a custom exercise takes all of it or changes nothing, and which charts are left to pin.

import CoreData
import WorkoutDataKit
import XCTest
@testable import liteweight

final class CustomExerciseDeletionTests: XCTestCase {
    private var folder: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var store: ExerciseStore!
    private var container: NSPersistentContainer!

    private var customExercisesURL: URL { folder.appendingPathComponent("custom_exercises.json") }

    override func setUpWithError() throws {
        let name = "CustomExerciseDeletionTests-\(UUID().uuidString)"
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suiteName = name
        defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        store = ExerciseStore(customExercisesURL: customExercisesURL, userDefaults: defaults)
        container = makeTestContainer()
    }

    override func tearDownWithError() throws {
        store = nil
        container = nil
        defaults?.removePersistentDomain(forName: suiteName)
        defaults = nil
        if let folder {
            try FileManager.default.removeItem(at: folder)
        }
    }

    func testDeletesTheExerciseAndEverythingLoggedWithIt() throws {
        let context = container.viewContext
        let bench = try createExercise("Bench Press")
        let row = try createExercise("Row")
        addWorkout(with: [bench, row], to: context)
        addWorkout(with: [bench], to: context)
        try context.save()

        try CustomExerciseDeletion(store: store, context: context).delete(bench)

        XCTAssertEqual(store.customExercises.map(\.uuid), [row.uuid])
        XCTAssertEqual(exercisesOnDisk(), [row.uuid])
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try savedCount(of: bench), 0)
        XCTAssertEqual(try savedCount(of: row), 1)
    }

    func testDeletesAnExerciseThatWasNeverLogged() throws {
        let context = container.viewContext
        let bench = try createExercise("Bench Press")
        let row = try createExercise("Row")
        addWorkout(with: [row], to: context)
        try context.save()

        try CustomExerciseDeletion(store: store, context: context).delete(bench)

        XCTAssertEqual(store.customExercises.map(\.uuid), [row.uuid])
        XCTAssertEqual(try savedCount(of: row), 1)
    }

    /// The store has already deleted the exercise when the save fails, so this is where it has to come back.
    func testFailedSaveBringsEverythingBack() throws {
        let context = makeFailingContext()
        let bench = try createExercise("Bench Press")
        let row = try createExercise("Row")
        addWorkout(with: [bench, row], to: context)
        try context.save()
        let before = store.customExercises
        context.remainingSaves = 0

        XCTAssertThrowsError(try CustomExerciseDeletion(store: store, context: context).delete(bench)) { error in
            XCTAssertTrue(error is FailingContext.SaveError)
        }

        XCTAssertEqual(store.customExercises, before)
        XCTAssertEqual(exercisesOnDisk(), [bench.uuid, row.uuid])
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try savedCount(of: bench), 1)
        XCTAssertEqual(try savedCount(of: row), 1)
    }

    func testWaitingEditsSurviveAFailure() throws {
        let context = makeFailingContext()
        let bench = try createExercise("Bench Press")
        let workout = addWorkout(with: [bench], to: context)
        try context.save()
        let before = store.customExercises
        let editedStart = Date(timeIntervalSinceReferenceDate: 600)
        workout.start = editedStart
        // Enough for the waiting edit, but not for the deletion.
        context.remainingSaves = 1

        XCTAssertThrowsError(try CustomExerciseDeletion(store: store, context: context).delete(bench))

        XCTAssertEqual(workout.start, editedStart)
        XCTAssertEqual(try savedStart(of: workout), editedStart)
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(store.customExercises, before)
        XCTAssertEqual(try savedCount(of: bench), 1)
    }

    func testInvalidWaitingChangeStopsTheDeletion() throws {
        let context = container.viewContext
        let bench = try createExercise("Bench Press")
        addWorkout(with: [bench], to: context)
        try context.save()
        let before = store.customExercises
        // Without a start it can't be saved.
        _ = Workout.create(context: context)

        XCTAssertThrowsError(try CustomExerciseDeletion(store: store, context: context).delete(bench))

        XCTAssertEqual(store.customExercises, before)
        XCTAssertEqual(exercisesOnDisk(), [bench.uuid])
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try savedCount(of: bench), 1)
    }

    // MARK: - Helpers

    private func createExercise(_ title: String) throws -> Exercise {
        try store.createCustomExercise(
            title: title, description: nil, primaryMuscle: ["chest"], secondaryMuscle: [], type: .barbell
        )
    }

    /// A finished workout with one completed set of each exercise.
    @discardableResult
    private func addWorkout(with exercises: [Exercise], to context: NSManagedObjectContext) -> Workout {
        let workout = Workout.create(context: context)
        workout.start = Date(timeIntervalSinceReferenceDate: 0)
        workout.end = Date(timeIntervalSinceReferenceDate: 3600)
        for exercise in exercises {
            let workoutExercise = addExercise(exercise, to: workout, context: context)
            let workoutSet = addSet(to: workoutExercise, context: context)
            workoutSet.isCompleted = true
        }
        return workout
    }

    private func makeFailingContext() -> FailingContext {
        let context = FailingContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = container.persistentStoreCoordinator
        return context
    }

    /// Sees only what was really saved.
    private func makeFreshContext() -> NSManagedObjectContext {
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = container.persistentStoreCoordinator
        return context
    }

    private func savedCount(of exercise: Exercise) throws -> Int {
        let request = NSFetchRequest<WorkoutExercise>(entityName: "WorkoutExercise")
        request.predicate = NSPredicate(
            format: "%K == %@", #keyPath(WorkoutExercise.exerciseUuid), exercise.uuid as NSUUID
        )
        return try makeFreshContext().count(for: request)
    }

    private func savedStart(of workout: Workout) throws -> Date? {
        let context = makeFreshContext()
        // An object loses its values as soon as its context is gone.
        return try withExtendedLifetime(context) {
            try XCTUnwrap(context.existingObject(with: workout.objectID) as? Workout).start
        }
    }

    private func exercisesOnDisk() -> Set<UUID> {
        let reader = ExerciseStore(customExercisesURL: customExercisesURL, userDefaults: defaults)
        return Set(reader.customExercises.map(\.uuid))
    }
}

/// Saves as often as it is allowed to, then fails.
private final class FailingContext: NSManagedObjectContext, @unchecked Sendable {
    struct SaveError: Error {}

    var remainingSaves = Int.max

    override func save() throws {
        guard remainingSaves > 0 else { throw SaveError() }
        remainingSaves -= 1
        try super.save()
    }
}

final class UnpinnedMeasurementsTests: XCTestCase {
    private typealias Measurement = WorkoutExerciseChartData.MeasurementType

    private let exercise = UUID()

    func testLeavesOutWhatIsPinnedForThisExercise() {
        let charts = [
            PinnedChart(exerciseUuid: exercise, measurementType: .totalSets),
            PinnedChart(exerciseUuid: UUID(), measurementType: .oneRM)
        ]
        XCTAssertEqual(
            [Measurement].unpinned(for: exercise, in: charts), [.oneRM, .totalWeight, .totalRepetitions]
        )
    }

    func testOffersAllWhenNothingIsPinned() {
        XCTAssertEqual([Measurement].unpinned(for: exercise, in: []), Measurement.allCases)
    }

    func testOffersNothingWhenAllArePinned() {
        let charts = Measurement.allCases.map { PinnedChart(exerciseUuid: exercise, measurementType: $0) }
        XCTAssertEqual([Measurement].unpinned(for: exercise, in: charts), [])
    }
}
