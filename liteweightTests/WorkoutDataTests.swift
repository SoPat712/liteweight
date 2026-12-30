// The rules around workouts: Live Activities, saving, plans, Health and everything the logger writes.

import XCTest
import CoreData
import Combine
import UIKit
@testable import WorkoutDataKit
@testable import liteweight

final class WorkoutTitleTests: XCTestCase {
    func testWorkoutStartedFromAPlanKeepsItsName() {
        let context = makeTestContainer().viewContext
        let plan = TrainingPlan.create(context: context)
        plan.title = "Pull"

        let workout = plan.createWorkout(context: context)
        XCTAssertEqual(workout.displayTitle(in: []), "Pull")

        plan.title = "Renamed later"
        XCTAssertEqual(workout.displayTitle(in: []), "Pull")
    }

    func testWorkoutStartedFromAnUnnamedPlanStillHasAName() {
        let context = makeTestContainer().viewContext
        let workout = TrainingPlan.create(context: context).createWorkout(context: context)
        XCTAssertFalse(workout.displayTitle(in: []).isEmpty)
    }

    func testGeneratedTitleUsesTimeOfDayAndSplit() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        func date(hour: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 8, day: 30, hour: hour))!
        }

        XCTAssertEqual(
            Workout.generatedTitle(muscleGroups: ["legs"], at: date(hour: 6), calendar: calendar),
            "Early Morning Leg Day"
        )
        XCTAssertEqual(
            Workout.generatedTitle(muscleGroups: ["chest", "arms"], at: date(hour: 22), calendar: calendar),
            "Late Night Chest + Arms"
        )
        XCTAssertEqual(
            Workout.generatedTitle(muscleGroups: ["back", "arms"], at: date(hour: 18), calendar: calendar),
            "Evening Pull Day"
        )
        XCTAssertEqual(
            Workout.generatedTitle(muscleGroups: ["chest", "shoulders"], at: date(hour: 10), calendar: calendar),
            "Morning Push Day"
        )
        XCTAssertEqual(
            Workout.generatedTitle(muscleGroups: ["legs", "chest", "back"], at: date(hour: 14), calendar: calendar),
            "Afternoon Full Body"
        )
        XCTAssertNil(Workout.generatedTitle(muscleGroups: [], at: date(hour: 10), calendar: calendar))
    }

    func testWatchWorkoutSetDisplayTextUsesOnlyRelevantUnits() {
        let weighted = WatchWorkoutSet(order: 1, weight: 65, reps: 8)
        XCTAssertEqual(weighted.displayText(weightUnit: .kilogram), "65 kg × 8")

        let fractional = WatchWorkoutSet(order: 2, weight: 37.5, reps: 9)
        XCTAssertEqual(fractional.displayText(weightUnit: .pound), "37.5 lb × 9")

        let bodyweight = WatchWorkoutSet(order: 3, weight: 0, reps: 5)
        XCTAssertEqual(bodyweight.displayText(weightUnit: .pound), "5 reps")

        let previousBodyweight = WatchWorkoutSet(
            order: 4,
            weight: 0,
            reps: 8,
            previousWeight: 0,
            previousReps: 6
        )
        XCTAssertEqual(previousBodyweight.previousDisplayText(weightUnit: .pound), "6 reps")
    }
}

final class WorkoutLiveActivitySetProgressTests: XCTestCase {
    func testLegacySnapshotDoesNotInferCompletedSetsFromOrdinal() throws {
        let data = Data(#"{"setID":"set","exerciseName":"Bench Press","setNumber":4,"setCount":6,"result":"135 lb × 8"}"#.utf8)
        let set = try JSONDecoder().decode(WorkoutActivityAttributes.SetSnapshot.self, from: data)
        XCTAssertNil(set.completedSetCount)
        XCTAssertNil(set.completedSetProgress)
    }

    func testCompletedCountRoundTripsIndependentlyOfCurrentSetNumber() throws {
        let set = WorkoutActivityAttributes.SetSnapshot(
            setID: "set", exerciseName: "Bench Press", setNumber: 4, setCount: 6,
            result: "135 lb × 8", completedSetCount: 2
        )
        let data = try JSONEncoder().encode(set)
        let decoded = try JSONDecoder().decode(WorkoutActivityAttributes.SetSnapshot.self, from: data)
        XCTAssertEqual(decoded, set)
        XCTAssertEqual(try XCTUnwrap(decoded.completedSetProgress), 1.0 / 3.0, accuracy: 0.0001)
        XCTAssertLessThan(data.count, 512)
    }

    func testProgressClampsInvalidCountsAndHandlesEmptyExercise() {
        var set = WorkoutActivityAttributes.SetSnapshot(
            setID: "set", exerciseName: "Bench Press", setNumber: 1, setCount: 4,
            result: "—", completedSetCount: -3
        )
        XCTAssertEqual(set.completedSetProgress, 0)
        set.completedSetCount = 99
        XCTAssertEqual(set.completedSetProgress, 1)
        let empty = WorkoutActivityAttributes.SetSnapshot(
            setID: nil, exerciseName: "Bench Press", setNumber: 0, setCount: 0,
            result: "—", completedSetCount: 0
        )
        XCTAssertNil(empty.completedSetProgress)
    }
}

final class WorkoutLiveActivityArtworkTests: XCTestCase {
    func testLegacySetSnapshotDecodesWithoutArtwork() throws {
        let data = Data(#"{"setID":"set","exerciseName":"Bench Press","setNumber":1,"setCount":4,"result":"135 lb × 8"}"#.utf8)
        let snapshot = try JSONDecoder().decode(WorkoutActivityAttributes.SetSnapshot.self, from: data)
        XCTAssertNil(snapshot.artworkFileName)
        XCTAssertNil(snapshot.completedSetCount)
        XCTAssertEqual(snapshot.setNumber, 1)
    }

    func testArtworkSnapshotRoundTripsWithinActivityPayloadBudget() throws {
        let set = WorkoutActivityAttributes.SetSnapshot(
            setID: UUID().uuidString,
            exerciseName: "Bench Press: Barbell",
            setNumber: 1,
            setCount: 4,
            result: "135 lb × 8",
            artworkFileName: "exercise.gif.png",
            completedSetCount: 2
        )
        let state = WorkoutActivityAttributes.ContentState(
            phase: .currentSet, displaySet: set, nextSet: set,
            confirmationUntil: nil, restTimerStart: nil, restTimerEnd: nil,
            completedSets: 0, totalSets: 20
        )
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WorkoutActivityAttributes.ContentState.self, from: data)
        XCTAssertEqual(decoded.displaySet?.artworkFileName, "exercise.gif.png")
        XCTAssertEqual(decoded.displaySet?.completedSetCount, 2)
        XCTAssertEqual(decoded, state)
        XCTAssertLessThan(data.count, 2_048, "Leave room for ActivityKit attributes and longer exercise labels")
    }

    func testOnlyUsedExercisesArePictured() throws {
        let store = ExerciseStore.shared
        let pictured = try XCTUnwrap(store.exercises.first { ($0.imageURL ?? $0.animationURL)?.isFileURL == false })
        let other = try XCTUnwrap(store.exercises.first {
            ($0.imageURL ?? $0.animationURL)?.isFileURL == false
                && ($0.imageURL ?? $0.animationURL) != (pictured.imageURL ?? pictured.animationURL)
        })
        let urls = ExerciseMediaStore.remoteMediaURLs(of: [pictured.uuid, UUID()], in: store.exercisesByUUID)
        XCTAssertEqual(urls, [try XCTUnwrap(pictured.imageURL ?? pictured.animationURL)])
        XCTAssertFalse(urls.contains(try XCTUnwrap(other.imageURL ?? other.animationURL)))
        XCTAssertTrue(ExerciseMediaStore.remoteMediaURLs(of: [], in: store.exercisesByUUID).isEmpty)
    }

    func testArtworkRejectsUntrustedFilePaths() {
        for name in ["", "../image.png", "/tmp/image.png", "a\\image.png", "image.gif", "a\u{0}.png", "https://example.com/image.png"] {
            XCTAssertNil(WorkoutLiveActivityArtwork.fileURL(for: name), name)
        }
    }

    @MainActor
    func testCachedArtworkIsReadyBeforeActivityPublication() async throws {
        let remoteURL = try XCTUnwrap(URL(string: "https://static.exercisedb.dev/media/liteweight-test-\(UUID().uuidString).gif"))
        let store = ExerciseMediaStore.shared
        let sourceURL = store.fileURL(for: remoteURL)
        let fileName = remoteURL.lastPathComponent + ".png"
        guard let artworkURL = WorkoutLiveActivityArtwork.fileURL(for: fileName) else {
            throw XCTSkip("This signing configuration has no shared artwork container")
        }
        defer {
            try? FileManager.default.removeItem(at: sourceURL)
            try? FileManager.default.removeItem(at: artworkURL)
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 192)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 256, height: 192))
        }
        try XCTUnwrap(image.pngData()).write(to: sourceURL, options: .atomic)
        XCTAssertEqual(store.liveActivityArtworkFileName(for: remoteURL), fileName)
        await store.prepareLiveActivityArtwork(fileNames: [fileName, fileName])
        let thumbnail = try XCTUnwrap(UIImage(contentsOfFile: artworkURL.path))
        XCTAssertLessThanOrEqual(max(thumbnail.size.width, thumbnail.size.height), 128)
        XCTAssertEqual(thumbnail.size.width / thumbnail.size.height, 256.0 / 192.0, accuracy: 0.02)
    }
}

@available(iOS 16.1, *)
final class WorkoutLiveActivityStateTests: XCTestCase {
    private let completedSet = WorkoutActivityAttributes.SetSnapshot(
        setID: "completed-set",
        exerciseName: "Deadlift (Barbell)",
        setNumber: 1,
        setCount: 4,
        result: "135 lb × 5 reps"
    )
    private let nextSet = WorkoutActivityAttributes.SetSnapshot(
        setID: "next-set",
        exerciseName: "Deadlift (Barbell)",
        setNumber: 2,
        setCount: 4,
        result: "135 lb × 5 reps"
    )

    func testCompletionWithRunningRestPublishesRestImmediately() {
        let now = Date(timeIntervalSinceReferenceDate: 10_000)
        let state = WorkoutActivityAttributes.ContentState(
            phase: .setCompleted,
            displaySet: completedSet,
            nextSet: nextSet,
            confirmationUntil: now.addingTimeInterval(10),
            restTimerStart: now,
            restTimerEnd: now.addingTimeInterval(70),
            completedSets: 1,
            totalSets: 4
        )

        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(9.9)), .resting)
        XCTAssertEqual(state.visibleSet(at: now.addingTimeInterval(9.9)), nextSet)
        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(10)), .resting)
        XCTAssertEqual(state.visibleSet(at: now.addingTimeInterval(10)), nextSet)
        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(69.9)), .resting)
        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(70)), .currentSet)
        XCTAssertEqual(state.visibleSet(at: now.addingTimeInterval(70)), nextSet)
    }

    func testFinalSetFinishesAfterConfirmationWithoutAnUnusedRestPhase() {
        let now = Date(timeIntervalSinceReferenceDate: 20_000)
        let state = WorkoutActivityAttributes.ContentState(
            phase: .setCompleted,
            displaySet: completedSet,
            nextSet: nil,
            confirmationUntil: now.addingTimeInterval(10),
            restTimerStart: now,
            restTimerEnd: now.addingTimeInterval(30),
            completedSets: 4,
            totalSets: 4
        )

        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(10)), .finished)
        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(30)), .finished)
    }

    func testPublishedRestPhaseStillAdvancesIfTheAppSuspends() {
        let now = Date(timeIntervalSinceReferenceDate: 30_000)
        let state = WorkoutActivityAttributes.ContentState(
            phase: .resting,
            displaySet: completedSet,
            nextSet: nextSet,
            confirmationUntil: nil,
            restTimerStart: now,
            restTimerEnd: now.addingTimeInterval(20),
            completedSets: 1,
            totalSets: 4
        )

        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(19.9)), .resting)
        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(20)), .currentSet)
        XCTAssertEqual(state.visibleSet(at: now.addingTimeInterval(20)), nextSet)
    }

    func testRestProgressClampsAtBothBoundaries() {
        let now = Date(timeIntervalSinceReferenceDate: 40_000)
        let state = WorkoutActivityAttributes.ContentState(
            phase: .resting,
            displaySet: completedSet,
            nextSet: nextSet,
            confirmationUntil: nil,
            restTimerStart: now,
            restTimerEnd: now.addingTimeInterval(60),
            completedSets: 1,
            totalSets: 4
        )

        XCTAssertEqual(state.restProgress(at: now.addingTimeInterval(-1)), 0)
        XCTAssertEqual(state.restProgress(at: now.addingTimeInterval(30)), 0.5)
        XCTAssertEqual(state.restProgress(at: now.addingTimeInterval(61)), 1)
    }
}

@available(iOS 17.0, *)
final class WorkoutLiveActivityReconciliationTests: XCTestCase {
    private var persistentContainer: NSPersistentContainer!
    private var workout: Workout!
    private var exercise: WorkoutExercise!
    private var sets: [WorkoutSet]!

    override func setUp() {
        super.setUp()
        persistentContainer = makeTestContainer()
        let context = persistentContainer.viewContext
        workout = Workout.create(context: context)
        workout.start = Date(timeIntervalSinceReferenceDate: 1_000)
        workout.isCurrentWorkout = true
        exercise = WorkoutExercise.create(context: context)
        exercise.workout = workout
        sets = (0..<3).map { index in
            let set = WorkoutSet.create(context: context)
            set.weightValue = Double(100 + index * 10)
            set.repetitionsValue = Int16(5 + index)
            set.isCompleted = index == 0
            set.workoutExercise = exercise
            return set
        }
        workout.workoutExercises = NSOrderedSet(array: [exercise])
        exercise.workoutSets = NSOrderedSet(array: sets)
    }

    override func tearDown() {
        persistentContainer.viewContext.reset()
        persistentContainer = nil
        workout = nil
        exercise = nil
        sets = nil
        super.tearDown()
    }

    private func setID(_ set: WorkoutSet) -> String {
        set.uuid?.uuidString ?? set.objectID.uriRepresentation().absoluteString
    }

    private func snapshot(for set: WorkoutSet, number: Int) -> WorkoutActivityAttributes.SetSnapshot {
        WorkoutActivityAttributes.SetSnapshot(
            setID: setID(set),
            exerciseName: "Exercise",
            setNumber: number,
            setCount: sets.count,
            result: "stale result"
        )
    }

    private func priorState(
        phase: WorkoutActivityAttributes.Phase = .setCompleted,
        confirmationUntil: Date? = Date(timeIntervalSinceReferenceDate: 2_000)
    ) -> WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(
            phase: phase,
            displaySet: snapshot(for: sets[0], number: 1),
            nextSet: snapshot(for: sets[1], number: 2),
            confirmationUntil: confirmationUntil,
            restTimerStart: nil,
            restTimerEnd: nil,
            completedSets: 1,
            totalSets: 3
        )
    }

    private func reconcile(
        prior: WorkoutActivityAttributes.ContentState?,
        now: Date = Date(timeIntervalSinceReferenceDate: 1_500),
        restTimerStart: Date? = nil,
        restTimerEnd: Date? = nil
    ) -> WorkoutActivityAttributes.ContentState {
        WorkoutLiveActivityManager.shared.reconciledState(
            for: workout,
            priorState: prior,
            now: now,
            restTimerStart: restTimerStart,
            restTimerEnd: restTimerEnd
        )
    }

    func testReconciliationRefreshesEditedWeightAndRepetitions() {
        sets[1].weightValue = 225
        sets[1].repetitionsValue = 8

        let state = reconcile(prior: priorState())

        XCTAssertEqual(state.nextSet?.setID, setID(sets[1]))
        XCTAssertEqual(
            state.nextSet?.result,
            sets[1].resultTitle(weightUnit: SettingsStore.shared.weightUnit)
        )
        XCTAssertNotEqual(state.nextSet?.result, "stale result")
    }

    /// The logger fills reps in from the set before; the activity has to show and log the same number.
    @MainActor
    func testActivityShowsAndLogsTheRepetitionsTheLoggerFillsIn() throws {
        sets[1].weightValue = 62.5
        sets[1].repetitions = nil
        let expected = sets[1].resultTitle(
            values: .init(weight: 62.5, repetitions: 5), weightUnit: SettingsStore.shared.weightUnit)

        XCTAssertEqual(reconcile(prior: priorState()).nextSet?.result, expected)
        XCTAssertTrue(expected.hasSuffix("× 5"))

        try WorkoutLiveActivityIntentHandler.persistCompletion(
            set: sets[1], workout: workout, at: Date(timeIntervalSinceReferenceDate: 4_000),
            values: exercise.prefilledValues(for: sets[1]), save: {})
        XCTAssertTrue(sets[1].isCompleted)
        XCTAssertEqual(sets[1].weightValue, 62.5)
        XCTAssertEqual(sets[1].repetitionsValue, 5)
    }

    /// A set started without a rep target stores a placeholder of 5, which neither the logger nor the
    /// activity shows. Logging from the activity must not turn it into a result.
    @MainActor
    func testActivityDoesNotLogAPlaceholderItDoesNotShow() throws {
        sets[1].weightValue = 0
        sets[1].repetitionsValue = 5
        sets[1].durationValue = 60

        try WorkoutLiveActivityIntentHandler.persistCompletion(
            set: sets[1], workout: workout, at: Date(timeIntervalSinceReferenceDate: 4_000),
            values: .init(weight: 45), save: {})

        XCTAssertTrue(sets[1].isCompleted)
        XCTAssertEqual(sets[1].weightValue, 45)
        XCTAssertNil(sets[1].repetitions)
        XCTAssertNil(sets[1].durationValue)
    }

    @MainActor
    func testActivityCarriesTheLastLoggedSetIntoAnUntouchedOne() throws {
        sets[0].weightValue = 45
        sets[0].repetitionsValue = 10
        sets[1].weight = nil
        sets[1].repetitions = nil
        let carried = try XCTUnwrap(exercise.prefilledValues(for: sets[1]))

        XCTAssertEqual(carried.weight, 45)
        XCTAssertEqual(carried.repetitions, 10)
        XCTAssertEqual(reconcile(prior: priorState()).nextSet?.result,
                       sets[1].resultTitle(values: carried, weightUnit: SettingsStore.shared.weightUnit))

        try WorkoutLiveActivityIntentHandler.persistCompletion(
            set: sets[1], workout: workout, at: Date(timeIntervalSinceReferenceDate: 4_000),
            values: exercise.prefilledValues(for: sets[1]), save: {})
        XCTAssertEqual(sets[1].weightValue, 45)
        XCTAssertEqual(sets[1].repetitionsValue, 10)
    }

    func testActivityKeepsStoredValuesOverSuggestedOnes() {
        XCTAssertEqual(exercise.prefilledValues(for: sets[1]), .init(weight: 110, repetitions: 6))
        XCTAssertNil(exercise.prefilledValues(for: sets[0]), "A logged set keeps its own result")
    }

    func testMissingValuesAreLeftOutOfTheTitleInsteadOfShownAsZero() {
        let unit = SettingsStore.shared.weightUnit
        XCTAssertFalse(sets[1].resultTitle(values: .init(weight: 100), weightUnit: unit).contains("×"))
        XCTAssertEqual(sets[1].resultTitle(values: .init(repetitions: 8), weightUnit: unit), "8 reps")
        XCTAssertEqual(sets[1].resultTitle(values: .init(), weightUnit: unit), "—")
    }

    func testReconciliationSelectsFollowingSetWhenPriorNextSetWasRemoved() {
        let prior = priorState()
        let removed = sets[1]
        exercise.workoutSets = NSOrderedSet(array: [sets[0], sets[2]])
        persistentContainer.viewContext.delete(removed)
        persistentContainer.viewContext.processPendingChanges()

        let state = reconcile(prior: prior)

        XCTAssertEqual(state.nextSet?.setID, setID(sets[2]))
        XCTAssertEqual(state.nextSet?.setNumber, 2)
        XCTAssertEqual(state.totalSets, 2)
    }

    func testReconciliationIgnoresSetPendingDeletionWithoutRelationshipCleanup() {
        let prior = priorState()
        persistentContainer.viewContext.delete(sets[1])

        let state = reconcile(prior: prior)

        XCTAssertEqual(state.nextSet?.setID, setID(sets[2]))
        XCTAssertEqual(state.nextSet?.setNumber, 2)
        XCTAssertEqual(state.nextSet?.setCount, 2)
        XCTAssertEqual(state.totalSets, 2)
    }

    func testReconciliationDropsConfirmationWhenCompletedAnchorWasRemoved() {
        let prior = priorState()
        let removed = sets[0]
        exercise.workoutSets = NSOrderedSet(array: [sets[1], sets[2]])
        persistentContainer.viewContext.delete(removed)
        persistentContainer.viewContext.processPendingChanges()

        let state = reconcile(prior: prior)

        XCTAssertEqual(state.phase, .currentSet)
        XCTAssertNil(state.confirmationUntil)
        XCTAssertEqual(state.nextSet?.setID, setID(sets[1]))
        XCTAssertEqual(state.completedSets, 0)
        XCTAssertEqual(state.totalSets, 2)
    }

    func testReconciliationUsesCurrentOrderAfterCompletedAnchor() {
        exercise.workoutSets = NSOrderedSet(array: [sets[0], sets[2], sets[1]])

        let state = reconcile(prior: priorState())

        XCTAssertEqual(state.nextSet?.setID, setID(sets[2]))
        XCTAssertEqual(state.nextSet?.setNumber, 2)
    }

    func testRepeatedReconciliationRetainsAnchorWithEarlierIncompleteSet() {
        exercise.workoutSets = NSOrderedSet(array: [sets[1], sets[0], sets[2]])
        let first = reconcile(prior: priorState(phase: .resting, confirmationUntil: nil))

        let second = reconcile(prior: first)

        XCTAssertEqual(first.displaySet?.setID, setID(sets[0]))
        XCTAssertEqual(first.nextSet?.setID, setID(sets[2]))
        XCTAssertEqual(second.displaySet?.setID, setID(sets[0]))
        XCTAssertEqual(second.nextSet?.setID, setID(sets[2]))
    }

    func testSupersetActivityUsesTheSameNextSetAsTheFocusedEditor() {
        let context = persistentContainer.viewContext
        let group = UUID()
        exercise.supersetUuid = group
        let partner = WorkoutExercise.create(context: context)
        partner.workout = workout
        partner.supersetUuid = group
        let partnerSets = (0..<2).map { _ -> WorkoutSet in
            let set = WorkoutSet.create(context: context)
            set.workoutExercise = partner
            return set
        }
        partner.workoutSets = NSOrderedSet(array: partnerSets)
        workout.workoutExercises = NSOrderedSet(array: [exercise!, partner])

        let first = reconcile(prior: priorState(phase: .resting, confirmationUntil: nil))
        XCTAssertEqual(first.nextSet?.setID, setID(partnerSets[0]))
        XCTAssertEqual(WorkoutSetFocus.next(in: workout)?.setID, partnerSets[0].objectID)
        partnerSets[0].isCompleted = true
        let second = reconcile(prior: first)
        XCTAssertEqual(second.nextSet?.setID, setID(sets[1]))
        XCTAssertEqual(WorkoutSetFocus.next(in: workout)?.setID, sets[1].objectID)
    }

    func testLinkedExercisesFinishOneByOneWithoutAdvancingThroughSupersets() {
        let context = persistentContainer.viewContext
        let group = UUID()
        exercise.supersetUuid = group
        let partner = WorkoutExercise.create(context: context)
        partner.workout = workout
        partner.supersetUuid = group
        let partnerSet = WorkoutSet.create(context: context)
        partnerSet.workoutExercise = partner
        partner.workoutSets = NSOrderedSet(object: partnerSet)
        workout.workoutExercises = NSOrderedSet(array: [exercise!, partner])

        XCTAssertEqual(WorkoutSetFocus.next(in: workout, alternatingSupersets: true)?.setID, partnerSet.objectID)
        XCTAssertEqual(WorkoutSetFocus.next(in: workout, alternatingSupersets: false)?.setID, sets[1].objectID)
        sets.forEach { $0.isCompleted = true }
        XCTAssertEqual(WorkoutSetFocus.next(in: workout, alternatingSupersets: false)?.setID, partnerSet.objectID)
    }

    func testCarryOverDecidesWhetherTheLastWorkoutFillsSets() {
        let context = persistentContainer.viewContext
        let previous = WorkoutSet.create(context: context)
        previous.weightValue = 60
        previous.repetitionsValue = 8
        previous.isCompleted = true
        let next = WorkoutExercise.create(context: context)
        next.workout = workout
        let first = WorkoutSet.create(context: context), second = WorkoutSet.create(context: context)
        next.workoutSets = NSOrderedSet(array: [first, second])

        let filled = next.prefilledValues(for: first, previousSets: [previous], carryingOver: true)
        XCTAssertEqual(filled?.weight, 60)
        XCTAssertEqual(filled?.repetitions, 8)
        let empty = next.prefilledValues(for: first, previousSets: [previous], carryingOver: false)
        XCTAssertNotNil(empty)
        XCTAssertNil(empty?.weight)
        XCTAssertNil(empty?.repetitions)

        // What was logged in this workout still fills the sets after it.
        first.weightValue = 70
        first.repetitionsValue = 6
        first.isCompleted = true
        let following = next.prefilledValues(for: second, previousSets: [previous], carryingOver: false)
        XCTAssertEqual(following?.weight, 70)
        XCTAssertEqual(following?.repetitions, 6)
    }

    func testReconciliationFinishesWithoutReopeningCompletedSets() {
        sets.forEach { $0.isCompleted = true }

        let state = reconcile(prior: priorState(confirmationUntil: nil))

        XCTAssertEqual(state.phase, .finished)
        XCTAssertNil(state.nextSet)
        XCTAssertNil(state.restTimerStart)
        XCTAssertNil(state.restTimerEnd)
        XCTAssertEqual(state.completedSets, 3)
        XCTAssertEqual(state.totalSets, 3)
    }

    func testReconciliationRestoresActiveRestTimerWithoutPriorActivityState() {
        let now = Date(timeIntervalSinceReferenceDate: 3_000)
        let timerStart = now.addingTimeInterval(-15)
        let timerEnd = now.addingTimeInterval(45)

        let state = reconcile(
            prior: nil,
            now: now,
            restTimerStart: timerStart,
            restTimerEnd: timerEnd
        )

        XCTAssertEqual(state.phase, .resting)
        XCTAssertEqual(state.restTimerStart, timerStart)
        XCTAssertEqual(state.restTimerEnd, timerEnd)
        XCTAssertEqual(state.nextSet?.setID, setID(sets[1]))
    }

    func testDeletingEverySetClearsStaleSnapshotsWithoutFinishingEmptyWorkout() {
        let prior = priorState()
        exercise.workoutSets = NSOrderedSet()
        sets.forEach { persistentContainer.viewContext.delete($0) }

        let state = reconcile(prior: prior)

        XCTAssertEqual(state.phase, .currentSet)
        XCTAssertNil(state.displaySet)
        XCTAssertNil(state.nextSet)
        XCTAssertEqual(state.totalSets, 0)
    }

    @MainActor
    func testFailedCompletionSaveRestoresOwnedFieldsOnly() async {
        enum ExpectedError: Error { case saveFailed }
        let set = sets[1]
        set.repetitionsValue = 12
        let previousCompletedAt = Date(timeIntervalSinceReferenceDate: 500)
        set.completedAt = previousCompletedAt
        workout.start = nil

        do {
            try WorkoutLiveActivityIntentHandler.persistCompletion(
                set: set,
                workout: workout,
                at: Date(timeIntervalSinceReferenceDate: 4_000),
                values: .init(weight: 200, repetitions: 3),
                save: { throw ExpectedError.saveFailed }
            )
            XCTFail("Expected the save to fail")
        } catch ExpectedError.saveFailed {
            // Expected. Assertions below verify the targeted restoration.
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertFalse(set.isCompleted)
        XCTAssertEqual(set.completedAt, previousCompletedAt)
        XCTAssertNil(workout.start)
        XCTAssertEqual(set.repetitionsValue, 12)
        XCTAssertEqual(set.weightValue, 110)
        XCTAssertTrue(persistentContainer.viewContext.hasChanges)
    }
}

final class WatchEventPersistenceTests: XCTestCase {
    private enum ExpectedError: Error { case saveFailed }

    private var persistentContainer: NSPersistentContainer!
    private var context: NSManagedObjectContext!
    private var workout: Workout!
    private var exercise: WorkoutExercise!
    private var sets: [WorkoutSet]!

    override func setUp() {
        super.setUp()
        persistentContainer = makeTestContainer()
        context = persistentContainer.viewContext
        workout = Workout.create(context: context)
        workout.isCurrentWorkout = true
        workout.start = Date(timeIntervalSinceReferenceDate: 1_000)
        exercise = WorkoutExercise.create(context: context)
        exercise.workout = workout
        sets = (0..<2).map { index in
            let set = WorkoutSet.create(context: context)
            set.weightValue = Double(100 + index * 10)
            set.repetitionsValue = Int16(5 + index)
            set.workoutExercise = exercise
            return set
        }
        workout.workoutExercises = NSOrderedSet(array: [exercise])
        exercise.workoutSets = NSOrderedSet(array: sets)
        try! context.save()
    }

    override func tearDown() {
        context.reset()
        context = nil
        persistentContainer = nil
        workout = nil
        exercise = nil
        sets = nil
        super.tearDown()
    }

    private func event(
        kind: WatchWorkoutEventKind,
        setID: UUID? = nil,
        weight: Double? = nil,
        reps: Int? = nil,
        id: UUID = UUID()
    ) -> WatchWorkoutEvent {
        WatchWorkoutEvent(
            workoutID: workout.uuid!,
            sequence: 1,
            kind: kind,
            exerciseID: exercise.uuid,
            setID: setID,
            weight: weight,
            reps: reps,
            id: id
        )
    }

    func testFailedScalarUpdateRestoresEventFieldsAndPreservesPendingUserEdit() {
        let originalWeight = sets[0].weight
        let originalRepetitions = sets[0].repetitions
        workout.title = "Pending user title"
        var effects = 0
        var acknowledgements = 0
        let update = event(
            kind: .setUpdated,
            setID: sets[0].uuid,
            weight: 225,
            reps: 12
        )

        XCTAssertThrowsError(try WatchConnectionManager.commitWatchEventMutation(
            in: context,
            save: { throw ExpectedError.saveFailed },
            mutation: {
                _ = try WatchConnectionManager.shared.applyWatchEventModelMutation(
                    update,
                    to: self.workout,
                    in: self.context
                )
                return .init(perform: { effects += 1 })
            },
            didPersist: { acknowledgements += 1 }
        ))

        XCTAssertEqual(sets[0].weight, originalWeight)
        XCTAssertEqual(sets[0].repetitions, originalRepetitions)
        XCTAssertEqual(workout.title, "Pending user title")
        XCTAssertEqual(effects, 0)
        XCTAssertEqual(acknowledgements, 0)
        XCTAssertTrue(context.hasChanges)
    }

    func testAChangeTheDatabaseRefusesIsKeptAndTheDiskIsNotToBlame() throws {
        let end = workout.start!.addingTimeInterval(-60)
        XCTAssertThrowsError(try WatchConnectionManager.persistWatchEventMutation(
            in: context,
            save: { try self.context.save() },
            mutation: {
                self.workout.end = end
                return .none
            }
        )) { XCTAssertTrue(ParkedWatchEvents.isRefusal($0), "\($0)") }
        XCTAssertThrowsError(try WatchConnectionManager.persistWatchEventMutation(
            in: context,
            save: { try self.context.save() },
            mutation: {
                self.workout.end = end
                self.sets[0].workoutExercise = nil
                self.sets[1].workoutExercise = nil
                return .none
            }
        )) { XCTAssertTrue(ParkedWatchEvents.isRefusal($0), "\($0)") }
        XCTAssertNil(workout.end)
        XCTAssertFalse(ParkedWatchEvents.isRefusal(CocoaError(.fileWriteOutOfSpace)))
        XCTAssertFalse(ParkedWatchEvents.isRefusal(NSError(domain: NSSQLiteErrorDomain, code: 13)))
        XCTAssertFalse(ParkedWatchEvents.isRefusal(ExpectedError.saveFailed))
    }

    func testRefusedChangesSurviveARestartUntilTheyAreDone() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("parked.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let update = event(kind: .setUpdated, setID: sets[0].uuid, weight: 60, reps: 5)
        let deletion = event(kind: .setDeleted, setID: sets[1].uuid)
        let old = WatchWorkoutEvent(workoutID: UUID(), sequence: 1, kind: .setAdded,
                                    createdAt: Date(timeIntervalSinceNow: -ParkedWatchEvents.lifetime - 60))

        let parked = ParkedWatchEvents(url: url)
        try [update, deletion, old, update].forEach(parked.park)
        XCTAssertEqual(parked.events.map(\.id), [update, deletion, old].map(\.id))

        let afterRestart = ParkedWatchEvents(url: url)
        XCTAssertEqual(afterRestart.events.map(\.id), [update, deletion].map(\.id))
        XCTAssertEqual(afterRestart.events.first?.weight, 60)
        afterRestart.remove(update.id)
        XCTAssertFalse(ParkedWatchEvents(url: url).contains(update.id))

        afterRestart.removeChanges(of: workout.uuid!, before: 1)
        XCTAssertTrue(afterRestart.contains(deletion.id))
        afterRestart.removeChanges(of: UUID(), before: 2)
        XCTAssertTrue(afterRestart.contains(deletion.id))
        afterRestart.removeChanges(of: workout.uuid!, before: 2)
        XCTAssertTrue(ParkedWatchEvents(url: url).events.isEmpty)
    }

    func testTooManyRefusedChangesWaitOnTheWatch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let parked = ParkedWatchEvents(url: url)
        for _ in 0..<ParkedWatchEvents.limit { try parked.park(event(kind: .setAdded, setID: UUID())) }
        XCTAssertThrowsError(try parked.park(event(kind: .setAdded, setID: UUID())))
        XCTAssertEqual(parked.events.count, ParkedWatchEvents.limit)
    }

    func testFailedSetInsertionRemovesInsertedObject() {
        let insertedID = UUID()
        let add = event(kind: .setAdded, setID: insertedID, weight: 140, reps: 8)

        XCTAssertThrowsError(try WatchConnectionManager.persistWatchEventMutation(
            in: context,
            save: { throw ExpectedError.saveFailed },
            mutation: {
                try WatchConnectionManager.shared.applyWatchEventModelMutation(
                    add,
                    to: self.workout,
                    in: self.context
                )
            }
        ))

        let currentSets = exercise.workoutSets?.array.compactMap { $0 as? WorkoutSet } ?? []
        XCTAssertEqual(currentSets.count, 2)
        XCTAssertFalse(currentSets.contains { $0.uuid == insertedID })
        XCTAssertFalse(context.insertedObjects.contains { ($0 as? WorkoutSet)?.uuid == insertedID })
    }

    func testFailedSetDeletionRestoresDeletedObjectAndRelationship() {
        let deletedID = sets[0].uuid!
        let delete = event(kind: .setDeleted, setID: deletedID)

        XCTAssertThrowsError(try WatchConnectionManager.persistWatchEventMutation(
            in: context,
            save: { throw ExpectedError.saveFailed },
            mutation: {
                try WatchConnectionManager.shared.applyWatchEventModelMutation(
                    delete,
                    to: self.workout,
                    in: self.context
                )
            }
        ))

        let currentSets = exercise.workoutSets?.array.compactMap { $0 as? WorkoutSet } ?? []
        XCTAssertEqual(currentSets.count, 2)
        XCTAssertTrue(currentSets.contains { $0.uuid == deletedID })
        XCTAssertFalse(sets[0].isDeleted)
    }

    func testFailedEventCanRetryAndOnlyThenPerformEffectsAndAcknowledge() throws {
        let update = event(kind: .setUpdated, setID: sets[0].uuid, weight: 180, reps: 9)
        var effects = 0
        var acknowledgements = 0

        XCTAssertThrowsError(try WatchConnectionManager.commitWatchEventMutation(
            in: context,
            save: { throw ExpectedError.saveFailed },
            mutation: {
                _ = try WatchConnectionManager.shared.applyWatchEventModelMutation(
                    update,
                    to: self.workout,
                    in: self.context
                )
                return .init(perform: { effects += 1 })
            },
            didPersist: { acknowledgements += 1 }
        ))

        try WatchConnectionManager.commitWatchEventMutation(
            in: context,
            save: { try self.context.save() },
            mutation: {
                _ = try WatchConnectionManager.shared.applyWatchEventModelMutation(
                    update,
                    to: self.workout,
                    in: self.context
                )
                return .init(perform: { effects += 1 })
            },
            didPersist: { acknowledgements += 1 }
        )

        XCTAssertEqual(sets[0].weightValue, 180, accuracy: 0.001)
        XCTAssertEqual(sets[0].repetitionsValue, 9)
        XCTAssertEqual(effects, 1)
        XCTAssertEqual(acknowledgements, 1)
        XCTAssertFalse(context.hasChanges)
    }

    func testDuplicateSetAddedEventRemainsIdempotent() throws {
        let insertedID = UUID()
        let eventID = UUID()
        let add = event(kind: .setAdded, setID: insertedID, id: eventID)

        for _ in 0..<2 {
            _ = try WatchConnectionManager.persistWatchEventMutation(
                in: context,
                save: { try self.context.save() },
                mutation: {
                    try WatchConnectionManager.shared.applyWatchEventModelMutation(
                        add,
                        to: self.workout,
                        in: self.context
                    )
                }
            )
        }

        let matchingSets = exercise.workoutSets?.array.compactMap { $0 as? WorkoutSet }
            .filter { $0.uuid == insertedID } ?? []
        XCTAssertEqual(matchingSets.count, 1)
    }

    func testThrowDuringMutationRestoresPendingChangesBeforeUndo() {
        let originalWeight = sets[0].weightValue
        workout.title = "Keep this pending title"
        XCTAssertThrowsError(try WatchConnectionManager.persistWatchEventMutation(
            in: context,
            save: { XCTFail("A throwing mutation cannot be saved") },
            mutation: {
                self.sets[0].weightValue = 999
                throw ExpectedError.saveFailed
            }
        ))
        XCTAssertEqual(sets[0].weightValue, originalWeight)
        XCTAssertEqual(workout.title, "Keep this pending title")
    }

    func testLateDiscardKeepsAWorkoutThatWentOnOnThePhone() throws {
        let discarded = Date(timeIntervalSinceReferenceDate: 2_000)
        func apply() throws {
            let discard = WatchWorkoutEvent(workoutID: workout.uuid!, sequence: 1, kind: .workoutDiscarded, createdAt: discarded)
            try WatchConnectionManager.persistWatchEventMutation(in: context, save: { try self.context.save() }, mutation: {
                try WatchConnectionManager.shared.applyWatchEventModelMutation(discard, to: self.workout, in: self.context)
            })
        }
        sets[0].isCompleted = true
        sets[0].completedAt = discarded.addingTimeInterval(60)
        try apply()
        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 1)
        XCTAssertTrue(workout.isCurrentWorkout)

        sets[0].completedAt = discarded.addingTimeInterval(-60)
        try apply()
        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 0)
    }

    func testFinishWithHealthOffIgnoresTheWatchRecordingsFailure() throws {
        sets.forEach { $0.isCompleted = true }
        workout.isCurrentWorkout = false
        workout.end = Date(timeIntervalSinceReferenceDate: 2_000)
        workout.healthExportState = "watch-off"
        let failure = WatchWorkoutEvent(workoutID: workout.uuid!, sequence: 1, kind: .workoutFailed, endDate: workout.end)
        try WatchConnectionManager.persistWatchEventMutation(in: context, save: { try self.context.save() }, mutation: {
            try WatchConnectionManager.shared.applyWatchEventModelMutation(failure, to: self.workout, in: self.context)
        })
        XCTAssertEqual(workout.healthExportState, "watch-off")
    }

    func testFailedWorkoutDiscardRestoresCascadingRelationships() {
        let originalID = workout.uuid
        let discard = event(kind: .workoutDiscarded)
        workout.title = "Pending title"
        XCTAssertThrowsError(try WatchConnectionManager.persistWatchEventMutation(
            in: context,
            save: { throw ExpectedError.saveFailed },
            mutation: {
                try WatchConnectionManager.shared.applyWatchEventModelMutation(
                    discard, to: self.workout, in: self.context
                )
            }
        ))
        XCTAssertFalse(workout.isDeleted)
        XCTAssertEqual(workout.uuid, originalID)
        XCTAssertEqual(workout.title, "Pending title")
        XCTAssertEqual(workout.workoutExercises?.count, 1)
        XCTAssertEqual(exercise.workoutSets?.count, 2)
        XCTAssertTrue(sets.allSatisfy { !$0.isDeleted })
    }
}

@available(iOS 17.0, *)
final class WorkoutPausedLiveActivityTests: XCTestCase {
    private var next: WorkoutActivityAttributes.SetSnapshot {
        .init(setID: "next", exerciseName: "Bench Press", setNumber: 2, setCount: 3, result: "100 lb × 8")
    }

    private func state(phase: WorkoutActivityAttributes.Phase = .resting) -> WorkoutActivityAttributes.ContentState {
        .init(phase: phase, displaySet: next, nextSet: next,
              confirmationUntil: Date(timeIntervalSince1970: 1_010),
              restTimerStart: nil, restTimerEnd: nil, completedSets: 1, totalSets: 3,
              pausedRestRemaining: 45)
    }

    func testPausedRestDoesNotAdvanceWithWallClockTime() {
        let paused = state()
        XCTAssertEqual(paused.resolvedPhase(at: Date(timeIntervalSince1970: 9_000)), .resting)
        XCTAssertEqual(paused.visibleSet(at: Date()), next)
        XCTAssertNil(paused.restProgress(at: Date()))
        XCTAssertEqual(paused.pausedRestRemaining, 45)
    }

    func testCompletionWithPausedRestPublishesRestImmediately() {
        let paused = state(phase: .setCompleted)
        XCTAssertEqual(paused.resolvedPhase(at: Date(timeIntervalSince1970: 1_005)), .resting)
        XCTAssertEqual(paused.resolvedPhase(at: Date(timeIntervalSince1970: 1_020)), .resting)
    }

    func testOlderActivityPayloadStillDecodesWithoutPauseField() throws {
        let encoded = try JSONEncoder().encode(state())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "pausedRestRemaining")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(WorkoutActivityAttributes.ContentState.self, from: legacyData)
        XCTAssertNil(decoded.pausedRestRemaining)
        XCTAssertFalse(decoded.isRestPaused)
        XCTAssertEqual(decoded.resolvedPhase(at: Date()), .currentSet)
    }

    func testReconciliationRetainsPausedRestAndClearsItAfterLastSet() {
        let container = makeTestContainer()
        let workout = Workout.create(context: container.viewContext)
        let exercise = WorkoutExercise.create(context: container.viewContext)
        exercise.workout = workout
        let set = WorkoutSet.create(context: container.viewContext)
        set.workoutExercise = exercise
        let now = Date()
        // Even old dates must remain in a paused payload; only the total and
        // captured remaining time determine its frozen progress.
        let start = now.addingTimeInterval(-300)
        let end = start.addingTimeInterval(120)
        let reconcile = {
            WorkoutLiveActivityManager.shared.reconciledState(
                for: workout, priorState: nil, now: now, restTimerStart: start,
                restTimerEnd: end, pausedRestRemaining: 45
            )
        }
        let paused = reconcile()
        XCTAssertEqual(paused.phase, .resting)
        XCTAssertEqual(paused.pausedRestRemaining, 45)
        XCTAssertEqual(paused.restTimerStart, start)
        XCTAssertEqual(paused.restTimerEnd, end)
        XCTAssertEqual(paused.restDuration, 120)
        XCTAssertEqual(paused.restProgress(at: now), 0.625)
        XCTAssertEqual(paused.restProgress(at: now.addingTimeInterval(300)), 0.625)
        set.isCompleted = true
        XCTAssertEqual(reconcile().phase, .finished)
        XCTAssertNil(reconcile().pausedRestRemaining)
        XCTAssertNil(reconcile().restTimerInterval)
    }
}

final class WorkoutLifecyclePersistenceTests: XCTestCase {
    private enum Failure: Error { case save }
    private var container: NSPersistentContainer!
    private var workout: Workout!
    private var exercise: WorkoutExercise!

    override func setUpWithError() throws {
        container = makeTestContainer()
        let context = container.viewContext
        workout = Workout.create(context: context)
        workout.isCurrentWorkout = true
        workout.start = Date(timeIntervalSince1970: 1_000)
        exercise = WorkoutExercise.create(context: context)
        exercise.workout = workout
        for completed in [true, false] {
            let set = WorkoutSet.create(context: context)
            set.workoutExercise = exercise
            set.weightValue = 50
            set.repetitionsValue = 8
            set.isCompleted = completed
        }
        try context.save()
    }

    override func tearDown() {
        container.viewContext.reset()
        container = nil
        workout = nil
        exercise = nil
    }

    func testFailedFinishRestoresUncompletedSetsAndEditorValues() {
        workout.title = "Pending title"
        XCTAssertThrowsError(try workout.finish(syncToHealth: false, save: { throw Failure.save }) {
            self.workout.title = "Changed by finish editor"
            self.workout.end = Date(timeIntervalSince1970: 2_000)
            self.workout.sessionEffortValue = 8
        })
        XCTAssertTrue(workout.isCurrentWorkout)
        XCTAssertNil(workout.end)
        XCTAssertEqual(workout.title, "Pending title")
        XCTAssertEqual(exercise.workoutSets?.count, 2)
        XCTAssertEqual(workout.workoutExercises?.count, 1)
        XCTAssertTrue(container.viewContext.hasChanges)
    }

    func testFailedCancelLeavesWorkoutAndRelationshipsIntact() {
        XCTAssertThrowsError(try workout.cancel(save: { throw Failure.save }))
        XCTAssertFalse(workout.isDeleted)
        XCTAssertTrue(workout.isCurrentWorkout)
        XCTAssertEqual(workout.workoutExercises?.count, 1)
        XCTAssertEqual(exercise.workoutSets?.count, 2)
    }

    func testFailedHistoryDeletionLeavesSavedWorkoutIntact() {
        XCTAssertThrowsError(try workout.delete(save: { throw Failure.save }))
        XCTAssertFalse(workout.isDeleted)
        XCTAssertEqual(exercise.workoutSets?.count, 2)
    }

    func testFailedStartRestoresPriorStartAndStatus() {
        let originalStart = workout.start
        workout.isCurrentWorkout = false
        XCTAssertThrowsError(try workout.start(save: { throw Failure.save }))
        XCTAssertFalse(workout.isCurrentWorkout)
        XCTAssertEqual(workout.start, originalStart)
    }
}

final class CurrentWorkoutMutationPersistenceTests: XCTestCase {
    private enum Failure: Error { case save }
    private var container: NSPersistentContainer!
    private var workout: Workout!
    private var exercises: [WorkoutExercise]!

    override func setUpWithError() throws {
        container = makeTestContainer()
        let context = container.viewContext
        workout = Workout.create(context: context)
        workout.isCurrentWorkout = true
        workout.start = Date(timeIntervalSince1970: 1_000)
        exercises = (0..<2).map { index in
            let exercise = WorkoutExercise.create(context: context)
            exercise.uuid = UUID()
            exercise.exerciseUuid = UUID()
            exercise.comment = "Exercise \(index)"
            workout.addToWorkoutExercises(exercise)

            let set = WorkoutSet.create(context: context)
            set.uuid = UUID()
            set.weightValue = Double(40 + index)
            set.repetitionsValue = 5
            exercise.addToWorkoutSets(set)
            return exercise
        }
        try context.save()
    }

    override func tearDown() {
        container.viewContext.reset()
        container = nil
        workout = nil
        exercises = nil
    }

    func testFailedExerciseInsertionRemovesInsertedGraphAndPreservesPendingEdit() {
        let context = container.viewContext
        workout.title = "Pending title"

        XCTAssertThrowsError(try CurrentWorkoutPersistence.perform(
            in: context,
            save: { throw Failure.save }
        ) {
            let exercise = WorkoutExercise.create(context: context)
            workout.addToWorkoutExercises(exercise)
            let set = WorkoutSet.create(context: context)
            exercise.addToWorkoutSets(set)
        })

        XCTAssertEqual(workout.workoutExercises?.count, 2)
        XCTAssertTrue(context.insertedObjects.isEmpty)
        XCTAssertEqual(workout.title, "Pending title")
        XCTAssertTrue(context.hasChanges)
    }

    func testFailedSetDeletionRestoresObjectAndRelationship() throws {
        let context = container.viewContext
        let exercise = try XCTUnwrap(exercises.first)
        let set = try XCTUnwrap(exercise.workoutSets?.firstObject as? WorkoutSet)

        XCTAssertThrowsError(try CurrentWorkoutPersistence.perform(
            in: context,
            save: { throw Failure.save }
        ) {
            exercise.removeFromWorkoutSets(set)
            context.delete(set)
        })

        XCTAssertFalse(set.isDeleted)
        XCTAssertEqual(set.workoutExercise, exercise)
        XCTAssertEqual(exercise.workoutSets?.count, 1)
        XCTAssertTrue(context.deletedObjects.isEmpty)
    }

    func testFailedExerciseReorderRestoresOriginalOrder() {
        let context = container.viewContext
        let originalIDs = exercises.map(\.objectID)

        XCTAssertThrowsError(try CurrentWorkoutPersistence.perform(
            in: context,
            save: { throw Failure.save }
        ) {
            workout.workoutExercises = NSOrderedSet(array: Array(exercises.reversed()))
        })

        let restoredIDs = workout.workoutExercises?.array
            .compactMap { ($0 as? WorkoutExercise)?.objectID }
        XCTAssertEqual(restoredIDs, originalIDs)
    }

    func testFailedConfigurationMutationRestoresAllSetFields() throws {
        let context = container.viewContext
        let exercise = try XCTUnwrap(exercises.first)
        let set = try XCTUnwrap(exercise.workoutSets?.firstObject as? WorkoutSet)
        let originalWeight = set.weightValue
        let originalRepetitions = set.repetitionsValue

        XCTAssertThrowsError(try CurrentWorkoutPersistence.perform(
            in: context,
            save: { throw Failure.save }
        ) {
            exercise.restTimerDurationValue = 90
            set.durationValue = 60
            set.weightValue = 0
            set.repetitionsValue = 0
        })

        XCTAssertNil(exercise.restTimerDurationValue)
        XCTAssertNil(set.durationValue)
        XCTAssertEqual(set.weightValue, originalWeight)
        XCTAssertEqual(set.repetitionsValue, originalRepetitions)
    }
}

final class SavedWorkoutEditorPersistenceTests: XCTestCase {
    private struct SaveFailure: Error {}
    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }

    override func setUp() {
        super.setUp()
        container = makeTestContainer()
    }

    override func tearDown() {
        context.reset()
        container = nil
        super.tearDown()
    }

    private func savedRoutine() throws -> TrainingPlan {
        let routine = TrainingPlan.create(context: context)
        routine.title = "Push"
        let exercise = PlanExercise.create(context: context)
        exercise.plan = routine
        exercise.exerciseUuid = UUID()
        exercise.restTimerDurationValue = 90
        let set = PlanSet.create(context: context)
        set.planExercise = exercise
        set.weightValue = 50
        set.minRepetitionsValue = 8
        set.maxRepetitionsValue = 10
        try context.save()
        return routine
    }

    func testFailedEditKeepsDraftAndCanRetryWithoutReplacingHistoryLinks() throws {
        let routine = try savedRoutine()
        let originalExercise = try XCTUnwrap(routine.planExercises?.firstObject as? PlanExercise)
        let originalSet = try XCTUnwrap(originalExercise.planSets?.firstObject as? PlanSet)
        let history = Workout.create(context: context)
        history.plan = routine
        history.start = Date(timeIntervalSince1970: 1_000)
        history.end = Date(timeIntervalSince1970: 2_000)
        try context.save()
        let session = try WorkoutPlanEditorSession(parentContext: context, route: .init(kind: .edit(planID: routine.objectID)))
        let draftExercise = try XCTUnwrap(session.routine.planExercises?.firstObject as? PlanExercise)
        let draftSet = try XCTUnwrap(draftExercise.planSets?.firstObject as? PlanSet)
        session.routine.title = "Push Updated"
        draftExercise.restTimerDurationValue = 120
        draftSet.weightValue = 65
        history.comment = "Unrelated pending edit"

        XCTAssertThrowsError(try session.commit(save: { throw SaveFailure() }))
        XCTAssertEqual(routine.title, "Push")
        XCTAssertEqual(originalSet.weightValue, 50)
        XCTAssertEqual(history.comment, "Unrelated pending edit")
        XCTAssertEqual(session.routine.title, "Push Updated")
        XCTAssertEqual(draftSet.weightValue, 65)

        try session.commit()
        XCTAssertEqual(routine.title, "Push Updated")
        XCTAssertEqual(originalSet.weightValue, 65)
        XCTAssertEqual(originalExercise.restTimerDurationValue, 120)
        XCTAssertEqual(history.plan, routine)
        XCTAssertEqual((routine.planExercises?.firstObject as? PlanExercise)?.objectID, originalExercise.objectID)
    }

    func testFailedCreationRemovesParentOrphansButRetainsRetryableDraft() throws {
        let session = try WorkoutPlanEditorSession(parentContext: context, route: .init(kind: .create))
        session.routine.title = "New Workout"
        let draftExercise = PlanExercise.create(context: session.context)
        draftExercise.plan = session.routine
        let draftSet = PlanSet.create(context: session.context)
        draftSet.planExercise = draftExercise
        draftSet.durationValue = 45

        XCTAssertThrowsError(try session.commit(save: { throw SaveFailure() }))
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 0)
        XCTAssertEqual(try context.count(for: PlanExercise.fetchRequest()), 0)
        XCTAssertEqual(try context.count(for: PlanSet.fetchRequest()), 0)
        XCTAssertEqual(draftSet.durationValue, 45)

        try session.commit()
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 1)
        let result = try XCTUnwrap(context.fetch(TrainingPlan.fetchRequest()).first)
        XCTAssertEqual(result.title, "New Workout")
        XCTAssertEqual(result.uuid, session.routine.uuid)
        XCTAssertEqual(try context.count(for: PlanSet.fetchRequest()), 1)
    }

    func testFailedDuplicateLeavesOriginalUntouchedAndRetriesOnce() throws {
        let source = try savedRoutine()
        let session = try WorkoutPlanEditorSession(parentContext: context, route: .init(kind: .duplicate(planID: source.objectID)))
        session.routine.title = "Push Copy Edited"

        XCTAssertThrowsError(try session.commit(save: { throw SaveFailure() }))
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 1)
        XCTAssertEqual(source.title, "Push")
        XCTAssertEqual(session.routine.title, "Push Copy Edited")

        try session.commit()
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 2)
        let copy = try XCTUnwrap(context.fetch(TrainingPlan.fetchRequest()).first { $0.uuid == session.routine.uuid })
        XCTAssertNotEqual(copy.uuid, source.uuid)
        XCTAssertEqual(copy.title, "Push Copy Edited")
    }

    func testFailedRemovalAndInsertionRestoreOriginalTargets() throws {
        let routine = try savedRoutine()
        let original = try XCTUnwrap(routine.planExercises?.firstObject as? PlanExercise)
        let session = try WorkoutPlanEditorSession(parentContext: context, route: .init(kind: .edit(planID: routine.objectID)))
        let removed = try XCTUnwrap(session.routine.planExercises?.firstObject as? PlanExercise)
        session.routine.removeFromPlanExercises(removed)
        session.context.delete(removed)
        let inserted = PlanExercise.create(context: session.context)
        inserted.plan = session.routine
        inserted.comment = "Replacement"
        let target = PlanSet.create(context: session.context)
        target.planExercise = inserted
        target.tagValue = .warmUp
        target.weightValue = 20

        XCTAssertThrowsError(try session.commit(save: { throw SaveFailure() }))
        XCTAssertFalse(original.isDeleted)
        XCTAssertEqual(routine.planExercises?.firstObject as? PlanExercise, original)
        XCTAssertEqual(session.routine.planExercises?.firstObject as? PlanExercise, inserted)
        XCTAssertEqual(try context.count(for: PlanSet.fetchRequest()), 1)

        try session.commit()
        let replacement = try XCTUnwrap(routine.planExercises?.firstObject as? PlanExercise)
        XCTAssertEqual(replacement.uuid, inserted.uuid)
        XCTAssertEqual(replacement.comment, "Replacement")
        XCTAssertEqual((replacement.planSets?.firstObject as? PlanSet)?.tagValue, .warmUp)
        XCTAssertEqual(try context.count(for: PlanExercise.fetchRequest()), 1)
        XCTAssertEqual(try context.count(for: PlanSet.fetchRequest()), 1)
    }

    func testCancellingDraftDoesNotChangeSavedTargets() throws {
        let routine = try savedRoutine()
        let session = try WorkoutPlanEditorSession(parentContext: context, route: .init(kind: .edit(planID: routine.objectID)))
        session.routine.title = "Cancelled"
        session.routine.comment = "Do not save"
        session.cancel()

        XCTAssertEqual(routine.title, "Push")
        XCTAssertNil(routine.comment)
        XCTAssertFalse(context.hasChanges)
    }

    func testCreateFromCompletedWorkoutCopiesEditableGraphAndCancelIsIsolated() throws {
        let source = Workout.create(context: context)
        source.title = "Completed Push"
        source.comment = "Keep this note"
        source.importSource = "hevy"
        source.start = Date(timeIntervalSince1970: 1_000)
        source.end = Date(timeIntervalSince1970: 2_000)

        let exercise = WorkoutExercise.create(context: context)
        exercise.exerciseUuid = UUID()
        exercise.comment = "Bench setup"
        exercise.restTimerDurationValue = 90
        let sourceSupersetID = UUID()
        exercise.supersetUuid = sourceSupersetID
        source.addToWorkoutExercises(exercise)

        let set = WorkoutSet.create(context: context)
        set.isCompleted = true
        set.weightValue = 100
        set.repetitionsValue = 8
        set.minTargetRepetitionsValue = 5
        set.maxTargetRepetitionsValue = 8
        set.tagValue = .dropSet
        set.comment = "Controlled"
        exercise.addToWorkoutSets(set)
        try context.save()

        let route = WorkoutPlanEditorRoute(
            kind: .createFromWorkout(workoutID: source.objectID)
        )
        let session = try WorkoutPlanEditorSession(parentContext: context, route: route)
        let draftExercise = try XCTUnwrap(
            session.routine.planExercises?.firstObject as? PlanExercise
        )
        let draftSet = try XCTUnwrap(
            draftExercise.planSets?.firstObject as? PlanSet
        )

        XCTAssertEqual(session.routine.title, source.title)
        XCTAssertEqual(session.routine.comment, source.comment)
        XCTAssertEqual(draftExercise.exerciseUuid, exercise.exerciseUuid)
        XCTAssertNil(draftExercise.comment)
        XCTAssertEqual(draftExercise.restTimerDurationValue, 90)
        XCTAssertNotEqual(draftExercise.supersetUuid, sourceSupersetID)
        XCTAssertEqual(draftSet.minRepetitionsValue, 5)
        XCTAssertEqual(draftSet.maxRepetitionsValue, 8)
        XCTAssertEqual(draftSet.weightValue, 100)
        XCTAssertEqual(draftSet.tagValue, .dropSet)
        XCTAssertEqual(draftSet.comment, "Controlled")
        XCTAssertTrue(set.isCompleted)

        session.cancel()
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 0)
        XCTAssertEqual(source.title, "Completed Push")
        XCTAssertEqual(source.importSource, "hevy")
        XCTAssertTrue(set.isCompleted)
        XCTAssertFalse(context.hasChanges)

        let committedSession = try WorkoutPlanEditorSession(parentContext: context, route: route)
        try committedSession.commit()
        let saved = try XCTUnwrap(context.fetch(TrainingPlan.fetchRequest()).first)
        let savedExercise = try XCTUnwrap(
            saved.planExercises?.firstObject as? PlanExercise
        )
        let savedSet = try XCTUnwrap(
            savedExercise.planSets?.firstObject as? PlanSet
        )
        XCTAssertEqual(saved.title, "Completed Push")
        XCTAssertEqual(saved.comment, "Keep this note")
        XCTAssertNil(savedExercise.comment)
        XCTAssertEqual(exercise.comment, "Bench setup")
        XCTAssertEqual(savedExercise.restTimerDurationValue, 90)
        XCTAssertEqual(savedSet.minRepetitionsValue, 5)
        XCTAssertEqual(savedSet.maxRepetitionsValue, 8)
        XCTAssertEqual(savedSet.weightValue, 100)
        XCTAssertEqual(savedSet.tagValue, .dropSet)
        XCTAssertTrue(set.isCompleted)
        XCTAssertEqual(source.importSource, "hevy")
    }
}

final class SavedWorkoutEditorAvailabilityTests: XCTestCase {
    func testEditAndDuplicateRejectDeletedWorkoutsWithoutChangingPendingEdits() throws {
        for saveDeletion in [false, true] {
            let container = makeTestContainer()
            let context = container.viewContext
            let other = Workout.create(context: context)
            other.start = Date(timeIntervalSince1970: 1_000)
            other.end = Date(timeIntervalSince1970: 2_000)
            let routine = TrainingPlan.create(context: context)
            try context.save()
            let id = routine.objectID
            context.delete(routine)
            if saveDeletion { try context.save() }
            other.title = "Unrelated pending edit"
            let deletedBefore = context.deletedObjects

            for kind in [WorkoutPlanEditorRoute.Kind.edit(planID: id), .duplicate(planID: id)] {
                XCTAssertThrowsError(try WorkoutPlanEditorSession(
                    parentContext: context, route: .init(kind: kind)
                )) { XCTAssertTrue($0 is WorkoutPlanEditorLoadError) }
            }

            XCTAssertEqual(other.title, "Unrelated pending edit")
            XCTAssertEqual(context.deletedObjects, deletedBefore)
            XCTAssertTrue(context.insertedObjects.isEmpty)
            XCTAssertTrue(context.hasChanges)
            XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 0)
        }
    }

    func testWrongEntityRoutesFailWithoutCreatingDrafts() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let routine = TrainingPlan.create(context: context)
        let workout = Workout.create(context: context)
        workout.start = Date(timeIntervalSince1970: 1_000)
        workout.end = Date(timeIntervalSince1970: 2_000)
        try context.save()

        let kinds: [WorkoutPlanEditorRoute.Kind] = [
            .edit(planID: workout.objectID),
            .duplicate(planID: workout.objectID),
            .createFromWorkout(workoutID: routine.objectID)
        ]
        for kind in kinds {
            XCTAssertThrowsError(try WorkoutPlanEditorSession(
                parentContext: context, route: .init(kind: kind)
            )) { XCTAssertTrue($0 is WorkoutPlanEditorLoadError) }
        }
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 1)
    }
}

final class NewWorkoutStartPersistenceTests: XCTestCase {
    private struct SaveFailure: Error {}

    func testUnavailableRoutineCannotCreateAWorkout() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let otherContainer = makeTestContainer()
        let foreignRoutine = TrainingPlan.create(context: otherContainer.viewContext)
        var saveCalled = false

        XCTAssertThrowsError(try Workout.startNew(in: context, routine: foreignRoutine, save: { saveCalled = true }))
        XCTAssertFalse(saveCalled)
        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 0)

        let deletedRoutine = TrainingPlan.create(context: context)
        context.delete(deletedRoutine)
        XCTAssertThrowsError(try Workout.startNew(in: context, routine: deletedRoutine, save: { saveCalled = true }))
        XCTAssertFalse(saveCalled)
        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 0)
    }

    func testFailedEmptyStartDoesNotLeaveAnOrphanLog() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let unrelated = Workout.create(context: context)
        unrelated.title = "Pending History Edit"

        XCTAssertThrowsError(try Workout.startNew(in: context, save: { throw SaveFailure() }))

        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 1)
        XCTAssertEqual(try context.count(for: Workout.currentWorkoutFetchRequest), 0)
        XCTAssertFalse(unrelated.isDeleted)
        XCTAssertEqual(unrelated.title, "Pending History Edit")
    }

    func testFailedRoutineStartRemovesCopiedSetsAndPreservesRoutine() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let routine = TrainingPlan.create(context: context)
        routine.title = "Push"
        let exercise = PlanExercise.create(context: context)
        exercise.plan = routine
        let set = PlanSet.create(context: context)
        set.planExercise = exercise
        set.weightValue = 50
        try context.save()

        XCTAssertThrowsError(try Workout.startNew(in: context, routine: routine, save: { throw SaveFailure() }))

        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 0)
        XCTAssertEqual(try context.count(for: WorkoutExercise.fetchRequest()), 0)
        XCTAssertEqual(try context.count(for: WorkoutSet.fetchRequest()), 0)
        XCTAssertEqual(try context.count(for: PlanSet.fetchRequest()), 1)
        XCTAssertEqual(routine.title, "Push")
        XCTAssertEqual(routine.workouts?.count ?? 0, 0)
    }

    func testExistingActiveWorkoutPreventsAnotherStart() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let active = Workout.create(context: context)
        active.start = Date(timeIntervalSince1970: 1_000)
        active.isCurrentWorkout = true
        var saveCalled = false

        XCTAssertThrowsError(try Workout.startNew(in: context, save: { saveCalled = true })) { error in
            XCTAssertTrue(error is Workout.StartError)
        }
        XCTAssertFalse(saveCalled)
        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 1)
        XCTAssertEqual(active.start, Date(timeIntervalSince1970: 1_000))
    }

    func testFailedRepeatRemovesOnlyTheNewGraph() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let original = Workout.create(context: context)
        original.title = "Finished Workout"
        original.start = Date(timeIntervalSince1970: 1_000)
        original.end = Date(timeIntervalSince1970: 2_000)
        let exercise = WorkoutExercise.create(context: context)
        exercise.workout = original
        let set = WorkoutSet.create(context: context)
        set.workoutExercise = exercise
        set.isCompleted = true
        set.repetitionsValue = 8
        try context.save()

        for blank in [false, true] {
            XCTAssertThrowsError(try Workout.startRepeating(original, blank: blank, save: { throw SaveFailure() }))
            XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 1)
            XCTAssertEqual(try context.count(for: WorkoutExercise.fetchRequest()), 1)
            XCTAssertEqual(try context.count(for: WorkoutSet.fetchRequest()), 1)
            XCTAssertFalse(original.isCurrentWorkout)
            XCTAssertTrue(set.isCompleted)
            XCTAssertEqual(set.repetitionsValue, 8)
        }
    }
}

final class SupersetDuplicationTests: XCTestCase {
    private struct RoutineFixture {
        let routine: TrainingPlan
        let exercises: [PlanExercise]
        let firstGroupID: UUID
        let secondGroupID: UUID
    }

    private func makeRoutine(
        in context: NSManagedObjectContext,
        firstGroupID sharedFirstGroupID: UUID? = nil
    ) -> RoutineFixture {
        let routine = TrainingPlan.create(context: context)
        routine.title = "Grouped Routine"
        let firstGroupID = sharedFirstGroupID ?? UUID()
        let secondGroupID = UUID()
        let groupIDs: [UUID?] = [firstGroupID, firstGroupID, secondGroupID, secondGroupID, nil]
        let exercises = groupIDs.map { groupID -> PlanExercise in
            let exercise = PlanExercise.create(context: context)
            exercise.exerciseUuid = UUID()
            exercise.supersetUuid = groupID
            return exercise
        }
        routine.planExercises = NSOrderedSet(array: exercises)
        return RoutineFixture(
            routine: routine,
            exercises: exercises,
            firstGroupID: firstGroupID,
            secondGroupID: secondGroupID
        )
    }

    private func assertPreservedGroups(
        source: RoutineFixture,
        copiedRoutine: TrainingPlan,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let copies = try XCTUnwrap(
            copiedRoutine.planExercises?.array as? [PlanExercise],
            file: file,
            line: line
        )
        XCTAssertEqual(copies.count, source.exercises.count, file: file, line: line)
        guard copies.count == 5, source.exercises.count == 5 else {
            XCTFail("Expected five source and copied exercises", file: file, line: line)
            return
        }
        let sourceExerciseIDs = Set(source.exercises.compactMap(\.uuid))
        for (original, copy) in zip(source.exercises, copies) {
            let copiedID = try XCTUnwrap(copy.uuid, file: file, line: line)
            XCTAssertNotEqual(copiedID, original.uuid, file: file, line: line)
            XCTAssertFalse(sourceExerciseIDs.contains(copiedID), file: file, line: line)
            XCTAssertEqual(copy.exerciseUuid, original.exerciseUuid, file: file, line: line)
        }

        let copiedFirstGroupID = try XCTUnwrap(copies[0].supersetUuid, file: file, line: line)
        let copiedSecondGroupID = try XCTUnwrap(copies[2].supersetUuid, file: file, line: line)
        XCTAssertEqual(copies[1].supersetUuid, copiedFirstGroupID, file: file, line: line)
        XCTAssertEqual(copies[3].supersetUuid, copiedSecondGroupID, file: file, line: line)
        XCTAssertNotEqual(copiedFirstGroupID, copiedSecondGroupID, file: file, line: line)
        let sourceGroupIDs: Set<UUID> = [source.firstGroupID, source.secondGroupID]
        XCTAssertFalse(sourceGroupIDs.contains(copiedFirstGroupID), file: file, line: line)
        XCTAssertFalse(sourceGroupIDs.contains(copiedSecondGroupID), file: file, line: line)
        XCTAssertNil(copies[4].supersetUuid, file: file, line: line)

        XCTAssertEqual(source.exercises[0].supersetUuid, source.firstGroupID, file: file, line: line)
        XCTAssertEqual(source.exercises[1].supersetUuid, source.firstGroupID, file: file, line: line)
        XCTAssertEqual(source.exercises[2].supersetUuid, source.secondGroupID, file: file, line: line)
        XCTAssertEqual(source.exercises[3].supersetUuid, source.secondGroupID, file: file, line: line)
        XCTAssertNil(source.exercises[4].supersetUuid, file: file, line: line)
    }

    func testRoutineDuplicatePreservesSupersetMembershipWithFreshGroupIDs() throws {
        let context = makeTestContainer().viewContext
        let source = makeRoutine(in: context)

        let copy = source.routine.duplicate(context: context)

        try assertPreservedGroups(source: source, copiedRoutine: copy)
    }

    func testCopiesOfTwoPlansNeverShareASuperset() throws {
        let context = makeTestContainer().viewContext
        let sharedSourceGroupID = UUID()
        let sources = [
            makeRoutine(in: context, firstGroupID: sharedSourceGroupID),
            makeRoutine(in: context, firstGroupID: sharedSourceGroupID)
        ]

        let copies = sources.map { $0.routine.duplicate(context: context) }

        for (source, copy) in zip(sources, copies) {
            XCTAssertNotEqual(copy.uuid, source.routine.uuid)
            try assertPreservedGroups(source: source, copiedRoutine: copy)
        }
        XCTAssertNotEqual(copies[0].exercises.first?.supersetUuid, copies[1].exercises.first?.supersetUuid)
    }
}

final class SavedWorkoutImportPersistenceTests: XCTestCase {
    private struct SaveFailure: Error {}

    private let firstExerciseID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let secondExerciseID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private let supersetID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!

    private func savedWorkoutData() throws -> Data {
        let context = makeTestContainer().viewContext
        let routine = TrainingPlan.create(context: context)
        routine.title = "Imported Push"
        routine.comment = "Keep exercise order"

        let firstExercise = PlanExercise.create(context: context)
        firstExercise.exerciseUuid = firstExerciseID
        firstExercise.comment = "First"
        firstExercise.restTimerDurationValue = 90
        firstExercise.supersetUuid = supersetID
        let firstSet = PlanSet.create(context: context)
        firstSet.minRepetitionsValue = 5
        firstSet.maxRepetitionsValue = 8
        firstSet.weightValue = 100
        firstExercise.planSets = NSOrderedSet(array: [firstSet])

        let secondExercise = PlanExercise.create(context: context)
        secondExercise.exerciseUuid = secondExerciseID
        secondExercise.comment = "Second"
        secondExercise.restTimerDurationValue = 120
        secondExercise.supersetUuid = supersetID
        let secondSet = PlanSet.create(context: context)
        secondSet.durationValue = 45
        secondExercise.planSets = NSOrderedSet(array: [secondSet])
        routine.planExercises = NSOrderedSet(array: [firstExercise, secondExercise])

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(SavedWorkoutDocument(workout: routine))
    }

    func testFailedParentSaveRemovesImportedGraphAndRetryImportsExactlyOnce() throws {
        let data = try savedWorkoutData()
        let context = makeTestContainer().viewContext
        let other = Workout.create(context: context)
        other.title = "Existing"
        other.start = Date(timeIntervalSince1970: 1_000)
        other.end = Date(timeIntervalSince1970: 2_000)
        try context.save()
        other.title = "Unrelated pending edit"
        var saveInvoked = false

        XCTAssertThrowsError(try SavedWorkoutImporter.importData(
            data,
            into: context,
            save: {
                saveInvoked = true
                throw SaveFailure()
            }
        ))

        XCTAssertTrue(saveInvoked)
        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 1)
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 0)
        XCTAssertEqual(try context.count(for: PlanExercise.fetchRequest()), 0)
        XCTAssertEqual(try context.count(for: PlanSet.fetchRequest()), 0)
        XCTAssertEqual(other.title, "Unrelated pending edit")
        XCTAssertTrue(context.hasChanges)

        // An unrelated later save must not resurrect the failed import.
        try context.save()
        let reader = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        reader.persistentStoreCoordinator = context.persistentStoreCoordinator
        XCTAssertEqual(try reader.count(for: TrainingPlan.fetchRequest()), 0)
        XCTAssertEqual(try reader.count(for: PlanExercise.fetchRequest()), 0)
        XCTAssertEqual(try reader.count(for: PlanSet.fetchRequest()), 0)

        let importedTitle = try SavedWorkoutImporter.importData(data, into: context)

        XCTAssertEqual(importedTitle, "Imported Push")
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 1)
        XCTAssertEqual(try context.count(for: PlanExercise.fetchRequest()), 2)
        XCTAssertEqual(try context.count(for: PlanSet.fetchRequest()), 2)
        let routine = try XCTUnwrap(context.fetch(TrainingPlan.fetchRequest()).first)
        let exercises = try XCTUnwrap(routine.planExercises?.array as? [PlanExercise])
        guard exercises.count == 2 else {
            return XCTFail("Expected both imported exercises")
        }
        XCTAssertEqual(exercises.map(\.exerciseUuid), [firstExerciseID, secondExerciseID])
        XCTAssertNotNil(exercises[0].supersetUuid)
        XCTAssertNotEqual(exercises[0].supersetUuid, supersetID)
        XCTAssertEqual(exercises[0].supersetUuid, exercises[1].supersetUuid)
        XCTAssertEqual(exercises.map(\.restTimerDurationValue), [90, 120])
        XCTAssertEqual((exercises[0].planSets?.firstObject as? PlanSet)?.weightValue, 100)
        XCTAssertEqual((exercises[1].planSets?.firstObject as? PlanSet)?.durationValue, 45)
        XCTAssertEqual(other.title, "Unrelated pending edit")
    }

    func testMalformedAndUnsupportedDocumentsDoNotMutateParent() throws {
        let context = makeTestContainer().viewContext
        var saveInvoked = false

        XCTAssertThrowsError(try SavedWorkoutImporter.importData(
            Data("not-json".utf8),
            into: context,
            save: { saveInvoked = true }
        ))

        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: savedWorkoutData()) as? [String: Any]
        )
        object["version"] = SavedWorkoutDocument.currentVersion + 1
        let unsupportedData = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try SavedWorkoutImporter.importData(
            unsupportedData,
            into: context,
            save: { saveInvoked = true }
        )) { error in
            guard let importError = error as? SavedWorkoutImportError,
                  case .unsupportedVersion = importError else {
                XCTFail("Expected unsupported-version error, got \(error)")
                return
            }
        }

        XCTAssertFalse(saveInvoked)
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 0)
        XCTAssertEqual(try context.count(for: PlanExercise.fetchRequest()), 0)
        XCTAssertEqual(try context.count(for: PlanSet.fetchRequest()), 0)
        XCTAssertFalse(context.hasChanges)
    }
}

/// Data-safety gates intentionally exercise no HealthKit APIs.
final class ImportedWorkoutHealthSafetyTests: XCTestCase {
    func testExportGateRejectsAllImportedSources() throws {
        let container = makeTestContainer()
        let workout = Workout.create(context: container.viewContext)
        workout.start = Date(timeIntervalSince1970: 1_000)
        workout.end = Date(timeIntervalSince1970: 2_000)
        XCTAssertFalse(workout.isImported)
        XCTAssertEqual(workout.healthExportEligibility, .eligible)
        XCTAssertNil(HealthManager.workoutExportError(workout.healthExportEligibility))
        for source in ["hevy", "sample", "json", "future-importer", ""] {
            workout.importSource = source
            XCTAssertTrue(workout.isImported)
            XCTAssertEqual(HealthManager.workoutExportError(workout.healthExportEligibility), .importedWorkout)
        }
        XCTAssertEqual(HealthManager.WorkoutSyncError.importedWorkout.errorDescription,
                       "Imported workouts are never sent to Apple Health.")
    }

    func testSingleSyncRejectsAnImportBeforeAuthorizationAndDataValidation() throws {
        let container = makeTestContainer()
        let workout = Workout.create(context: container.viewContext)
        workout.importSource = "hevy"
        // Even an unsaved import with no interval must hit the import guard first.
        let rejected = expectation(description: "Import rejected before HealthKit")
        HealthManager.shared.syncWorkoutIfNeeded(workout: workout, exerciseStore: .shared) { result in
            if case .failure(let error) = result {
                XCTAssertEqual(error as? HealthManager.WorkoutSyncError, .importedWorkout)
            } else {
                XCTFail("An imported workout must never sync")
            }
            rejected.fulfill()
        }
        wait(for: [rejected], timeout: 10)
    }

    func testWatchOrOtherSourceSamplePreventsPhoneSaveReplacementAndCleanup() {
        let isPhoneOwned: (String) -> Bool = { $0 == "phone" }
        XCTAssertTrue(HealthManager.canReconcileWorkoutSamples([String](), isPhoneOwned: isPhoneOwned))
        XCTAssertTrue(HealthManager.canReconcileWorkoutSamples(["phone", "phone"], isPhoneOwned: isPhoneOwned))
        XCTAssertFalse(HealthManager.canReconcileWorkoutSamples(["watch"], isPhoneOwned: isPhoneOwned))
        XCTAssertFalse(HealthManager.canReconcileWorkoutSamples(["phone", "watch"], isPhoneOwned: isPhoneOwned))
        XCTAssertFalse(HealthManager.canReconcileWorkoutSamples(["hevy"], isPhoneOwned: isPhoneOwned))
    }

    func testRepeatingImportedWorkoutsCreatesNativeSessions() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let source = Workout.create(context: context)
        source.importSource = "hevy"
        source.start = Date(timeIntervalSince1970: 1_000)
        source.end = Date(timeIntervalSince1970: 2_000)
        let exercise = WorkoutExercise.create(context: context)
        source.addToWorkoutExercises(exercise)
        let set = WorkoutSet.create(context: context)
        exercise.addToWorkoutSets(set)
        set.isCompleted = true
        set.repetitionsValue = 8
        try context.save()

        for blank in [false, true] {
            let copy = try XCTUnwrap(source.copyForRepeat(blank: blank))
            XCTAssertNil(copy.importSource)
            XCTAssertNil(copy.healthExportState)
            XCTAssertFalse(copy.isImported)
            XCTAssertNotEqual(copy.uuid, source.uuid)
            XCTAssertEqual(copy.workoutExercises?.count, 1)
            let copiedExercise = try XCTUnwrap(copy.workoutExercises?.firstObject as? WorkoutExercise)
            let copiedSet = try XCTUnwrap(copiedExercise.workoutSets?.firstObject as? WorkoutSet)
            XCTAssertFalse(copiedSet.isCompleted)
            XCTAssertEqual(source.importSource, "hevy")
        }
    }

    func testWorkoutExportPreferenceDefaultsOnAndHonorsStoredPreference() throws {
        let suite = "LiteweightP11ExportPreference.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(defaults.object(forKey: "liteweight.finishWorkout.syncWithHealth"))
        XCTAssertTrue(defaults.syncFinishedWorkoutsWithHealth)
        defaults.syncFinishedWorkoutsWithHealth = true
        XCTAssertTrue(defaults.syncFinishedWorkoutsWithHealth)
        defaults.syncFinishedWorkoutsWithHealth = false
        XCTAssertFalse(defaults.syncFinishedWorkoutsWithHealth)
    }
}

/// Exercises the real coordinator/persistence path with a value-only Health writer.
final class DurableWorkoutHealthExportTests: XCTestCase {
    private enum Failure: Error { case write, save }
    private var container: NSPersistentContainer!
    private var previousWatchID: UUID?
    private var previousHealthTestMode: Any?

    override func setUp() {
        container = makeTestContainer()
        previousHealthTestMode = UserDefaults.appGroup.object(forKey: UserDefaults.SettingsKeys.healthTestMode.rawValue)
        SettingsStore.shared.healthTestMode = false
        previousWatchID = WatchConnectionManager.shared.currentWatchWorkoutUuid
        WatchConnectionManager.shared.currentWatchWorkoutUuid = nil
    }

    override func tearDown() {
        UserDefaults.appGroup.set(previousHealthTestMode, forKey: UserDefaults.SettingsKeys.healthTestMode.rawValue)
        WatchConnectionManager.shared.currentWatchWorkoutUuid = previousWatchID
        container.viewContext.reset()
        container = nil
    }

    private func workout(source: String? = nil, state: String? = nil, current: Bool = false) -> Workout {
        let workout = Workout.create(context: container.viewContext)
        workout.start = Date(timeIntervalSince1970: 1_000)
        workout.end = current ? nil : Date(timeIntervalSince1970: 2_000)
        workout.isCurrentWorkout = current
        workout.importSource = source
        workout.healthExportState = state
        return workout
    }

    private func storedState(_ workout: Workout) throws -> String? {
        let context = container.newBackgroundContext()
        let id = workout.objectID
        return try context.performAndWait {
            try (context.existingObject(with: id) as? Workout)?.healthExportState
        }
    }

    func testEligibilityRejectsCurrentMissingZeroNegativeAndNonfiniteIntervals() {
        let native = workout()
        XCTAssertEqual(native.healthExportEligibility, .eligible)
        native.isCurrentWorkout = true
        XCTAssertEqual(native.healthExportEligibility, .invalidWorkout)
        native.isCurrentWorkout = false
        native.end = nil
        XCTAssertEqual(native.healthExportEligibility, .invalidWorkout)
        native.end = native.start
        XCTAssertEqual(native.healthExportEligibility, .invalidWorkout)
        native.end = Date(timeIntervalSince1970: 999)
        XCTAssertEqual(native.healthExportEligibility, .invalidWorkout)
        let valid = Date(timeIntervalSince1970: 1_000)
        for duration in [Double.nan, .infinity, -.infinity, -1, 0] {
            XCTAssertEqual(Workout.healthExportEligibility(importSource: nil, isCurrent: false,
                start: valid, end: valid.addingTimeInterval(10), duration: duration), .invalidWorkout)
        }
        XCTAssertEqual(Workout.healthExportEligibility(importSource: nil, isCurrent: false,
            start: nil, end: valid, duration: 10), .invalidWorkout)
        XCTAssertEqual(Workout.healthExportEligibility(importSource: nil, isCurrent: false,
            start: Date(timeIntervalSinceReferenceDate: .infinity), end: valid, duration: 10), .invalidWorkout)
    }

    func testFinishPersistsPendingWithCompletionBeforeWriterAndScopesSuccessSave() throws {
        let workout = workout(current: true)
        try container.viewContext.save()
        let wrote = expectation(description: "Writer received durable completion")
        var finishSaved = false
        var writerCompletion: ((Result<HealthManager.WorkoutSyncOutcome, Error>) -> Void)?
        let manager = HealthManager(workoutWriter: { request, completion in
            XCTAssertTrue(finishSaved)
            XCTAssertEqual(request.uuid, workout.uuid)
            XCTAssertEqual(try? self.storedState(workout), "pending")
            writerCompletion = completion
            wrote.fulfill()
        })
        try workout.finish(syncToHealth: true, save: {
            XCTAssertEqual(workout.healthExportState, "pending")
            XCTAssertFalse(workout.isCurrentWorkout)
            XCTAssertNil(writerCompletion)
            try self.container.viewContext.save()
            finishSaved = true
        }, healthManager: manager) {
            workout.end = Date(timeIntervalSince1970: 2_000)
        }
        wait(for: [wrote], timeout: 10)
        let unrelated = self.workout()
        unrelated.title = "Unsaved editor change"
        let saved = expectation(for: NSPredicate(format: "healthExportState == %@", "exported"), evaluatedWith: workout)
        writerCompletion?(.success(.saved))
        wait(for: [saved], timeout: 10)
        XCTAssertEqual(try storedState(workout), "exported")
        XCTAssertTrue(unrelated.isInserted)
        XCTAssertTrue(container.viewContext.hasChanges)
        let fresh = container.newBackgroundContext()
        try fresh.performAndWait {
            XCTAssertEqual(try fresh.count(for: Workout.fetchRequest()), 1)
        }
    }

    func testFailedFinishRollsBackPendingAndNeverCallsWriter() throws {
        let workout = workout(current: true)
        try container.viewContext.save()
        var writes = 0
        let manager = HealthManager(workoutWriter: { _, _ in writes += 1 })
        XCTAssertThrowsError(try workout.finish(syncToHealth: true, save: {
            XCTAssertEqual(workout.healthExportState, "pending")
            throw Failure.save
        }, healthManager: manager))
        XCTAssertTrue(workout.isCurrentWorkout)
        XCTAssertNil(workout.end)
        XCTAssertNil(workout.healthExportState)
        XCTAssertNil(try storedState(workout))
        XCTAssertEqual(writes, 0)
    }

    func testSyncOffLeavesNoPendingExport() throws {
        let workout = workout(current: true)
        try container.viewContext.save()
        var writes = 0
        let manager = HealthManager(workoutWriter: { _, _ in writes += 1 })
        try workout.finish(syncToHealth: false, healthManager: manager)
        XCTAssertNil(workout.healthExportState)
        XCTAssertNil(try storedState(workout))
        XCTAssertEqual(writes, 0)
    }

    func testFinishingSampleOrImportedDataNeverRequestsHealthExport() throws {
        var writes = 0
        let manager = HealthManager(workoutWriter: { _, _ in writes += 1 })
        for source in ["hevy", "sample", "json"] {
            let workout = workout(source: source, current: true)
            try container.viewContext.save()
            try workout.finish(syncToHealth: true, healthManager: manager)
            XCTAssertNil(try storedState(workout))
        }
        XCTAssertEqual(writes, 0)
    }

    func testWriteFailureLeavesPendingAndRetryEventuallyExports() throws {
        let workout = workout()
        try container.viewContext.save()
        var writes = 0
        let manager = HealthManager(workoutWriter: { _, completion in
            writes += 1
            completion(writes == 1 ? .failure(Failure.write) : .success(.alreadyPresent))
        })
        let failed = expectation(description: "Write failed")
        manager.syncWorkoutIfNeeded(workout: workout, exerciseStore: .shared) { result in
            if case .success = result { XCTFail("Expected write failure") }
            failed.fulfill()
        }
        wait(for: [failed], timeout: 10)
        XCTAssertEqual(try storedState(workout), "pending")
        let retried = expectation(description: "Retried")
        manager.retryPendingWorkouts(in: container.viewContext) { result in
            if case .failure(let error) = result { XCTFail("\(error)") }
            retried.fulfill()
        }
        wait(for: [retried], timeout: 10)
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(try storedState(workout), "exported")
    }

    func testRetrySerializesEligiblePendingAndSkipsEverythingElse() throws {
        let first = workout(state: "pending")
        let second = workout(state: "pending")
        let imports = ["hevy", "sample", "json", ""].map { workout(source: $0, state: "pending") }
        let current = workout(state: "pending", current: true)
        let invalid = workout(state: "pending")
        invalid.end = invalid.start
        let legacy = workout()
        let watch = workout(state: "watch")
        try container.viewContext.save()
        var requested: [UUID] = []
        var inFlight = 0
        let manager = HealthManager(workoutWriter: { request, completion in
            requested.append(request.uuid)
            inFlight += 1
            XCTAssertEqual(inFlight, 1)
            DispatchQueue.main.async {
                inFlight -= 1
                completion(.success(.saved))
            }
        })
        let retried = expectation(description: "Pending pass")
        manager.retryPendingWorkouts(in: container.viewContext) { result in
            if case .failure(let error) = result { XCTFail("\(error)") }
            retried.fulfill()
        }
        wait(for: [retried], timeout: 10)
        XCTAssertEqual(Set(requested), Set([first.uuid!, second.uuid!]))
        XCTAssertEqual(try storedState(first), "exported")
        XCTAssertEqual(try storedState(second), "exported")
        for excluded in imports + [current, invalid] { XCTAssertEqual(try storedState(excluded), "pending") }
        XCTAssertNil(try storedState(legacy))
        XCTAssertEqual(try storedState(watch), "watch")
        let again = expectation(description: "Idempotent pass")
        manager.retryPendingWorkouts(in: container.viewContext) { _ in again.fulfill() }
        wait(for: [again], timeout: 10)
        XCTAssertEqual(requested.count, 2)
    }

    func testRetryTriggerDuringFailedPassIsRetained() throws {
        let workout = workout(state: "pending")
        try container.viewContext.save()
        let firstWrite = expectation(description: "First pass in progress")
        var writes = 0
        var firstCompletion: ((Result<HealthManager.WorkoutSyncOutcome, Error>) -> Void)?
        let manager = HealthManager(workoutWriter: { _, completion in
            writes += 1
            if writes == 1 {
                firstCompletion = completion
                firstWrite.fulfill()
            } else {
                completion(.success(.saved))
            }
        })
        manager.retryPendingWorkouts(in: container.viewContext)
        wait(for: [firstWrite], timeout: 10)
        // An unlock/authorization notification during a failing write must
        // schedule another serialized pass rather than being dropped.
        manager.retryPendingWorkouts(in: container.viewContext)
        firstCompletion?(.failure(Failure.write))
        let saved = expectation(for: NSPredicate(format: "healthExportState == %@", "exported"), evaluatedWith: workout)
        wait(for: [saved], timeout: 10)
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(try storedState(workout), "exported")
    }

    func testManualAndBulkSyncUseTheSameAllowlistAndSkipWatch() throws {
        let native = workout()
        let imports = ["hevy", "sample", "json"].map { workout(source: $0) }
        let invalid = workout(current: true)
        let watch = workout(state: "watch")
        let test = workout(state: "test")
        try container.viewContext.save()
        var requested: [UUID] = []
        let manager = HealthManager(workoutWriter: { request, completion in
            requested.append(request.uuid)
            completion(.success(.saved))
        })
        for excluded in imports + [invalid, watch, test] {
            let checked = expectation(description: "Manual guard")
            manager.syncWorkoutIfNeeded(workout: excluded, exerciseStore: .shared) { _ in checked.fulfill() }
            wait(for: [checked], timeout: 10)
        }
        XCTAssertTrue(requested.isEmpty)
        let bulk = expectation(description: "Bulk allowlist")
        manager.updateHealthWorkouts(managedObjectContext: container.viewContext, exerciseStore: .shared) { result in
            if case .success(let counts) = result { XCTAssertEqual(counts.deleted, 0) }
            else { XCTFail("Bulk failed") }
            bulk.fulfill()
        }
        wait(for: [bulk], timeout: 10)
        XCTAssertEqual(requested, [native.uuid!])
    }

    func testSuccessfulPhoneExportSyncsEffortAfterPersistingExportedState() throws {
        let workout = workout()
        workout.sessionEffortValue = 8
        try container.viewContext.save()
        var events: [String] = []
        let manager = HealthManager(workoutWriter: { _, completion in
            events.append("workout")
            completion(.success(.saved))
        }, workoutEffortWriter: { request, completion in
            events.append("effort")
            XCTAssertEqual(request.uuid, workout.uuid)
            XCTAssertEqual(request.rating, 8)
            XCTAssertEqual(try? self.storedState(workout), "exported")
            completion(.success(()))
        })
        let done = expectation(description: "Export and effort completed")
        manager.syncWorkoutIfNeeded(workout: workout, exerciseStore: .shared) { result in
            guard case .success(.saved) = result else { XCTFail("Workout export failed"); done.fulfill(); return }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(events, ["workout", "effort"])
    }

    func testEffortEditsAndClearingDoNotScheduleAWorkoutExport() throws {
        let workout = workout(state: "watch")
        try container.viewContext.save()
        var ratings: [Double?] = []
        let manager = HealthManager(workoutWriter: { _, _ in XCTFail("Effort must not export an HKWorkout") },
                                    workoutEffortWriter: { request, completion in
            ratings.append(request.rating)
            completion(.success(()))
        })
        for rating in [7, 9, nil] as [Double?] {
            workout.sessionEffortValue = rating
            try container.viewContext.save()
            let done = expectation(description: "Effort edit completed")
            manager.syncWorkoutEffort(workout: workout) { done.fulfill() }
            wait(for: [done], timeout: 10)
        }
        XCTAssertEqual(ratings, [7, 9, nil])
        XCTAssertEqual(try storedState(workout), "watch")
    }

    func testEditingAWorkoutUpdatesOnlyTheCopyThisPhoneSaved() throws {
        let exported = workout(state: "exported")
        let watch = workout(state: "watch")
        let neverSent = workout()
        try container.viewContext.save()
        var written: [(uuid: UUID, title: String?, end: Date)] = []
        var ratings = 0
        var watchEdits: [HealthWorkoutEdit] = []
        let manager = HealthManager(workoutWriter: { request, completion in
            written.append((request.uuid, request.title, request.end))
            completion(.success(.updated))
        }, workoutEffortWriter: { _, completion in
            ratings += 1
            completion(.success(()))
        }, watchEditor: { watchEdits.append($0) })
        for row in [exported, watch, neverSent] {
            row.title = "Evening Push"
            row.end = row.end?.addingTimeInterval(600)
            try container.viewContext.save()
            let done = expectation(description: "Edit synced")
            manager.syncEditedWorkout(row, exerciseStore: .shared) { done.fulfill() }
            wait(for: [done], timeout: 10)
        }
        XCTAssertEqual(written.map(\.uuid), [exported.uuid!])
        XCTAssertEqual(written.first?.title, "Evening Push")
        XCTAssertEqual(written.first?.end, exported.end)
        XCTAssertGreaterThanOrEqual(ratings, 1)
        // The Watch changes the one it saved, unless only something else than its name and times was edited.
        let edit = HealthWorkoutEdit(workoutID: watch.uuid!, start: watch.start!, end: watch.end!, title: "Evening Push")
        XCTAssertEqual(watchEdits, [edit])
        let rated = expectation(description: "Rating synced")
        manager.syncEditedWorkout(watch, exerciseStore: .shared, changesNameOrTimes: false) { rated.fulfill() }
        wait(for: [rated], timeout: 10)
        XCTAssertEqual(watchEdits, [edit])
        XCTAssertEqual(try storedState(exported), "exported")
        XCTAssertEqual(try storedState(watch), "watch")
        XCTAssertNil(try storedState(neverSent))
    }

    func testBackfillIncludesWatchEffortAndRepeatedPassDoesNotDuplicate() throws {
        let phone = workout(state: "exported")
        let watch = workout(state: "watch")
        let imported = workout(source: "hevy")
        let test = workout(state: "test")
        for row in [phone, watch, imported, test] { row.sessionEffortValue = 7 }
        try container.viewContext.save()
        var phoneExports: [UUID] = []
        var effortRequests: [UUID] = []
        var savedEffort: [UUID: HealthManager.OwnedWorkoutEffortSample] = [:]
        var effortSaveCount = 0
        let manager = HealthManager(workoutWriter: { request, completion in
            phoneExports.append(request.uuid)
            completion(.success(.alreadyPresent))
        }, workoutEffortWriter: { request, completion in
            effortRequests.append(request.uuid)
            let action = HealthManager.workoutEffortAction(
                eligibility: .eligible, exportState: nil, testMode: false, canShare: true, rating: request.rating,
                healthWorkoutStart: phone.start, healthWorkoutEnd: phone.end,
                ownedSamples: savedEffort[request.uuid].map { [$0] } ?? []
            )
            if case .save(let rating, _) = action {
                effortSaveCount += 1
                savedEffort[request.uuid] = .init(id: UUID(), rating: rating, start: phone.start!, end: phone.end!)
            }
            completion(.success(()))
        })
        for _ in 0..<2 {
            let done = expectation(description: "Effort backfill completed")
            manager.updateHealthWorkouts(managedObjectContext: container.viewContext, exerciseStore: .shared) { result in
                guard case .success = result else { XCTFail("Backfill failed"); done.fulfill(); return }
                done.fulfill()
            }
            wait(for: [done], timeout: 10)
        }
        XCTAssertEqual(phoneExports, [phone.uuid!, phone.uuid!])
        XCTAssertEqual(effortRequests.count, 4)
        XCTAssertEqual(Set(effortRequests), Set([phone.uuid!, watch.uuid!]))
        XCTAssertEqual(effortSaveCount, 2, "One effort sample per workout across repeated backfills")
    }

    func testLateWatchRatingSyncsOnlyAfterTheFinishMutationIsSaved() throws {
        let workout = workout(state: "watch")
        try container.viewContext.save()
        var effortWrites = 0
        let manager = HealthManager(workoutWriter: { _, _ in XCTFail("Watch owns its HKWorkout") },
                                    workoutEffortWriter: { request, completion in
            effortWrites += 1
            XCTAssertEqual(request.rating, 9)
            XCTAssertEqual(try? self.storedState(workout), "watch")
            completion(.success(()))
        })
        let event = WatchWorkoutEvent(workoutID: workout.uuid!, sequence: 2, kind: .workoutFinished,
            startDate: workout.start, endDate: workout.end, sessionEffort: 9,
            fieldChanges: WatchWorkoutFieldChanges())
        XCTAssertThrowsError(try WatchConnectionManager.commitWatchEventMutation(in: container.viewContext,
            save: { throw Failure.save }, mutation: {
                try WatchConnectionManager.shared.applyWatchEventModelMutation(event, to: workout,
                    in: self.container.viewContext, healthManager: manager)
            }, didPersist: {}))
        XCTAssertEqual(effortWrites, 0)
        XCTAssertNil(workout.sessionEffortValue)

        try WatchConnectionManager.commitWatchEventMutation(in: container.viewContext,
            save: { try self.container.viewContext.save() }, mutation: {
                try WatchConnectionManager.shared.applyWatchEventModelMutation(event, to: workout,
                    in: self.container.viewContext, healthManager: manager)
            }, didPersist: {})
        let done = expectation(description: "Deferred Watch effort drained")
        manager.syncWorkoutIfNeeded(workout: workout, exerciseStore: .shared) { _ in done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(workout.sessionEffortValue, 9)
        XCTAssertEqual(effortWrites, 2, "Deferred finish and idempotent manual reconciliation both sync effort")
    }

    #if DEBUG
    func testBothPhoneStartTransactionsPersistTestProvenanceBeforeSideEffects() throws {
        SettingsStore.shared.healthTestMode = true
        let context = container.viewContext
        // Inspect the save boundary and then fail it to avoid launching any
        // companion, notification, or Live Activity from this unit test.
        XCTAssertThrowsError(try Workout.startNew(in: context, save: {
            let active = try XCTUnwrap(context.fetch(Workout.currentWorkoutFetchRequest).first)
            XCTAssertEqual(active.healthExportState, "test")
            throw Failure.save
        }))
        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 0)

        let existing = workout()
        try context.save()
        XCTAssertThrowsError(try existing.start(save: {
            XCTAssertEqual(existing.healthExportState, "test")
            throw Failure.save
        }))
        XCTAssertNil(existing.healthExportState, "A failed start must roll back provenance too")
        XCTAssertNil(try storedState(existing))
    }

    func testEnablingTestModePersistsActiveProvenanceBeforeSwitchingOffAndFinishing() throws {
        let active = workout(current: true)
        let imported = workout(source: "hevy")
        let history = workout()
        try container.viewContext.save()
        SettingsStore.shared.healthTestMode = true
        try Workout.markCurrentWorkoutAsHealthTestWorkout(in: container.viewContext)
        SettingsStore.shared.healthTestMode = false

        XCTAssertEqual(try storedState(active), "test")
        XCTAssertNil(try storedState(imported))
        XCTAssertNil(try storedState(history))
        var writes = 0
        let manager = HealthManager(workoutWriter: { _, _ in writes += 1 })
        try active.finish(syncToHealth: true, healthManager: manager) {
            active.end = Date(timeIntervalSince1970: 2_000)
        }
        XCTAssertEqual(try storedState(active), "test")
        XCTAssertEqual(writes, 0)

        imported.isCurrentWorkout = true
        imported.end = nil
        try container.viewContext.save()
        SettingsStore.shared.healthTestMode = true
        try Workout.markCurrentWorkoutAsHealthTestWorkout(in: container.viewContext)
        XCTAssertNil(try storedState(imported), "Imported records never acquire native test provenance")
    }

    func testTestModeFinishRemainsExcludedAfterTurningOffAndBackfilling() throws {
        let workout = workout(current: true)
        try container.viewContext.save()
        var writes = 0
        let manager = HealthManager(workoutWriter: { _, completion in
            writes += 1
            completion(.success(.saved))
        })
        SettingsStore.shared.healthTestMode = true
        try workout.finish(syncToHealth: true, healthManager: manager) {
            workout.end = Date(timeIntervalSince1970: 2_000)
        }
        XCTAssertEqual(try storedState(workout), "test")
        XCTAssertEqual(writes, 0)
        SettingsStore.shared.healthTestMode = false
        let manual = expectation(description: "Test workout manual sync skipped")
        manager.syncWorkoutIfNeeded(workout: workout, exerciseStore: .shared) { _ in manual.fulfill() }
        let bulk = expectation(description: "Test workout backfill skipped")
        manager.updateHealthWorkouts(managedObjectContext: container.viewContext, exerciseStore: .shared) { _ in bulk.fulfill() }
        let retry = expectation(description: "Test workout retry skipped")
        manager.retryPendingWorkouts(in: container.viewContext) { _ in retry.fulfill() }
        wait(for: [manual, bulk, retry], timeout: 10)
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(try storedState(workout), "test")
    }
    #endif

    func testOfflineWatchTestFinishAndFailureNeverBecomePending() throws {
        let workout = workout(current: true)
        try container.viewContext.save()
        var writes = 0
        let manager = HealthManager(workoutWriter: { _, completion in
            writes += 1
            completion(.success(.saved))
        })
        var snapshot = WatchWorkoutSnapshot(workoutID: workout.uuid!, startDate: workout.start!,
            endDate: Date(timeIntervalSince1970: 2_000), isFinished: true)
        snapshot.healthTestMode = true
        for (index, kind) in [WatchWorkoutEventKind.workoutFinished, .workoutFailed].enumerated() {
            let event = WatchWorkoutEvent(workoutID: workout.uuid!, sequence: Int64(index + 1),
                kind: kind, endDate: snapshot.endDate, snapshot: snapshot,
                fieldChanges: WatchWorkoutFieldChanges())
            try WatchConnectionManager.commitWatchEventMutation(in: container.viewContext,
                save: { try self.container.viewContext.save() }, mutation: {
                    try WatchConnectionManager.shared.applyWatchEventModelMutation(event, to: workout,
                        in: self.container.viewContext, healthManager: manager)
                }, didPersist: {})
            XCTAssertEqual(try storedState(workout), "test")
        }
        let bulk = expectation(description: "Offline test workout backfill skipped")
        manager.updateHealthWorkouts(managedObjectContext: container.viewContext, exerciseStore: .shared) { _ in bulk.fulfill() }
        wait(for: [bulk], timeout: 10)
        XCTAssertEqual(writes, 0)
    }

    func testWatchFinishSavesWatchStateAndNeverSchedulesPhoneWriter() throws {
        let workout = workout(current: true)
        try container.viewContext.save()
        var writes = 0
        let manager = HealthManager(workoutWriter: { _, _ in writes += 1 })
        let event = WatchWorkoutEvent(workoutID: workout.uuid!, sequence: 1, kind: .workoutFinished,
            startDate: workout.start, endDate: Date(timeIntervalSince1970: 2_000))
        try WatchConnectionManager.commitWatchEventMutation(in: container.viewContext,
            save: {
                XCTAssertEqual(workout.healthExportState, "watch")
                XCTAssertEqual(writes, 0)
                try self.container.viewContext.save()
            }, mutation: {
                try WatchConnectionManager.shared.applyWatchEventModelMutation(event, to: workout,
                    in: self.container.viewContext, healthManager: manager)
            }, didPersist: {})
        XCTAssertEqual(try storedState(workout), "watch")
        let retry = expectation(description: "No Watch retry")
        manager.retryPendingWorkouts(in: container.viewContext) { _ in retry.fulfill() }
        wait(for: [retry], timeout: 10)
        XCTAssertEqual(writes, 0)
    }

    func testWatchHealthFailureCanArriveBeforeFinishAndExportsAfterSave() throws {
        let workout = workout(current: true)
        try container.viewContext.save()
        let exported = expectation(description: "Watch failure fallback")
        let manager = HealthManager(workoutWriter: { _, completion in
            XCTAssertFalse(workout.isCurrentWorkout)
            XCTAssertEqual(try? self.storedState(workout), "pending")
            completion(.success(.saved))
            exported.fulfill()
        })
        let event = WatchWorkoutEvent(workoutID: workout.uuid!, sequence: 2, kind: .workoutFailed,
            startDate: workout.start, endDate: Date(timeIntervalSince1970: 2_000), title: "Health save failed")
        try WatchConnectionManager.commitWatchEventMutation(in: container.viewContext,
            save: { try self.container.viewContext.save() }, mutation: {
                try WatchConnectionManager.shared.applyWatchEventModelMutation(event, to: workout,
                    in: self.container.viewContext, healthManager: manager)
            }, didPersist: {})
        wait(for: [exported], timeout: 10)
        XCTAssertNotEqual(workout.title, "Health save failed")
        let done = expectation(for: NSPredicate(format: "healthExportState == %@", "exported"), evaluatedWith: workout)
        wait(for: [done], timeout: 10)
    }

    func testFailedWatchFallbackSaveRollsBackAndNeverSchedulesPhoneWriter() throws {
        let workout = workout(state: "watch")
        try container.viewContext.save()
        var writes = 0
        let manager = HealthManager(workoutWriter: { _, _ in writes += 1 })
        let event = WatchWorkoutEvent(workoutID: workout.uuid!, sequence: 2, kind: .workoutFailed,
            startDate: workout.start, endDate: workout.end)
        XCTAssertThrowsError(try WatchConnectionManager.commitWatchEventMutation(in: container.viewContext,
            save: {
                XCTAssertEqual(workout.healthExportState, "pending")
                throw Failure.save
            }, mutation: {
                try WatchConnectionManager.shared.applyWatchEventModelMutation(event, to: workout,
                    in: self.container.viewContext, healthManager: manager)
            }, didPersist: {}))
        XCTAssertEqual(try storedState(workout), "watch")
        XCTAssertEqual(workout.healthExportState, "watch")
        XCTAssertEqual(writes, 0)
    }
}

final class ExerciseRecencyTests: XCTestCase {
    private func exercise(_ title: String, alias: [String] = []) -> Exercise {
        Exercise(uuid: UUID(), catalogNumber: Exercise.customCatalogNumber,
                 title: title, alias: alias, description: nil, primaryMuscle: [],
                 secondaryMuscle: [], equipment: [], steps: [], tips: [], references: [], pdfPaths: [])
    }

    @discardableResult
    private func workout(in context: NSManagedObjectContext, exercises: [Exercise],
                         at date: Date, imported: Bool = false, current: Bool = false,
                         completed: Bool = true) -> Workout {
        let workout = Workout.create(context: context)
        workout.start = date
        workout.end = date.addingTimeInterval(3600)
        workout.isCurrentWorkout = current
        workout.importSource = imported ? "hevy" : nil
        for exercise in exercises {
            let entry = WorkoutExercise.create(context: context)
            entry.exerciseUuid = exercise.uuid
            entry.workout = workout
            if completed {
                let set = WorkoutSet.create(context: context)
                set.isCompleted = true
                set.workoutExercise = entry
            }
        }
        return workout
    }

    func testHistoryIncludesImportsAndAllEntriesInQualifyingWorkouts() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let exercises = (0..<12).map { exercise("Exercise \($0)") }
        let older = Date(timeIntervalSince1970: 1000)
        let newer = Date(timeIntervalSince1970: 2000)
        workout(in: context, exercises: Array(exercises.prefix(9)), at: older, imported: true)
        let latest = workout(in: context, exercises: [exercises[0]], at: newer)
        let noSets = WorkoutExercise.create(context: context)
        noSets.exerciseUuid = exercises[9].uuid
        noSets.workout = latest
        workout(in: context, exercises: [exercises[10]], at: newer, completed: false)
        workout(in: context, exercises: [exercises[11]], at: newer, current: true)
        try context.save()

        let dates = try ExerciseRecency.latestDates(in: context)
        XCTAssertEqual(dates.count, 10, "Recents must not be capped at seven")
        XCTAssertEqual(dates[exercises[0].uuid], newer)
        XCTAssertEqual(dates[exercises[1].uuid], older)
        XCTAssertEqual(dates[exercises[9].uuid], newer, "Qualification is at the workout level")
        XCTAssertNil(dates[exercises[10].uuid])
        XCTAssertNil(dates[exercises[11].uuid])
    }

    func testWorkoutReferencesIncludeUnloggedAndSavedWorkoutExercises() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let logged = exercise("Logged")
        let unlogged = exercise("Unlogged")
        let saved = exercise("Saved")
        let unused = exercise("Unused")
        workout(in: context, exercises: [logged], at: Date(timeIntervalSince1970: 1000))
        workout(in: context, exercises: [unlogged], at: Date(timeIntervalSince1970: 2000), current: true, completed: false)
        let routine = TrainingPlan.create(context: context)
        let entry = PlanExercise.create(context: context)
        entry.exerciseUuid = saved.uuid
        entry.plan = routine
        try context.save()

        let referenced = try ExerciseRecency.workoutReferencedIDs(in: context)
        XCTAssertEqual(referenced, [logged.uuid, unlogged.uuid, saved.uuid])
        XCTAssertFalse(referenced.contains(unused.uuid))
    }

    @MainActor
    func testCleanedUpExerciseStaysListedOnceAnyWorkoutUsesIt() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let store = ExerciseStore(customExercisesURL: nil)
        let hidden = try XCTUnwrap(store.builtInExercises.first { $0.title == "Front Raises: Barbell" })
        let noPicture = try XCTUnwrap(store.builtInExercises.first { $0.title == "1 2 Stick Drill" })
        XCTAssertFalse(store.isBrowsable(hidden))
        XCTAssertFalse(store.isBrowsable(noPicture))
        let before = store.listingSnapshot

        workout(in: context, exercises: [hidden], at: Date(timeIntervalSince1970: 1000))
        let routine = TrainingPlan.create(context: context)
        let entry = PlanExercise.create(context: context)
        entry.exerciseUuid = noPicture.uuid
        entry.plan = routine
        try context.save()

        let updated = expectation(description: "Referenced exercises refreshed")
        let subscription = store.$workoutReferencedExerciseIDs
            .first { $0.contains(hidden.uuid) && $0.contains(noPicture.uuid) }
            .sink { _ in updated.fulfill() }
        store.observeWorkoutHistory(in: context)
        wait(for: [updated], timeout: 10)
        withExtendedLifetime(subscription) {}

        XCTAssertTrue(store.isBrowsable(hidden))
        XCTAssertTrue(store.isBrowsable(noPicture))

        // The Watch library orders and filters a snapshot off the main thread: it must agree with the store
        // and keep what it captured.
        let after = store.listingSnapshot
        XCTAssertTrue(after.isBrowsable(hidden))
        XCTAssertTrue(after.isBrowsable(noPicture))
        XCTAssertFalse(before.isBrowsable(hidden))
        XCTAssertEqual(after.shownExercises.map(\.uuid), store.shownExercises.map(\.uuid))
    }

    func testSearchAndBrowseShareRecencyWithTitleTiesAndStableUnseenOrder() {
        let barbell = exercise("Barbell Bench Press")
        let dumbbell = exercise("Dumbbell Bench Press")
        let alias = exercise("Chest Press", alias: ["bench"])
        let unseenZ = exercise("Z Bench Press")
        let unseenA = exercise("A Bench Press")
        let unrelated = exercise("Squat")
        let today = Date(timeIntervalSince1970: 1_000_000)
        let dates = [barbell.uuid: today, dumbbell.uuid: today.addingTimeInterval(-7 * 86400), alias.uuid: today]
        let input = [unseenZ, dumbbell, unrelated, unseenA, alias, barbell]
        XCTAssertEqual(ExerciseRecency.ordered(input, dates: dates),
                       [barbell, alias, dumbbell, unseenZ, unrelated, unseenA])
        let matches = ExerciseStore.filter(exercises: input, using: "bench")
        // Search ranks equal matches alphabetically, so unseen ties no longer keep input order.
        XCTAssertEqual(ExerciseRecency.ordered(matches, dates: dates),
                       [barbell, alias, dumbbell, unseenA, unseenZ])
    }

    @MainActor
    func testCacheRefreshesOnCompletionEditingAndDeletionWithoutAnotherSearch() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let exercise = exercise("Bench Press")
        let older = Date(timeIntervalSince1970: 1000)
        let newer = Date(timeIntervalSince1970: 2000)
        let imported = workout(in: context, exercises: [exercise], at: older, imported: true)
        let active = workout(in: context, exercises: [exercise], at: newer, current: true)
        try context.save()
        let store = ExerciseStore(customExercisesURL: nil)

        func expectSnapshot(_ expected: [UUID: Date], mutation: () throws -> Void) throws {
            let updated = expectation(description: "Recency snapshot")
            let subscription = store.$lastPerformedDates
                .first { $0 == expected }
                .sink { _ in
                    XCTAssertTrue(Thread.isMainThread)
                    updated.fulfill()
                }
            try mutation()
            wait(for: [updated], timeout: 10)
            withExtendedLifetime(subscription) {}
        }

        try expectSnapshot([exercise.uuid: older]) { store.observeWorkoutHistory(in: context) }
        try expectSnapshot([exercise.uuid: newer]) {
            active.isCurrentWorkout = false
            try context.save()
        }
        let revised = newer.addingTimeInterval(100)
        try expectSnapshot([exercise.uuid: revised]) {
            active.start = revised
            try context.save()
        }
        try expectSnapshot([exercise.uuid: older]) {
            context.delete(active)
            try context.save()
        }
        try expectSnapshot([:]) {
            context.delete(imported)
            try context.save()
        }
    }
}

@available(iOS 17.0, *)
final class WorkoutLiveActivityTimingRegressionTests: XCTestCase {
    private let completedSet = WorkoutActivityAttributes.SetSnapshot(
        setID: "completed-set",
        exerciseName: "Deadlift (Barbell)",
        setNumber: 1,
        setCount: 2,
        result: "135 lb × 5 reps"
    )
    private let nextSet = WorkoutActivityAttributes.SetSnapshot(
        setID: "next-set",
        exerciseName: "Deadlift (Barbell)",
        setNumber: 2,
        setCount: 2,
        result: "135 lb × 5 reps"
    )

    private let now = Date(timeIntervalSinceReferenceDate: 50_000)

    private func state(
        confirmationUntil: Date? = nil,
        restTimerStart: Date? = nil,
        restTimerEnd: Date? = nil,
        pausedRestRemaining: TimeInterval? = nil,
        hasNextSet: Bool = true
    ) -> WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(
            phase: .setCompleted,
            displaySet: completedSet,
            nextSet: hasNextSet ? nextSet : nil,
            confirmationUntil: confirmationUntil,
            restTimerStart: restTimerStart,
            restTimerEnd: restTimerEnd,
            completedSets: hasNextSet ? 1 : 2,
            totalSets: 2,
            pausedRestRemaining: pausedRestRemaining
        )
    }

    func testRunningRestImmediatelyWinsOverCompletionConfirmation() {
        let state = state(
            confirmationUntil: now.addingTimeInterval(10),
            restTimerStart: now,
            restTimerEnd: now.addingTimeInterval(60)
        )

        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(1)), .resting)
        XCTAssertEqual(state.visibleSet(at: now.addingTimeInterval(1)), nextSet)
    }

    func testPausedRestImmediatelyWinsOverCompletionConfirmation() {
        let state = state(
            confirmationUntil: now.addingTimeInterval(10),
            pausedRestRemaining: 45
        )

        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(1)), .resting)
        XCTAssertEqual(state.visibleSet(at: now.addingTimeInterval(1)), nextSet)
    }

    func testNoRestKeepsCompletionConfirmationUntilItsDeadline() {
        let state = state(confirmationUntil: now.addingTimeInterval(10))

        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(9)), .setCompleted)
        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(10)), .currentSet)
    }

    func testExpiredRestDoesNotSuppressCompletionConfirmationOrReopenRest() {
        let state = state(
            confirmationUntil: now.addingTimeInterval(10),
            restTimerStart: now.addingTimeInterval(-60),
            restTimerEnd: now.addingTimeInterval(-1)
        )

        XCTAssertEqual(state.resolvedPhase(at: now), .setCompleted)
        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(10)), .currentSet)
    }

    func testFinalSetKeepsConfirmationAndThenFinishesWithoutRest() {
        let state = state(
            confirmationUntil: now.addingTimeInterval(10),
            restTimerStart: now,
            restTimerEnd: now.addingTimeInterval(60),
            hasNextSet: false
        )

        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(1)), .setCompleted)
        XCTAssertEqual(state.resolvedPhase(at: now.addingTimeInterval(10)), .finished)
    }

    private var persistentContainer: NSPersistentContainer!
    private var workout: Workout!
    private var exercise: WorkoutExercise!
    private var completed: WorkoutSet!
    private var next: WorkoutSet!

    override func setUp() {
        super.setUp()
        persistentContainer = makeTestContainer()
        let context = persistentContainer.viewContext
        workout = Workout.create(context: context)
        workout.isCurrentWorkout = true
        exercise = WorkoutExercise.create(context: context)
        exercise.workout = workout
        completed = WorkoutSet.create(context: context)
        completed.isCompleted = true
        completed.workoutExercise = exercise
        next = WorkoutSet.create(context: context)
        next.isCompleted = false
        next.workoutExercise = exercise
        workout.workoutExercises = NSOrderedSet(array: [exercise])
        exercise.workoutSets = NSOrderedSet(array: [completed, next])
    }

    override func tearDown() {
        persistentContainer.viewContext.reset()
        persistentContainer = nil
        workout = nil
        exercise = nil
        completed = nil
        next = nil
        super.tearDown()
    }

    private func setID(_ set: WorkoutSet) -> String {
        set.uuid?.uuidString ?? set.objectID.uriRepresentation().absoluteString
    }

    private func snapshot(for set: WorkoutSet, number: Int) -> WorkoutActivityAttributes.SetSnapshot {
        WorkoutActivityAttributes.SetSnapshot(
            setID: setID(set),
            exerciseName: "Deadlift (Barbell)",
            setNumber: number,
            setCount: 2,
            result: "135 lb × 5 reps"
        )
    }

    private func priorState() -> WorkoutActivityAttributes.ContentState {
        WorkoutActivityAttributes.ContentState(
            phase: .setCompleted,
            displaySet: snapshot(for: completed, number: 1),
            nextSet: snapshot(for: next, number: 2),
            confirmationUntil: now.addingTimeInterval(10),
            restTimerStart: nil,
            restTimerEnd: nil,
            completedSets: 1,
            totalSets: 2
        )
    }

    func testReconciliationPromotesRunningRestAndClearsStaleConfirmation() {
        let state = WorkoutLiveActivityManager.shared.reconciledState(
            for: workout,
            priorState: priorState(),
            now: now,
            restTimerStart: now.addingTimeInterval(-5),
            restTimerEnd: now.addingTimeInterval(55)
        )

        XCTAssertEqual(state.phase, .resting)
        XCTAssertNil(state.confirmationUntil)
        XCTAssertEqual(state.displaySet?.setID, setID(completed))
        XCTAssertEqual(state.nextSet?.setID, setID(next))
    }

    func testReconciliationPromotesPausedRestAndClearsStaleConfirmation() {
        let state = WorkoutLiveActivityManager.shared.reconciledState(
            for: workout,
            priorState: priorState(),
            now: now,
            restTimerStart: nil,
            restTimerEnd: nil,
            pausedRestRemaining: 30
        )

        XCTAssertEqual(state.phase, .resting)
        XCTAssertNil(state.confirmationUntil)
        XCTAssertEqual(state.pausedRestRemaining, 30)
    }

    func testPhoneAndWatchRestUpdatesPublishMatchingIntervalsThroughSkip() throws {
        var currentTime = now
        let suite = "WorkoutLiveActivityRestTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = RestTimerStore(
            userDefaults: defaults,
            now: { currentTime },
            keepRunning: { false },
            notificationUpdater: { _, _ in },
            watchUpdater: { _ in },
            expiryScheduler: { _, _ in {} }
        )
        func reconcile() -> WorkoutActivityAttributes.ContentState {
            let interval = store.restTimerInterval
            return WorkoutLiveActivityManager.shared.reconciledState(
                for: workout,
                priorState: priorState(),
                now: currentTime,
                restTimerStart: interval?.lowerBound,
                restTimerEnd: interval?.upperBound,
                pausedRestRemaining: store.isPaused ? store.restTimerRemainingTime : nil
            )
        }

        store.start(duration: 120)
        currentTime.addTimeInterval(45)
        // The phone App Intent calls this same adjust method before refreshing.
        store.adjust(by: 15)
        let phone = reconcile()
        XCTAssertEqual(phone.restTimerStart, now)
        XCTAssertEqual(phone.restDuration, 135)
        XCTAssertEqual(try XCTUnwrap(phone.restProgress(at: currentTime)), 45.0 / 135.0, accuracy: 0.001)

        store.applyWatchUpdate(end: try XCTUnwrap(store.restTimerEnd).addingTimeInterval(-15))
        let watch = reconcile()
        XCTAssertEqual(watch.restTimerStart, now)
        XCTAssertEqual(watch.restDuration, 120)
        XCTAssertEqual(watch.restProgress(at: currentTime), 0.375)

        store.applyWatchUpdate(end: nil, pausedRemaining: 75)
        currentTime.addTimeInterval(300)
        store.adjust(by: 15)
        let paused = reconcile()
        XCTAssertEqual(paused.phase, .resting)
        XCTAssertEqual(paused.pausedRestRemaining, 90)
        XCTAssertEqual(paused.restDuration, 135)
        XCTAssertEqual(try XCTUnwrap(paused.restProgress(at: currentTime)), 45.0 / 135.0, accuracy: 0.001)
        XCTAssertEqual(paused.restProgress(at: currentTime.addingTimeInterval(300)), paused.restProgress(at: currentTime))

        store.applyWatchUpdate(end: nil, pausedRemaining: 75)
        XCTAssertEqual(reconcile().restDuration, 120)
        XCTAssertEqual(reconcile().restProgress(at: currentTime), 0.375)
        store.applyWatchUpdate(end: currentTime.addingTimeInterval(75))
        let resumed = reconcile()
        XCTAssertFalse(resumed.isRestPaused)
        XCTAssertEqual(resumed.restDuration, 120)
        XCTAssertEqual(resumed.restProgress(at: currentTime), 0.375)

        // SkipWorkoutRestTimerIntent cancels this store before refreshing.
        store.cancel()
        let skipped = reconcile()
        XCTAssertEqual(skipped.phase, .currentSet)
        XCTAssertNil(skipped.restTimerInterval)
        XCTAssertNil(skipped.pausedRestRemaining)
    }

    func testReconciliationRetainsConfirmationWhenNoRestIsActive() {
        let state = WorkoutLiveActivityManager.shared.reconciledState(
            for: workout,
            priorState: priorState(),
            now: now,
            restTimerStart: nil,
            restTimerEnd: nil
        )

        XCTAssertEqual(state.phase, .setCompleted)
        XCTAssertEqual(state.confirmationUntil, now.addingTimeInterval(10))
    }
}

final class WorkoutSetFocusTests: XCTestCase {
    private struct ExerciseSpec {
        let supersetID: UUID?
        let completed: [Bool]

        init(completed: [Bool], supersetID: UUID? = nil) {
            self.supersetID = supersetID
            self.completed = completed
        }
    }

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }

    override func setUp() {
        super.setUp()
        container = makeTestContainer()
    }

    override func tearDown() {
        container.viewContext.reset()
        container = nil
        super.tearDown()
    }

    private func makeWorkout(
        current: Bool = true,
        specs: [ExerciseSpec]
    ) -> (workout: Workout, exercises: [WorkoutExercise], sets: [[WorkoutSet]]) {
        let workout = Workout.create(context: context)
        workout.start = Date(timeIntervalSince1970: 1_000)
        workout.isCurrentWorkout = current
        if !current { workout.end = Date(timeIntervalSince1970: 2_000) }

        var exercises: [WorkoutExercise] = []
        var setsByExercise: [[WorkoutSet]] = []

        for spec in specs {
            let exercise = WorkoutExercise.create(context: context)
            exercise.supersetUuid = spec.supersetID
            exercise.workout = workout

            let sets = spec.completed.map { completed -> WorkoutSet in
                let set = WorkoutSet.create(context: context)
                set.isCompleted = completed
                set.workoutExercise = exercise
                return set
            }
            exercise.workoutSets = NSOrderedSet(array: sets)
            exercises.append(exercise)
            setsByExercise.append(sets)
        }

        workout.workoutExercises = NSOrderedSet(array: exercises)
        return (workout, exercises, setsByExercise)
    }

    private func assertFocus(
        _ focus: WorkoutSetFocus?,
        exercise: WorkoutExercise,
        set: WorkoutSet,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            focus,
            WorkoutSetFocus(exerciseID: exercise.objectID, setID: set.objectID),
            file: file,
            line: line
        )
    }

    func testNormalSupersetProgressionAlternatesRounds() {
        let group = UUID()
        let graph = makeWorkout(specs: [
            ExerciseSpec(completed: [false, false], supersetID: group),
            ExerciseSpec(completed: [false, false], supersetID: group)
        ])
        let expected = [(0, 0), (1, 0), (0, 1), (1, 1)]

        for (exerciseIndex, setIndex) in expected {
            assertFocus(
                WorkoutSetFocus.next(in: graph.workout),
                exercise: graph.exercises[exerciseIndex],
                set: graph.sets[exerciseIndex][setIndex]
            )
            graph.sets[exerciseIndex][setIndex].isCompleted = true
        }

        XCTAssertNil(WorkoutSetFocus.next(in: graph.workout))
    }

    func testThreeWaySupersetFinishesUnevenMembersBeforeNextUnit() {
        let group = UUID()
        let graph = makeWorkout(specs: [
            ExerciseSpec(completed: [false, false, false], supersetID: group),
            ExerciseSpec(completed: [false], supersetID: group),
            ExerciseSpec(completed: [false, false], supersetID: group),
            ExerciseSpec(completed: [false])
        ])
        let expected = [(0, 0), (1, 0), (2, 0), (0, 1), (2, 1), (0, 2), (3, 0)]

        for (exerciseIndex, setIndex) in expected {
            assertFocus(
                WorkoutSetFocus.next(in: graph.workout),
                exercise: graph.exercises[exerciseIndex],
                set: graph.sets[exerciseIndex][setIndex]
            )
            graph.sets[exerciseIndex][setIndex].isCompleted = true
        }

        XCTAssertNil(WorkoutSetFocus.next(in: graph.workout))
    }

    func testEmptyAndCompletedSupersetMembersAreSkipped() {
        let group = UUID()
        let graph = makeWorkout(specs: [
            ExerciseSpec(completed: [], supersetID: group),
            ExerciseSpec(completed: [true], supersetID: group),
            ExerciseSpec(completed: [false], supersetID: group),
            ExerciseSpec(completed: [false])
        ])

        assertFocus(
            WorkoutSetFocus.next(in: graph.workout),
            exercise: graph.exercises[2],
            set: graph.sets[2][0]
        )
        graph.sets[2][0].isCompleted = true
        assertFocus(
            WorkoutSetFocus.next(in: graph.workout),
            exercise: graph.exercises[3],
            set: graph.sets[3][0]
        )
    }

    func testNonAdjacentSupersetMembersRemainOneUnit() {
        let group = UUID()
        let graph = makeWorkout(specs: [
            ExerciseSpec(completed: [false, false], supersetID: group),
            ExerciseSpec(completed: [false]),
            ExerciseSpec(completed: [false, false], supersetID: group),
            ExerciseSpec(completed: [false])
        ])
        let expected = [(0, 0), (2, 0), (0, 1), (2, 1), (1, 0), (3, 0)]

        for (exerciseIndex, setIndex) in expected {
            assertFocus(
                WorkoutSetFocus.next(in: graph.workout),
                exercise: graph.exercises[exerciseIndex],
                set: graph.sets[exerciseIndex][setIndex]
            )
            graph.sets[exerciseIndex][setIndex].isCompleted = true
        }
    }

    func testOutOfOrderHolesUseFirstIncompleteSetAndStableTieBreak() {
        let group = UUID()
        let graph = makeWorkout(specs: [
            ExerciseSpec(completed: [true, false, false], supersetID: group),
            ExerciseSpec(completed: [false, true, false], supersetID: group)
        ])
        let expected = [(1, 0), (0, 1), (0, 2), (1, 2)]

        for (exerciseIndex, setIndex) in expected {
            assertFocus(
                WorkoutSetFocus.next(in: graph.workout),
                exercise: graph.exercises[exerciseIndex],
                set: graph.sets[exerciseIndex][setIndex]
            )
            graph.sets[exerciseIndex][setIndex].isCompleted = true
        }
        XCTAssertNil(WorkoutSetFocus.next(in: graph.workout))
    }

    func testNonCurrentAndAllCompletedWorkoutsHaveNoFocus() {
        let nonCurrent = makeWorkout(
            current: false,
            specs: [ExerciseSpec(completed: [false])]
        )
        XCTAssertNil(WorkoutSetFocus.next(in: nonCurrent.workout))

        let allCompleted = makeWorkout(
            specs: [ExerciseSpec(completed: [true]), ExerciseSpec(completed: [])]
        )
        XCTAssertNil(WorkoutSetFocus.next(in: allCompleted.workout))
    }

    func testOrdinaryExercisesFinishInWorkoutOrderWithOnlyOneFocus() {
        let graph = makeWorkout(specs: [
            ExerciseSpec(completed: [false, false]),
            ExerciseSpec(completed: [false, false])
        ])
        for (exerciseIndex, setIndex) in [(0, 0), (0, 1), (1, 0), (1, 1)] {
            let focus = WorkoutSetFocus.next(in: graph.workout)
            assertFocus(focus, exercise: graph.exercises[exerciseIndex], set: graph.sets[exerciseIndex][setIndex])
            XCTAssertEqual(graph.sets.flatMap { $0 }.filter { $0.objectID == focus?.setID }.count, 1)
            graph.sets[exerciseIndex][setIndex].isCompleted = true
        }
    }

    func testUndoReorderAndDeletionRecomputeFromCurrentModel() {
        let graph = makeWorkout(specs: [
            ExerciseSpec(completed: [false, false]),
            ExerciseSpec(completed: [false])
        ])
        graph.sets[0][0].isCompleted = true
        assertFocus(WorkoutSetFocus.next(in: graph.workout), exercise: graph.exercises[0], set: graph.sets[0][1])
        graph.sets[0][0].isCompleted = false
        assertFocus(WorkoutSetFocus.next(in: graph.workout), exercise: graph.exercises[0], set: graph.sets[0][0])
        graph.workout.workoutExercises = NSOrderedSet(array: graph.exercises.reversed())
        assertFocus(WorkoutSetFocus.next(in: graph.workout), exercise: graph.exercises[1], set: graph.sets[1][0])
        graph.exercises[1].removeFromWorkoutSets(graph.sets[1][0])
        context.delete(graph.sets[1][0])
        context.processPendingChanges()
        assertFocus(WorkoutSetFocus.next(in: graph.workout), exercise: graph.exercises[0], set: graph.sets[0][0])
    }

    func testPendingSetDeletionIsSkippedBeforeRelationshipCleanup() {
        let graph = makeWorkout(specs: [ExerciseSpec(completed: [false, false])])
        try! context.save()
        context.delete(graph.sets[0][0])
        assertFocus(WorkoutSetFocus.next(in: graph.workout), exercise: graph.exercises[0], set: graph.sets[0][1])
    }

    func testPendingExerciseDeletionIsSkippedBeforeRelationshipCleanup() {
        let graph = makeWorkout(specs: [
            ExerciseSpec(completed: [false]),
            ExerciseSpec(completed: [false])
        ])
        try! context.save()
        context.delete(graph.exercises[0])
        assertFocus(WorkoutSetFocus.next(in: graph.workout), exercise: graph.exercises[1], set: graph.sets[1][0])
    }

    func testFindingFocusDoesNotMutateOrderedGraph() {
        let group = UUID()
        let graph = makeWorkout(specs: [
            ExerciseSpec(completed: [true, false], supersetID: group),
            ExerciseSpec(completed: [false], supersetID: group),
            ExerciseSpec(completed: [false])
        ])
        let exerciseIDs = graph.workout.workoutExercises?.array.compactMap { ($0 as? WorkoutExercise)?.objectID }
        let setIDs = graph.sets.map { $0.map(\.objectID) }
        let completion = graph.sets.map { $0.map(\.isCompleted) }
        let supersetIDs = graph.exercises.map(\.supersetUuid)
        let insertedCount = context.insertedObjects.count

        _ = WorkoutSetFocus.next(in: graph.workout)

        XCTAssertEqual(
            graph.workout.workoutExercises?.array.compactMap { ($0 as? WorkoutExercise)?.objectID },
            exerciseIDs
        )
        XCTAssertEqual(graph.sets.map { $0.map(\.objectID) }, setIDs)
        XCTAssertEqual(graph.sets.map { $0.map(\.isCompleted) }, completion)
        XCTAssertEqual(graph.exercises.map(\.supersetUuid), supersetIDs)
        XCTAssertEqual(context.insertedObjects.count, insertedCount)
    }
}

final class WorkoutOrganizationTests: XCTestCase {
    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private var workout: Workout!
    private var exercises: [WorkoutExercise]!
    private var sets: [WorkoutSet]!

    override func setUp() {
        super.setUp()
        container = makeTestContainer()
        workout = Workout.create(context: context)
        workout.isCurrentWorkout = true
        workout.start = Date()
        exercises = (0..<6).map { index in
            let exercise = WorkoutExercise.create(context: context)
            exercise.workout = workout
            exercise.comment = "Notes \(index)"
            return exercise
        }
        sets = exercises.enumerated().map { index, exercise in
            let set = WorkoutSet.create(context: context)
            set.workoutExercise = exercise
            set.weightValue = Double(20 + index)
            set.repetitionsValue = 5
            set.isCompleted = index % 2 == 0
            exercise.workoutSets = NSOrderedSet(array: [set])
            return set
        }
        workout.workoutExercises = NSOrderedSet(array: exercises)
    }

    override func tearDown() {
        context.reset()
        container = nil
        workout = nil
        exercises = nil
        sets = nil
        super.tearDown()
    }

    private var order: [NSManagedObjectID] {
        workout.exercises.map(\.objectID)
    }
    private var groups: [UUID?] { exercises.map(\.supersetUuid) }

    func testSupersetEndsWhenOnlyOneExerciseIsLeft() throws {
        try WorkoutOrganization.setSuperset(in: workout, source: exercises[0], partnerIDs: [exercises[1].objectID])
        try WorkoutOrganization.setSuperset(in: workout, source: exercises[2], partnerIDs: [exercises[4].objectID])
        // Only even exercises have a completed set, so finishing drops exercise 1 and keeps 2 and 4.
        workout.removeUntouchedExercises()
        XCTAssertNil(exercises[0].supersetUuid)
        XCTAssertNotNil(exercises[2].supersetUuid)
        XCTAssertEqual(exercises[2].supersetUuid, exercises[4].supersetUuid)
    }

    func testCreatesOnlySelectedPairWithoutChangingSetsOrOrder() throws {
        let originalOrder = order
        let originalSetIDs = sets.map(\.objectID)
        let originalWeights = sets.map(\.weightValue)
        try WorkoutOrganization.setSuperset(in: workout, source: exercises[0], partnerIDs: [exercises[1].objectID])
        XCTAssertNotNil(exercises[0].supersetUuid)
        XCTAssertEqual(exercises[0].supersetUuid, exercises[1].supersetUuid)
        XCTAssertTrue(exercises.dropFirst(2).allSatisfy { $0.supersetUuid == nil })
        XCTAssertEqual(order, originalOrder)
        XCTAssertEqual(sets.map(\.objectID), originalSetIDs)
        XCTAssertEqual(sets.map(\.weightValue), originalWeights)
    }

    func testChoosingExistingGroupIncludesEveryMember() throws {
        let first = UUID(), second = UUID(), untouched = UUID()
        for index in [0, 1] { exercises[index].supersetUuid = first }
        for index in [2, 3] { exercises[index].supersetUuid = second }
        for index in [4, 5] { exercises[index].supersetUuid = untouched }
        try WorkoutOrganization.setSuperset(in: workout, source: exercises[0], partnerIDs: [exercises[1].objectID, exercises[2].objectID])
        XCTAssertEqual(Set(exercises.prefix(4).compactMap(\.supersetUuid)).count, 1)
        XCTAssertEqual(exercises[4].supersetUuid, untouched)
        XCTAssertEqual(exercises[5].supersetUuid, untouched)
    }

    func testEditingLeavesTwoUnselectedFormerPartnersLinked() throws {
        let former = UUID(), chosen = UUID()
        for index in [0, 1, 2] { exercises[index].supersetUuid = former }
        for index in [3, 4] { exercises[index].supersetUuid = chosen }
        try WorkoutOrganization.setSuperset(in: workout, source: exercises[0], partnerIDs: [exercises[3].objectID])
        XCTAssertEqual(exercises[0].supersetUuid, chosen)
        XCTAssertEqual(exercises[4].supersetUuid, chosen)
        XCTAssertEqual(exercises[1].supersetUuid, former)
        XCTAssertEqual(exercises[2].supersetUuid, former)
    }

    func testEditingClearsOrphanedFormerPartner() throws {
        let former = UUID()
        exercises[0].supersetUuid = former
        exercises[1].supersetUuid = former
        try WorkoutOrganization.setSuperset(in: workout, source: exercises[0], partnerIDs: [exercises[2].objectID])
        XCTAssertNil(exercises[1].supersetUuid)
        XCTAssertEqual(exercises[0].supersetUuid, exercises[2].supersetUuid)
    }

    func testInvalidPartnerSelectionDoesNotMutateTheGroup() throws {
        try context.save()
        let originalGroups = groups
        let outsider = WorkoutExercise.create(context: context)
        XCTAssertThrowsError(try WorkoutOrganization.setSuperset(in: workout, source: exercises[0], partnerIDs: [outsider.objectID]))
        XCTAssertThrowsError(try WorkoutOrganization.setSuperset(in: workout, source: exercises[0], partnerIDs: []))
        XCTAssertThrowsError(try WorkoutOrganization.setSuperset(in: workout, source: exercises[0], partnerIDs: [exercises[0].objectID]))
        XCTAssertEqual(groups, originalGroups)
    }

    func testReorderPreservesSupersetAndSetIdentities() throws {
        let group = UUID()
        exercises[0].supersetUuid = group
        exercises[1].supersetUuid = group
        let originalSetIDs = sets.map(\.objectID)
        let originalGroups = groups
        let reversed = Array(order.reversed())
        try WorkoutOrganization.reorder(reversed, in: workout)
        XCTAssertEqual(order, reversed)
        XCTAssertEqual(groups, originalGroups)
        XCTAssertEqual(sets.map(\.objectID), originalSetIDs)
        XCTAssertEqual(exercises.map(\.comment), (0..<6).map { "Notes \($0)" })
    }

    func testStaleOrDuplicateReorderIsRejectedBeforeMutation() throws {
        let original = order
        XCTAssertThrowsError(try WorkoutOrganization.reorder(Array(original.dropLast()), in: workout))
        var duplicate = original
        duplicate[0] = duplicate[1]
        XCTAssertThrowsError(try WorkoutOrganization.reorder(duplicate, in: workout))
        let outsider = WorkoutExercise.create(context: context)
        var foreign = original
        foreign[0] = outsider.objectID
        XCTAssertThrowsError(try WorkoutOrganization.reorder(foreign, in: workout))
        XCTAssertEqual(order, original)
    }

    func testFailedSaveRestoresOrderAndGroupsButKeepsPendingTitle() throws {
        enum SaveFailure: Error { case expected }
        try context.save()
        let original = order
        workout.title = "Pending title"
        let originalGroups = groups
        var saveAttempts = 0
        XCTAssertThrowsError(try context.persistMutation(save: { saveAttempts += 1; throw SaveFailure.expected }) {
            try WorkoutOrganization.setSuperset(in: self.workout, source: self.exercises[0], partnerIDs: [self.exercises[1].objectID])
            try WorkoutOrganization.reorder(Array(original.reversed()), in: self.workout)
        })
        XCTAssertEqual(saveAttempts, 1)
        XCTAssertEqual(order, original)
        XCTAssertEqual(groups, originalGroups)
        XCTAssertEqual(workout.title, "Pending title")
        XCTAssertTrue(context.hasChanges)
    }

    func testInactiveWorkoutIsNeverEdited() throws {
        workout.isCurrentWorkout = false
        let original = order
        XCTAssertThrowsError(try WorkoutOrganization.reorder(Array(original.reversed()), in: workout))
        XCTAssertThrowsError(try WorkoutOrganization.setSuperset(in: workout, source: exercises[0], partnerIDs: [exercises[1].objectID]))
        XCTAssertEqual(order, original)
        XCTAssertTrue(groups.allSatisfy { $0 == nil })
    }
}


final class LoggerArrangeLayoutTests: XCTestCase {
    private func layout(count: Int) -> LoggerArrangeLayout {
        LoggerArrangeLayout(count: count, rowHeight: 64, top: 200, bottom: 700)
    }

    func testRowsGatherAroundTheHeldOneInsideTheSpace() {
        let short = layout(count: 5) // 352 pt high
        XCTAssertFalse(short.overflows)
        XCTAssertEqual(short.origin(keeping: 2, at: 400), 256)
        XCTAssertEqual(short.origin(keeping: 4, at: 250), 200, "Never above the space")
        XCTAssertEqual(short.origin(keeping: 0, at: 650), 348, "Never below it")
    }

    func testALongListScrollsFromItsFirstRowToItsLast() {
        let long = layout(count: 10) // 712 pt high
        XCTAssertTrue(long.overflows)
        XCTAssertEqual(long.clampedOrigin(300), 200)
        XCTAssertEqual(long.clampedOrigin(-300), -12)
        XCTAssertEqual(long.place(of: 9, origin: -12) + long.rowHeight, 700)
    }

    func testARowTakesAnotherPlaceOnlyPastTheMiddle() {
        let rows = layout(count: 5)
        XCTAssertEqual(rows.index(from: 2, rowTop: 344 + 36, origin: 200), 2, "Halfway doesn't flip back and forth")
        XCTAssertEqual(rows.index(from: 2, rowTop: 344 + 44, origin: 200), 3)
        XCTAssertEqual(rows.index(from: 3, rowTop: 344 + 36, origin: 200), 3)
        XCTAssertEqual(rows.index(from: 2, rowTop: -500, origin: 200), 0)
        XCTAssertEqual(rows.index(from: 2, rowTop: 5000, origin: 200), 4)
    }

    func testATouchFindsItsRowButNotTheGapsOrTheEdges() {
        let rows = layout(count: 5)
        XCTAssertEqual(rows.index(at: 230, origin: 200), 0)
        XCTAssertNil(rows.index(at: 268, origin: 200))
        XCTAssertEqual(rows.index(at: 272, origin: 200), 1)
        XCTAssertNil(rows.index(at: 560, origin: 200))
        XCTAssertNil(rows.index(at: 190, origin: 160), "Scrolled out of the space")
        XCTAssertNil(LoggerArrangeLayout().index(at: 0, origin: 0))
    }
}

/// What a finger does to the rows, without the views: only their motion is missing.
@MainActor
final class LoggerArrangementTests: XCTestCase {
    private var container: NSPersistentContainer!
    private var ids: [NSManagedObjectID] = []
    private var saved: [[NSManagedObjectID]] = []
    private var shown: [NSManagedObjectID] = []

    override func setUp() async throws {
        container = makeTestContainer()
        ids = try (0..<4).map { _ in
            let exercise = WorkoutExercise.create(context: container.viewContext)
            try container.viewContext.obtainPermanentIDs(for: [exercise])
            return exercise.objectID
        }
        saved = []
        shown = []
    }

    /// Four rows, 72 pt apart, from y 108.
    private func openRows() -> LoggerArrangement {
        let arrangement = LoggerArrangement()
        arrangement.host = .init(
            viewport: { CGRect(x: 0, y: 100, width: 400, height: 700) }, order: { self.ids }, canBegin: { true }, willBegin: {},
            save: { self.saved.append($0); self.ids = $0; return true }, showInList: { self.shown.append($0) }
        )
        arrangement.begin()
        arrangement.gather()
        return arrangement
    }

    private func settle(until done: () -> Bool) async throws {
        for _ in 0..<150 where !done() { try await Task.sleep(for: .milliseconds(20)) }
    }

    func testLettingGoSavesTheOrderAndLeaves() async throws {
        let arrangement = openRows()
        let first = ids[0]
        XCTAssertTrue(arrangement.showsDone)
        let y = arrangement.top(of: first) + 30
        arrangement.lift(first, at: CGPoint(x: 200, y: y))
        XCTAssertFalse(arrangement.showsDone, "Letting go is the way back while an exercise is dragged")
        arrangement.drag(to: CGPoint(x: 200, y: y + 150))
        XCTAssertEqual(arrangement.order.firstIndex(of: first), 2)
        arrangement.drop()
        try await settle { !arrangement.isActive }
        XCTAssertFalse(arrangement.isActive)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.last?.firstIndex(of: first), 2)
        XCTAssertEqual(shown, [first])
    }

    func testAHoldWithoutAMoveKeepsTheRowsAndDone() async throws {
        let arrangement = openRows()
        arrangement.lift(ids[1], at: CGPoint(x: 200, y: arrangement.top(of: ids[1]) + 30))
        arrangement.drop()
        try await settle { arrangement.showsDone }
        XCTAssertTrue(arrangement.showsDone)
        XCTAssertTrue(arrangement.isActive)
        XCTAssertTrue(saved.isEmpty)
    }

    func testAnInterruptedDragPutsTheExerciseBack() async throws {
        let arrangement = openRows()
        let before = ids
        let y = arrangement.top(of: ids[0]) + 30
        arrangement.lift(ids[0], at: CGPoint(x: 200, y: y))
        arrangement.drag(to: CGPoint(x: 200, y: y + 150))
        arrangement.drop(cancelled: true)
        try await settle { arrangement.showsDone }
        XCTAssertEqual(arrangement.order, before)
        XCTAssertTrue(arrangement.isActive)
        XCTAssertTrue(saved.isEmpty)
    }
}

final class SavedWorkoutTrackingTransferTests: XCTestCase {
    // These cover app-side transfer helpers, so use the app module's copy of the shared types.
    private typealias SetTrackingType = liteweight.SetTrackingType
    private typealias SetTrackingPreferences = liteweight.SetTrackingPreferences
    private enum SaveFailure: Error { case failed }
    private var container: NSPersistentContainer!
    private var defaults: UserDefaults!
    private var suite: String!
    private var context: NSManagedObjectContext { container.viewContext }

    override func setUpWithError() throws {
        container = makeTestContainer()
        suite = "SavedWorkoutTrackingTransferTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        defaults = nil
        container = nil
        super.tearDown()
    }

    private func routine() throws -> (TrainingPlan, PlanExercise, PlanSet) {
        let routine = TrainingPlan.create(context: context)
        let exercise = PlanExercise.create(context: context)
        exercise.exerciseUuid = UUID()
        exercise.plan = routine
        let set = PlanSet.create(context: context)
        set.planExercise = exercise
        set.weightValue = 40
        SetTrackingPreferences.setOverride(.weightDistance, for: try XCTUnwrap(exercise.exerciseUuid), defaults: defaults)
        SetTrackingPreferences.setRoutineDistance(25, for: try XCTUnwrap(set.uuid), defaults: defaults)
        try context.save()
        return (routine, exercise, set)
    }

    func testDuplicateStagesFreshDistanceTargetsAndSupportsCancelFailureAndRetry() throws {
        let (source, exercise, sourceSet) = try routine()
        let original = SetTrackingPreferences.load(defaults: defaults)
        let route = WorkoutPlanEditorRoute(kind: .duplicate(planID: source.objectID))
        let cancelled = try WorkoutPlanEditorSession(parentContext: context, route: route, trackingDefaults: defaults)
        let cancelledExercise = try XCTUnwrap(cancelled.routine.planExercises?.firstObject as? PlanExercise)
        let cancelledSet = try XCTUnwrap(cancelledExercise.planSets?.firstObject as? PlanSet)
        XCTAssertNotEqual(cancelledSet.uuid, sourceSet.uuid)
        XCTAssertEqual(cancelled.trackingDraft.distance(for: cancelledSet.uuid), 25)
        XCTAssertEqual(cancelled.trackingDraft.override(for: exercise.exerciseUuid), .weightDistance)
        XCTAssertEqual(SetTrackingPreferences.load(defaults: defaults), original)
        cancelled.cancel()
        XCTAssertEqual(SetTrackingPreferences.load(defaults: defaults), original)

        let session = try WorkoutPlanEditorSession(parentContext: context, route: route, trackingDefaults: defaults)
        let copiedExercise = try XCTUnwrap(session.routine.planExercises?.firstObject as? PlanExercise)
        let copiedSet = try XCTUnwrap(copiedExercise.planSets?.firstObject as? PlanSet)
        let copiedID = try XCTUnwrap(copiedSet.uuid)
        session.trackingDraft.setDistance(50, for: copiedID)
        XCTAssertThrowsError(try session.commit(save: { throw SaveFailure.failed }))
        XCTAssertEqual(SetTrackingPreferences.load(defaults: defaults), original)
        XCTAssertEqual(session.trackingDraft.distance(for: copiedID), 50)
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 1)
        try session.commit()
        XCTAssertEqual(SetTrackingPreferences.routineDistance(for: copiedID, defaults: defaults), 50)
        XCTAssertEqual(SetTrackingPreferences.routineDistance(for: sourceSet.uuid, defaults: defaults), 25)
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 2)
    }

    func testSaveAsWorkoutStagesInferredTypesAndDistanceForCurrentAndFinishedSessions() throws {
        for current in [true, false] {
            let source = Workout.create(context: context)
            source.isCurrentWorkout = current
            source.start = Date(timeIntervalSince1970: 1_000)
            source.end = current ? nil : Date(timeIntervalSince1970: 2_000)
            let exercise = WorkoutExercise.create(context: context)
            exercise.exerciseUuid = UUID()
            exercise.workout = source
            let set = WorkoutSet.create(context: context)
            set.workoutExercise = exercise
            set.weightValue = 40
            set.distanceValue = 25
            set.isCompleted = !current
            try context.save()
            let original = SetTrackingPreferences.load(defaults: defaults)
            let route = WorkoutPlanEditorRoute(kind: .createFromWorkout(workoutID: source.objectID))
            let session = try WorkoutPlanEditorSession(parentContext: context, route: route, trackingDefaults: defaults)
            let targetExercise = try XCTUnwrap(session.routine.planExercises?.firstObject as? PlanExercise)
            let targetSet = try XCTUnwrap(targetExercise.planSets?.firstObject as? PlanSet)
            XCTAssertEqual(session.trackingDraft.override(for: exercise.exerciseUuid), .weightDistance)
            XCTAssertEqual(session.trackingDraft.distance(for: targetSet.uuid), 25)
            XCTAssertEqual(SetTrackingPreferences.load(defaults: defaults), original)
            XCTAssertThrowsError(try session.commit(save: { throw SaveFailure.failed }))
            XCTAssertEqual(SetTrackingPreferences.load(defaults: defaults), original)
            try session.commit()
            XCTAssertEqual(SetTrackingPreferences.override(for: exercise.exerciseUuid, defaults: defaults), .weightDistance)
            XCTAssertEqual(SetTrackingPreferences.routineDistance(for: targetSet.uuid, defaults: defaults), 25)
            XCTAssertEqual(source.isCurrentWorkout, current)
            XCTAssertEqual(set.isCompleted, !current)
            XCTAssertEqual(set.distanceValue, 25)
        }
    }

    func testEditorUsesStagedTypeChangesAndDropsDeletedDraftSetMetadata() throws {
        let (source, exercise, _) = try routine()
        let session = try WorkoutPlanEditorSession(parentContext: context,
            route: .init(kind: .duplicate(planID: source.objectID)), trackingDefaults: defaults)
        let copiedExercise = try XCTUnwrap(session.routine.planExercises?.firstObject as? PlanExercise)
        let copiedSet = try XCTUnwrap(copiedExercise.planSets?.firstObject as? PlanSet)
        let removedID = try XCTUnwrap(copiedSet.uuid)
        session.trackingDraft.setOverride(.duration, for: try XCTUnwrap(exercise.exerciseUuid))
        session.context.delete(copiedSet)
        session.context.processPendingChanges()
        try session.commit()
        XCTAssertEqual(SetTrackingPreferences.override(for: exercise.exerciseUuid, defaults: defaults), .duration)
        XCTAssertNil(SetTrackingPreferences.load(defaults: defaults).routineDistances[removedID.uuidString])
    }

    func testSingleWorkoutExportScopesMetadataAndImportRemapsItAfterDurableSave() throws {
        let (source, exercise, sourceSet) = try routine()
        let unrelatedID = UUID()
        SetTrackingPreferences.setOverride(.duration, for: unrelatedID, defaults: defaults)
        SetTrackingPreferences.setRoutineDistance(999, for: UUID(), defaults: defaults)
        let document = SavedWorkoutDocument(workout: source, defaults: defaults)
        XCTAssertEqual(document.trackingPreferences?.overrides.count, 1)
        XCTAssertEqual(document.trackingPreferences?.routineDistances.count, 1)
        let data = try JSONEncoder().encode(document)
        defaults.removeObject(forKey: SetTrackingPreferences.storageKey)
        XCTAssertThrowsError(try SavedWorkoutImporter.importData(data, into: context, trackingDefaults: defaults,
            save: { throw SaveFailure.failed }))
        XCTAssertTrue(SetTrackingPreferences.load(defaults: defaults).isEmpty)
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 1)

        for _ in 0..<2 {
            try SavedWorkoutImporter.importData(data, into: context, trackingDefaults: defaults)
        }
        let imported = try context.fetch(TrainingPlan.fetchRequest()).filter { $0 != source }
        let importedSets = imported.compactMap {
            ($0.planExercises?.firstObject as? PlanExercise)?.planSets?.firstObject as? PlanSet
        }
        XCTAssertEqual(importedSets.count, 2)
        XCTAssertEqual(Set(imported.compactMap(\.uuid)).count, 2)
        XCTAssertEqual(Set(importedSets.compactMap(\.uuid)).count, 2)
        for set in importedSets {
            XCTAssertNotEqual(set.uuid, sourceSet.uuid)
            XCTAssertEqual(SetTrackingPreferences.routineDistance(for: set.uuid, defaults: defaults), 25)
        }
        XCTAssertEqual(SetTrackingPreferences.override(for: exercise.exerciseUuid, defaults: defaults), .weightDistance)
        XCTAssertNil(SetTrackingPreferences.override(for: unrelatedID, defaults: defaults))
        XCTAssertEqual(SetTrackingPreferences.load(defaults: defaults).routineDistances.count, 2)
    }

    func testLegacyDocumentImportsWithoutMetadataAndUnrelatedMetadataIsRejected() throws {
        let (source, _, _) = try routine()
        let data = try JSONEncoder().encode(SavedWorkoutDocument(workout: source, defaults: defaults))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var metadata = try XCTUnwrap(object["trackingPreferences"] as? [String: Any])
        metadata["routineDistances"] = [UUID().uuidString: ["meters": 500, "updatedAt": 1]]
        object["trackingPreferences"] = metadata
        let original = SetTrackingPreferences.load(defaults: defaults)
        XCTAssertThrowsError(try SavedWorkoutImporter.importData(JSONSerialization.data(withJSONObject: object),
            into: context, trackingDefaults: defaults))
        XCTAssertEqual(SetTrackingPreferences.load(defaults: defaults), original)
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 1)
        object["version"] = 1
        object.removeValue(forKey: "trackingPreferences")
        try SavedWorkoutImporter.importData(JSONSerialization.data(withJSONObject: object),
            into: context, trackingDefaults: defaults)
        XCTAssertEqual(SetTrackingPreferences.load(defaults: defaults), original)
        XCTAssertEqual(try context.count(for: TrainingPlan.fetchRequest()), 2)
    }

    func testBlankRepeatStagesEveryTrackingTypeBeforeClearingValues() throws {
        let source = Workout.create(context: context)
        source.start = Date(timeIntervalSince1970: 1_000)
        source.end = Date(timeIntervalSince1970: 2_000)
        var ids: [UUID: SetTrackingType] = [:]
        for type in SetTrackingType.allCases {
            let exercise = WorkoutExercise.create(context: context)
            let id = UUID()
            ids[id] = type
            exercise.exerciseUuid = id
            exercise.workout = source
            let set = WorkoutSet.create(context: context)
            set.workoutExercise = exercise
            set.isCompleted = true
            set.weightValue = type.usesWeight ? 20 : 0
            set.repetitionsValue = type.usesReps ? 12 : 0
            set.durationValue = type.usesDuration ? 60 : nil
            set.distanceValue = type.usesDistance ? 500 : nil
            if type == .weightedBodyweight || type == .assistedBodyweight {
                SetTrackingPreferences.setOverride(type, for: id, defaults: defaults)
            }
        }
        try context.save()
        let original = SetTrackingPreferences.load(defaults: defaults)
        let draft = source.repeatTrackingDraft(defaults: defaults)
        let blank = try XCTUnwrap(source.copyForRepeat(blank: true))
        for exercise in blank.exercises {
            let id = try XCTUnwrap(exercise.exerciseUuid)
            XCTAssertEqual(draft.override(for: id), ids[id])
            for set in exercise.sets {
                XCTAssertNil(SetTrackingType.infer(from: set.trackingData))
            }
        }
        XCTAssertEqual(SetTrackingPreferences.load(defaults: defaults), original)
        // copyForRepeat creates a draft; the production start boundary assigns
        // these fields before persisting its unfinished sets.
        blank.start = Date(timeIntervalSince1970: 3_000)
        blank.isCurrentWorkout = true
        try context.save()
        draft.commit()
        for exercise in blank.exercises {
            let id = try XCTUnwrap(exercise.exerciseUuid)
            XCTAssertEqual(exercise.trackingType(catalogExercise: nil, defaults: defaults), ids[id])
        }
    }

    func testFailedRepeatStartDoesNotPublishInferredTypes() throws {
        let source = Workout.create(context: context)
        source.start = Date(timeIntervalSince1970: 1_000)
        source.end = Date(timeIntervalSince1970: 2_000)
        let exercise = WorkoutExercise.create(context: context)
        exercise.workout = source
        exercise.exerciseUuid = UUID()
        let set = WorkoutSet.create(context: context)
        set.workoutExercise = exercise
        set.durationValue = 90
        set.isCompleted = true
        try context.save()
        var saveCalled = false
        XCTAssertThrowsError(
            try Workout.startRepeating(source, blank: true, trackingDefaults: defaults, save: {
                saveCalled = true
                throw SaveFailure.failed
            })
        ) { error in
            XCTAssertTrue(error is SaveFailure)
        }
        XCTAssertTrue(saveCalled)
        XCTAssertTrue(SetTrackingPreferences.load(defaults: defaults).isEmpty)
        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 1)
        XCTAssertFalse(source.isCurrentWorkout)
    }

    func testTypingASetIsNoReasonToReadTheHistoryAgain() throws {
        let name = "TrackingTypeChangeTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        var changes = 0
        let observation = TrainingHistoryStore.trackingTypeChanges(in: defaults).sink { changes += 1 }
        defer { observation.cancel() }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        settle()

        SetTrackingPreferences.beginLoggerSession(workoutID: UUID(), startedAt: Date(), defaults: defaults)
        SetTrackingPreferences.setLoggerFields([.weight], for: UUID(), defaults: defaults)
        settle()
        XCTAssertEqual(changes, 0)

        let exercise = UUID()
        SetTrackingPreferences.setOverride(.duration, for: exercise, defaults: defaults)
        settle()
        XCTAssertEqual(changes, 1)
        SetTrackingPreferences.setOverride(.weightReps, for: exercise, defaults: defaults)
        settle()
        XCTAssertEqual(changes, 2)
    }

    /// Home and History stay open behind the logger, which writes settings with every set.
    func testStoredSettingReportsOnlyItsOwnChanges() throws {
        let name = "StoredSettingTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(12, forKey: "home.goal")
        let goal = StoredSettingStorage(key: "home.goal", fallback: 0, defaults: defaults)
        let cards = StoredSettingStorage<String?>(key: "home.cards", fallback: nil, defaults: defaults)
        var goals: [Int] = [], stored: [String?] = []
        let observations = [goal.$value.dropFirst().sink { goals.append($0) }, cards.$value.dropFirst().sink { stored.append($0) }]
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(goal.value, 12)
        XCTAssertNil(cards.value)

        defaults.set(true, forKey: "another.setting")
        settle()
        XCTAssertEqual(goals, [])
        XCTAssertEqual(stored, [])

        defaults.set(20, forKey: "home.goal")
        settle()
        cards.write("a,b")
        settle()
        XCTAssertEqual(goals, [20])
        XCTAssertEqual(stored, ["a,b"])
        XCTAssertEqual(defaults.string(forKey: "home.cards"), "a,b")

        cards.write(nil)
        settle()
        XCTAssertNil(defaults.object(forKey: "home.cards"))
        XCTAssertEqual(stored, ["a,b", nil])
        observations.forEach { $0.cancel() }
    }

    /// Logging sets must not make Home and History read everything again; finishing, editing and deleting must.
    @MainActor
    func testOnlyFinishedWorkoutsChangeTheHistory() throws {
        let context = makeTestContainer().viewContext
        var answers: [Bool] = []
        let observer = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextDidSave, object: context, queue: nil
        ) { answers.append(TrainingHistoryStore.changesHistory($0.userInfo ?? [:])) }
        defer { NotificationCenter.default.removeObserver(observer) }

        let workout = Workout.create(context: context)
        workout.start = Date()
        workout.isCurrentWorkout = true
        let entry = WorkoutExercise.create(context: context)
        entry.exerciseUuid = UUID()
        entry.workout = workout
        let set = WorkoutSet.create(context: context)
        set.workoutExercise = entry
        try context.save()
        set.isCompleted = true
        try context.save()
        XCTAssertEqual(answers, [false, false], "A workout in progress is not part of the history.")

        workout.end = Date()
        workout.isCurrentWorkout = false
        try context.save()
        set.repetitionsValue = 8
        try context.save()
        context.delete(workout)
        try context.save()
        XCTAssertEqual(answers, [false, false, true, true, true])
    }

    func testUnfinishedZeroLoadLiftingRowsDoNotInferRepsOnly() {
        let exercise = WorkoutExercise.create(context: context)
        exercise.exerciseUuid = UUID()
        let set = WorkoutSet.create(context: context)
        set.workoutExercise = exercise
        set.repetitionsValue = 5
        set.weightValue = 0
        XCTAssertEqual(exercise.trackingType(catalogExercise: nil, defaults: defaults), .weightReps)
        set.isCompleted = true
        XCTAssertEqual(exercise.trackingType(catalogExercise: nil, defaults: defaults), .bodyweightReps)

        // The rest of a workout in progress keeps its weight column after one set without a weight.
        let workout = Workout.create(context: context)
        workout.isCurrentWorkout = true
        exercise.workout = workout
        XCTAssertEqual(exercise.trackingType(catalogExercise: nil, defaults: defaults), .weightReps)
    }
}

final class WorkoutSetPersonalRecordTests: XCTestCase {
    private typealias Tracking = WorkoutDataKit.SetTrackingType
    private typealias Values = WorkoutDataKit.SetTrackingType.SetData
    private var container: NSPersistentContainer!
    private var originalPreferences: Data?
    private var context: NSManagedObjectContext { container.viewContext }
    private let date = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() {
        super.setUp()
        container = makeTestContainer()
        originalPreferences = UserDefaults.standard.data(forKey: WorkoutDataKit.SetTrackingPreferences.storageKey)
    }

    override func tearDown() {
        UserDefaults.standard.set(originalPreferences, forKey: WorkoutDataKit.SetTrackingPreferences.storageKey)
        context.reset()
        container = nil
        super.tearDown()
    }

    private func exercise(_ id: UUID, at offset: TimeInterval, current: Bool = false) -> WorkoutExercise {
        let workout = Workout.create(context: context)
        workout.start = date.addingTimeInterval(offset)
        workout.end = date.addingTimeInterval(offset + 600)
        workout.isCurrentWorkout = current
        let exercise = WorkoutExercise.create(context: context)
        exercise.exerciseUuid = id
        exercise.workout = workout
        return exercise
    }

    @discardableResult
    private func set(_ values: Values, in exercise: WorkoutExercise, completed: Bool = true) -> WorkoutSet {
        let set = WorkoutSet.create(context: context)
        // Timed/distance records must work with absent legacy weight/reps fields.
        set.weight = values.weight > 0 ? NSNumber(value: values.weight) : nil
        set.repetitions = values.reps > 0 ? NSNumber(value: values.reps) : nil
        set.durationValue = values.duration
        set.distanceValue = values.distance
        set.isCompleted = completed
        let sets = exercise.workoutSets?.mutableCopy() as? NSMutableOrderedSet ?? NSMutableOrderedSet()
        sets.add(set)
        exercise.workoutSets = sets
        return set
    }

    private func prefer(_ type: Tracking, for id: UUID) {
        WorkoutDataKit.SetTrackingPreferences.setOverride(type, for: id)
    }

    private func assertHistoryAgrees(catalog: [UUID: Exercise] = [:],
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        let workouts = try context.fetch(Workout.fetchRequest()).filter { !$0.isCurrentWorkout }
        let completedSets = workouts.flatMap { $0.exercises }
            .flatMap { $0.sets }.filter(\.isCompleted)
        let expected = Set(completedSets.filter { $0.isPersonalRecord == true }.map(\.objectID))
        let snapshot = TrainingHistorySnapshot.build(from: Array(workouts.reversed()), catalog: catalog)
        XCTAssertEqual(snapshot.recordSetIDs, expected, file: file, line: line)
    }

    private var progressions: [(Tracking, Values, Values, Values)] {
        [
            (.weightReps, .init(weight: 40, reps: 8), .init(weight: 35, reps: 7), .init(weight: 45, reps: 8)),
            (.bodyweightReps, .init(reps: 8), .init(reps: 7), .init(reps: 9)),
            (.weightedBodyweight, .init(weight: 20, reps: 8), .init(weight: 15, reps: 7), .init(weight: 25, reps: 8)),
            (.assistedBodyweight, .init(weight: 30, reps: 8), .init(weight: 35, reps: 7), .init(weight: 25, reps: 8)),
            (.duration, .init(duration: 60), .init(duration: 50), .init(duration: 70)),
            (.weightDuration, .init(weight: 20, duration: 60), .init(weight: 15, duration: 50), .init(weight: 25, duration: 60)),
            (.distanceDuration, .init(duration: 300, distance: 1_000), .init(duration: 250, distance: 900), .init(duration: 350, distance: 1_100)),
            (.weightDistance, .init(weight: 20, distance: 30), .init(weight: 15, distance: 25), .init(weight: 25, distance: 30))
        ]
    }

    private func checkProgressions(useOverrides: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        for (type, baseline, worse, improved) in progressions {
            if !useOverrides, type == .weightedBodyweight || type == .assistedBodyweight { continue }
            let id = UUID()
            if useOverrides { prefer(type, for: id) }
            set(baseline, in: exercise(id, at: 0))
            try context.save()
            let current = exercise(id, at: 3_600, current: true)
            let tie = set(baseline, in: current)
            let regression = set(worse, in: current)
            let record = set(improved, in: current)
            let duplicate = set(improved, in: current)
            XCTAssertEqual(tie.isPersonalRecord, false, type.rawValue, file: file, line: line)
            XCTAssertEqual(regression.isPersonalRecord, false, type.rawValue, file: file, line: line)
            XCTAssertEqual(record.isPersonalRecord, true, type.rawValue, file: file, line: line)
            XCTAssertEqual(duplicate.isPersonalRecord, false, type.rawValue, file: file, line: line)
            current.workout?.isCurrentWorkout = false
            try assertHistoryAgrees(file: file, line: line)
            try context.save()
            // Exercise the persisted-store path as well as pending inserts.
            XCTAssertEqual(record.isPersonalRecord, true, type.rawValue, file: file, line: line)
            XCTAssertEqual(duplicate.isPersonalRecord, false, type.rawValue, file: file, line: line)
            try assertHistoryAgrees(file: file, line: line)
        }
    }

    func testAllTrackingTypesCompareTheirOwnMeasurements() throws {
        try checkProgressions(useOverrides: true)
    }

    func testRecordedDimensionsAreInferredWithoutAnOverride() throws {
        try checkProgressions(useOverrides: false)
    }

    func testPredicatesAlsoWorkInSQLite() throws {
        context.reset()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("PersonalRecords.sqlite")
        container = NSPersistentContainer(name: "PersonalRecords", managedObjectModel: WorkoutStore.model)
        defer {
            context.reset()
            try? container.persistentStoreCoordinator.destroyPersistentStore(at: url, ofType: NSSQLiteStoreType, options: nil)
            try? FileManager.default.removeItem(at: directory)
        }
        _ = try container.persistentStoreCoordinator.addPersistentStore(ofType: NSSQLiteStoreType,
            configurationName: nil, at: url, options: nil)
        try checkProgressions(useOverrides: true)
        try checkProgressions(useOverrides: false)
        try checkOnlyCompletedPriorSetsOfTheSameExerciseCountAsHistory()
    }

    func testFirstWorkoutInEachDimensionOnlyEstablishesABaseline() throws {
        for (type, baseline, _, improved) in progressions {
            let id = UUID()
            prefer(type, for: id)
            let first = exercise(id, at: 0, current: true)
            XCTAssertEqual(set(baseline, in: first).isPersonalRecord, false, type.rawValue)
            XCTAssertEqual(set(improved, in: first).isPersonalRecord, false, type.rawValue)
            first.workout?.isCurrentWorkout = false
            try assertHistoryAgrees()
        }
    }

    func testLoadPairsPreserveTheLegacyParetoComparison() throws {
        let cases: [(Tracking, Values, Values, Values)] = [
            (.weightReps, .init(weight: 40, reps: 8), .init(weight: 45, reps: 6), .init(weight: 35, reps: 10)),
            (.weightedBodyweight, .init(weight: 40, reps: 8), .init(weight: 45, reps: 6), .init(weight: 35, reps: 10)),
            (.weightDuration, .init(weight: 40, duration: 60), .init(weight: 45, duration: 50), .init(weight: 35, duration: 70)),
            (.weightDistance, .init(weight: 40, distance: 30), .init(weight: 45, distance: 25), .init(weight: 35, distance: 35))
        ]
        for (type, baseline, heavier, more) in cases {
            let id = UUID()
            prefer(type, for: id)
            set(baseline, in: exercise(id, at: 0))
            try context.save()
            let current = exercise(id, at: 3_600, current: true)
            XCTAssertEqual(set(heavier, in: current).isPersonalRecord, true, type.rawValue)
            XCTAssertEqual(set(more, in: current).isPersonalRecord, true, type.rawValue)
            XCTAssertEqual(set(heavier, in: current).isPersonalRecord, false, type.rawValue)
            current.workout?.isCurrentWorkout = false
            try assertHistoryAgrees()
            let later = exercise(id, at: 7_200)
            XCTAssertEqual(set(heavier, in: later).isPersonalRecord, false, type.rawValue)
            XCTAssertEqual(set(more, in: later).isPersonalRecord, false, type.rawValue)
            XCTAssertEqual(set(baseline, in: later).isPersonalRecord, false, type.rawValue)
            try assertHistoryAgrees()
        }
    }

    func testWarmUpsAreNeverRecords() throws {
        let id = UUID()
        set(.init(weight: 100, reps: 5), in: exercise(id, at: 0))
        try context.save()
        let current = exercise(id, at: 3_600, current: true)
        let warmUp = set(.init(weight: 60, reps: 12), in: current)
        warmUp.tagValue = .warmUp
        XCTAssertEqual(warmUp.isPersonalRecord, false)
        XCTAssertEqual(set(.init(weight: 105, reps: 5), in: current).isPersonalRecord, true)
        current.workout?.isCurrentWorkout = false
        try assertHistoryAgrees()
    }

    func testAssistanceReversesLoadAndAllowsZeroAssistance() throws {
        let id = UUID()
        prefer(.assistedBodyweight, for: id)
        set(.init(weight: 30, reps: 8), in: exercise(id, at: 0))
        try context.save()
        let current = exercise(id, at: 3_600, current: true)
        XCTAssertEqual(set(.init(weight: 40, reps: 8), in: current).isPersonalRecord, false)
        XCTAssertEqual(set(.init(weight: 20, reps: 8), in: current).isPersonalRecord, true)
        XCTAssertEqual(set(.init(weight: 30, reps: 9), in: current).isPersonalRecord, true)
        XCTAssertEqual(set(.init(weight: 30, reps: 7), in: current).isPersonalRecord, false)
        let unassisted = set(.init(reps: 8), in: current)
        unassisted.weightValue = 0
        XCTAssertEqual(unassisted.isPersonalRecord, true)
        let duplicate = set(.init(reps: 8), in: current)
        duplicate.weightValue = 0
        XCTAssertEqual(duplicate.isPersonalRecord, false)
        current.workout?.isCurrentWorkout = false
        try assertHistoryAgrees()
    }

    func testOverrideChangesAreReadWithoutStaleCachedResults() throws {
        let id = UUID()
        set(.init(weight: 30, reps: 8), in: exercise(id, at: 0))
        try context.save()
        let candidate = set(.init(weight: 20, reps: 8), in: exercise(id, at: 3_600, current: true))
        prefer(.weightedBodyweight, for: id)
        XCTAssertEqual(candidate.isPersonalRecord, false)
        prefer(.assistedBodyweight, for: id)
        XCTAssertEqual(candidate.isPersonalRecord, true)
        prefer(.weightedBodyweight, for: id)
        XCTAssertEqual(candidate.isPersonalRecord, false)
    }

    func testDifferentDimensionsNeverEstablishOrSuppressARecord() throws {
        let id = UUID()
        set(.init(weight: 100, reps: 100), in: exercise(id, at: 0))
        try context.save()
        let current = exercise(id, at: 7_200, current: true)
        set(.init(weight: 200, reps: 200), in: current)
        let timed = set(.init(duration: 90), in: current)
        XCTAssertEqual(timed.isPersonalRecord, false) // No prior duration baseline.
        set(.init(duration: 60), in: exercise(id, at: 3_600))
        try context.save()
        XCTAssertEqual(timed.isPersonalRecord, true)
        // A later preference must still resolve recorded reps and seconds separately.
        prefer(.assistedBodyweight, for: id)
        XCTAssertEqual(timed.isPersonalRecord, true)
    }

    func testDistanceTiesDoNotWinThroughFasterPace() throws {
        let id = UUID()
        set(.init(duration: 300, distance: 1_000), in: exercise(id, at: 0))
        try context.save()
        let current = exercise(id, at: 3_600, current: true)
        XCTAssertEqual(set(.init(duration: 240, distance: 1_000), in: current).isPersonalRecord, false)
        XCTAssertEqual(set(.init(distance: 1_100), in: current).isPersonalRecord, true)
        current.workout?.isCurrentWorkout = false
        try assertHistoryAgrees()
    }

    func testCompatibleOverridesStillSeparateRecordedDimensions() throws {
        let id = UUID()
        prefer(.bodyweightReps, for: id)
        set(.init(reps: 8), in: exercise(id, at: 0))
        try context.save()
        let loaded = set(.init(weight: 20, reps: 8), in: exercise(id, at: 7_200, current: true))
        XCTAssertEqual(loaded.isPersonalRecord, false) // Added load resolves to weighted bodyweight.
        set(.init(weight: 10, reps: 8), in: exercise(id, at: 3_600))
        try context.save()
        XCTAssertEqual(loaded.isPersonalRecord, true)
        loaded.workoutExercise?.workout?.isCurrentWorkout = false

        let distanceID = UUID()
        prefer(.distanceDuration, for: distanceID)
        set(.init(duration: 3_600), in: exercise(distanceID, at: 0))
        try context.save()
        let current = exercise(distanceID, at: 7_200, current: true)
        set(.init(duration: 7_200), in: current)
        let distance = set(.init(distance: 1_000), in: current)
        XCTAssertEqual(distance.isPersonalRecord, false) // Time alone is not a distance baseline.
        set(.init(distance: 500), in: exercise(distanceID, at: 3_600))
        try context.save()
        XCTAssertEqual(distance.isPersonalRecord, true)
    }

    func testExplicitZeroLoadRemainsValidForWeightedOverrides() throws {
        let types: [Tracking] = [.weightedBodyweight, .assistedBodyweight, .weightDuration]
        for type in types {
            let id = UUID()
            prefer(type, for: id)
            let values: Values = type == .weightDuration ? .init(duration: 60) : .init(reps: 8)
            let baseline = set(values, in: exercise(id, at: 0))
            baseline.weightValue = 0
            try context.save()
            let current = exercise(id, at: 3_600, current: true)
            let tie = set(values, in: current)
            tie.weightValue = 0
            XCTAssertEqual(tie.isPersonalRecord, false, type.rawValue)
            let more: Values = type == .weightDuration ? .init(duration: 70) : .init(reps: 9)
            let record = set(more, in: current)
            record.weightValue = 0
            XCTAssertEqual(record.isPersonalRecord, true, type.rawValue)
            current.workout?.isCurrentWorkout = false
            try assertHistoryAgrees()
        }
    }

    func testOnlyCompletedPriorSetsOfTheSameExerciseCountAsHistory() throws {
        try checkOnlyCompletedPriorSetsOfTheSameExerciseCountAsHistory()
    }

    private func checkOnlyCompletedPriorSetsOfTheSameExerciseCountAsHistory() throws {
        let id = UUID()
        set(.init(reps: 100), in: exercise(UUID(), at: 0))
        let earlier = set(.init(reps: 100), in: exercise(id, at: 0))
        let peer = set(.init(reps: 100), in: exercise(id, at: 3_600))
        set(.init(reps: 100), in: exercise(id, at: 7_200))
        try context.save()
        earlier.isCompleted = false
        let candidate = set(.init(reps: 10), in: exercise(id, at: 3_600, current: true))
        XCTAssertEqual(candidate.isPersonalRecord, false) // No completed prior baseline.
        earlier.isCompleted = true
        earlier.repetitionsValue = 8
        XCTAssertEqual(candidate.isPersonalRecord, true) // Peer/future/other UUID are ignored.
        let peerWorkout = try XCTUnwrap(peer.workoutExercise?.workout)
        peerWorkout.start = date.addingTimeInterval(1_800)
        XCTAssertEqual(candidate.isPersonalRecord, false)
        peerWorkout.start = date.addingTimeInterval(3_600)
        XCTAssertEqual(candidate.isPersonalRecord, true) // Moving it back removes the suppressor.
        let earlierWorkout = try XCTUnwrap(earlier.workoutExercise?.workout)
        earlierWorkout.end = date.addingTimeInterval(4_200)
        earlierWorkout.start = date.addingTimeInterval(3_600)
        XCTAssertEqual(candidate.isPersonalRecord, false) // The edited date also removes the baseline.
        earlierWorkout.start = date
        earlierWorkout.end = date.addingTimeInterval(600)
        XCTAssertEqual(candidate.isPersonalRecord, true)
        peerWorkout.start = date.addingTimeInterval(1_800)
        XCTAssertEqual(candidate.isPersonalRecord, false)
        try context.save()
        XCTAssertEqual(candidate.isPersonalRecord, false)
    }

    func testEarlierUnfinishedRowsStillSuppressAndLaterRowsDoNot() throws {
        let id = UUID()
        set(.init(duration: 60), in: exercise(id, at: 0))
        try context.save()
        let current = exercise(id, at: 3_600, current: true)
        let earlier = set(.init(duration: 120), in: current, completed: false)
        let candidate = set(.init(duration: 90), in: current)
        XCTAssertEqual(candidate.isPersonalRecord, false)
        current.workoutSets = NSOrderedSet(array: [candidate, earlier])
        XCTAssertEqual(candidate.isPersonalRecord, true)
        earlier.durationValue = 80
        current.workoutSets = NSOrderedSet(array: [earlier, candidate])
        XCTAssertEqual(candidate.isPersonalRecord, true)
    }

    func testHistoryPreservesEarlierRowSuppressionForEveryDimension() throws {
        for (type, baseline, _, improved) in progressions {
            let id = UUID()
            prefer(type, for: id)
            set(baseline, in: exercise(id, at: 0))
            try context.save()
            let current = exercise(id, at: 3_600)
            let earlier = set(improved, in: current, completed: false)
            let candidate = set(improved, in: current)
            XCTAssertEqual(candidate.isPersonalRecord, false, type.rawValue)
            try assertHistoryAgrees()
            current.workoutSets = NSOrderedSet(array: [candidate, earlier])
            XCTAssertEqual(candidate.isPersonalRecord, true, type.rawValue)
            try assertHistoryAgrees()
            // Completed rows, rather than unfinished suppressors, enter history.
            set(baseline, in: exercise(id, at: 7_200))
            try assertHistoryAgrees()
            // The snapshot above tolerates an unfinished row in memory, but
            // finishing must remove it before the historical graph can save.
            current.workout?.removeUncompletedSets()
            try context.save()
            try assertHistoryAgrees()
        }
    }

    func testHistoryIgnoresInvalidBaselinesAndRequiresStoredLoad() throws {
        for type in [Tracking.assistedBodyweight, .weightDuration, .weightDistance] {
            let id = UUID()
            prefer(type, for: id)
            let baseline: Values
            let improved: Values
            switch type {
            case .assistedBodyweight:
                baseline = .init(weight: 30, reps: 8)
                improved = .init(weight: 20, reps: 8)
            case .weightDuration:
                baseline = .init(weight: 20, duration: 60)
                improved = .init(weight: 25, duration: 60)
            default:
                baseline = .init(weight: 20, distance: 30)
                improved = .init(weight: 25, distance: 30)
            }
            let prior = set(baseline, in: exercise(id, at: 0))
            prior.weight = nil
            let current = exercise(id, at: 3_600)
            let candidate = set(improved, in: current)
            XCTAssertEqual(candidate.isPersonalRecord, false, type.rawValue)
            try assertHistoryAgrees()
            prior.weightValue = baseline.weight
            XCTAssertEqual(candidate.isPersonalRecord, true, type.rawValue)
            try assertHistoryAgrees()
            candidate.weight = nil
            XCTAssertNotEqual(candidate.isPersonalRecord, true, type.rawValue)
            try assertHistoryAgrees()
            candidate.weightValue = -1
            XCTAssertNotEqual(candidate.isPersonalRecord, true, type.rawValue)
            try assertHistoryAgrees()
            candidate.weightValue = .infinity
            XCTAssertNotEqual(candidate.isPersonalRecord, true, type.rawValue)
            try assertHistoryAgrees()
            candidate.weightValue = improved.weight
            try context.save()
            try assertHistoryAgrees()
        }
    }

    func testHistoryUsesTheSamePreferenceAsBadgesRatherThanCatalogMetadata() throws {
        let id = UUID()
        let catalogExercise = Exercise(uuid: id, catalogNumber: 10_000, title: "Assisted Pull-up",
            alias: [], description: nil, primaryMuscle: [], secondaryMuscle: [], equipment: ["machine"],
            steps: [], tips: [], references: [], pdfPaths: [])
        set(.init(weight: 30, reps: 8), in: exercise(id, at: 0))
        let candidate = set(.init(weight: 20, reps: 8), in: exercise(id, at: 3_600))
        try context.save()
        XCTAssertEqual(candidate.isPersonalRecord, false)
        try assertHistoryAgrees(catalog: [id: catalogExercise])
        prefer(.assistedBodyweight, for: id)
        XCTAssertEqual(candidate.isPersonalRecord, true)
        try assertHistoryAgrees(catalog: [id: catalogExercise])
        prefer(.weightedBodyweight, for: id)
        XCTAssertEqual(candidate.isPersonalRecord, false)
        try assertHistoryAgrees(catalog: [id: catalogExercise])
    }

    func testHistoryKeepsPeerWorkoutsAndDimensionsSeparate() throws {
        let id = UUID()
        let baseline = exercise(id, at: 0)
        set(.init(duration: 60), in: baseline)
        let peer = exercise(id, at: 3_600)
        set(.init(duration: 120), in: peer)
        let current = exercise(id, at: 3_600)
        set(.init(weight: 100, reps: 100), in: current)
        let candidate = set(.init(duration: 90), in: current)
        let distance = set(.init(distance: 1_000), in: current)
        try context.save()
        XCTAssertEqual(candidate.isPersonalRecord, true)
        XCTAssertEqual(distance.isPersonalRecord, false)
        try assertHistoryAgrees()
        set(.init(distance: 500), in: baseline)
        try context.save()
        XCTAssertEqual(distance.isPersonalRecord, true)
        try assertHistoryAgrees()
    }

    func testInvalidOrMissingMeasurementsAndMetadataDoNotEarnBadges() throws {
        let id = UUID()
        prefer(.weightDuration, for: id)
        set(.init(weight: 20, duration: 60), in: exercise(id, at: 0))
        try context.save()
        let current = exercise(id, at: 3_600, current: true)
        let candidate = set(.init(weight: 25, duration: 70), in: current)
        XCTAssertEqual(candidate.isPersonalRecord, true)
        candidate.weight = nil
        XCTAssertNil(candidate.isPersonalRecord)
        candidate.weightValue = 25
        candidate.duration = .infinity
        XCTAssertNotEqual(candidate.isPersonalRecord, true)
        candidate.duration = 70
        candidate.weightValue = -1
        XCTAssertEqual(candidate.isPersonalRecord, false)
        candidate.weightValue = 25
        current.workout?.start = nil
        XCTAssertNil(candidate.isPersonalRecord)
        current.workout?.start = date.addingTimeInterval(3_600)
        current.exerciseUuid = nil
        XCTAssertNil(candidate.isPersonalRecord)
    }
}

final class WorkoutNoteSeparationTests: XCTestCase {
    private enum SaveFailure: Error { case expected }

    private func makeDefaults() throws -> UserDefaults {
        let suite = "WorkoutNoteSeparationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testSaveAsWorkoutKeepsOnlyRoutineExerciseNotesAndDuplicatePreservesThem() throws {
        for useExplicitLinks in [false, true] {
            let container = makeTestContainer()
            let context = container.viewContext
            let defaults = try makeDefaults()
            let routine = TrainingPlan.create(context: context)
            let exerciseID = UUID()
            let cues: [String?] = ["First plan cue", "Second plan cue", nil]
            let sources = cues.map { cue -> PlanExercise in
                let exercise = PlanExercise.create(context: context)
                exercise.exerciseUuid = exerciseID
                exercise.comment = cue
                return exercise
            }
            routine.planExercises = NSOrderedSet(array: sources)
            let workout = routine.createWorkout(context: context)
            workout.start = Date(timeIntervalSince1970: 1_700_000_000)
            workout.isCurrentWorkout = true
            let logged = try XCTUnwrap(workout.workoutExercises?.array as? [WorkoutExercise])
            for exercise in logged { exercise.comment = "Only relevant to this session" }
            try context.save()
            if useExplicitLinks {
                workout.persistRoutineNoteLinks(defaults: defaults)
                workout.workoutExercises = NSOrderedSet(array: Array(logged.reversed()))
            }
            // Exercises added during the session have no routine cue to carry forward.
            let added = WorkoutExercise.create(context: context)
            added.exerciseUuid = UUID()
            added.comment = "Another session-only note"
            workout.addToWorkoutExercises(added)
            ExerciseNotes.setNote("Persistent exercise cue", for: exerciseID, defaults: defaults, notify: false)
            try context.save()
            let linksBefore = WorkoutRoutineNoteLinks.load(defaults: defaults)
            let notesBefore = ExerciseNotes.load(defaults: defaults)
            let expected: [String?] = (useExplicitLinks ? Array(cues.reversed()) : cues) + [nil]

            let session = try WorkoutPlanEditorSession(
                parentContext: context,
                route: .init(kind: .createFromWorkout(workoutID: workout.objectID)),
                trackingDefaults: defaults)
            let draftExercises = try XCTUnwrap(
                session.routine.planExercises?.array as? [PlanExercise])
            XCTAssertEqual(draftExercises.map(\.comment), expected)
            try session.commit()
            let saved = try XCTUnwrap(context.fetch(TrainingPlan.fetchRequest()).first {
                $0.uuid == session.routine.uuid
            })
            let savedExercises = try XCTUnwrap(saved.planExercises?.array as? [PlanExercise])
            XCTAssertEqual(savedExercises.map(\.comment), expected)

            let duplicate = try WorkoutPlanEditorSession(
                parentContext: context, route: .init(kind: .duplicate(planID: saved.objectID)),
                trackingDefaults: defaults)
            let duplicatedExercises = try XCTUnwrap(
                duplicate.routine.planExercises?.array as? [PlanExercise])
            XCTAssertEqual(duplicatedExercises.map(\.comment), expected)
            duplicate.cancel()
            XCTAssertEqual(sources.map(\.comment), cues)
            XCTAssertTrue(logged.allSatisfy { $0.comment == "Only relevant to this session" })
            XCTAssertEqual(added.comment, "Another session-only note")
            XCTAssertEqual(WorkoutRoutineNoteLinks.load(defaults: defaults), linksBefore)
            XCTAssertEqual(ExerciseNotes.load(defaults: defaults), notesBefore)
        }
    }

    func testRepeatingNeverCopiesTransientExerciseOrSetNotes() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let defaults = try makeDefaults()
        let source = Workout.create(context: context)
        source.comment = "Session-only summary"
        let exercise = WorkoutExercise.create(context: context)
        exercise.workout = source
        exercise.exerciseUuid = UUID()
        exercise.comment = "Left shoulder felt tired today"
        let set = WorkoutSet.create(context: context)
        set.workoutExercise = exercise
        set.comment = "Lost balance on the last rep"
        set.repetitionsValue = 8
        set.isCompleted = true
        let exerciseID = try XCTUnwrap(exercise.exerciseUuid)
        ExerciseNotes.setNote("Seat height 4", for: exerciseID, defaults: defaults)

        for blank in [false, true] {
            let repeated = try XCTUnwrap(source.copyForRepeat(blank: blank))
            let copied = try XCTUnwrap(repeated.workoutExercises?.firstObject as? WorkoutExercise)
            let copiedSet = try XCTUnwrap(copied.workoutSets?.firstObject as? WorkoutSet)
            XCTAssertNil(repeated.comment)
            XCTAssertNil(copied.comment)
            XCTAssertNil(copiedSet.comment)
            XCTAssertEqual(copied.exerciseUuid, exerciseID)
            XCTAssertEqual(ExerciseNotes.note(for: copied.exerciseUuid, defaults: defaults), "Seat height 4")
        }
        XCTAssertEqual(exercise.comment, "Left shoulder felt tired today")
        XCTAssertEqual(set.comment, "Lost balance on the last rep")
    }

    func testRoutineStartKeepsPlanNotesOutOfTransientFieldAndFailedSavePublishesNoLinks() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let defaults = try makeDefaults()
        let routine = TrainingPlan.create(context: context)
        let planExercise = PlanExercise.create(context: context)
        planExercise.plan = routine
        planExercise.exerciseUuid = UUID()
        planExercise.comment = "Perform lateral flexion"
        try context.save()
        var inspected = false

        XCTAssertThrowsError(try Workout.startNew(in: context, routine: routine, notesDefaults: defaults, save: {
            let workout = try XCTUnwrap(context.fetch(Workout.currentWorkoutFetchRequest).first)
            let logged = try XCTUnwrap(workout.workoutExercises?.firstObject as? WorkoutExercise)
            XCTAssertNil(logged.comment)
            XCTAssertEqual(logged.routineNoteSource(defaults: defaults)?.comment, "Perform lateral flexion")
            XCTAssertTrue(WorkoutRoutineNoteLinks.load(defaults: defaults).links.isEmpty)
            inspected = true
            throw SaveFailure.expected
        }))
        XCTAssertTrue(inspected)
        XCTAssertTrue(WorkoutRoutineNoteLinks.load(defaults: defaults).links.isEmpty)
        XCTAssertEqual(planExercise.comment, "Perform lateral flexion")
        XCTAssertEqual(try context.count(for: Workout.fetchRequest()), 0)
    }

    func testRoutineLinkSurvivesDuplicateExerciseReorderingAndRejectsReplacement() throws {
        let container = makeTestContainer()
        let context = container.viewContext
        let defaults = try makeDefaults()
        let routine = TrainingPlan.create(context: context)
        let exerciseID = UUID()
        var sources: [PlanExercise] = []
        for text in ["First plan cue", "Second plan cue"] {
            let source = PlanExercise.create(context: context)
            source.exerciseUuid = exerciseID
            source.comment = text
            sources.append(source)
        }
        routine.planExercises = NSOrderedSet(array: sources)
        let workout = routine.createWorkout(context: context)
        workout.start = Date(timeIntervalSince1970: 1_700_000_000)
        workout.isCurrentWorkout = true
        let logged = try XCTUnwrap(workout.workoutExercises?.array as? [WorkoutExercise])
        try context.save()
        workout.persistRoutineNoteLinks(defaults: defaults)
        workout.workoutExercises = NSOrderedSet(array: Array(logged.reversed()))
        XCTAssertEqual(logged[0].routineNoteSource(defaults: defaults)?.comment, "First plan cue")
        XCTAssertEqual(logged[1].routineNoteSource(defaults: defaults)?.comment, "Second plan cue")
        sources[0].comment = "Updated plan cue"
        XCTAssertEqual(logged[0].routineNoteSource(defaults: defaults)?.comment, "Updated plan cue")
        logged[0].exerciseUuid = UUID()
        XCTAssertNil(logged[0].routineNoteSource(defaults: defaults))
    }
}
