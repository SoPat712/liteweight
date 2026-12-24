// Keeps the This Week widget in step with the workout history and the weight unit.

import Combine
import CoreData
import os.log
import WorkoutDataKit

enum ThisWeekWidgetUpdates {
    /// Never cancelled: the observation lasts as long as the app.
    @MainActor private static var subscriptions = Set<AnyCancellable>()

    static func start(in context: NSManagedObjectContext) {
        // Reuse Home's saved-history projection, including its completed-set and
        // tracking-type rules. Its save observer also covers set/exercise edits,
        // deletions, imports and the initial app launch, before Home is opened.
        Task { @MainActor in
            let history = TrainingHistoryStore.shared
            history.$snapshot
                .dropFirst(history.snapshot.sessions.isEmpty ? 1 : 0)
                .map { snapshot in
                    ThisWeekWidgetHistory(sessions: snapshot.sessions.map {
                        .init(date: $0.date, sets: $0.setCount, volume: $0.volume)
                    })
                }
                .removeDuplicates()
                .sink { value in
                    do {
                        try ThisWeekWidgetCache.save(value)
                        WidgetKind.thisWeek.reload()
                    } catch {
                        os_log("Could not update This Week widget: %{public}@", log: .widgets,
                               type: .error, error.localizedDescription)
                    }
                }
                .store(in: &subscriptions)
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: UserDefaults.appGroup)
                .map { _ in UserDefaults.appGroup.string(forKey: "weightUnit") }
                .prepend(UserDefaults.appGroup.string(forKey: "weightUnit"))
                .removeDuplicates()
                .dropFirst()
                .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
                .sink { _ in WidgetKind.thisWeek.reload() }
                .store(in: &subscriptions)
            history.observe(in: context)
        }
    }
}
