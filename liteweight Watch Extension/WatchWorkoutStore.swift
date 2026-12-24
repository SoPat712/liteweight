// The workout on the Watch as it is stored, with the changes that still have to reach the phone.

import CryptoKit
import Foundation
import os.log
#if !os(watchOS)
// The unit tests compile this file against the phone app's copy of the shared types.
@testable import liteweight
#endif

/// Durable watch-side projection and at-least-once event outbox. HealthKit
/// owns sensor samples; this store owns the workout the user is editing.
final class WatchWorkoutStore {
    static let shared = WatchWorkoutStore()
    static let libraryDidChange = Notification.Name("WatchWorkoutStore.libraryDidChange")
    static let persistenceDidFail = Notification.Name("WatchWorkoutStore.persistenceDidFail")
    enum SnapshotReceipt: Equatable { case rejected, unchanged, changed }

    private struct Checkpoint {
        let state: WatchWorkoutPersistedState
        let library: WatchWorkoutLibrary
        let libraryGeneration: UInt64
    }

    private let defaults: UserDefaults
    private let defaultsKey: String
    private let encode: (WatchWorkoutPersistedState) -> Data?
    // Readers only acquire this lock to retain an immutable value. In
    // particular, no encoder, event replay, notification or I/O runs under it.
    private let lock = NSLock()
    private var state: WatchWorkoutPersistedState
    private var cachedLibrary: WatchWorkoutLibrary
    private var cachedHistoryIndex: WatchWorkoutHistoryIndex
    private var cachedLibraryVersion: UInt64 = 0
    private let libraryURL: URL
    private let mutationQueue = DispatchQueue(label: "liteweight.watchStore.mutations", qos: .userInitiated)
    private let persistenceQueue = DispatchQueue(label: "liteweight.watchStore.persistence", qos: .utility)
    private let debounceInterval: TimeInterval

    // Mutation-queue owned. The base excludes unacknowledged library events;
    // replaying those once produces cachedLibrary, never in a reader's getter.
    private var baseLibrary: WatchWorkoutLibrary
    private var libraryGeneration: UInt64 = 0
    // Persistence-queue owned. A single writer gives checkpoints durable order.
    private var pendingCheckpoint: Checkpoint?
    private var pendingWrite: DispatchWorkItem?
    private var pendingWriteID: UUID?
    private var pendingWriteDeadline: DispatchTime?
    private var persistedLibraryGeneration: UInt64 = 0
    private var persistedLibrary: WatchWorkoutLibrary?
    private var persistedState: WatchWorkoutPersistedState?

    init(
        defaults: UserDefaults = .standard,
        defaultsKey: String = "watchWorkoutStore.v1",
        libraryURL: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WatchWorkoutLibrary.json"),
        debounceInterval: TimeInterval = 0.25,
        loadLibrarySynchronously: Bool = false,
        bundledLibrary: @escaping () -> WatchWorkoutLibrary = {
            #if os(watchOS)
            WatchBundledLibrary.load()
            #else
            WatchWorkoutLibrary(generatedAt: .distantPast, exercises: [], savedWorkouts: [], history: [], weightUnit: .kilogram)
            #endif
        },
        encode: @escaping (WatchWorkoutPersistedState) -> Data? = { WatchWorkoutWire.encode($0) }
    ) {
        self.libraryURL = libraryURL
        self.defaults = defaults
        self.defaultsKey = defaultsKey
        self.debounceInterval = debounceInterval
        self.encode = encode
        let restored = defaults.data(forKey: defaultsKey)
            .flatMap { WatchWorkoutWire.decode(WatchWorkoutPersistedState.self, from: $0) }
        var restoredState = restored ?? WatchWorkoutPersistedState()
        if var snapshot = restoredState.snapshot, snapshot.isFinished == nil {
            // Older active projections could carry an editable end date. Only
            // a durable finish event makes an ambiguous legacy record terminal.
            snapshot.isFinished = restoredState.outbox.contains {
                $0.workoutID == snapshot.workoutID && $0.kind == .workoutFinished
            }
            restoredState.snapshot = snapshot
        }
        state = restoredState
        persistedState = restored
        let clock = defaults.dictionary(forKey: defaultsKey + ".libraryClock")
        let initialUnit = (clock?["weightUnit"] as? String).flatMap(WatchWorkoutWeightUnit.init(rawValue:))
            ?? restoredState.snapshot?.weightUnit
            ?? (Locale.current.measurementSystem == .us ? .pound : .kilogram)
        let initialBase = WatchWorkoutLibrary(generatedAt: .distantPast, exercises: [], savedWorkouts: [],
                                             history: [], weightUnit: initialUnit)
        baseLibrary = initialBase
        let initialLibrary = Self.applyingLibraryEvents(restoredState.outbox, to: initialBase)
        cachedLibrary = initialLibrary
        cachedHistoryIndex = WatchWorkoutHistoryIndex(history: initialLibrary.history)
        // The large JSON file and the bundled picker never load on the scene's
        // main-thread read path. Mutations/barriers queue behind hydration.
        // The synchronous option is for deterministic storage-only tests.
        if loadLibrarySynchronously { hydrateLibrary(bundledLibrary: bundledLibrary) }
        else { mutationQueue.async { self.hydrateLibrary(bundledLibrary: bundledLibrary) } }
    }

    private func hydrateLibrary(bundledLibrary: () -> WatchWorkoutLibrary) {
        let onDisk = (try? Data(contentsOf: libraryURL))
            .flatMap { WatchWorkoutWire.decode(WatchWorkoutLibrary.self, from: $0) }
        var base = (onDisk ?? bundledLibrary()).removingHistoryMedia()
        if onDisk != nil, let clock = defaults.dictionary(forKey: defaultsKey + ".libraryClock"),
           let generatedAt = clock["generatedAt"] as? Date, generatedAt >= base.generatedAt {
            base.generatedAt = generatedAt
            base.revision = (clock["revision"] as? NSNumber)?.int64Value ?? base.revision
        }
        baseLibrary = base
        // Initialization precedes every persistence job on the mutation queue.
        persistedLibrary = onDisk
        if let onDisk { cacheHistoryMedia(onDisk) }
        let pendingHistory = read { state.outbox }.filter { $0.kind == .workoutFinished }.compactMap(\.snapshot)
        if !pendingHistory.isEmpty {
            var pendingLibrary = base
            pendingLibrary.history = pendingHistory
            cacheHistoryMedia(pendingLibrary)
        }
        let library = Self.applyingLibraryEvents(read { state.outbox }, to: base)
        let index = WatchWorkoutHistoryIndex(history: library.history)
        lock.lock()
        cachedLibrary = library
        cachedHistoryIndex = index
        cachedLibraryVersion &+= 1
        lock.unlock()
        NotificationCenter.default.post(name: Self.libraryDidChange, object: self)
        if let onDisk, onDisk != onDisk.removingHistoryMedia() {
            libraryGeneration = 1
            schedulePersistence(checkpoint(), immediately: false)
        }
    }

    private func read<Value>(_ body: () -> Value) -> Value {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    private func checkpoint() -> Checkpoint {
        Checkpoint(state: read { state }, library: baseLibrary, libraryGeneration: libraryGeneration)
    }

    /// Mutation callers serialize without blocking readers. Publication happens
    /// before asynchronous persistence; failed checkpoints remain pending and
    /// are reported, and transport must flush before sending their events.
    private func commit<Result>(immediately: Bool = false,
                                _ mutation: (inout WatchWorkoutPersistedState) throws -> Result) rethrows -> Result {
        var candidate = read { state }
        let result = try mutation(&candidate)
        lock.lock()
        state = candidate
        lock.unlock()
        schedulePersistence(checkpoint(), immediately: immediately)
        return result
    }

    func snapshot() -> WatchWorkoutSnapshot? { read { state.snapshot } }
    func pendingEvents() -> [WatchWorkoutEvent] { read { state.outbox } }
    func library() -> WatchWorkoutLibrary { read { cachedLibrary } }
    /// The version last received, also when it brought nothing new. Answers on this store's own queue.
    func readLibraryRevision(_ use: @escaping (Int64?) -> Void) {
        mutationQueue.async { use(self.baseLibrary.revision) }
    }
    func libraryPresentation() -> (library: WatchWorkoutLibrary, historyIndex: WatchWorkoutHistoryIndex, version: UInt64) {
        read { (cachedLibrary, cachedHistoryIndex, cachedLibraryVersion) }
    }

    /// Newer revisions win; duplicate transports advance the watermark without
    /// invalidating the UI. Even watermark-only updates are durably ordered.
    @discardableResult
    func replaceSnapshot(_ snapshot: WatchWorkoutSnapshot, fromPhone: Bool = false) throws -> SnapshotReceipt {
        mutationQueue.sync {
            let current = read { state }
            if current.terminalWorkoutIDs?.contains(snapshot.workoutID) == true,
               fromPhone || snapshot.isFinished != true { return .rejected }
            let acknowledged = fromPhone ? (current.acknowledgedSequences?[snapshot.workoutID.uuidString] ?? 0) : 0
            guard snapshot.canReplace(current.snapshot, acknowledgedSequence: acknowledged) else { return .rejected }
            let unchanged = current.snapshot.map(WatchSyncContent.workoutContent) == WatchSyncContent.workoutContent(snapshot)
            commit { $0.snapshot = snapshot }
            return unchanged ? .unchanged : .changed
        }
    }

    /// The phone ignores numbers it has already seen for a workout. A reinstalled app or a new Watch starts at the
    /// current time, so its edits count as newer than those of the one before.
    private static func advanceSequence(_ state: inout WatchWorkoutPersistedState) throws {
        guard state.nextSequence < Int64.max else { throw WatchWorkoutPersistenceError.sequenceOverflow }
        state.nextSequence = state.nextSequence == 0 ? Int64(Date().timeIntervalSince1970 * 1_000) : state.nextSequence + 1
    }

    @discardableResult
    func commitEvent(
        snapshotChange: WatchWorkoutSnapshotChange,
        requiresImmediatePersistence: Bool = false,
        makeEvent: (Int64, WatchWorkoutSnapshot?) -> WatchWorkoutEvent
    ) throws -> WatchWorkoutEvent {
        try mutationQueue.sync {
            var candidate = read { state }
            try Self.advanceSequence(&candidate)
            if case .replace(let snapshot) = snapshotChange { candidate.snapshot = snapshot }
            let event = WatchWorkoutPersistence.append(makeEvent(candidate.nextSequence, candidate.snapshot),
                                                       to: &candidate)
            if event.kind == .workoutFinished || event.kind == .workoutDiscarded {
                WatchWorkoutPersistence.markTerminal(event.workoutID, in: &candidate)
            }
            let immediate = requiresImmediatePersistence ||
                [.workoutCreated, .setCompletionChanged, .workoutFinished, .workoutDiscarded,
                 .savedWorkoutUpserted, .savedWorkoutDeleted].contains(event.kind)
            if immediate {
                // Discrete Save/Log/Finish actions keep their durable success
                // boundary. Only the mutation/session queue waits; readers and
                // SwiftUI never wait for this encoder or its disk writes.
                try persistImmediately(candidate)
            }
            lock.lock()
            state = candidate
            lock.unlock()
            if Self.isLibraryEvent(event) { rebuildLibrary() }
            if !immediate { schedulePersistence(checkpoint(), immediately: false) }
            return event
        }
    }

    func acknowledge(eventIDs: [UUID]) throws {
        guard !eventIDs.isEmpty else { return }
        mutationQueue.sync {
            let ids = Set(eventIDs)
            let acknowledged = read { state.outbox }.filter { ids.contains($0.id) }
            guard !acknowledged.isEmpty else { return }
            if acknowledged.contains(where: Self.isLibraryEvent) {
                // Fold only ACKed events into the base. They were flushed before
                // transmission. Write this base BEFORE removing their outbox
                // copies, so a crash between files can only replay a duplicate.
                let next = Self.applyingLibraryEvents(acknowledged, to: baseLibrary)
                if !next.hasSameContent(as: baseLibrary) {
                    baseLibrary = next
                    libraryGeneration &+= 1
                }
            }
            commit(immediately: true) { WatchWorkoutPersistence.acknowledge(eventIDs: eventIDs, in: &$0) }
            if acknowledged.contains(where: Self.isLibraryEvent) { rebuildLibrary() }
        }
    }

    func clear() throws {
        mutationQueue.sync {
            let hadLibraryEvents = read { state.outbox }.contains(where: Self.isLibraryEvent)
            commit(immediately: true) {
                if let id = $0.snapshot?.workoutID { WatchWorkoutPersistence.markTerminal(id, in: &$0) }
                $0.snapshot = nil
                $0.outbox.removeAll()
            }
            if hadLibraryEvents { rebuildLibrary() }
        }
    }

    func clearSnapshot() throws {
        mutationQueue.sync {
            commit(immediately: true) {
                if let id = $0.snapshot?.workoutID { WatchWorkoutPersistence.markTerminal(id, in: &$0) }
                $0.snapshot = nil
            }
        }
    }

    func isTerminalWorkout(_ workoutID: UUID) -> Bool {
        read { state.terminalWorkoutIDs?.contains(workoutID) == true }
    }

    func shouldDiscardRecoveredWorkout(_ workoutID: UUID) -> Bool {
        read {
            let pending = state.outbox.filter { $0.workoutID == workoutID }
            if pending.contains(where: { $0.kind == .workoutDiscarded }) { return true }
            // A finished projection still owns finalization. An archived finish
            // or discard must never acquire a new editable recovery placeholder.
            if state.snapshot?.workoutID == workoutID, state.snapshot?.isFinished == true { return false }
            return state.terminalWorkoutIDs?.contains(workoutID) == true ||
                pending.contains(where: { $0.kind == .workoutFinished })
        }
    }

    func rememberTerminalWorkout(_ workoutID: UUID) {
        mutationQueue.sync {
            commit(immediately: true) { WatchWorkoutPersistence.markTerminal(workoutID, in: &$0) }
        }
    }

    /// Recovery has either found the saved Health workout or exhausted session
    /// recovery. Archive atomically with any failure receipt, keeping the finish
    /// outbox intact. Encoding failure leaves the finished projection retryable.
    @discardableResult
    func reconcileFinishedSnapshot(workoutID: UUID, healthWorkoutSaved: Bool,
                                   failureMessage: String = "Not saved to Apple Health. The workout is still saved in liteweight.",
                                   at date: Date = Date()) throws -> Bool {
        try mutationQueue.sync {
            var candidate = read { state }
            guard let snapshot = candidate.snapshot, snapshot.workoutID == workoutID,
                  snapshot.isFinished == true else { return false }
            if !healthWorkoutSaved, !snapshot.isHealthTestWorkout,
               !candidate.outbox.contains(where: { $0.workoutID == workoutID && $0.kind == .workoutFailed && $0.snapshot?.isFinishedRecord == true }) {
                try Self.advanceSequence(&candidate)
                candidate.outbox.append(WatchWorkoutEvent(
                    workoutID: workoutID, sequence: candidate.nextSequence, kind: .workoutFailed,
                    startDate: snapshot.startDate, endDate: snapshot.endDate, title: failureMessage,
                    weightUnit: snapshot.weightUnit, snapshot: Self.compactSnapshot(snapshot),
                    fieldChanges: WatchWorkoutFieldChanges(), createdAt: date))
            }
            WatchWorkoutPersistence.markTerminal(workoutID, in: &candidate)
            candidate.snapshot = nil
            try persistImmediately(candidate)
            lock.lock()
            state = candidate
            lock.unlock()
            return true
        }
    }

    private func persistImmediately(_ candidate: WatchWorkoutPersistedState) throws {
        let checkpoint = Checkpoint(state: candidate, library: baseLibrary, libraryGeneration: libraryGeneration)
        try persistenceQueue.sync {
            try self.persistCheckpoint(checkpoint)
            self.pendingWrite?.cancel()
            self.pendingWrite = nil
            self.pendingWriteID = nil
            self.pendingWriteDeadline = nil
            self.pendingCheckpoint = nil
        }
    }

    static func compactSnapshot(_ snapshot: WatchWorkoutSnapshot) -> WatchWorkoutSnapshot {
        var copy = snapshot
        copy.library = nil
        for index in copy.exercises.indices {
            let exercise = copy.exercises[index]
            if exercise.imageData != nil {
                copy.exercises[index].imageURL = WatchWorkoutLibrary.historyMediaURL(for: exercise).absoluteString
            }
            copy.exercises[index].imageData = nil
        }
        return copy
    }

    func replaceLibrary(_ incoming: WatchWorkoutLibrary) throws {
        mutationQueue.sync {
            guard incoming.schemaVersion <= WatchWorkoutWire.schemaVersion,
                  incoming.generatedAt >= baseLibrary.generatedAt else { return }
            if let previous = baseLibrary.revision, let revision = incoming.revision, revision <= previous { return }
            cacheHistoryMedia(incoming)
            let compact = incoming.removingHistoryMedia()
            let changed = !compact.hasSameContent(as: baseLibrary)
            baseLibrary = compact
            if changed {
                libraryGeneration &+= 1
                rebuildLibrary()
            }
            schedulePersistence(checkpoint(), immediately: false)
        }
    }

    private static func isLibraryEvent(_ event: WatchWorkoutEvent) -> Bool {
        [.savedWorkoutUpserted, .savedWorkoutDeleted, .workoutFinished].contains(event.kind)
    }

    private static func applyingLibraryEvents(_ events: [WatchWorkoutEvent], to base: WatchWorkoutLibrary) -> WatchWorkoutLibrary {
        var library = base
        for event in events.filter(isLibraryEvent).sorted(by: { $0.sequence < $1.sequence }) {
            if event.kind == .savedWorkoutUpserted, let saved = event.savedWorkout {
                library.savedWorkouts.removeAll { $0.id == saved.id }
                library.savedWorkouts.append(saved)
            } else if event.kind == .savedWorkoutDeleted {
                library.savedWorkouts.removeAll { $0.id == event.workoutID }
            } else if event.kind == .workoutFinished, let snapshot = event.snapshot {
                library.history.removeAll { $0.workoutID == snapshot.workoutID }
                library.history.insert(snapshot, at: 0)
            }
        }
        library.history.sort { ($0.endDate ?? $0.startDate) > ($1.endDate ?? $1.startDate) }
        return library.removingHistoryMedia()
    }

    private func rebuildLibrary() {
        let next = Self.applyingLibraryEvents(read { state.outbox }, to: baseLibrary)
        guard !next.hasSameContent(as: read { cachedLibrary }) else { return }
        let index = WatchWorkoutHistoryIndex(history: next.history)
        lock.lock()
        cachedLibrary = next
        cachedHistoryIndex = index
        cachedLibraryVersion &+= 1
        lock.unlock()
        NotificationCenter.default.post(name: Self.libraryDidChange, object: self)
    }

    func cacheHistoryMedia(from snapshot: WatchWorkoutSnapshot) {
        let library = WatchWorkoutLibrary(generatedAt: snapshot.updatedAt, exercises: [], savedWorkouts: [],
            history: [snapshot], weightUnit: snapshot.weightUnit ?? .kilogram)
        cacheHistoryMedia(library)
    }

    private func cacheHistoryMedia(_ library: WatchWorkoutLibrary) {
        let media = library.historyMediaForCaching
        guard !media.isEmpty else { return }
        persistenceQueue.async {
            let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("ExerciseMedia", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                for entry in media {
                    let key = SHA256.hash(data: Data(entry.url.absoluteString.utf8))
                        .map { String(format: "%02x", $0) }.joined()
                    let url = directory.appendingPathComponent(key)
                    if !FileManager.default.fileExists(atPath: url.path) {
                        try entry.data.write(to: url, options: .atomic)
                    }
                }
            } catch {
                os_log("Could not cache historical exercise media: %@", type: .error, error.localizedDescription)
            }
        }
    }

    private func schedulePersistence(_ checkpoint: Checkpoint, immediately: Bool) {
        persistenceQueue.async {
            self.pendingCheckpoint = checkpoint
            self.pendingWrite?.cancel()
            let id = UUID()
            self.pendingWriteID = id
            let now = DispatchTime.now()
            let latestDeadline = self.pendingWriteDeadline ?? (now + max(1, self.debounceInterval))
            self.pendingWriteDeadline = latestDeadline
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.pendingWriteID == id else { return }
                self.pendingWrite = nil
                self.pendingWriteID = nil
                self.pendingWriteDeadline = nil
                do { try self.persistPendingCheckpoint() }
                catch {
                    NotificationCenter.default.post(name: Self.persistenceDidFail, object: self,
                                                    userInfo: ["error": error])
                }
            }
            self.pendingWrite = work
            // Continuous Crown travel must still checkpoint at least once a
            // second, rather than indefinitely postponing the trailing write.
            let deadline = immediately ? now : min(now + self.debounceInterval, latestDeadline)
            self.persistenceQueue.asyncAfter(deadline: deadline, execute: work)
        }
    }

    /// A transport barrier, also useful to test ordering without timers. It
    /// returns exactly the outbox whose complete checkpoint has been written.
    /// Completion runs on the persistence queue; callers hop to their own queue.
    func flushPersistence(completion: @escaping (Result<[WatchWorkoutEvent], Error>) -> Void) {
        mutationQueue.async {
            let checkpoint = self.checkpoint()
            self.persistenceQueue.async {
                self.pendingWrite?.cancel()
                self.pendingWrite = nil
                self.pendingWriteID = nil
                self.pendingWriteDeadline = nil
                self.pendingCheckpoint = checkpoint
                do {
                    try self.persistPendingCheckpoint()
                    completion(.success(checkpoint.state.outbox))
                } catch {
                    NotificationCenter.default.post(name: Self.persistenceDidFail, object: self,
                                                    userInfo: ["error": error])
                    completion(.failure(error))
                }
            }
        }
    }

    private func persistPendingCheckpoint() throws {
        guard let checkpoint = pendingCheckpoint else { return }
        try persistCheckpoint(checkpoint)
        pendingCheckpoint = nil
    }

    private func persistCheckpoint(_ checkpoint: Checkpoint) throws {
        // Encode before doing any I/O. A failed encoding never drops a durable
        // event; a failed library write never advances the ACK checkpoint.
        let stateChanged = persistedState != checkpoint.state
        let data: Data?
        if stateChanged {
            guard let encoded = encode(checkpoint.state) else { throw WatchWorkoutPersistenceError.encodingFailed }
            data = encoded
        } else { data = nil }
        if persistedLibraryGeneration != checkpoint.libraryGeneration {
            if persistedLibrary?.hasSameContent(as: checkpoint.library) != true {
                guard let data = WatchWorkoutWire.encode(checkpoint.library) else { throw WatchWorkoutPersistenceError.encodingFailed }
                try FileManager.default.createDirectory(at: libraryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: libraryURL, options: .atomic)
                persistedLibrary = checkpoint.library
            }
            persistedLibraryGeneration = checkpoint.libraryGeneration
        }
        var clock: [String: Any] = ["generatedAt": checkpoint.library.generatedAt,
                                    "weightUnit": checkpoint.library.weightUnit.rawValue]
        if let revision = checkpoint.library.revision { clock["revision"] = NSNumber(value: revision) }
        if !NSDictionary(dictionary: clock).isEqual(to: defaults.dictionary(forKey: defaultsKey + ".libraryClock") ?? [:]) {
            defaults.set(clock, forKey: defaultsKey + ".libraryClock")
        }
        if let data {
            defaults.set(data, forKey: defaultsKey)
            persistedState = checkpoint.state
        }
    }
}

/// Built once with each library projection, off the reader lock. Selecting the
/// prior exercise for an active workout happens once per workout/date, and set
/// rows then use two dictionary lookups instead of filtering/sorting history.
struct WatchWorkoutHistoryIndex {
    struct Entry {
        let workoutID: UUID
        let startDate: Date
        let endDate: Date?
        let weightUnit: WatchWorkoutWeightUnit?
        let exercise: WatchWorkoutExercise
        let completedSets: [Int: WatchWorkoutSet]
    }

    private var entries: [UUID: [Entry]] = [:]
    private var finishedEntries: [UUID: [Entry]] = [:]

    init(history: [WatchWorkoutSnapshot]) {
        for workout in history.sorted(by: { $0.startDate > $1.startDate }) {
            var seen = Set<UUID>()
            for exercise in workout.exercises {
                guard let id = exercise.exerciseUuid, seen.insert(id).inserted else { continue }
                var sets: [Int: WatchWorkoutSet] = [:]
                for set in exercise.sets where set.completed && sets[set.order] == nil { sets[set.order] = set }
                let entry = Entry(workoutID: workout.workoutID, startDate: workout.startDate,
                    endDate: workout.endDate, weightUnit: workout.weightUnit, exercise: exercise, completedSets: sets)
                entries[id, default: []].append(entry)
                if workout.isFinishedRecord { finishedEntries[id, default: []].append(entry) }
            }
        }
        for id in Array(finishedEntries.keys) {
            finishedEntries[id]?.sort { ($0.endDate ?? $0.startDate) > ($1.endDate ?? $1.startDate) }
        }
    }

    func latestFinishedExercises(excluding workoutID: UUID) -> [UUID: Entry] {
        finishedEntries.compactMapValues { $0.first { $0.workoutID != workoutID } }
    }

    func previousExercises(for snapshot: WatchWorkoutSnapshot) -> [UUID: Entry] {
        var result: [UUID: Entry] = [:]
        for (id, history) in entries {
            var lower = 0
            var upper = history.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if history[middle].startDate >= snapshot.startDate { lower = middle + 1 }
                else { upper = middle }
            }
            while lower < history.count, history[lower].workoutID == snapshot.workoutID { lower += 1 }
            if lower < history.count { result[id] = history[lower] }
        }
        return result
    }
}
