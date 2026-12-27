// Reacts to what watchOS tells the Watch app: launch, recovery of a recording, workouts from the phone and background time.

import Foundation
import HealthKit
import os.log
import WatchKit

private let delegateLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "watch-app")

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    private var hasLookedForRecording = false

    func applicationDidFinishLaunching() {
        #if DEBUG
        BugLog.shared.begin()
        FreezeRecorder.shared.start(threshold: 0.1)
        #endif
        // It becomes the notification delegate when it is created, which has to happen before the launch is over.
        _ = NotificationManager.shared
        recoverRecording()
    }

    func handleActiveWorkoutRecovery() {
        recoverRecording()
    }

    #if DEBUG
    func applicationDidBecomeActive() {
        BugLog.shared.setOnScreen(true)
    }

    func applicationWillResignActive() {
        BugLog.shared.setOnScreen(false) {
            PhoneConnectionManager.shared.sendBugLog()
        }
    }
    #endif

    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        PhoneConnectionManager.shared.handlePrepareWorkoutSession(workoutConfiguration)
    }

    func handle(_ userActivity: NSUserActivity) {
        openWorkout()
    }

    func handleUserActivity(_ userInfo: [AnyHashable: Any]?) {
        openWorkout()
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        var syncTasks: [WKRefreshBackgroundTask] = []
        for task in backgroundTasks {
            switch task {
            case is WKApplicationRefreshBackgroundTask, is WKWatchConnectivityRefreshBackgroundTask:
                syncTasks.append(task)
            case let task as WKSnapshotRefreshBackgroundTask:
                task.setTaskCompleted(restoredDefaultState: true, estimatedSnapshotExpiration: .distantFuture, userInfo: nil)
            default:
                task.setTaskCompletedWithSnapshot(false)
            }
        }
        guard !syncTasks.isEmpty else { return }
        // Right after launch the session is activated as soon as the search for a recording is over.
        if hasLookedForRecording {
            PhoneConnectionManager.shared.activateSession()
        }
        BugRecorder.note(.app, "woken in the background")
        PhoneConnectionManager.shared.drainInBackground {
            // The phone's message may have been a new name or time for a workout in Health. watchOS can stop this app as
            // soon as the wake-up is over, and the change would only be made the next time somebody opens it.
            Task { @MainActor in
                await HealthWorkoutEditor.shared.waitUntilIdle(limit: .seconds(5))
                syncTasks.forEach { $0.setTaskCompletedWithSnapshot(false) }
            }
        }
    }

    private func openWorkout() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .liteweightOpenWorkout, object: nil)
        }
    }

    /// Takes over a recording that was running when the app was ended. The phone may only be heard after that, because it
    /// could otherwise start a second recording.
    private func recoverRecording() {
        WorkoutRecorder.healthStore.recoverActiveWorkoutSession { session, error in
            if let error {
                os_log("Couldn't recover a recording: %{public}@", log: delegateLog, type: .error, String(describing: error))
            }
            DispatchQueue.main.async {
                if let session {
                    WatchTraining.shared.recoverWorkoutSession(workoutSession: session) {
                        DispatchQueue.main.async {
                            self.connectToPhone()
                        }
                    }
                } else {
                    WatchTraining.shared.finishRecordingRecovery()
                    self.connectToPhone()
                }
            }
        }
    }

    private func connectToPhone() {
        hasLookedForRecording = true
        PhoneConnectionManager.shared.activateSession()
    }
}
