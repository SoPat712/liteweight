// Opens the workout database, and brings the data over from the old one the first time.

import CoreData

public final class WorkoutStore {
    /// Loaded once: with a second copy of the model, Core Data no longer knows which entity belongs to a class.
    public static let model: NSManagedObjectModel = {
        guard let url = Bundle(for: WorkoutStore.self).url(forResource: "TrainingLog", withExtension: "momd"),
              let model = NSManagedObjectModel(contentsOf: url)
        else { fatalError("The model of the workout database is missing from the framework.") }
        return model
    }()

    /// Asked when the database can't be opened or imported. True: the app explains the problem, and the store stays
    /// without a database. False, or nobody to ask: the app stops.
    public static var onLoadFailure: ((Error) -> Bool)?

    public let persistentContainer: NSPersistentContainer

    public var viewContext: NSManagedObjectContext { persistentContainer.viewContext }

    /// False only after a failure that `onLoadFailure` took care of.
    public var isLoaded: Bool { !persistentContainer.persistentStoreCoordinator.persistentStores.isEmpty }

    /// Opens the database at `url`, creating it if needed. Without one, the database at `oldURL` is imported first.
    public convenience init(url: URL, importingFrom oldURL: URL? = nil) {
        self.init {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if let oldURL, try !Self.fileExists(at: url), try Self.fileExists(at: oldURL) {
                do {
                    try WorkoutImport.run(from: oldURL, to: url)
                } catch WorkoutImport.Failure.destinationExists {
                    // Another process of the app, such as an extension, was quicker.
                }
            }
            return url
        }
    }

    /// For the widgets, which may run before the app did after an update. They never create the file, because then the
    /// app would find nothing left to import. Without a file this is an empty database in memory.
    public static func openForReading(url: URL) -> WorkoutStore {
        WorkoutStore { FileManager.default.fileExists(atPath: url.path) ? url : memoryURL }
    }

    /// SQLite keeps this database in memory.
    private static let memoryURL = URL(fileURLWithPath: "/dev/null")

    private init(preparing prepare: () throws -> URL) {
        persistentContainer = NSPersistentContainer(name: "TrainingLog", managedObjectModel: Self.model)
        do {
            persistentContainer.persistentStoreDescriptions = [NSPersistentStoreDescription(url: try prepare())]
            var loadError: Error?
            persistentContainer.loadPersistentStores { _, error in loadError = error }
            if let loadError { throw loadError }
        } catch {
            guard Self.onLoadFailure?(error) == true else {
                fatalError("The workout database can't be opened: \(error)")
            }
        }
    }

    /// Unlike the method of `FileManager`, this doesn't take a file that can't be looked at for a missing one: the
    /// app would start with an empty database and never import the old one.
    static func fileExists(at url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch CocoaError.fileReadNoSuchFile {
            return false
        }
    }
}
