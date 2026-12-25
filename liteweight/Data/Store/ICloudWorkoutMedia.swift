// Copies of the workouts' photos and videos in iCloud Drive, next to the backups.

import CoreData
import Foundation
import os
import WorkoutDataKit

/// There is a new backup every day, and a video in each would soon fill iCloud. So every photo and video is there once,
/// in a folder for each device like the backups, and a restore takes from it what the workouts need.
enum ICloudWorkoutMedia {
    private static let log = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "Backup")
    private static let copiedKey = "workoutMedia.copiedToICloud"
    private static let restoreKey = "workoutMedia.restoringFromICloud"

    /// `Documents/Workout Media`, beside `Documents/Backups`: the list of backups looks through everything in there.
    static func folder(ofDevice name: String, backups: URL) -> URL {
        backups.deletingLastPathComponent()
            .appendingPathComponent("Workout Media", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    /// The folder that belongs to a backup in iCloud Drive, or nil for a file from elsewhere.
    static func folder(forBackup url: URL) -> URL? {
        let device = url.deletingLastPathComponent()
        let backups = device.deletingLastPathComponent()
        guard backups.lastPathComponent == "Backups",
              backups.deletingLastPathComponent().lastPathComponent == "Documents" else { return nil }
        return folder(ofDevice: device.lastPathComponent, backups: backups)
    }

    // MARK: Copying to iCloud

    /// Copies what is new or was replaced, and deletes what the person has removed.
    static func update(_ folder: URL, from store: WorkoutMediaStore) throws {
        let fileManager = FileManager.default
        let local = store.files()
        let removed = store.removedWorkouts.subtracting(local.keys)
        guard !local.isEmpty || !removed.isEmpty else { return }

        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let copies = copies(in: folder)
        var copied = store.defaults.dictionary(forKey: copiedKey) as? [String: String] ?? [:]
        for (workoutID, file) in local {
            let key = "\(folder.lastPathComponent)/\(file.lastPathComponent)"
            let state = try state(of: file)
            let earlier = copies[workoutID] ?? []
            // A copy that iCloud has taken off the phone can't be compared, so what was copied is written down.
            if copied[key] == state, earlier.contains(where: { $0.lastPathComponent == file.lastPathComponent }) { continue }

            let staged = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: false)
            defer { try? fileManager.removeItem(at: staged) }
            try fileManager.copyItem(at: file, to: staged)
            try earlier.forEach(delete)
            try fileManager.moveItem(at: staged, to: folder.appendingPathComponent(file.lastPathComponent))
            copied[key] = state
            store.defaults.set(copied, forKey: copiedKey)
        }
        for workoutID in removed {
            try copies[workoutID]?.forEach(delete)
        }
        store.removedWorkouts.subtract(removed)
    }

    private static func state(of file: URL) throws -> String {
        let values = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let modified = values.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0
        return "\(values.fileSize ?? 0) \(Int(modified))"
    }

    /// The copies in the folder, under the names they have once they are on the phone.
    private static func copies(in folder: URL) -> [UUID: [URL]] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let files = names.compactMap { name -> (UUID, URL)? in
            var name = name
            // What iCloud has taken off the phone can be a file called ".name.icloud".
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                name = String(name.dropFirst().dropLast(".icloud".count))
            }
            let file = folder.appendingPathComponent(name, isDirectory: false)
            return WorkoutMediaStore.workoutID(of: file).map { ($0, file) }
        }
        return Dictionary(grouping: files, by: \.0).mapValues { $0.map(\.1) }
    }

    private static func delete(_ copy: URL) throws {
        let placeholder = copy.deletingLastPathComponent().appendingPathComponent(".\(copy.lastPathComponent).icloud")
        for file in [copy, placeholder] where FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    // MARK: Restoring

    /// To be called after a backup from iCloud Drive was restored. Long videos can take a while to download, so this
    /// goes on in the background and, if the app is closed meanwhile, after the next start. A backup from elsewhere ends
    /// it, since the workouts of the earlier one are gone.
    static func startRestoring(forBackup url: URL?, defaults: UserDefaults = .standard) {
        defaults.set(url.flatMap(folder(forBackup:))?.lastPathComponent, forKey: restoreKey)
        continueRestoring(defaults: defaults)
    }

    static func continueRestoring(store: WorkoutMediaStore = .shared, defaults: UserDefaults = .standard) {
        guard let device = defaults.string(forKey: restoreKey) else { return }
        let context = WorkoutStore.shared.persistentContainer.newBackgroundContext()
        Task.detached(priority: .utility) {
            do {
                let folder = folder(ofDevice: device, backups: try await ICloudBackupFolder.url())
                let workouts = try await context.perform { try finishedWorkouts(in: context) }
                let isComplete = await restore(from: folder, to: store, workouts: workouts) {
                    try await ICloudBackupFolder.waitForDownload(of: $0)
                }
                // Another backup may have been restored in between.
                if isComplete, defaults.string(forKey: restoreKey) == device { defaults.removeObject(forKey: restoreKey) }
            } catch {
                os_log(.error, log: log, "Restoring photos and videos has to wait: %{public}@", error.localizedDescription)
            }
        }
    }

    static func finishedWorkouts(in context: NSManagedObjectContext) throws -> Set<UUID> {
        let request: NSFetchRequest<Workout> = Workout.fetchRequest()
        request.predicate = NSPredicate(format: "isCurrentWorkout == NO")
        return Set(try context.fetch(request).compactMap(\.uuid))
    }

    /// Fetches what is missing on the phone. Returns whether nothing is left to do.
    static func restore(
        from folder: URL, to store: WorkoutMediaStore, workouts: Set<UUID>, download: (URL) async throws -> Void
    ) async -> Bool {
        var isComplete = true
        for (workoutID, copies) in copies(in: folder) where workouts.contains(workoutID) {
            guard let copy = copies.first, store.url(for: workoutID) == nil,
                  !store.removedWorkouts.contains(workoutID) else { continue }
            let staged = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: false)
            defer { try? FileManager.default.removeItem(at: staged) }
            do {
                try await download(copy)
                try FileManager.default.copyItem(at: copy, to: staged)
                try store.save(fileAt: staged, for: workoutID, fileExtension: copy.pathExtension)
            } catch {
                os_log(.error, log: log, "A photo or video didn't arrive from iCloud: %{public}@", error.localizedDescription)
                isComplete = false
            }
        }
        return isComplete
    }
}
