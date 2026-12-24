// The tags that mark a set as something other than a normal working set.

import Foundation

// The raw values are stored with the workouts: renaming a case would lose the tags of saved sets.
public enum WorkoutSetTag: String, CaseIterable, Codable, Sendable {
    case warmUp
    case dropSet
    case failure

    public var title: String {
        switch self {
        case .warmUp: return "warm up"
        case .dropSet: return "drop set"
        case .failure: return "failure"
        }
    }
}
