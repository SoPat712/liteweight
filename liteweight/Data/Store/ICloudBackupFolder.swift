// Finds the backup folder in the app's iCloud container and waits for files that are still in iCloud.

import Foundation
import os

enum ICloudBackupFolder {
    struct Unavailable: LocalizedError {
        var errorDescription: String? {
            "iCloud Drive is not available to liteweight. "
                + "Check that you are signed in to iCloud and that iCloud Drive is enabled, then try again."
        }
    }

    private struct DownloadTimeout: LocalizedError {
        var errorDescription: String? { "The file is taking too long to download from iCloud." }
    }

    private static let log = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "Backup")

    /// `Documents/Backups` in the app's iCloud container, created when it's missing.
    static func url() async throws -> URL {
        // On a queue rather than in a task: the first lookup can take long and would block one of the few threads
        // that all tasks share.
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try findOrCreateFolder() })
            }
        }
    }

    private static func findOrCreateFolder() throws -> URL {
        let fileManager = FileManager.default
        guard let container = fileManager.url(forUbiquityContainerIdentifier: nil) else {
            os_log(.error, log: log, "The iCloud container is not available")
            throw Unavailable()
        }
        let folder = container
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("Backups", isDirectory: true)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            os_log(.error, log: log, "Creating the backup folder failed: %{public}@", error.localizedDescription)
            throw error
        }
        return folder
    }

    /// Returns once the file is on the device, which is at once for a local file and for a current copy.
    static func waitForDownload(of url: URL) async throws {
        if try isOnDevice(url) { return }

        do {
            try withAccess(to: url) { try FileManager.default.startDownloadingUbiquitousItem(at: url) }
        } catch {
            os_log(.error, log: log, "Starting a download failed: %{public}@", error.localizedDescription)
            throw error
        }

        // Twice a second for 30 seconds. The sleep throws when the task is cancelled.
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(500))
            if try isOnDevice(url) { return }
        }
        os_log(.error, log: log, "A file didn't arrive from iCloud in time")
        throw DownloadTimeout()
    }

    private static func isOnDevice(_ url: URL) throws -> Bool {
        // A URL remembers the values it has read before.
        var url = url
        url.removeAllCachedResourceValues()
        let values = try withAccess(to: url) {
            try url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        }
        return values.isUbiquitousItem != true || values.ubiquitousItemDownloadingStatus == .current
    }

    /// Files opened from other apps can only be reached between these two calls.
    private static func withAccess<Value>(to url: URL, _ body: () throws -> Value) rethrows -> Value {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer {
            if hasAccess { url.stopAccessingSecurityScopedResource() }
        }
        return try body()
    }
}
