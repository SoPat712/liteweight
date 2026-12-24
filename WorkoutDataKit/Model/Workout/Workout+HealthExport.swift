// Which workouts may be written to Apple Health.

import Foundation

extension Workout {
    // healthExportState is nil (not requested), "pending", "exported", "watch" (the Watch owns the Health
    // recording), "watch-off" (logged with the Watch, finished with Health turned off) or "test" (a debug
    // workout, never exported).

    public enum HealthExportEligibility: Equatable {
        case eligible
        case imported
        case invalidWorkout
    }

    /// The only allowlist for phone Health mutations, including legacy sessions.
    public var healthExportEligibility: HealthExportEligibility {
        Self.healthExportEligibility(importSource: importSource, isCurrent: isCurrentWorkout,
                                     start: start, end: end, duration: duration)
    }

    public static func healthExportEligibility(
        importSource: String?, isCurrent: Bool, start: Date?, end: Date?, duration: TimeInterval?
    ) -> HealthExportEligibility {
        guard importSource == nil else { return .imported }
        guard !isCurrent, let start, let end, let duration,
              start.timeIntervalSinceReferenceDate.isFinite,
              end.timeIntervalSinceReferenceDate.isFinite,
              duration.isFinite, duration > 0, end > start else { return .invalidWorkout }
        return .eligible
    }
}
