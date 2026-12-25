// Starts, finishes and discards the Watch's recording of the phone's current workout.

import CoreData
import Foundation
import HealthKit
import os.log
import WorkoutDataKit

extension WatchConnectionManager {
    typealias StartWatchCompanionErrorHandler = (Error) -> Void

    static func makeLauncher() -> WatchAppLauncher {
        WatchAppLauncher(
            isConnected: { shared.isActivated },
            connect: { shared.activateSession() },
            isStillWanted: { workoutID, answer in
                withCurrentWorkout(workoutID) { answer($0 != nil) }
            },
            openWatchApp: { completion in
                HealthManager.shared.healthStore.startWatchApp(with: HealthManager.shared.workoutConfiguration) { success, error in
                    completion(success ? nil : error ?? WatchAppLauncher.LaunchError.notOpened)
                }
            }
        )
    }

    /// The workout the Watch takes part in.
    var currentWatchWorkoutUuid: UUID? {
        get { UserDefaults.standard.watchWorkoutUuid }
        set {
            guard newValue != UserDefaults.standard.watchWorkoutUuid, !Self.wasDiscardedOnWatch(newValue) else { return }
            UserDefaults.standard.watchWorkoutUuid = newValue
            liveMetrics.clear()
        }
    }

    /// From any thread. The error handler runs on the main queue.
    func prepareAndStartWatchWorkout(workout: Workout, startWatchCompanionErrorHandler: StartWatchCompanionErrorHandler? = nil) {
        guard let context = workout.managedObjectContext else {
            os_log("Not starting a deleted workout on the Watch", log: .watch, type: .error)
            return
        }
        context.perform {
            guard let workoutID = workout.uuid, !workout.isImported else { return }
            #if DEBUG
            let start = workout.start
            let isMarkedAsTest = workout.isMarkedAsHealthTest
            #endif
            DispatchQueue.main.async {
                #if DEBUG
                // Opening the Watch app through HealthKit would create a real recording.
                if isMarkedAsTest || SettingsStore.shared.healthTestMode {
                    if let start {
                        self.startWatchWorkout(start: start, uuid: workoutID, isHealthTestWorkout: true)
                    } else {
                        os_log("Not starting a test workout without a start time on the Watch", log: .watch, type: .error)
                    }
                    return
                }
                #endif
                self.launcher.launch(WatchAppLauncher.Request(
                    workoutID: workoutID,
                    onReady: { self.startPreparedWatch(workoutID: workoutID) },
                    onFailure: startWatchCompanionErrorHandler
                ))
            }
        }
    }

    func startWatchWorkout(start: Date, uuid: UUID, isHealthTestWorkout: Bool = false) {
        #if DEBUG
        let healthTestMode = SettingsStore.shared.healthTestMode
        #else
        let healthTestMode = false
        #endif
        send(.start(workoutID: uuid, start: start, healthTestMode: healthTestMode, isHealthTestWorkout: isHealthTestWorkout))
        currentWatchWorkoutUuid = uuid
        syncCurrentWorkoutSnapshot()
    }

    func finishWatchWorkout(start: Date, end: Date, title: String?, uuid: UUID, savesToHealth: Bool = true,
                            healthTestMode: Bool = false) {
        #if DEBUG
        let testMode: Bool? = healthTestMode || SettingsStore.shared.healthTestMode
        #else
        let testMode: Bool? = nil
        #endif
        close(uuid, with: .finish(workoutID: uuid, start: start, end: end, title: title, savesToHealth: savesToHealth,
                                  healthTestMode: testMode))
    }

    func discardWatchWorkout(uuid: UUID) {
        Self.recordDeletedWorkoutIDs([uuid])
        close(uuid, with: .discard(workoutID: uuid))
    }

    /// The Watch gives the workout it saved to Health this name and these times.
    func editHealthWorkout(_ edit: HealthWorkoutEdit) {
        send(.editHealthWorkout(edit))
    }

    /// The Watch answered that it is prepared.
    func watchIsPrepared() {
        DispatchQueue.main.async {
            if !self.launcher.watchIsReady() {
                self.send(.forgetPrepared)
            }
        }
    }

    private func startPreparedWatch(workoutID: UUID) {
        Self.withCurrentWorkout(workoutID) { workout in
            guard let workout, let start = workout.start else {
                os_log("The Watch is prepared, but its workout is no longer the current one", log: .watch, type: .info)
                self.send(.forgetPrepared)
                return
            }
            #if DEBUG
            self.startWatchWorkout(start: start, uuid: workoutID, isHealthTestWorkout: workout.isMarkedAsHealthTest)
            #else
            self.startWatchWorkout(start: start, uuid: workoutID)
            #endif
        }
    }

    private func close(_ workoutID: UUID, with command: PhoneCommand) {
        if currentWatchWorkoutUuid != workoutID {
            // Sent all the same: the Watch compares the ID itself, and this side can be out of date.
            os_log("Ending the workout %{public}@ on the Watch, which was last seen with %{public}@", log: .watch, type: .info,
                   workoutID.uuidString, currentWatchWorkoutUuid?.uuidString ?? "none")
        }
        retireSnapshotDelivery(workoutID: workoutID)
        send(command)
        currentWatchWorkoutUuid = nil
    }

    private func send(_ command: PhoneCommand) {
        sender.send(command.message)
    }

    /// Looks up the current workout and hands it over, on the main queue, if it has this ID and wasn't imported.
    private static func withCurrentWorkout(_ workoutID: UUID, _ body: @escaping (Workout?) -> Void) {
        let context = WorkoutStore.shared.viewContext
        context.perform {
            do {
                let current = try context.fetch(Workout.currentWorkoutFetchRequest)
                body(current.first { $0.uuid == workoutID && $0.isCurrentWorkout && !$0.isImported })
            } catch {
                os_log("Couldn't look up the current workout: %{public}@", log: .watch, type: .error, String(describing: error))
                body(nil)
            }
        }
    }
}

#if DEBUG
private extension Workout {
    var isMarkedAsHealthTest: Bool { healthExportState == "test" }
}
#endif
