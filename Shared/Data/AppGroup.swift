// The folder and user defaults that the iPhone app and its widgets share.

import Foundation

enum AppGroup {
    static let identifier: String = {
        let fallback = "group.me.joshpatra.liteweight"
        guard let value = Bundle.main.object(forInfoDictionaryKey: "LiteweightAppGroupIdentifier") as? String else {
            return fallback
        }
        let identifier = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // "$(" means the build setting behind the Info.plist entry was never filled in.
        return identifier.isEmpty || identifier.contains("$(") ? fallback : identifier
    }()

    static let containerURL: URL = {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
            return url
        }
        #if DEBUG
        // Simulator and free-account builds can't always carry the app group entitlement.
        let url = URL.applicationSupportDirectory
            .appending(path: "Development App Group", directoryHint: .isDirectory)
            .appending(path: identifier, directoryHint: .isDirectory)
        createFolder(at: url)
        return url
        #else
        // Going on would leave the app and its widgets working on different data without anyone noticing.
        fatalError("The app group \(identifier) isn't available. Check the app group entitlement.")
        #endif
    }()

    static let supportURL: URL = {
        let url = containerURL.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        createFolder(at: url)
        return url
    }()

    static let workoutStoreURL = supportURL.appending(path: "TrainingLog.sqlite", directoryHint: .notDirectory)

    /// Where the workouts were before `workoutStoreURL`. Only read, once, and then left as it is.
    static let oldWorkoutStoreURL = supportURL.appending(path: "WorkoutData.sqlite", directoryHint: .notDirectory)

    static let customExercisesURL = supportURL.appending(path: "custom_exercises.json", directoryHint: .notDirectory)

    static let defaults: UserDefaults = {
        guard let defaults = UserDefaults(suiteName: identifier) else {
            fatalError("The user defaults of the app group \(identifier) can't be opened.")
        }
        return defaults
    }()

    private static func createFolder(at url: URL) {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            fatalError("The folder \(url.path) can't be created: \(error.localizedDescription)")
        }
    }
}

extension UserDefaults {
    static var appGroup: UserDefaults { AppGroup.defaults }
}
