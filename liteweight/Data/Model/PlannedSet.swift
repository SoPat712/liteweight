// What a set of a saved workout or a shared routine plans, and the line that sums up all sets of an exercise.

import Foundation
import WorkoutDataKit

struct PlannedSet: Equatable {
    var tag: WorkoutSetTag?
    var minRepetitions: Int16?
    var maxRepetitions: Int16?
    /// In seconds.
    var duration: TimeInterval?
    /// In meters.
    var distance: Double?
}

extension PlanSet {
    func planned(defaults: UserDefaults = .standard) -> PlannedSet {
        PlannedSet(
            tag: tagValue,
            minRepetitions: minRepetitionsValue,
            maxRepetitions: maxRepetitionsValue,
            duration: durationValue,
            distance: SetTrackingPreferences.routineDistance(for: uuid, defaults: defaults)
        )
    }
}

extension Array where Element == PlannedSet {
    /// "Warm-up + 3 × 5 · rest 3:00"
    func summary(rest: TimeInterval?, unit: WeightUnit) -> String {
        let warmUps = filter { $0.tag == .warmUp }.count
        let sets = [
            warmUps == 0 ? nil : warmUps == 1 ? "Warm-up" : "\(warmUps) warm-ups",
            Self.summary(of: filter { $0.tag != .warmUp }, unit: unit),
        ].compactMap { $0 }.joined(separator: " + ")
        let rest = rest.map { "rest " + SetTrackingType.durationText($0) }
        return [sets, rest].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func summary(of sets: [PlannedSet], unit: WeightUnit) -> String? {
        let targets = sets.compactMap { $0.target(unit: unit) }
        let open = sets.count - targets.count
        let openTitle = open == 0 ? nil : open == 1 ? "1 set" : "\(open) sets"
        guard let first = targets.first else { return openTitle }
        let onlyReps = sets.allSatisfy { $0.duration == nil && $0.distance == nil }
        if open == 0, targets.allSatisfy({ $0 == first }) {
            return targets.count == 1 && !onlyReps ? first : "\(targets.count) × \(first)"
        }
        let list = targets.joined(separator: ", ") + (onlyReps ? " reps" : "")
        return [list, openTitle].compactMap { $0 }.joined(separator: " + ")
    }
}

extension PlannedSet {
    /// "5", "8–12", "0:45" or "0.25 mi in 3:00". Nil when the set only says that there is one.
    fileprivate func target(unit: WeightUnit) -> String? {
        let time = duration.map(SetTrackingType.durationText)
        if let distance {
            return [WorkoutSet.distanceTitle(distance, weightUnit: unit), time].compactMap { $0 }.joined(separator: " in ")
        }
        if let time { return time }
        switch (minRepetitions, maxRepetitions) {
        case (nil, nil): return nil
        case (let low?, let high?): return low == high ? "\(low)" : "\(low)–\(high)"
        case (let low?, nil): return "\(low)+"
        case (nil, let high?): return "up to \(high)"
        }
    }
}
