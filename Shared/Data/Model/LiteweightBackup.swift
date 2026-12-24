// The backup file: its name and type, where body measurements are kept, and what a restore does outside the database.

import Foundation
import WorkoutDataKit

/// `BackupArchive` is what the file contains. Writing and restoring it are in their own files next to this one.
enum LiteweightBackup {
    static let bodyMeasurementsStorageKey = "liteweight.bodyMeasurements.v1"
    static let backupTypeIdentifier = "me.joshpatra.liteweight.backup"
    static let backupFilenameExtension = "liteweightbackup"
    static let acceptedBackupTypeIdentifiers = [backupTypeIdentifier, LegacyIdentifiers.backupTypeIdentifier]

    static func acceptsBackupFile(typeIdentifier: String?, pathExtension: String) -> Bool {
        if let typeIdentifier, acceptedBackupTypeIdentifiers.contains(typeIdentifier) { return true }
        return [backupFilenameExtension, LegacyIdentifiers.backupFilenameExtension]
            .contains(pathExtension.lowercased())
    }

    static let currentVersion = 8

    /// True while a restore replaces the database, so that nothing reacts to the thousands of changes.
    static var restoringBackupData = false

    /// Where body measurements and their progress photos live. They are one file in the app group: iOS
    /// doesn't accept more than 4 MB in UserDefaults, which about ten photos reach. Other suites, as in
    /// tests, keep the value in their defaults.
    enum BodyMeasurementStorage {
        static func fileURL(for defaults: UserDefaults) -> URL? {
            guard defaults === UserDefaults.appGroup else { return nil }
            return AppGroup.supportURL
                .appendingPathComponent("BodyMeasurements").appendingPathExtension("json")
        }

        /// Throws when the file is there but can't be read, so nobody mistakes that for "no measurements".
        static func load(defaults: UserDefaults, fileURL: URL?) throws -> Data? {
            if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
                return try Data(contentsOf: fileURL)
            }
            // Measurements saved before the file existed move into it with the next change.
            return defaults.data(forKey: bodyMeasurementsStorageKey)
        }

        static func save(_ data: Data?, defaults: UserDefaults, fileURL: URL?) throws {
            guard let fileURL else {
                if let data { defaults.set(data, forKey: bodyMeasurementsStorageKey) }
                else { defaults.removeObject(forKey: bodyMeasurementsStorageKey) }
                return
            }
            if let data {
                try data.write(to: fileURL, options: .atomic)
            } else if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            defaults.removeObject(forKey: bodyMeasurementsStorageKey)
        }

        /// The first half of a replacement: the new file lies next to the old one, so a full disk shows while
        /// everything is still in place. Nil when there is nothing to write ahead.
        static func stage(_ data: Data?, fileURL: URL?) throws -> URL? {
            guard let data, let fileURL else { return nil }
            let staged = fileURL.appendingPathExtension("new")
            try data.write(to: staged, options: .atomic)
            return staged
        }

        static func install(_ data: Data?, staged: URL?, defaults: UserDefaults, fileURL: URL?) throws {
            guard let staged, let fileURL else { return try save(data, defaults: defaults, fileURL: fileURL) }
            if FileManager.default.fileExists(atPath: fileURL.path) {
                _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: staged)
            } else {
                try FileManager.default.moveItem(at: staged, to: fileURL)
            }
            defaults.removeObject(forKey: bodyMeasurementsStorageKey)
        }
    }

    enum RestoreValidationError: LocalizedError {
        case unsupportedVersion(Int)
        case invalidBodyMeasurements
        case invalidTrackingPreferences
        case invalidExerciseNotes
        case invalidRoutineNoteLinks
        case duplicateIdentifier(UUID)
        case unknownPlan(UUID)
        case conflictingRetainedCustomExercise(UUID)

        var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let version):
                return "This backup version (\(version)) is not supported."
            case .invalidBodyMeasurements:
                return "The backup contains invalid body measurements."
            case .invalidTrackingPreferences:
                return "The backup contains invalid set tracking preferences."
            case .invalidExerciseNotes:
                return "The backup contains invalid exercise notes."
            case .invalidRoutineNoteLinks:
                return "The backup contains invalid saved-workout note links."
            case .duplicateIdentifier(let identifier):
                return "The backup contains the duplicate identifier \(identifier.uuidString)."
            case .unknownPlan(let identifier):
                return "The backup has a workout from the saved workout \(identifier.uuidString), which it doesn't contain."
            case .conflictingRetainedCustomExercise(let identifier):
                return "The backup defines custom exercise \(identifier.uuidString) differently from the active workout."
            }
        }
    }

    private struct BodyMeasurementArchiveEntry: Decodable {
        let id: UUID
        let date: Date
        let values: [String: Double]
        let progressPhotoData: Data?
    }

    /// The identifiers of the measurements in `data`; throws when it isn't what the app writes. The models of the
    /// measurements belong to the iPhone app, so this shared file reads only what it needs.
    static func bodyMeasurementIdentifiers(in data: Data) throws -> [UUID] {
        guard let entries = try? JSONDecoder().decode([BodyMeasurementArchiveEntry].self, from: data),
              entries.allSatisfy({ entry in
                  entry.date.timeIntervalSinceReferenceDate.isFinite
                      && entry.values.values.allSatisfy { $0.isFinite && $0 > 0 }
              }) else {
            throw RestoreValidationError.invalidBodyMeasurements
        }
        return entries.map(\.id)
    }

    /// Defaults are no part of the database's transaction, so this runs once the restored workouts are saved. What an
    /// older file doesn't have stays as it is, and so do the measurement types of the workout in progress.
    static func mergePreferences(
        from archive: BackupArchive,
        activeExerciseIDs: Set<UUID>,
        trackingDefaults: UserDefaults,
        notesDefaults: UserDefaults,
        settingsDefaults: UserDefaults,
        appGroupDefaults: UserDefaults
    ) {
        let activeKeys = Set(activeExerciseIDs.map(\.uuidString))
        // The links come first: the notifications below can start a sync, which reads them.
        if let archived = archive.routineNoteLinks {
            WorkoutRoutineNoteLinks.load(defaults: notesDefaults).merging(archived).save(defaults: notesDefaults)
        }
        if let archived = archive.trackingPreferences {
            let stored = SetTrackingPreferences.load(defaults: trackingDefaults)
            var restored = stored
            let now = Date().timeIntervalSince1970
            for (key, value) in archived.overrides where !activeKeys.contains(key) {
                restored.overrides[key] = .init(type: value.type,
                    updatedAt: max(now, (stored.overrides[key]?.updatedAt ?? 0) + 0.001))
            }
            for (key, value) in archived.routineDistances {
                restored.routineDistances[key] = .init(meters: value.meters,
                    updatedAt: max(now, (stored.routineDistances[key]?.updatedAt ?? 0) + 0.001))
            }
            restored.save(defaults: trackingDefaults)
            if restored != stored {
                NotificationCenter.default.post(name: SetTrackingPreferences.didChangeNotification, object: trackingDefaults)
            }
        }
        if let archived = archive.exerciseNotes {
            let stored = ExerciseNotes.load(defaults: notesDefaults)
            var restored = stored
            let now = Date().timeIntervalSince1970
            for (key, value) in archived.entries {
                // Restoring is a new local edit. It must supersede both a newer
                // on-device note and the archive's old note on the other device.
                let previousTimestamp = max(value.updatedAt, stored.entries[key]?.updatedAt ?? 0)
                let nextTimestamp = previousTimestamp.nextUp
                restored.entries[key] = .init(text: value.text,
                    updatedAt: max(now, nextTimestamp.isFinite ? nextTimestamp : previousTimestamp))
            }
            restored.save(defaults: notesDefaults)
            if restored != stored {
                NotificationCenter.default.post(name: ExerciseNotes.didChangeNotification, object: notesDefaults)
            }
        }
        if archive.version >= 7, let data = archive.appSettingsData {
            AppSettingsArchive.restore(data, standard: settingsDefaults, appGroup: appGroupDefaults)
        }
    }
}

extension SetTrackingPreferences {
    var isValidForBackup: Bool {
        SetTrackingPreferences(payload: dictionaryRepresentation) != nil
            && (Array(overrides.keys) + Array(routineDistances.keys)).allSatisfy { UUID(uuidString: $0) != nil }
    }
}
