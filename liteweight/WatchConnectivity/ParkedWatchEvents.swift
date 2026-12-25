// Changes made on the Watch that the database refused, kept until they can be stored.

import Foundation
import WorkoutDataKit

/// The Watch sends its changes one after the other, each once the iPhone has confirmed the one before. A change that can
/// never be saved would hold up all later ones, so it is kept in a file here and confirmed. It gets further chances after
/// later changes, which may have brought what was missing.
///
/// Only to be used on the main thread.
final class ParkedWatchEvents {
    /// So many refused changes mean that something else is wrong, and then they are better off waiting on the Watch.
    static let limit = 200
    static let lifetime: TimeInterval = 30 * 24 * 3600

    private(set) var events: [WatchWorkoutEvent]
    private let url: URL

    init(url: URL, now: Date = Date()) {
        self.url = url
        let stored = (try? Data(contentsOf: url)).flatMap { WatchWorkoutWire.decode([WatchWorkoutEvent].self, from: $0) }
        events = (stored ?? []).filter { now.timeIntervalSince($0.createdAt) < Self.lifetime }
    }

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("liteweight", isDirectory: true)
            .appendingPathComponent("watch-parked-events-v1.json", isDirectory: false)
    }

    /// Whether the database refused the values, which it would do again. A full disk or a locked iPhone are over at some
    /// point, and the Watch tries again by itself.
    static func isRefusal(_ error: Error) -> Bool {
        error is WorkoutValidationError || (error as? CocoaError)?.isValidationError == true
    }

    func contains(_ id: UUID) -> Bool {
        events.contains { $0.id == id }
    }

    /// Returns once the change is on the disk, because the Watch deletes its copy after the confirmation.
    func park(_ event: WatchWorkoutEvent) throws {
        guard !contains(event.id) else { return }
        guard events.count < Self.limit else { throw CocoaError(.fileWriteOutOfSpace) }
        var event = event
        // Pictures and the library are only copies of what the iPhone has.
        event.snapshot?.library = nil
        if let exercises = event.snapshot?.exercises {
            event.snapshot?.exercises = exercises.map { exercise in
                var exercise = exercise
                exercise.imageData = nil
                return exercise
            }
        }
        try write(events + [event])
    }

    func remove(_ id: UUID) {
        remove { $0.id == id }
    }

    func removeChanges(of workoutID: UUID, before sequence: Int64) {
        remove { $0.workoutID == workoutID && $0.sequence < sequence }
    }

    private func remove(where isDone: (WatchWorkoutEvent) -> Bool) {
        guard events.contains(where: isDone) else { return }
        let remaining = events.filter { !isDone($0) }
        do {
            try write(remaining)
        } catch {
            // Back after the next start, they are recognized as old by their identifiers and sequence.
            events = remaining
        }
    }

    private func write(_ events: [WatchWorkoutEvent]) throws {
        guard let data = WatchWorkoutWire.encode(events) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        self.events = events
    }
}
