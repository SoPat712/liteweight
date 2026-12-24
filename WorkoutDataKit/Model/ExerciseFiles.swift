// Where the bundled exercise list is, and reading and writing files with exercises.

import Foundation
import os

public enum ExerciseFiles {
    private final class BundleMarker {}

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "WorkoutDataKit",
        category: "Exercises"
    )

    public static let folder: URL = {
        let bundle = Bundle(for: BundleMarker.self)
        return (bundle.resourceURL ?? bundle.bundleURL)
            .appendingPathComponent("everkinetic-data", isDirectory: true)
    }()

    public static let catalog: URL = folder.appendingPathComponent("exercises.json", isDirectory: false)

    public static func read(_ url: URL) throws -> [Exercise] {
        try JSONDecoder().decode([Exercise].self, from: Data(contentsOf: url))
    }

    /// The person's own exercises for the start of the app. A file that can't be read gives an empty
    /// list, since the app has to start, and stays as it is so that nothing in it is lost.
    public static func readOwn(_ url: URL?) -> [Exercise] {
        guard let url else { return [] }
        do {
            return try read(url)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            logger.error("Own exercises can't be read: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    /// Replaces the file with these exercises, or leaves it as it was when that fails.
    public static func write(_ exercises: [Exercise], to url: URL) throws {
        try JSONEncoder().encode(exercises).write(to: url, options: .atomic)
    }
}
