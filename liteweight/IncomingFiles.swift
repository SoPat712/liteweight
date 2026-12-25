// Loads files that were opened with the app or shared to it, and announces the workouts or the backup in them.

import os.log
import UIKit
import UniformTypeIdentifiers

enum IncomingFiles {
    /// What is needed of a `UIOpenURLContext`, which can only be read on the main thread.
    struct File {
        let url: URL
        /// The file belongs to someone else and can only be read after asking for access.
        let opensInPlace: Bool
    }

    struct Contents: Equatable {
        /// CSV files with workouts from another app.
        var workoutExports: [Data] = []
        var backup: Data?
    }

    struct AccessRefusedError: LocalizedError {
        let fileName: String

        var errorDescription: String? {
            "liteweight could not access \(fileName). Try sharing the file again from Files."
        }
    }

    @MainActor
    static func load(_ urlContexts: Set<UIOpenURLContext>) {
        let files = urlContexts.map { File(url: $0.url, opensInPlace: $0.options.openInPlace) }
        Task {
            do {
                announce(try await read(files))
            } catch {
                os_log("Could not load the opened files: %@", log: .backup, type: .error, error.localizedDescription)
                post(.ImportHevyCSV, [importHevyCSVErrorUserInfoKey: error])
            }
        }
    }

    /// Reads the files in the order of their names. One unreadable file fails all of them, so nothing is imported halfway.
    /// - Parameter waitForDownload: returns once a file from iCloud Drive is on the phone.
    @concurrent
    static func read(
        _ files: [File],
        waitForDownload: @Sendable (URL) async throws -> Void = { try await ICloudBackupFolder.waitForDownload(of: $0) }
    ) async throws -> Contents {
        var contents = Contents()
        for file in sortedByName(files) {
            let (data, isExport) = try await readFile(file, waitForDownload: waitForDownload)
            if isExport {
                contents.workoutExports.append(data)
            } else if contents.backup == nil {
                contents.backup = data
            }
        }
        return contents
    }

    static func sortedByName(_ files: [File]) -> [File] {
        files.sorted {
            $0.url.lastPathComponent.localizedCaseInsensitiveCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }

    /// Whether a file holds workouts from another app; everything else is taken for a backup.
    static func isWorkoutExport(_ url: URL, contentType: UTType?) -> Bool {
        url.pathExtension.lowercased() == "csv" || contentType?.conforms(to: .commaSeparatedText) == true
    }

    @concurrent
    private static func readFile(
        _ file: File,
        waitForDownload: @Sendable (URL) async throws -> Void
    ) async throws -> (data: Data, isExport: Bool) {
        if file.opensInPlace, !file.url.startAccessingSecurityScopedResource() {
            throw AccessRefusedError(fileName: file.url.lastPathComponent)
        }
        defer {
            if file.opensInPlace {
                file.url.stopAccessingSecurityScopedResource()
            }
        }
        try await waitForDownload(file.url)
        // A backup with videos may not fit into the memory, so it stays on the disk.
        let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
        let contentType = try? file.url.resourceValues(forKeys: [.contentTypeKey]).contentType
        return (data, isWorkoutExport(file.url, contentType: contentType))
    }

    @MainActor
    private static func announce(_ contents: Contents) {
        if !contents.workoutExports.isEmpty {
            post(.ImportHevyCSV, [importHevyCSVDataUserInfoKey: contents.workoutExports])
        }
        if let backup = contents.backup {
            post(.RestoreFromBackup, [restoreFromBackupDataUserInfoKey: backup])
        }
    }

    @MainActor
    private static func post(_ name: Notification.Name, _ userInfo: [AnyHashable: Any]) {
        NotificationCenter.default.post(name: name, object: nil, userInfo: userInfo)
    }
}
