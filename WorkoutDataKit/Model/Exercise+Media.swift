// Where the pictures of an exercise come from.

import Foundation

extension Exercise {
    public static let exerciseMediaProvider = "ExerciseDB V1"
    public static let mediaAttribution = "© Gym Visual — gymvisual.com"

    public var imageURL: URL? {
        // A separately licensed bundled still may be supplied without changing
        // exercise identity. Otherwise retain the existing free-provider GIF.
        if let imageFilename,
           imageFilename.hasPrefix("catalogue/still/"),
           !imageFilename.split(separator: "/").contains("..") {
            let url = ExerciseFiles.folder.appendingPathComponent(imageFilename)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return Self.mediaURL(filename: animationFilename ?? imageFilename)
    }

    public var animationURL: URL? {
        Self.mediaURL(filename: animationFilename)
    }

    private static func mediaURL(filename: String?) -> URL? {
        guard let filename = filename, !filename.isEmpty else { return nil }
        // String path parsing only: a relative file URL asks the system for the working
        // directory on every call, and lists and launch read this for every exercise.
        let basename = ((filename as NSString).lastPathComponent as NSString).deletingPathExtension
        guard let separator = basename.firstIndex(of: "-") else { return nil }
        let exerciseID = String(basename[basename.index(after: separator)...])
        guard !exerciseID.isEmpty else { return nil }
        return URL(string: "https://static.exercisedb.dev/media/\(exerciseID).gif")
    }
}
