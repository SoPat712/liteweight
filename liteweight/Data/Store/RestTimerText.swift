// The rest timer's time as text, and the moment it runs out.

import Foundation

/// Minutes and seconds like "01:30". Minutes aren't wrapped into hours, and fractions are cut off.
func restTimerText(_ seconds: TimeInterval) -> String {
    // nil for infinity and "not a number".
    let wholeSeconds = max(0, Int(exactly: seconds.rounded(.down)) ?? 0)
    // The locale is for the digits only; Duration's own style would also write "01.30" in some languages.
    return String(format: "%02ld:%02ld", locale: .current, wholeSeconds / 60, wholeSeconds % 60)
}

/// The time since the timer ran out, like "+00:12".
func restTimerOvertimeText(_ overtime: TimeInterval) -> String {
    "+" + restTimerText(overtime)
}

extension RestTimerStore {
    /// When the timer runs out, or nil when none is set.
    var restTimerEnd: Date? {
        guard let restTimerStart, let restTimerDuration else { return nil }
        return restTimerStart.addingTimeInterval(restTimerDuration)
    }
}
