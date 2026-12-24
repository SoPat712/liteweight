// The log categories of the app and its extensions.

import Foundation
import os.log

extension OSLog {
    static let migration = category("Migration")
    static let backup = category("Backup")
    static let ubiquityContainer = category("iCloud")
    static let health = category("Health")
    static let watch = category("Watch")
    static let intents = category("Intents")
    static let siri = category("Siri")
    static let widgets = category("Widgets")
    static let workoutData = category("Workout Data")

    private static func category(_ name: String) -> OSLog {
        OSLog(subsystem: Bundle.main.bundleIdentifier ?? "me.joshpatra.liteweight", category: name)
    }
}
