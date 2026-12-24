// Siri and Shortcuts actions that start, finish and cancel a workout.

import AppIntents
import Combine
import CoreData
import os.log
import UIKit
import WorkoutDataKit

// MARK: - Actions

struct StartWorkoutAction: AppIntent {
    static let title: LocalizedStringResource = "Start Workout"
    static let description: IntentDescription? = "Starts an empty workout and opens it."
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let isNew = try WorkoutStarter.startEmptyWorkout()
        WorkoutStarter.showWorkout()
        return .result(dialog: isNew ? "Workout started." : "A workout is already running.")
    }
}

struct FinishWorkoutAction: AppIntent {
    static let title: LocalizedStringResource = "Finish Workout"
    static let description: IntentDescription? = "Finishes the running workout."

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let workout = try runningWorkout() else {
            return .result(dialog: "No workout is running.")
        }
        do {
            try workout.finish()
        } catch {
            logFailure("finish", error)
            throw SiriActionError.finishFailed
        }
        return .result(dialog: "Workout finished.")
    }
}

struct CancelWorkoutAction: AppIntent {
    static let title: LocalizedStringResource = "Cancel Workout"
    static let description: IntentDescription? = "Cancels the running workout and deletes its sets."

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // While the question is open, the workout can end or make way for a new one, and only the one that was asked
        // about may be deleted.
        var confirmedWorkout: NSManagedObjectID?
        while let workout = try runningWorkout() {
            guard workout.objectID == confirmedWorkout else {
                try await askToCancel()
                confirmedWorkout = workout.objectID
                continue
            }
            do {
                try workout.cancel()
            } catch {
                logFailure("cancel", error)
                throw SiriActionError.cancelFailed
            }
            return .result(dialog: "Workout canceled.")
        }
        return .result(dialog: "No workout is running.")
    }

    /// Returns once the person agreed; a "no" ends the action with the system's own error.
    private func askToCancel() async throws {
        let question: IntentDialog = "Cancel this workout? The sets you logged will be deleted."
        // The answers name what happens, because a plain "Cancel" could mean either here.
        let answers = ConfirmationActionName.custom(
            acceptLabel: "Cancel Workout",
            acceptAlternatives: ["Yes", "Cancel it"],
            denyLabel: "Keep Workout",
            denyAlternatives: ["No", "Keep it"],
            destructive: true
        )
        if #available(iOS 18, *) {
            try await requestConfirmation(actionName: answers, dialog: question)
        } else {
            // The only call that iOS 17 has for this, although it's marked deprecated for every version.
            try await requestConfirmation(result: .result(dialog: question), confirmationActionName: answers)
        }
    }
}

// MARK: - Starting

/// Starts a workout from outside the app's screens: by Siri, a shortcut or a widget link.
@MainActor
enum WorkoutStarter {
    private static var sceneActivation: AnyCancellable?

    /// Returns false when a workout is already running, and leaves that one as it is.
    static func startEmptyWorkout() throws -> Bool {
        guard try runningWorkout() == nil else { return false }

        let context = try WorkoutDataStorage.shared.contextForSiri()
        let workout = Workout.create(context: context)
        do {
            try workout.start(startWatchCompanionErrorHandler: { error in
                os_log("Could not start the Watch app: %@", log: .watch, type: .error, error.localizedDescription)
                NotificationManager.shared.requestStartedWorkoutFromBackgroundNotification()
            })
        } catch {
            logFailure("start", error)
            context.delete(workout)
            throw SiriActionError.startFailed
        }
        return true
    }

    static func showWorkout() {
        let sceneDelegate = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.delegate as? SceneDelegate }
            .first

        guard let sceneDelegate else {
            // An app that was just launched for the action may not have its scene yet.
            sceneActivation = NotificationCenter.default
                .publisher(for: UIScene.didActivateNotification)
                .first()
                .sink { _ in showWorkout() }
            return
        }

        sceneDelegate.sceneState.selectedTab = .workout
        sceneDelegate.sceneState.isCurrentWorkoutExpanded = true
    }
}

// MARK: - Helpers

@MainActor
private func runningWorkout() throws -> Workout? {
    let context = try WorkoutDataStorage.shared.contextForSiri()
    return try context.fetchForSiri(Workout.currentWorkoutFetchRequest).first
}

private func logFailure(_ action: String, _ error: Error) {
    let details = NSManagedObjectContext.descriptionWithDetailedErrors(error: error as NSError)
    os_log("Siri action could not %@ the workout: %@", log: .workoutData, type: .error, action, details)
}
