// The backup file: everything the app knows as one JSON document, how it is written, read and checked.

import Foundation
import WorkoutDataKit

/// The format is fixed: files of all versions open, and what is written here opens in earlier versions of the app.
/// A new version may therefore only add optional keys.
///
/// What came with which version:
/// 1. `version`, `date`, `customExercises` and `workouts`, the required keys
/// 2. identifiers for workouts
/// 3. plans, in `workoutPlans`, and identifiers for everything
/// 4. `bodyMeasurementsData`
/// 5. `trackingPreferences`
/// 6. `exerciseNotes` and `routineNoteLinks`
/// 7. `appSettingsData`
/// 8. `leavesOutBodyMeasurements`: the file has no body measurements on purpose
struct BackupArchive {
    var version = LiteweightBackup.currentVersion
    var date = Date()
    var customExercises: [Exercise]
    var plans: [PlanRecord]
    var workouts: [WorkoutRecord]
    var bodyMeasurementsData: Data?
    var leavesOutBodyMeasurements = false
    var trackingPreferences: SetTrackingPreferences?
    var exerciseNotes: ExerciseNotes?
    var routineNoteLinks: WorkoutRoutineNoteLinks?
    var appSettingsData: Data?

    /// Whether restoring puts the file's body measurements in the place of those on the phone. A file without any is no
    /// reason to delete what is there.
    var replacesBodyMeasurements: Bool {
        guard version >= 4, !leavesOutBodyMeasurements, let bodyMeasurementsData,
              let identifiers = try? LiteweightBackup.bodyMeasurementIdentifiers(in: bodyMeasurementsData)
        else { return false }
        return !identifiers.isEmpty
    }
}

// MARK: - File

extension BackupArchive {
    /// Reads and checks a file.
    static func read(_ data: Data) throws -> BackupArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // A newer file may look different inside, so its version has to be known before the rest is touched.
        try checkVersion(decoder.decode(VersionOnly.self, from: data).version)
        let archive = try decoder.decode(BackupArchive.self, from: data)
        try archive.check()
        return archive
    }

    func write() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    private struct VersionOnly: Decodable {
        let version: Int
    }
}

extension BackupArchive: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, date, customExercises, workoutPlans, workouts, bodyMeasurementsData, leavesOutBodyMeasurements
        case trackingPreferences, exerciseNotes, routineNoteLinks, appSettingsData
    }

    /// Plans used to be kept in folders. The app has none any more, but the file still does.
    private struct Folder: Codable {
        var uuid: UUID?
        var title: String?
        var routines: [PlanRecord]?
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        date = try values.decode(Date.self, forKey: .date)
        customExercises = try values.decode([Exercise].self, forKey: .customExercises)
        plans = Self.plans(in: try values.decodeIfPresent([Folder].self, forKey: .workoutPlans) ?? [])
        workouts = try values.decode([WorkoutRecord].self, forKey: .workouts)
        bodyMeasurementsData = try values.decodeIfPresent(Data.self, forKey: .bodyMeasurementsData)
        leavesOutBodyMeasurements = try values.decodeIfPresent(Bool.self, forKey: .leavesOutBodyMeasurements) ?? false
        trackingPreferences = try values.decodeIfPresent(SetTrackingPreferences.self, forKey: .trackingPreferences)
        exerciseNotes = try values.decodeIfPresent(ExerciseNotes.self, forKey: .exerciseNotes)
        routineNoteLinks = try values.decodeIfPresent(WorkoutRoutineNoteLinks.self, forKey: .routineNoteLinks)
        // Settings are quickly made again; they are not worth losing the workouts over.
        appSettingsData = try? values.decodeIfPresent(Data.self, forKey: .appSettingsData)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        try values.encode(date, forKey: .date)
        try values.encode(customExercises, forKey: .customExercises)
        // An empty list says that there were no plans; without the key the file would look older than plans are.
        let folders = plans.isEmpty ? [] : [Folder(uuid: UUID(), title: "Workouts", routines: plans)]
        try values.encode(folders, forKey: .workoutPlans)
        try values.encode(workouts, forKey: .workouts)
        try values.encodeIfPresent(bodyMeasurementsData, forKey: .bodyMeasurementsData)
        if leavesOutBodyMeasurements {
            try values.encode(true, forKey: .leavesOutBodyMeasurements)
        }
        try values.encodeIfPresent(trackingPreferences, forKey: .trackingPreferences)
        try values.encodeIfPresent(exerciseNotes, forKey: .exerciseNotes)
        try values.encodeIfPresent(routineNoteLinks, forKey: .routineNoteLinks)
        try values.encodeIfPresent(appSettingsData, forKey: .appSettingsData)
    }

    /// The plans of all folders, in the order the folders were shown in: by title, those without one first.
    private static func plans(in folders: [Folder]) -> [PlanRecord] {
        let untitled = folders.filter { $0.title == nil }
        let titled = folders.enumerated()
            .compactMap { place, folder in folder.title.map { (title: $0, place: place, folder: folder) } }
            .sorted { ($0.title, $0.place) < ($1.title, $1.place) }
            .map(\.folder)
        return (untitled + titled).flatMap { folder in
            (folder.routines ?? []).enumerated().map { place, plan in
                var plan = plan
                plan.title = plan.title ?? "Workout \(letters(forPlace: place))"
                return plan
            }
        }
    }

    /// A to Z, then AA, AB and so on, like the columns of a spreadsheet.
    private static func letters(forPlace place: Int) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let last = String(alphabet[place % alphabet.count])
        return place < alphabet.count ? last : letters(forPlace: place / alphabet.count - 1) + last
    }
}

// MARK: - Checking

extension BackupArchive {
    /// Finds out whether the file can be restored, before anything is changed.
    func check() throws {
        try Self.checkVersion(version)
        if let trackingPreferences, !trackingPreferences.isValidForBackup {
            throw LiteweightBackup.RestoreValidationError.invalidTrackingPreferences
        }
        if let exerciseNotes, !exerciseNotes.isValid {
            throw LiteweightBackup.RestoreValidationError.invalidExerciseNotes
        }
        if let routineNoteLinks, !routineNoteLinks.isValid {
            throw LiteweightBackup.RestoreValidationError.invalidRoutineNoteLinks
        }

        var known = Set<UUID>()
        for identifier in try identifiers() where !known.insert(identifier).inserted {
            throw LiteweightBackup.RestoreValidationError.duplicateIdentifier(identifier)
        }
        let knownPlans = Set(plans.map(\.uuid))
        for plan in workouts.compactMap(\.planUuid) where !knownPlans.contains(plan) {
            throw LiteweightBackup.RestoreValidationError.unknownPlan(plan)
        }
    }

    /// The identifiers of the workouts, of their exercises and of the sets in those.
    var workoutIdentifiers: [UUID] {
        let exercises = workouts.flatMap(\.exercises)
        return workouts.map(\.uuid) + exercises.map(\.uuid) + exercises.flatMap(\.sets).map(\.uuid)
    }

    private var planIdentifiers: [UUID] {
        let exercises = plans.flatMap(\.exercises)
        return plans.map(\.uuid) + exercises.map(\.uuid) + exercises.flatMap(\.sets).map(\.uuid)
    }

    private func identifiers() throws -> [UUID] {
        var identifiers = customExercises.map(\.uuid) + planIdentifiers + workoutIdentifiers
        if version >= 4, let bodyMeasurementsData {
            identifiers += try LiteweightBackup.bodyMeasurementIdentifiers(in: bodyMeasurementsData)
        }
        return identifiers
    }

    private static func checkVersion(_ version: Int) throws {
        guard (1...LiteweightBackup.currentVersion).contains(version) else {
            throw LiteweightBackup.RestoreValidationError.unsupportedVersion(version)
        }
    }
}
