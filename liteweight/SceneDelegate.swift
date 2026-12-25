// Shows the app's window and handles links, opened files and moving between foreground and background.

import CoreData
import os.log
import SwiftUI
import UIKit
import WorkoutDataKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    let sceneState = SceneState()

    /// URLs that came with the connection, kept until the views are there to react to them.
    private var waitingURLContexts: Set<UIOpenURLContext> = []

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        self.window = window

        guard isDatabaseLoaded else {
            window.rootViewController = UIHostingController(rootView: DatabaseRecoveryView())
            window.makeKeyAndVisible()
            return
        }

        window.rootViewController = UIHostingController(rootView: rootView)
        window.makeKeyAndVisible()
        #if DEBUG
        HitchRecorder.shared.start(window: window, sceneState: sceneState)
        #endif
        waitingURLContexts = connectionOptions.urlContexts
    }

    func scene(_ scene: UIScene, openURLContexts urlContexts: Set<UIOpenURLContext>) {
        guard isDatabaseLoaded else { return }
        handle(urlContexts)
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        guard isDatabaseLoaded else { return }
        HealthManager.shared.retryPendingWorkouts()
        ICloudWorkoutMedia.continueRestoring()

        let urlContexts = waitingURLContexts
        waitingURLContexts = []
        handle(urlContexts)

        // A Live Activity can only start while the app is active, and SwiftUI's scene phase doesn't report the first
        // activation after a cold launch.
        if let workout = currentWorkout() {
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
        }
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        guard isDatabaseLoaded else { return }
        startMissingWatchWorkout()
        NotificationManager.shared.removeAllDeliveredNotifications()
        NotificationManager.shared.cancelUnfinishedWorkoutReminders()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        guard isDatabaseLoaded else { return }
        // A deleted workout waiting for Undo goes first, so that the backup is made without it.
        LiteweightToastCenter.shared.finishWaiting()
        mainContext.saveOrKeepChanges()
        startAutomaticBackup()
        // Someone who only prepared a workout doesn't need a reminder to finish it.
        if currentWorkout()?.hasCompletedSets == true {
            NotificationManager.shared.requestUnfinishedWorkoutNotification()
        }
    }
}

// MARK: - Content

private extension SceneDelegate {
    var isDatabaseLoaded: Bool {
        WorkoutStore.shared.isLoaded
    }

    var mainContext: NSManagedObjectContext {
        WorkoutStore.shared.viewContext
    }

    var rootView: some View {
        ContentView()
            .environmentObject(sceneState)
            .environmentObject(sceneState.workoutSummary)
            .environmentObject(SettingsStore.shared)
            .environmentObject(RestTimerStore.shared)
            .environmentObject(ExerciseStore.shared)
            .environmentObject(PinnedChartsStore.shared)
            .environment(\.sceneStateReference, sceneState)
            .environment(\.managedObjectContext, mainContext)
    }

    func currentWorkout() -> Workout? {
        do {
            return try mainContext.fetch(Workout.currentWorkoutFetchRequest).first
        } catch {
            os_log(
                "Could not fetch the current workout: %{public}@",
                log: .workoutData, type: .error,
                NSManagedObjectContext.descriptionWithDetailedErrors(error: error as NSError)
            )
            return nil
        }
    }
}

// MARK: - Links and files

private extension SceneDelegate {
    func handle(_ urlContexts: Set<UIOpenURLContext>) {
        let fileContexts = urlContexts.filter(\.url.isFileURL)
        if !fileContexts.isEmpty {
            IncomingFiles.load(fileContexts)
        } else if urlContexts.contains(where: { DeepLink(url: $0.url) == .startWorkout }) {
            startWorkoutFromLink()
        }
    }

    func startWorkoutFromLink() {
        // Failures are logged there. The tab opens either way, to show a workout that is already running.
        _ = try? WorkoutStarter.startEmptyWorkout()
        sceneState.selectedTab = .workout
        sceneState.isCurrentWorkoutExpanded = true
    }
}

// MARK: - Foreground and background

private extension SceneDelegate {
    /// The Watch app can only be started from the foreground, so an earlier try may have failed.
    func startMissingWatchWorkout() {
        guard SettingsStore.shared.watchCompanion,
              WatchConnectionManager.shared.currentWatchWorkoutUuid == nil,
              let workout = currentWorkout(),
              !WatchConnectionManager.wasDiscardedOnWatch(workout.uuid)
        else { return }
        WatchConnectionManager.shared.prepareAndStartWatchWorkout(workout: workout)
    }

    func startAutomaticBackup() {
        guard SettingsStore.shared.autoBackup else { return }
        // Everything is saved by now, so the database has it all and can be read in the background. If saving failed, only
        // the main context knows the latest changes.
        let isSaved = !mainContext.hasChanges
        let reader = isSaved ? WorkoutStore.shared.persistentContainer.newBackgroundContext() : mainContext
        AutomaticBackupCoordinator.shared.start {
            try reader.performAndWait {
                // Reading takes several queries. They all have to see the same workouts.
                if isSaved { try? reader.setQueryGenerationFrom(.current) }
                return try LiteweightBackup.createBackupData(
                    managedObjectContext: reader,
                    exerciseStore: ExerciseStore.shared,
                    includesBodyMeasurements: false
                )
            }
        }
    }
}
