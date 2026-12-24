// The cards that Siri and Shortcuts show with an answer about a personal record or a one-rep max.

import Charts
import SwiftUI

struct PersonalRecordCard: View {
    let exercise: String
    let set: String
    let date: Date

    var body: some View {
        RecordCard(exercise: exercise, value: set) {
            Text(date, format: Self.dateFormat)
                .font(.subheadline)
                .foregroundStyle(LiteweightTheme.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text("Your last PR for \(exercise) was \(RecordWording.spoken(set)) on \(date, format: Self.dateFormat).")
        )
    }

    private static let dateFormat = Date.FormatStyle.dateTime.day().month(.wide).year()
}

struct OneRepMaxCard: View {
    let exercise: String
    let estimate: String
    let history: OneRepMaxHistory

    var body: some View {
        RecordCard(exercise: exercise, value: estimate) {
            Text("Estimated 1RM")
                .font(.caption)
                .foregroundStyle(LiteweightTheme.secondaryText)

            if history.points.count >= 2 {
                OneRepMaxChart(history: history)
                    .frame(height: 80)
                    .padding(.top, 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text("Your highest estimated 1RM for \(exercise) was \(RecordWording.spoken(estimate)).")
        )
    }
}

/// What the chart of a 1RM shows: the best estimate of each workout, with the record in the middle of the time axis.
struct OneRepMaxHistory {
    struct Point: Equatable {
        let date: Date
        let estimate: Double
    }

    let record: Point
    let timeSpan: ClosedRange<Date>
    let points: [Point]

    init(record: Point, workouts: [Point], now: Date = Date()) {
        let timeSpan = Self.timeSpan(around: record.date, now: now)
        self.record = record
        self.timeSpan = timeSpan
        points = workouts
            .filter { timeSpan.contains($0.date) }
            .sorted { $0.date < $1.date }
    }

    /// As much time before the record as has passed since, and at least 30 days to each side.
    static func timeSpan(around record: Date, now: Date) -> ClosedRange<Date> {
        let minimum: TimeInterval = 30 * 24 * 60 * 60
        let reach = max(now.timeIntervalSince(record), minimum)
        return record.addingTimeInterval(-reach)...record.addingTimeInterval(reach)
    }
}

private struct OneRepMaxChart: View {
    let history: OneRepMaxHistory

    var body: some View {
        Chart {
            ForEach(history.points, id: \.date) { point in
                LineMark(x: .value("Date", point.date), y: .value("Estimated 1RM", point.estimate))
            }
            PointMark(x: .value("Date", history.record.date), y: .value("Estimated 1RM", history.record.estimate))
                .symbolSize(70)
        }
        .foregroundStyle(LiteweightTheme.accent)
        .chartXScale(domain: history.timeSpan)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
    }
}

private struct RecordCard<Details: View>: View {
    let exercise: String
    let value: String
    @ViewBuilder let details: Details

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(exercise)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LiteweightTheme.accent)
            Text(value)
                .font(.liteweightMetric(.largeTitle, weight: .bold))
                .foregroundStyle(LiteweightTheme.primaryText)
            details
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
}
