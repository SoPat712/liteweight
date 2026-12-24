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
    let affectsWidgets: Bool
    let affectsWatchSnapshot: Bool

    init(changes: NSManagedObjectContext.ObjectChanges, isWatchInUse: Bool) {
        // A fault has no changes that matter, and reading its properties would load it.
        let updatedWorkouts = changes.updated
            .compactMap { $0 as? Workout }
            .filter { !$0.isFault }

        affectsWidgets = changes.inserted.contains { $0 is Workout }
            || changes.deleted.contains { $0 is Workout }
            || updatedWorkouts.contains { !$0.isCurrentWorkout }

        affectsWatchSnapshot = isWatchInUse && [changes.inserted, changes.updated, changes.deleted].contains { objects in
            objects.contains { $0 is Workout || $0 is WorkoutExercise || $0 is WorkoutSet }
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
            .map { WorkoutChangeEffects(changes: $0, isWatchInUse: WatchConnectionManager.shared.currentWatchWorkoutUuid != nil) }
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

        ThisWeekWidgetUpdates.start(in: context)
    }
}
