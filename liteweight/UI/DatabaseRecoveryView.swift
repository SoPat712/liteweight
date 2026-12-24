//
//  DatabaseRecoveryView.swift
//  liteweight
//

import SwiftUI
import WorkoutDataKit

/// What the app shows when the workout database can't be opened. Nothing else runs then: the Watch keeps its
/// sets until a launch that can store them, and the database file stays exactly as it was found.
enum DatabaseRecovery {
    private(set) static var error: Error?

    /// Opens the database before anything else uses it. False means only `DatabaseRecoveryView` may run.
    static func openDatabase() -> Bool {
        WorkoutStore.onLoadFailure = { error in
            // Before the first unlock after a restart no file can be read. Ending that background launch lets
            // the next one start normally.
            guard UIApplication.shared.isProtectedDataAvailable else { return false }
            Self.error = error
            return true
        }
        return WorkoutStore.shared.isLoaded
    }

    /// The database and the one it was made from, each with the two files SQLite keeps next to it, and what is
    /// stored in files of its own.
    static var files: [URL] {
        let databases = [AppGroup.workoutStoreURL, AppGroup.oldWorkoutStoreURL].flatMap { url in
            ["", "-wal", "-shm"].map { URL(fileURLWithPath: url.path + $0) }
        }
        return (databases
            + [LiteweightBackup.BodyMeasurementStorage.fileURL(for: .appGroup), AppGroup.customExercisesURL]
            .compactMap { $0 })
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

struct DatabaseRecoveryView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Your Workouts Won’t Open", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text("They’re still on this iPhone, and liteweight hasn’t changed them.\n\nFree up some storage, then close liteweight in the App Switcher and open it again. If that doesn’t help, save a copy and get help.\n\nDon’t delete the app. That deletes your workouts.")
            if let error = DatabaseRecovery.error {
                Text(error.localizedDescription).font(.footnote)
            }
        } actions: {
            if !DatabaseRecovery.files.isEmpty {
                ShareLink("Save a Copy", items: DatabaseRecovery.files)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
            Link("Get Help", destination: LiteweightLinks.support)
        }
        .tint(LiteweightTheme.accent)
        .background(LiteweightTheme.background.ignoresSafeArea())
    }
}
