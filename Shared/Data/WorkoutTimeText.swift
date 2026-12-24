// Writes how long a workout took, or has been running, as text.

import Foundation

/// Hours and minutes, short: "1h 12m".
func workoutDurationText(_ duration: TimeInterval) -> String {
    hoursAndMinutes(wholeMinutes(duration), width: .narrow)
}

/// A running clock: "38:12", and "1:11:02" from an hour on.
func workoutClockText(_ duration: TimeInterval) -> String {
    let seconds = wholeSeconds(duration)
    let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
    let parts = hours > 0 ? [hours, minutes, seconds % 60] : [minutes, seconds % 60]

    // Put together by hand: the system's time styles write dots instead of colons in some languages.
    let number = IntegerFormatStyle<Int>.number.grouping(.never)
    return parts.enumerated()
        .map { index, part in
            part.formatted(index == 0 ? number : number.precision(.integerLength(2)))
        }
        .joined(separator: ":")
}

/// Hours and minutes in full words for VoiceOver, at least one minute: "1 hour, 12 minutes".
func spokenWorkoutDuration(_ duration: TimeInterval) -> String {
    hoursAndMinutes(max(1, wholeMinutes(duration)), width: .wide)
}

private func hoursAndMinutes(_ minutes: Int, width: Duration.UnitsFormatStyle.UnitWidth) -> String {
    Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: width))
}

private func wholeMinutes(_ duration: TimeInterval) -> Int {
    wholeSeconds(duration) / 60
}

private func wholeSeconds(_ duration: TimeInterval) -> Int {
    guard duration.isFinite, duration > 0 else { return 0 }
    // The limit is far beyond any workout; converting a number too large for Int would crash.
    return Int(min(duration, 1e12))
}
