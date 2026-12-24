// Plans, removes and answers the iPhone app's local notifications.

import Foundation
import os
import UserNotifications

enum NotificationIdentifier: String {
    case unfinishedWorkout
    case unfinishedWorkoutLater
    case restTimerUp
    case startedWorkout
}

enum NotificationActionIdentifier: String, CaseIterable {
    case restTimerAdd30
    case restTimerAdd60
    case restTimerAdd90

    var additionalRest: TimeInterval {
        switch self {
        case .restTimerAdd30: return 30
        case .restTimerAdd60: return 60
        case .restTimerAdd90: return 90
        }
    }

    var title: String { "+\(Int(additionalRest))s" }
}

final class NotificationManager: NSObject {
    static let shared = NotificationManager(notificationCenter: .current())

    private struct RestAlert {
        let title: String
        let deadline: Date
        let playsSound: Bool
    }

    /// What older versions called the reminder of an unfinished workout.
    private static let formerUnfinishedWorkoutIdentifier = "unfinishedTraining"

    private static let log = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "Notifications")

    private let notificationCenter: UNUserNotificationCenter

    /// Guards the properties below. Requests are also added and removed on it, so that they reach the system in order.
    private let queue = DispatchQueue(label: "liteweight.notifications")
    private var changeCount = 0
    private var latestChange: [NotificationIdentifier: Int] = [:]
    private var restAlert: RestAlert?
    private var restAlertsWereWithWatch = false

    init(notificationCenter: UNUserNotificationCenter) {
        self.notificationCenter = notificationCenter
        super.init()
        notificationCenter.delegate = self
        notificationCenter.setNotificationCategories([Self.restTimerCategory])
        NotificationCenter.default.addObserver(
            self, selector: #selector(userDefaultsDidChange), name: UserDefaults.didChangeNotification, object: nil
        )
        queue.async {
            // The Watch may already be in charge of a workout while the previous run's rest alert is still there.
            guard Self.watchOwnsRestAlerts else { return }
            self.planRestAlert()
            self.removeDeliveredNotification(withIdentifiers: [.restTimerUp])
        }
    }

    func requestAuthorization() {
        notificationCenter.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error {
                os_log(.error, log: Self.log, "Asking for notifications failed: %{public}@", error.localizedDescription)
            }
        }
    }
}

// MARK: - Planning and removing

extension NotificationManager {
    /// Two reminders, then quiet.
    func requestUnfinishedWorkoutNotification() {
        queue.async {
            self.planUnfinishedWorkoutReminder(.unfinishedWorkout, minutes: 15)
            self.planUnfinishedWorkoutReminder(.unfinishedWorkoutLater, minutes: 60)
        }
    }

    func cancelUnfinishedWorkoutReminders() {
        let identifiers: [NotificationIdentifier] = [.unfinishedWorkout, .unfinishedWorkoutLater]
        let rawIdentifiers = identifiers.map(\.rawValue) + [Self.formerUnfinishedWorkoutIdentifier]
        queue.async {
            identifiers.forEach { self.removePending($0) }
            self.notificationCenter.removePendingNotificationRequests(withIdentifiers: rawIdentifiers)
            self.notificationCenter.removeDeliveredNotifications(withIdentifiers: rawIdentifiers)
        }
    }

    func requestStartedWorkoutFromBackgroundNotification() {
        queue.async {
            self.replacePending(.startedWorkout) { _ in
                let content = UNMutableNotificationContent()
                content.title = "Your workout was started"
                content.body = "Open liteweight to launch the Apple Watch companion."
                return (content, nil)
            }
        }
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [NotificationIdentifier]) {
        queue.async {
            if identifiers.contains(.restTimerUp) {
                self.restAlert = nil
            }
            identifiers.forEach { self.removePending($0) }
        }
    }

    func removeDeliveredNotification(withIdentifiers identifiers: [NotificationIdentifier]) {
        notificationCenter.removeDeliveredNotifications(withIdentifiers: identifiers.map(\.rawValue))
    }

    func removeAllDeliveredNotifications() {
        notificationCenter.removeAllDeliveredNotifications()
    }

    private func planUnfinishedWorkoutReminder(_ identifier: NotificationIdentifier, minutes: Double) {
        replacePending(identifier) { settings in
            let content = UNMutableNotificationContent()
            content.title = "Unfinished workout"
            content.body = "You have an unfinished workout. Do you want to finish it?"
            content.sound = settings.soundSetting == .enabled ? .default : nil
            return (content, UNTimeIntervalNotificationTrigger(timeInterval: minutes * 60, repeats: false))
        }
    }

    /// Removes what is planned under the identifier and makes void what is still being planned.
    /// Returns the number of this change.
    @discardableResult
    private func removePending(_ identifier: NotificationIdentifier) -> Int {
        dispatchPrecondition(condition: .onQueue(queue))
        changeCount += 1
        latestChange[identifier] = changeCount
        notificationCenter.removePendingNotificationRequests(withIdentifiers: [identifier.rawValue])
        return changeCount
    }

    /// Plans a notification once the system has told its settings, unless the identifier has changed again by then.
    /// `makeNotification` is called on the queue; nil plans nothing.
    private func replacePending(
        _ identifier: NotificationIdentifier,
        makeNotification: @escaping (UNNotificationSettings) -> (UNNotificationContent, UNNotificationTrigger?)?
    ) {
        let change = removePending(identifier)
        notificationCenter.getNotificationSettings { settings in
            self.queue.async {
                guard self.latestChange[identifier] == change,
                      [.authorized, .provisional].contains(settings.authorizationStatus),
                      let (content, trigger) = makeNotification(settings)
                else { return }

                let request = UNNotificationRequest(identifier: identifier.rawValue, content: content, trigger: trigger)
                self.notificationCenter.add(request) { error in
                    if let error {
                        os_log(.error, log: Self.log, "Planning %{public}@ failed: %{public}@",
                               identifier.rawValue, error.localizedDescription)
                    }
                }
            }
        }
    }
}

// MARK: - Rest alert

extension NotificationManager {
    /// Whether the Watch records the workout and therefore rings at the end of a rest instead of the phone.
    static var watchOwnsRestAlerts: Bool {
        UserDefaults.standard.watchWorkoutUuid != nil
    }

    static func shouldPlayRestTimerSound(appSoundsEnabled: Bool, systemSoundSetting: UNNotificationSetting) -> Bool {
        appSoundsEnabled && systemSoundSetting == .enabled
    }

    /// Replaces the planned rest alert. Without a deadline it is only removed.
    func updateRestTimerUpNotificationRequest(deadline: Date?, totalTime: TimeInterval? = nil, playsSound: Bool) {
        // Written here and not on the queue, because the screens use the same formatter.
        var title = "You've rested enough!"
        if let length = totalTime.flatMap({ restTimerDurationFormatter.string(from: $0) }) {
            title += " (\(length))"
        }
        let restAlert = deadline.map { RestAlert(title: title, deadline: $0, playsSound: playsSound) }

        queue.async {
            self.restAlert = restAlert
            self.planRestAlert()
        }
    }

    private static var restTimerCategory: UNNotificationCategory {
        UNNotificationCategory(
            identifier: NotificationIdentifier.restTimerUp.rawValue,
            actions: NotificationActionIdentifier.allCases.map {
                UNNotificationAction(identifier: $0.rawValue, title: $0.title)
            },
            intentIdentifiers: [],
            options: [.hiddenPreviewsShowTitle, .hiddenPreviewsShowSubtitle]
        )
    }

    /// Called for every write to any defaults, so it only acts when the rest alerts changed hands.
    @objc private func userDefaultsDidChange() {
        queue.async {
            if self.restAlertsWereWithWatch != Self.watchOwnsRestAlerts {
                self.planRestAlert()
            }
        }
    }

    /// Plans the remembered rest alert, or only removes the planned one while the Watch rings.
    private func planRestAlert() {
        restAlertsWereWithWatch = Self.watchOwnsRestAlerts
        guard !restAlertsWereWithWatch, let restAlert else {
            removePending(.restTimerUp)
            return
        }

        replacePending(.restTimerUp) { settings in
            let remainingTime = restAlert.deadline.timeIntervalSinceNow
            guard remainingTime > 0 else { return nil }

            let content = UNMutableNotificationContent()
            content.title = restAlert.title
            content.body = "Back to work 💪"
            content.categoryIdentifier = NotificationIdentifier.restTimerUp.rawValue
            // A rest only matters while it's happening, so this one gets through a Focus that allows such alerts.
            content.interruptionLevel = .timeSensitive
            if Self.shouldPlayRestTimerSound(
                appSoundsEnabled: restAlert.playsSound, systemSoundSetting: settings.soundSetting
            ) {
                content.sound = UNNotificationSound(named: UNNotificationSoundName("rest_complete.caf"))
            }
            return (content, UNTimeIntervalNotificationTrigger(timeInterval: remainingTime, repeats: false))
        }
    }
}

// MARK: - UNUserNotificationCenterDelegate

extension NotificationManager: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        guard notification.request.identifier == NotificationIdentifier.restTimerUp.rawValue else {
            completionHandler([.banner, .list, .sound])
            return
        }
        // Without sound: the app in front plays its own.
        completionHandler(Self.watchOwnsRestAlerts ? [] : [.banner, .list])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        guard let action = NotificationActionIdentifier(rawValue: response.actionIdentifier) else {
            completionHandler()
            return
        }
        DispatchQueue.main.async {
            if RestTimerStore.shared.restTimerDuration != nil {
                RestTimerStore.shared.adjust(by: action.additionalRest)
                WorkoutLiveActivityManager.shared.refreshCurrentWorkoutRestTimer()
            }
            completionHandler()
        }
    }
}
