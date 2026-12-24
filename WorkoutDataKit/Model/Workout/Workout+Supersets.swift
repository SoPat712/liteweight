// Keeps supersets of a workout in order when exercises leave it.

import Foundation

extension Workout {
    /// A superset needs two exercises. When only one is left, it's an ordinary exercise again.
    public func unlinkLoneSupersetExercises() {
        let groups = Dictionary(grouping: exercises.filter { !$0.isDeleted && $0.supersetUuid != nil }) { $0.supersetUuid }
        for members in groups.values where members.count == 1 {
            members.forEach { $0.supersetUuid = nil }
        }
    }
}
