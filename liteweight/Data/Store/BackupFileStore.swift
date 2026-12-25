// Lists, writes and deletes the backup files in iCloud, where each device has its own subfolder.

import Combine
import Foundation
import os
import UIKit

struct BackupFile: Identifiable {
    let url: URL
    let creationDate: Date
    let fileSize: Int
    /// The name of the subfolder the file is in.
    let deviceName: String

    var id: URL { url }

    static let byteCountFormatter = ByteCountFormatter()
}

/// The published properties belong to the main thread.
final class BackupFileStore: ObservableObject {
    static let shared = BackupFileStore()

    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case unavailable(String)
    }

    /// Newest first.
    @Published private(set) var backups: [BackupFile] = []
    @Published private(set) var loadState: LoadState = .idle

    var lastBackup: BackupFile? { backups.first }

    private static let log = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "Backup")

    private var fetch: Task<Void, Never>?

    private init() {}
}

// MARK: - Reading the list

extension BackupFileStore {
    struct Listing {
        var backups: [BackupFile] = []
        var isDownloading = false
    }

    /// Reads the list in the background. A call while another one is running replaces it.
    func fetchBackups() {
        fetch?.cancel()
        loadState = .loading
        fetch = Task { @MainActor in
            do {
                try await loadBackups()
            } catch {
                // A cancelled fetch has been replaced, so its outcome no longer counts.
                guard !Task.isCancelled else { return }
                if error is ICloudBackupFolder.Unavailable {
                    backups = []
                    loadState = .unavailable(error.localizedDescription)
                } else {
                    os_log(.error, log: Self.log, "Reading the backups failed: %{public}@", error.localizedDescription)
                    loadState = .unavailable(
                        "liteweight could not read its iCloud backup folder. "
                            + "Check your connection and iCloud Drive, then try again."
                    )
                }
            }
        }
    }

    @MainActor
    private func loadBackups() async throws {
        let folder = try await ICloudBackupFolder.url()
        var remainingRetries = 15
        while true {
            let listing = try await Task.detached(priority: .userInitiated) {
                try Self.readBackups(in: folder)
            }.value
            try Task.checkCancellation()

            backups = listing.backups
            if !listing.isDownloading {
                loadState = .loaded
                return
            }
            if remainingRetries == 0 {
                loadState = .unavailable(
                    "Some iCloud backups are taking longer than expected to download. "
                        + "Check your connection, then try again."
                )
                return
            }
            remainingRetries -= 1
            try await Task.sleep(for: .seconds(1))
        }
    }

    /// Lists the backups in the subfolders of `folder` and starts the download of files that are still in iCloud.
    static func readBackups(in folder: URL, downloads: Bool = true) throws -> Listing {
        let fileManager = FileManager.default
        let fileKeys: Set<URLResourceKey> = [
            .typeIdentifierKey, .creationDateKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey
        ]
        var listing = Listing()

        let deviceFolders = try fileManager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey]
        )
        for deviceFolder in deviceFolders {
            guard (try? deviceFolder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            let files: [URL]
            do {
                // Hidden files included: the placeholder of a file that isn't downloaded can be one.
                files = try fileManager.contentsOfDirectory(
                    at: deviceFolder, includingPropertiesForKeys: Array(fileKeys)
                )
            } catch {
                os_log(.error, log: log, "Skipping a device's backups: %{public}@", error.localizedDescription)
                continue
            }

            for file in files {
                guard let values = try? file.resourceValues(forKeys: fileKeys) else { continue }

                let isPlaceholder = values.typeIdentifier == "com.apple.icloud-file-fault"
                let status = values.ubiquitousItemDownloadingStatus
                if isPlaceholder || (status != nil && status != .current) {
                    listing.isDownloading = true
                    if downloads { startDownload(of: file) }
                }

                // A placeholder's size isn't that of the backup.
                guard !isPlaceholder,
                      LiteweightBackup.acceptsBackupFile(
                          typeIdentifier: values.typeIdentifier, pathExtension: file.pathExtension
                      ),
                      let creationDate = values.creationDate,
                      let fileSize = values.fileSize
                else { continue }
                listing.backups.append(BackupFile(
                    url: file,
                    creationDate: creationDate,
                    fileSize: fileSize,
                    deviceName: deviceFolder.lastPathComponent
                ))
            }
        }

        listing.backups.sort { $0.creationDate > $1.creationDate }
        return listing
    }

    private static func startDownload(of file: URL) {
        do {
            try FileManager.default.startDownloadingUbiquitousItem(at: file)
        } catch {
            os_log(.error, log: log, "Starting a backup's download failed: %{public}@", error.localizedDescription)
        }
    }
}

// MARK: - Deleting

extension BackupFileStore {
    func delete(at index: Int) throws {
        guard backups.indices.contains(index) else { return }
        try FileManager.default.removeItem(at: backups[index].url)
        backups.remove(at: index)
        if loadState == .loading {
            // The running fetch may have seen the file and would bring its entry back.
            fetchBackups()
        }
    }

    static let keptBackups = 30

    /// Whether the app deletes old backups by itself. Not one of the settings a backup contains: restored on another
    /// device it would delete backups there without ever having asked.
    static let deletesOldBackupsKey = "backup.deletesOldBackups"

    /// This device's daily backups in the list, without the newest 30.
    @MainActor var oldBackups: [BackupFile] {
        Self.oldBackups(among: backups, folders: Self.ownFolders)
    }

    /// Deletes them and reads the list again.
    @MainActor func deleteOldBackups() async throws {
        let old = oldBackups
        defer { fetchBackups() }
        try await Task.detached(priority: .userInitiated) {
            for backup in old { try FileManager.default.removeItem(at: backup.url) }
        }.value
    }

    /// The first backups went to a folder without the identifier in its name.
    @MainActor private static var ownFolders: Set<String> {
        let device = UIDevice.current
        return [folderName(device: device.name, identifier: device.identifierForVendor),
                folderName(device: device.name, identifier: nil)]
    }

    /// The day comes from the file's name, since files that came back from iCloud can all have the same date. A file with
    /// another kind of name was put there by someone.
    static func oldBackups(among backups: [BackupFile], folders: Set<String>) -> [BackupFile] {
        func name(_ backup: BackupFile) -> String { backup.url.deletingPathExtension().lastPathComponent }
        return backups
            .filter { folders.contains($0.deviceName) && name($0).prefixMatch(of: #/\d{4}-\d{2}-\d{2}/#) != nil }
            .sorted { name($0) > name($1) }
            .dropFirst(keptBackups)
            .map { $0 }
    }

    private static func deleteOldBackups(in folder: URL, folders: Set<String>) {
        do {
            for backup in oldBackups(among: try readBackups(in: folder, downloads: false).backups, folders: folders) {
                try FileManager.default.removeItem(at: backup.url)
            }
        } catch {
            os_log(.error, log: log, "Deleting old backups failed: %{public}@", error.localizedDescription)
        }
    }
}

// MARK: - Writing

extension BackupFileStore {
    private static let unknownDeviceName = "Unknown Device"
    private static let restoreDayKey = "backup.restoreDay"

    /// Writes today's backup and reads the list again. The closures are called on the main queue.
    func create(
        data: @escaping () throws -> Data,
        onSuccess: @escaping (URL) -> Void = { _ in },
        onError: @escaping (Error) -> Void
    ) {
        Self.create(data: data) { result in
            switch result {
            case .success(let url):
                self.fetchBackups()
                onSuccess(url)
            case .failure(let error):
                onError(error)
            }
        }
    }

    /// Writes today's backup into this device's subfolder. `data` is called in the background, and only once there is a
    /// folder to write to; `completion` is called on the main queue.
    static func create(data: @escaping () throws -> Data, completion: @escaping (Result<URL, Error>) -> Void) {
        Task { @MainActor in
            let name = folderName(device: UIDevice.current.name, identifier: UIDevice.current.identifierForVendor)
            let folders = ownFolders
            let deletesOldBackups = UserDefaults.standard.bool(forKey: deletesOldBackupsKey)
            do {
                let folder = try await ICloudBackupFolder.url()
                let url = try await Task.detached(priority: .userInitiated) {
                    let deviceFolder = try makeDeviceFolder(named: name, in: folder)
                    let url = try writeBackup(data: data(), directory: deviceFolder)
                    copyWorkoutMedia(forBackupsIn: deviceFolder, backups: folder)
                    if deletesOldBackups { deleteOldBackups(in: folder, folders: folders) }
                    return url
                }.value
                completion(.success(url))
            } catch {
                os_log(.error, log: log, "Writing a backup failed: %{public}@", error.localizedDescription)
                completion(.failure(error))
            }
        }
    }

    /// The backup is complete without them, and the next one tries again.
    private static func copyWorkoutMedia(forBackupsIn deviceFolder: URL, backups: URL) {
        do {
            let folder = ICloudWorkoutMedia.folder(ofDevice: deviceFolder.lastPathComponent, backups: backups)
            try ICloudWorkoutMedia.update(folder, from: .shared)
        } catch {
            os_log(.error, log: log, "Copying photos and videos to iCloud failed: %{public}@", error.localizedDescription)
        }
    }

    private static func makeDeviceFolder(named name: String, in folder: URL) throws -> URL {
        let fileManager = FileManager.default
        do {
            let deviceFolder = folder.appendingPathComponent(name, isDirectory: true)
            try fileManager.createDirectory(at: deviceFolder, withIntermediateDirectories: true)
            return deviceFolder
        } catch {
            os_log(.error, log: log, "Creating this device's folder failed: %{public}@", error.localizedDescription)
            let deviceFolder = folder.appendingPathComponent(unknownDeviceName, isDirectory: true)
            try fileManager.createDirectory(at: deviceFolder, withIntermediateDirectories: true)
            return deviceFolder
        }
    }

    /// The name of a device's subfolder. iOS calls every iPhone "iPhone" here and there is one backup a day, so without
    /// the identifier a new phone's first backup would replace the old phone's.
    static func folderName(device: String, identifier: UUID?) -> String {
        let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.illegalCharacters)
        var name = ""
        for character in device {
            if character.isNewline || character == "\t" {
                name += " "
            } else {
                name.unicodeScalars.append(contentsOf: character.unicodeScalars.filter { !forbidden.contains($0) })
            }
        }
        // An empty name, "." and ".." would lead to another folder than a subfolder.
        if name.allSatisfy({ $0 == " " || $0 == "." }) {
            name = unknownDeviceName
        }
        guard let identifier else { return name }
        return "\(name) \(identifier.uuidString.prefix(4))"
    }

    /// Writes the backup of the day, over an earlier one of the same day.
    static func writeBackup(
        data: Data,
        directory: URL,
        date: Date = Date(),
        defaults: UserDefaults = .standard
    ) throws -> URL {
        let day = dayName(of: date)
        let isDayOfRestore = defaults.string(forKey: restoreDayKey) == day
        let url = directory
            .appendingPathComponent(isDayOfRestore ? "\(day) after restore" : day)
            .appendingPathExtension(LiteweightBackup.backupFilenameExtension)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// To be called after a restore. The day's file is then the only copy of what the restore replaced, so later
    /// backups of the day go to a second file.
    static func noteRestore(date: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(dayName(of: date), forKey: restoreDayKey)
    }

    /// The day where the person is, like "2026-12-23". The ISO style ignores the person's calendar and region.
    private static func dayName(of date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }
}
