// The log categories of the framework.

import Foundation
import os.log

extension OSLog {
    static let workoutDataStorage = category("Workout Data Storage")
    static let coreDataMonitor = category("Core Data Monitor")
    static let migration = category("Migration")
    static let modelCoding = category("Model Coding")

    // The main bundle, not the framework's own, so that the app's messages are all found under one subsystem.
    private static func category(_ name: String) -> OSLog {
        OSLog(subsystem: Bundle.main.bundleIdentifier ?? "me.joshpatra.liteweight", category: name)
    }
}
