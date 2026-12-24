// The phrases that Siri understands without any setup, and what the app tells the system about the actions behind them.

import AppIntents
import Intents
import os.log

struct LiteweightShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartWorkoutAction(),
            phrases: [
                "Start a workout in \(.applicationName)",
                "Start my workout in \(.applicationName)",
                "Begin a \(.applicationName) workout",
            ],
            shortTitle: "Start Workout",
            systemImageName: "figure.strengthtraining.traditional"
        )
        AppShortcut(
            intent: FinishWorkoutAction(),
            phrases: [
                "Finish my workout in \(.applicationName)",
                "End my workout in \(.applicationName)",
                "Finish my \(.applicationName) workout",
            ],
            shortTitle: "Finish Workout",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: CancelWorkoutAction(),
            phrases: [
                "Cancel my workout in \(.applicationName)",
                "Discard my workout in \(.applicationName)",
            ],
            shortTitle: "Cancel Workout",
            systemImageName: "xmark.circle"
        )
        AppShortcut(
            intent: ViewPersonalRecordAction(),
            phrases: [
                "What's my PR for \(\.$exercise) in \(.applicationName)",
                "Show my \(\.$exercise) PR in \(.applicationName)",
                "What's my PR in \(.applicationName)",
            ],
            shortTitle: "View PR",
            systemImageName: "trophy"
        )
        AppShortcut(
            intent: ViewOneRepMaxAction(),
            phrases: [
                "What's my one rep max for \(\.$exercise) in \(.applicationName)",
                "Show my \(\.$exercise) one rep max in \(.applicationName)",
                "What's my one rep max in \(.applicationName)",
            ],
            shortTitle: "View 1RM",
            systemImageName: "chart.line.uptrend.xyaxis"
        )
    }
}

enum SiriShortcuts {
    private static let clearedSiriKitKey = "siriKitDonationsCleared"

    private static var donations: DonationMemory<IntentDonationIdentifier> {
        DonationMemory(defaults: .standard)
    }

    /// Call at every launch. Returns at once; the work happens in the background.
    static func refresh() {
        #if DEBUG
        // Unit tests keep the main thread busy for minutes. The system asks the app about its shortcuts there, and gives up.
        guard NSClassFromString("XCTestCase") == nil else { return }
        #endif
        Task.detached(priority: .utility) {
            LiteweightShortcuts.updateAppShortcutParameters()
            await clearSiriKitDonations()
        }
    }

    /// Call when a person started an empty workout by hand, so the system can suggest it at that time of day.
    static func workoutStarted(id: UUID) {
        let donation = StartWorkoutAction().donate()
        donations.remember(donation, for: id)
    }

    /// Call when that workout was thrown away, so it doesn't count as a habit.
    static func workoutDiscarded(id: UUID) {
        guard let donation = donations.forget(id) else { return }
        Task {
            do {
                try await IntentDonationManager.shared.deleteDonations(matching: .donationIdentifier(donation))
            } catch {
                os_log("Could not delete a donation: %@", log: .siri, type: .error, error.localizedDescription)
            }
        }
    }

    /// Older versions suggested their actions through SiriKit. Those suggestions stay until the app removes them.
    private static func clearSiriKitDonations() async {
        guard !UserDefaults.standard.bool(forKey: clearedSiriKitKey) else { return }
        INVoiceShortcutCenter.shared.setShortcutSuggestions([])
        do {
            try await INInteraction.deleteAll()
            UserDefaults.standard.set(true, forKey: clearedSiriKitKey)
        } catch {
            os_log("Could not delete SiriKit donations: %@", log: .siri, type: .error, error.localizedDescription)
        }
    }
}

/// Which donation belongs to which workout, for the last few workouts. Lives in user defaults, because a workout can be
/// thrown away after a relaunch.
struct DonationMemory<Donation: Codable> {
    private struct Entry: Codable {
        let workout: UUID
        let donation: Donation
    }

    let defaults: UserDefaults
    private let key = "siriStartWorkoutDonations"
    private let limit = 5

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func remember(_ donation: Donation, for workout: UUID) {
        let others = entries.filter { $0.workout != workout }
        save((others + [Entry(workout: workout, donation: donation)]).suffix(limit))
    }

    /// Returns the workout's donation and removes it from the memory; nil for an unknown workout.
    func forget(_ workout: UUID) -> Donation? {
        guard let entry = entries.first(where: { $0.workout == workout }) else { return nil }
        save(entries.filter { $0.workout != workout })
        return entry.donation
    }

    private var entries: [Entry] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    private func save(_ entries: [Entry]) {
        defaults.set(try? JSONEncoder().encode(entries), forKey: key)
    }
}
