// Brings the training history from the old database into a new one, which only counts once it is complete.

import CoreData
import os

public enum WorkoutImport {
    public enum Failure: LocalizedError {
        case destinationExists
        case incomplete(String)

        public var errorDescription: String? {
            switch self {
            case .destinationExists:
                "There already is a workout database, so nothing was imported."
            case .incomplete(let detail):
                "The imported workout database differs from the old one (\(detail))."
            }
        }
    }

    private static let logger = Logger(subsystem: "WorkoutDataKit", category: "Import")
    private static let workoutsPerPortion = 100

    /// Creates the database at `url` with everything from the one at `oldURL`, or nothing at all.
    public static func run(from oldURL: URL, to url: URL) throws {
        let start = ContinuousClock.now
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // The app and one of its extensions may both start for the first time after an update.
        try whileLocking(folder) {
            guard try !WorkoutStore.fileExists(at: url) else { throw Failure.destinationExists }
            let newURL = url.appendingPathExtension("import")
            let copyFolder = url.appendingPathExtension("import-copy")
            try removeLeftovers(newURL, copyFolder)
            do {
                let contents = try OldWorkoutDatabase.read(oldURL, copyingTo: copyFolder)
                try write(contents, to: newURL)
                try verify(contents, at: newURL)
                try moveIntoPlace(newURL, as: url)
                log(contents, duration: ContinuousClock.now - start)
            } catch {
                try? removeLeftovers(newURL, copyFolder)
                logger.error("Import failed: \(logDescription(of: error), privacy: .public)")
                throw error
            }
        }
    }

    // MARK: - Writing

    static func write(_ contents: OldWorkoutDatabase.Contents, to url: URL) throws {
        try withStore(at: url, isReadOnly: false) { context in
            let plans = contents.plans.enumerated().map { position, plan in
                plan.insert(into: context, position: position)
            }
            try context.save()
            let planIDs = Dictionary(uniqueKeysWithValues: zip(contents.plans.map(\.uuid), plans.map(\.objectID)))
            context.reset()

            for portion in portions(of: contents.workouts) {
                try autoreleasepool {
                    for workout in portion {
                        let planID = workout.planUuid.flatMap { planIDs[$0] }
                        workout.insert(into: context, plan: planID.map { context.object(with: $0) } as? TrainingPlan)
                    }
                    try context.save()
                    context.reset()
                }
            }
        }
    }

    // MARK: - Reading back

    static func verify(_ contents: OldWorkoutDatabase.Contents, at url: URL) throws {
        try withStore(at: url, isReadOnly: true) { context in
            try verifyCounts(of: contents, in: context)

            let plans = try context.fetch(TrainingPlan.listFetchRequest).map { PlanRecord($0) }
            guard plans == contents.plans else { throw Failure.incomplete("plans") }
            context.reset()

            let ids = try autoreleasepool {
                let request: NSFetchRequest<Workout> = Workout.fetchRequest()
                return try context.fetch(request).reduce(into: [UUID: NSManagedObjectID]()) { ids, workout in
                    if let uuid = workout.uuid { ids[uuid] = workout.objectID }
                }
            }
            context.reset()

            for portion in portions(of: contents.workouts) {
                try autoreleasepool {
                    let request: NSFetchRequest<Workout> = Workout.fetchRequest()
                    request.predicate = NSPredicate(format: "SELF IN %@", portion.compactMap { ids[$0.uuid] })
                    request.relationshipKeyPathsForPrefetching = [
                        #keyPath(Workout.plan),
                        #keyPath(Workout.workoutExercises),
                        #keyPath(Workout.workoutExercises) + "." + #keyPath(WorkoutExercise.workoutSets),
                    ]
                    let found = try context.fetch(request).reduce(into: [UUID: WorkoutRecord]()) { found, workout in
                        let record = WorkoutRecord(workout)
                        found[record.uuid] = record
                    }
                    guard portion.allSatisfy({ found[$0.uuid] == $0 }) else { throw Failure.incomplete("workouts") }
                    context.reset()
                }
            }
        }
    }

    /// Everything expected is compared one by one. This finds what is there in addition.
    private static func verifyCounts(
        of contents: OldWorkoutDatabase.Contents,
        in context: NSManagedObjectContext
    ) throws {
        let planExercises = contents.plans.flatMap(\.exercises)
        let counts = [
            ("TrainingPlan", contents.plans.count),
            ("PlanExercise", planExercises.count),
            ("PlanSet", planExercises.reduce(0) { $0 + $1.sets.count }),
            ("Workout", contents.workouts.count),
            ("WorkoutExercise", contents.numberOfExercises),
            ("WorkoutSet", contents.numberOfSets),
        ]
        for (entity, expected) in counts {
            let count = try context.count(for: NSFetchRequest<NSManagedObject>(entityName: entity))
            guard count == expected else { throw Failure.incomplete("\(count) of \(expected) \(entity)") }
        }
    }

    // MARK: - Files

    /// Without a -wal file, the closed database is a single file that can be moved in one step.
    private static func withStore(
        at url: URL,
        isReadOnly: Bool,
        _ body: (NSManagedObjectContext) throws -> Void
    ) throws {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: WorkoutStore.model)
        let store = try coordinator.addPersistentStore(type: .sqlite, at: url, options: [
            NSSQLitePragmasOption: ["journal_mode": "DELETE"],
            NSReadOnlyPersistentStoreOption: isReadOnly,
        ])
        let context = NSManagedObjectContext(.privateQueue)
        context.persistentStoreCoordinator = coordinator
        context.undoManager = nil
        let result = Result { try context.performAndWait { try body(context) } }
        context.performAndWait { context.reset() }
        try coordinator.remove(store)
        try result.get()
    }

    private static func moveIntoPlace(_ newURL: URL, as url: URL) throws {
        let fileManager = FileManager.default
        for suffix in ["-wal", "-journal"] where fileManager.fileExists(atPath: newURL.path + suffix) {
            throw Failure.incomplete("\(suffix) file left")
        }
        try flushToDisk(newURL)
        // Without its database, a -wal file is worthless, and SQLite would mistake it for a part of the new one.
        for suffix in ["-wal", "-shm", "-journal"] where fileManager.fileExists(atPath: url.path + suffix) {
            try fileManager.removeItem(atPath: url.path + suffix)
        }
        // Unlike a plain rename, this never replaces a file.
        guard renamex_np(newURL.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST ? Failure.destinationExists : currentPOSIXError()
        }
        try? flushToDisk(url.deletingLastPathComponent())
    }

    /// After a power failure, the new name must not lead to a file whose contents were never written.
    private static func flushToDisk(_ url: URL) throws {
        let descriptor = open(url.path, O_RDONLY)
        guard descriptor >= 0 else { throw currentPOSIXError() }
        defer { close(descriptor) }
        guard fcntl(descriptor, F_FULLFSYNC) != -1 || fsync(descriptor) == 0 else { throw currentPOSIXError() }
    }

    private static func removeLeftovers(_ newURL: URL, _ copyFolder: URL) throws {
        let fileManager = FileManager.default
        let paths = ["", "-wal", "-shm", "-journal"].map { newURL.path + $0 } + [copyFolder.path]
        for path in paths where fileManager.fileExists(atPath: path) {
            try fileManager.removeItem(atPath: path)
        }
    }

    /// Waits until no other process imports into the folder. The system ends the lock when a process dies, and where
    /// locking isn't possible, importing still is.
    private static func whileLocking(_ folder: URL, _ body: () throws -> Void) rethrows {
        let descriptor = open(folder.path, O_RDONLY)
        defer { if descriptor >= 0 { close(descriptor) } }
        while descriptor >= 0, flock(descriptor, LOCK_EX) != 0, errno == EINTR {}
        try body()
    }

    private static func currentPOSIXError() -> Error {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    // MARK: - Helpers

    private static func portions(of workouts: [WorkoutRecord]) -> [ArraySlice<WorkoutRecord>] {
        stride(from: 0, to: workouts.count, by: workoutsPerPortion).map {
            workouts[$0..<min($0 + workoutsPerPortion, workouts.count)]
        }
    }

    /// Errors of Core Data can contain what a person typed, the ones from here don't.
    private static func logDescription(of error: Error) -> String {
        if error is Failure || error is OldWorkoutDatabase.Failure { return error.localizedDescription }
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }

    private static func log(_ contents: OldWorkoutDatabase.Contents, duration: Duration) {
        logger.notice(
            """
            Imported \(contents.plans.count) plans, \(contents.workouts.count) workouts, \
            \(contents.numberOfExercises) exercises and \(contents.numberOfSets) sets \
            in \(duration.description, privacy: .public)
            """
        )
        for repair in contents.repairs {
            logger.notice("Repaired: \(repair, privacy: .public)")
        }
    }
}

extension OldWorkoutDatabase.Contents {
    fileprivate var numberOfExercises: Int {
        workouts.reduce(0) { $0 + $1.exercises.count }
    }

    fileprivate var numberOfSets: Int {
        workouts.reduce(0) { $0 + $1.exercises.reduce(0) { $0 + $1.sets.count } }
    }
}
