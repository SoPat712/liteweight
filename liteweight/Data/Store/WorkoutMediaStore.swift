// The photo or video of a finished workout: one file per workout, named after the workout's identifier.

import Foundation

struct WorkoutMediaStore {
    static let shared = WorkoutMediaStore(
        folder: URL.applicationSupportDirectory.appendingPathComponent("LiteweightWorkoutMedia", isDirectory: true)
    )

    let folder: URL
    var defaults: UserDefaults = .standard

    private static let removedKey = "workoutMedia.removed"

    func files() -> [UUID: URL] {
        let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )
        let named = (files ?? []).compactMap { file in Self.workoutID(of: file).map { ($0, file) } }
        return Dictionary(named, uniquingKeysWith: { first, _ in first })
    }

    func url(for workoutID: UUID) -> URL? {
        files()[workoutID]
    }

    static func workoutID(of file: URL) -> UUID? {
        UUID(uuidString: file.deletingPathExtension().lastPathComponent)
    }

    /// Moves the file in, and removes the workout's earlier photo or video only once that worked.
    @discardableResult
    func save(fileAt source: URL, for workoutID: UUID, fileExtension: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let previous = url(for: workoutID)
        // It can come from a file that someone else made, and must not lead out of the folder.
        let safeExtension = fileExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let file = folder.appendingPathComponent(workoutID.uuidString, isDirectory: false)
            .appendingPathExtension(safeExtension.isEmpty ? "bin" : safeExtension)
        if FileManager.default.fileExists(atPath: file.path) {
            _ = try FileManager.default.replaceItemAt(file, withItemAt: source)
        } else {
            try FileManager.default.moveItem(at: source, to: file)
        }
        if let previous, previous.lastPathComponent != file.lastPathComponent {
            try? FileManager.default.removeItem(at: previous)
        }
        removedWorkouts.remove(workoutID)
        return file
    }

    func remove(for workoutID: UUID) {
        guard let file = url(for: workoutID) else { return }
        try? FileManager.default.removeItem(at: file)
        removedWorkouts.insert(workoutID)
    }

    /// The workouts whose photo or video was removed here and may still be in iCloud. A file that is only missing, as on
    /// a new iPhone, is no reason to delete the copy.
    var removedWorkouts: Set<UUID> {
        get { Set((defaults.stringArray(forKey: Self.removedKey) ?? []).compactMap(UUID.init(uuidString:))) }
        nonmutating set {
            guard newValue != removedWorkouts else { return }
            defaults.set(newValue.map(\.uuidString).sorted(), forKey: Self.removedKey)
        }
    }
}
