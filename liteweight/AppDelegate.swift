// The app's entry point: opens the database and starts everything that runs independently of a window.

import Combine
import CoreData
import UIKit
import WorkoutDataKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    private var subscriptions = Set<AnyCancellable>()

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // Without a database the app shows its recovery screen, and nothing below may touch the storage.
        guard DatabaseRecovery.openDatabase() else { return true }
        let mainContext = WorkoutDataStorage.shared.persistentContainer.viewContext

        SettingsStore.resetHealthTestModeForRealUseIfNeeded()
        // It has to be the notification delegate before a tapped alert is delivered.
        _ = NotificationManager.shared
        LiteweightSoundPlayer.shared.preload()
        LiteweightTips.configure()
        LiteweightSegmentedAppearance.apply()

        recordPlanWeightEdits(in: mainContext)

        #if DEBUG
        DebugLaunch.run()
        #endif

        ExerciseStore.shared.observeWorkoutHistory(in: mainContext)
        WatchConnectionManager.shared.activateSession()

        retryHealthExportsAfterUnlock()

        SiriShortcuts.refresh()
        ExerciseMediaStore.shared.prefetchUsedExercises(from: ExerciseStore.shared)
        WidgetKind.lastWorkout.reload()
        return true
    }

    private func recordPlanWeightEdits(in context: NSManagedObjectContext) {
        // Delivered on the saving queue: once the save is through, the context no longer knows what had changed.
        NotificationCenter.default.publisher(for: .NSManagedObjectContextWillSave, object: context)
            .sink { _ in
                let editedSetIDs = Self.setsWithEditedPlanWeight(in: context)
                if !editedSetIDs.isEmpty {
                    PlanWeightEdits.record(editedSetIDs, at: Date())
                }
            }
            .store(in: &subscriptions)
    }

    private static func setsWithEditedPlanWeight(in context: NSManagedObjectContext) -> [UUID] {
        let inserted = context.insertedObjects
            .compactMap { $0 as? WorkoutRoutineSet }
            .filter { $0.weightValue != nil }
        let updated = context.updatedObjects
            .compactMap { $0 as? WorkoutRoutineSet }
            .filter { $0.changedValues().keys.contains("weight") }
        return (inserted + updated).compactMap(\.uuid)
    }

    private func retryHealthExportsAfterUnlock() {
        // Health can't be written while the phone is locked.
        NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in HealthManager.shared.retryPendingWorkouts() }
            .store(in: &subscriptions)
    }
}
