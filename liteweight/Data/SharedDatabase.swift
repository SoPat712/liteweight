// The app's database, and what follows from changes in it for the views, the widgets and the Watch.

import Combine
import CoreData
import os.log
import WorkoutDataKit

extension WorkoutDataStorage {
    static let shared: WorkoutDataStorage = {
        let storage = WorkoutDataStorage(storeDescription: NSPersistentStoreDescription(url: storeURL))
        // The empty history of a database that couldn't be opened must not reach a cache or widget.
        if storage.isLoaded {
            WorkoutChangeObserver.observe(storage.persistentContainer.viewContext)
        }
        return storage
    }()

    private static var storeURL: URL {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-liteweightInspectDatabaseRecovery") {
            return unreadableStoreURL()
        }
        #endif
        return AppGroup.workoutStoreURL
    }

    #if DEBUG
    /// A file that is no database, to look at the recovery screen without touching the real one.
    private static func unreadableStoreURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Unreadable.sqlite")
        do {
            try Data(repeating: 1, count: 4096).write(to: url)
        } catch {
            os_log(
                "Could not write the unreadable database: %{public}@",
                log: .workoutData, type: .error, error.localizedDescription
            )
        }
        return url
    }
    #endif
}

/// What a set of changes means outside the database. Values only: the objects may only be read on their context's queue.
struct WorkoutChangeEffects {
    struct WatchStart: Equatable {
        let start: Date
        let uuid: UUID
    }

    struct WatchEnd: Equatable {
        /// nil when the end was removed.
        let end: Date?
        let uuid: UUID
    }

    let affectsWidgets: Bool
    let affectsWatchSnapshot: Bool
    private(set) var watchStart: WatchStart?
    private(set) var watchEnd: WatchEnd?

    /// - Parameter watchWorkoutID: the workout that is running on the Watch.
    init(changes: NSManagedObjectContext.ObjectChanges, watchWorkoutID: UUID?) {
        // A fault has no changes that matter, and reading its properties would load it.
        let updatedWorkouts = changes.updated
            .compactMap { $0 as? Workout }
            .filter { !$0.isFault }

        affectsWidgets = changes.inserted.contains { $0 is Workout }
            || changes.deleted.contains { $0 is Workout }
            || updatedWorkouts.contains { !$0.isCurrentWorkout }

        guard let watchWorkoutID else {
            affectsWatchSnapshot = false
            return
        }
        affectsWatchSnapshot = [changes.inserted, changes.updated, changes.deleted].contains { objects in
            objects.contains { $0 is Workout || $0 is WorkoutExercise || $0 is WorkoutSet }
        }

        guard let workout = updatedWorkouts.first(where: { $0.isCurrentWorkout && $0.uuid == watchWorkoutID }) else { return }
        let changedKeys = workout.changedValuesForCurrentEvent().keys
        if changedKeys.contains("start"), let start: Date = workout.start {
            watchStart = WatchStart(start: start, uuid: watchWorkoutID)
        }
        if changedKeys.contains("end") {
            watchEnd = WatchEnd(end: workout.end, uuid: watchWorkoutID)
        }
    }
}

private enum WorkoutChangeObserver {
    /// Never cancelled: the observation lasts as long as the app.
    private static var subscriptions = Set<AnyCancellable>()

    static func observe(_ context: NSManagedObjectContext) {
        // A restore touches every object.
        let changes = context.publisher
            .filter { _ in !LiteweightBackup.restoringBackupData }

        changes
            .sink { WorkoutDataStorage.sendObjectsWillChange(changes: $0) }
            .store(in: &subscriptions)

        let effects = changes
            .map { WorkoutChangeEffects(changes: $0, watchWorkoutID: WatchConnectionManager.shared.currentWatchWorkoutUuid) }
            .share()

        effects
            .filter(\.affectsWidgets)
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { _ in
                WidgetKind.lastWorkout.reload()
                WidgetKind.thisWeek.reload()
            }
            .store(in: &subscriptions)

        effects
            .filter(\.affectsWatchSnapshot)
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { _ in WatchConnectionManager.shared.syncCurrentWorkoutSnapshot() }
            .store(in: &subscriptions)

        effects
            .compactMap(\.watchStart)
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { WatchConnectionManager.shared.updateWatchWorkoutStart(start: $0.start, uuid: $0.uuid) }
            .store(in: &subscriptions)

        effects
            .compactMap(\.watchEnd)
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { WatchConnectionManager.shared.updateWatchWorkoutEnd(end: $0.end, uuid: $0.uuid) }
            .store(in: &subscriptions)

        ThisWeekWidgetUpdates.start(in: context)
    }
}
