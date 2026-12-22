//
//  AppDelegate.swift
//  Rhino Fit
//
//  Created by Karim Abou Zeid on 14.01.18.
//  Copyright © 2018 Karim Abou Zeid Software. All rights reserved.
//

import UIKit
import CoreData
import Combine
import WorkoutDataKit
import Intents
import os.log

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {
    private var protectedDataObserver: NSObjectProtocol?
    private var planWeightObserver: NSObjectProtocol?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // TODO: remove in future when every user should've been migrated
        ExerciseStore.migrateCustomExercisesToAppGroupIfNecessary()
        WorkoutDataStorage.migrateToAppGroupIfNecessary()
        guard DatabaseRecovery.openDatabase() else { return true }
        SettingsStore.migrateToAppGroupIfNecessary()
        SettingsStore.resetHealthTestModeForRealUseIfNeeded()
        ExerciseStore.migrateHiddenExercisesToAppGroupIfNecessary()
        LiteweightSoundPlayer.shared.preload()
        LiteweightTips.configure()
        planWeightObserver = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextWillSave,
            object: WorkoutDataStorage.shared.persistentContainer.viewContext, queue: nil
        ) { notification in
            guard let context = notification.object as? NSManagedObjectContext else { return }
            let inserted = context.insertedObjects.compactMap { $0 as? WorkoutRoutineSet }
                .filter { $0.weightValue != nil }
            let updated = context.updatedObjects.compactMap { $0 as? WorkoutRoutineSet }
                .filter { $0.changedValues().keys.contains(#keyPath(WorkoutRoutineSet.weight)) }
            PlanWeightEdits.record((inserted + updated).compactMap(\.uuid), at: Date())
        }
        
        LiteweightSegmentedAppearance.apply()

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-liteweightFrameMeterReset") {
            LiteweightFrameMeter.shared.reset()
        }
        if ProcessInfo.processInfo.arguments.contains("-liteweightFrameMeter") {
            LiteweightFrameMeter.shared.start()
        }
        LiteweightScrollTour.startIfRequested()
        seedSampleDataIfRequested()
        if ProcessInfo.processInfo.arguments.contains("-liteweightRunImportedDataSmokeCheck") {
            Task { await LiteweightImportedDataSmokeCheck.run() }
        }
        #endif

        ExerciseStore.shared.observeWorkoutHistory(in: WorkoutDataStorage.shared.persistentContainer.viewContext)
        WatchConnectionManager.shared.activateSession()
        protectedDataObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification,
            object: nil, queue: .main
        ) { _ in HealthManager.shared.retryPendingWorkouts() }
        Shortcuts.setShortcutSuggestions()
        ExerciseMediaStore.shared.prefetchCatalogue(from: ExerciseStore.shared.exercises)
//        Shortcuts.setRelevantShortcuts() // This doesn't work, the watch shows the suggestion but gets an error when executed (tested with iOS 13.4)
        if #available(iOS 14.0, *) {
            WidgetKind.lastWorkout.reloadTimelines()
        }
        
        // disable the transparent tab bar in iOS 15, there is a bug and it doesn't work correctly with the TimerBannerView for now
        if #available(iOS 15.0, *) {
            if #unavailable(iOS 16.0) { // fixed in iOS 16
                let barAppearance = UITabBarAppearance()
                barAppearance.configureWithOpaqueBackground()
                UITabBar.appearance().scrollEdgeAppearance = barAppearance
            }
        }
        return true
    }

    #if DEBUG
    private func seedSampleDataIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        let wantsActiveWorkout = arguments.contains("-liteweightSeedActiveWorkout")
        guard arguments.contains("-liteweightSeedSampleData") || wantsActiveWorkout else { return }
        // Reset first so repeated launches stay idempotent instead of stacking
        // duplicate history.
        LiteweightSampleDataSeeder.seed(reset: true, includeActiveWorkout: wantsActiveWorkout)
        if arguments.contains("-liteweightSeedHealthSaved") {
            LiteweightSampleDataSeeder.markSavedToHealth()
        }
        if wantsActiveWorkout && arguments.contains("-liteweightSeedNotes") {
            seedActiveWorkoutNotes()
        }
        if wantsActiveWorkout && arguments.contains("-liteweightSeedRecordSet") {
            seedActiveRecordSet()
        }
        if wantsActiveWorkout && arguments.contains("-liteweightSeedAllSetsLogged") {
            logAllActiveSets()
        }
    }

    /// Logs every set of the active workout, to look at the logger, the bar and the Live Activity with
    /// nothing left to do.
    private func logAllActiveSets() {
        let context = WorkoutDataStorage.shared.persistentContainer.viewContext
        guard let workout = try? context.fetch(Workout.currentWorkoutFetchRequest).first else { return }
        for case let exercise as WorkoutExercise in workout.workoutExercises ?? [] {
            for case let set as WorkoutSet in exercise.workoutSets ?? [] where !set.isCompleted {
                if let values = exercise.prefilledValues(for: set) {
                    if let weight = values.weight { set.weightValue = weight }
                    if let repetitions = values.repetitions { set.repetitionsValue = Int16(clamping: repetitions) }
                }
                set.isCompleted = true
            }
        }
        context.saveOrCrash()
    }

    /// Makes the active workout's first exercise end on a set heavier than its history,
    /// so the logger's PR badge can be screenshotted (build 121).
    private func seedActiveRecordSet() {
        let context = WorkoutDataStorage.shared.persistentContainer.viewContext
        guard let workout = try? context.fetch(Workout.currentWorkoutFetchRequest).first,
              let exercise = workout.workoutExercises?.firstObject as? WorkoutExercise,
              let set = (exercise.workoutSets?.array as? [WorkoutSet])?.last(where: \.isCompleted) else { return }
        set.weightValue += WeightUnit.convert(weight: 10, from: .imperial, to: .metric)
        context.saveOrCrash()
    }

    private func seedActiveWorkoutNotes() {
        let context = WorkoutDataStorage.shared.persistentContainer.viewContext
        guard let workout = try? context.fetch(Workout.currentWorkoutFetchRequest).first,
              let exercise = workout.workoutExercises?.firstObject as? WorkoutExercise,
              let exerciseID = exercise.exerciseUuid, let loggedID = exercise.uuid else { return }

        // Use a real saved-plan row so the existing pinned-note resolver and
        // Watch snapshot include the plan cue and its stable source identity.
        let request: NSFetchRequest<WorkoutRoutine> = WorkoutRoutine.fetchRequest()
        let routines = (try? context.fetch(request)) ?? []
        guard let source = routines.compactMap({ routine in
            (routine.workoutRoutineExercises?.array as? [WorkoutRoutineExercise])?
                .first(where: { $0.exerciseUuid == exerciseID })
        }).first, let sourceID = source.uuid else { return }
        source.comment = "Superset with lateral raises"
        workout.workoutRoutine = source.workoutRoutine
        exercise.comment = "Controlled tempo today"
        context.saveOrCrash()
        WorkoutRoutineNoteLinks.setRoutineExerciseID(sourceID, for: loggedID)
        ExerciseNotes.setNote("Perform lateral flexion; keep elbows soft", for: exerciseID)
    }
    #endif

    // MARK: Intents
    
    func application(_ application: UIApplication, handle intent: INIntent, completionHandler: @escaping (INIntentResponse) -> Void) {
        os_log("Handling intent=%@", log: .intents, type: .info, intent)
        
        if let intent = intent as? INStartWorkoutIntent {
            completionHandler(handle(intent, sceneDelegate: application.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.delegate as? SceneDelegate))
        } else if let intent = intent as? INCancelWorkoutIntent {
            completionHandler(handle(intent))
        } else if let intent = intent as? INEndWorkoutIntent {
            completionHandler(handle(intent))
        } else {
            preconditionFailure("Unhandled intent type: \(intent)")
        }
    }
    
    private func handle(_ startWorkoutIntent: INStartWorkoutIntent, sceneDelegate: SceneDelegate?) -> INStartWorkoutIntentResponse {
        guard WorkoutDataStorage.shared.isLoaded else { return .init(code: .failure, userActivity: nil) }
        let context = WorkoutDataStorage.shared.persistentContainer.viewContext
        do {
            let count = try context.count(for: Workout.currentWorkoutFetchRequest)
            if count == 0 {
                let workout = Workout.create(context: context)
                do {
                    os_log("Starting workout from intent", log: .workoutData)
                    try workout.start(startWatchCompanionErrorHandler: { error in
                        // the Apple Watch wasn't started, most probably because the app is in the background
                        os_log("Sending user notification to open the app because the watch app wasn't started. Probably because the app is in the background", log: .watch)
                        NotificationManager.shared.requestStartedWorkoutFromBackgroundNotification()
                    })
                    
                    sceneDelegate?.sceneState.selectedTab = .workout
                    sceneDelegate?.sceneState.isCurrentWorkoutExpanded = true
                    
                    return .init(code: .success, userActivity: nil)
                } catch {
                    os_log("Could not start workout: %@", log: .workoutData, type: .error, NSManagedObjectContext.descriptionWithDetailedErrors(error: error as NSError))
                    context.delete(workout)
                    return .init(code: .failure, userActivity: nil)
                }
            } else {
                return .init(code: .failureOngoingWorkout, userActivity: nil)
            }
        } catch {
            return .init(code: .failure, userActivity: nil)
        }
    }
    
    private func handle(_ cancelWorkoutIntent: INCancelWorkoutIntent) -> INCancelWorkoutIntentResponse {
        guard WorkoutDataStorage.shared.isLoaded else { return .init(code: .failure, userActivity: nil) }
        let context = WorkoutDataStorage.shared.persistentContainer.viewContext
        do {
            guard let workout = try context.fetch(Workout.currentWorkoutFetchRequest).first else {
                return .init(code: .failureNoMatchingWorkout, userActivity: nil)
            }
            os_log("Cancelling workout from intent", log: .workoutData)
            try workout.cancel()
            return .init(code: .success, userActivity: nil)
        } catch {
            os_log("Could not cancel workout: %@", log: .workoutData, type: .error, error.localizedDescription)
            return .init(code: .failure, userActivity: nil)
        }
    }
    
    private func handle(_ endWorkoutIntent: INEndWorkoutIntent) -> INEndWorkoutIntentResponse {
        guard WorkoutDataStorage.shared.isLoaded else { return .init(code: .failure, userActivity: nil) }
        let context = WorkoutDataStorage.shared.persistentContainer.viewContext
        do {
            guard let workout = try context.fetch(Workout.currentWorkoutFetchRequest).first else {
                return .init(code: .failureNoMatchingWorkout, userActivity: nil)
            }
            os_log("Finishing workout from intent", log: .workoutData)
            try workout.finish()
            return .init(code: .success, userActivity: nil)
        } catch {
            os_log("Could not finish workout: %@", log: .workoutData, type: .error, error.localizedDescription)
            return .init(code: .failure, userActivity: nil)
        }
    }

    // MARK: UISceneSession Lifecycle
    
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        // Called when a new scene session is being created.
        // Use this method to select a configuration to create the new scene with.
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
    
    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        // Called when the user discards a scene session.
        // If any sessions were discarded while the application was not running, this will be called shortly after application:didFinishLaunchingWithOptions.
        // Use this method to release any resources that were specific to the discarded scenes, as they will not return.
    }
    
    // MARK: - Custom
    
    static var instance: AppDelegate {
        UIApplication.shared.delegate as! AppDelegate
    }
}
