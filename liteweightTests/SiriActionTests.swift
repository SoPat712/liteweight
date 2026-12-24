// Tests for the parts of the Siri actions and the exercise charts that work without Siri and without a database.

import XCTest
@testable import liteweight

final class SiriActionTests: XCTestCase {
    private let day: TimeInterval = 24 * 60 * 60
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Sentences

    func testPersonalRecordSentences() {
        XCTAssertEqual(
            String(localized: RecordWording.personalRecord(exercise: "Bench Press", set: "100 kg × 5")),
            "Your last PR for Bench Press was 100 kg × 5."
        )
        XCTAssertEqual(
            String(localized: RecordWording.noPersonalRecord(exercise: "Bench Press")),
            "You don't have a PR for Bench Press."
        )
    }

    func testOneRepMaxSentences() {
        XCTAssertEqual(
            String(localized: RecordWording.oneRepMax(exercise: "Bench Press", estimate: "116.7 kg", set: "100 kg × 5")),
            "Your highest 1RM for Bench Press was 116.7 kg (100 kg × 5)."
        )
        XCTAssertEqual(
            String(localized: RecordWording.noOneRepMax(exercise: "Bench Press")),
            "You don't have a 1RM for Bench Press."
        )
    }

    func testSpokenTextWritesOutUnitsAndSigns() {
        XCTAssertEqual(RecordWording.spoken("100 kg × 5"), "100 kilograms times 5")
        XCTAssertEqual(RecordWording.spoken("102.5kg×5"), "102.5 kilograms times 5")
        XCTAssertEqual(RecordWording.spoken("225 lb × 3"), "225 pounds times 3")
        XCTAssertEqual(RecordWording.spoken("225\u{00A0}lbs × 3"), "225 pounds times 3")
        XCTAssertEqual(RecordWording.spoken("12 reps"), "12 reps")
    }

    func testWeightHasAtMostOneDecimalInTheChosenUnit() {
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(RecordWording.weight(kilograms: 116.6667, in: .metric, locale: locale), "116.7 kg")
        XCTAssertEqual(RecordWording.weight(kilograms: 100, in: .metric, locale: locale), "100 kg")
        XCTAssertEqual(RecordWording.weight(kilograms: 100, in: .imperial, locale: locale), "220.5 lb")
    }

    // MARK: 1RM chart

    func testChartReachesAsFarBeforeTheRecordAsItIsAgo() {
        let record = now.addingTimeInterval(-100 * day)
        let span = OneRepMaxHistory.timeSpan(around: record, now: now)
        XCTAssertEqual(span.lowerBound, now.addingTimeInterval(-200 * day))
        XCTAssertEqual(span.upperBound, now)
    }

    func testChartShowsAtLeastThirtyDaysToEachSide() {
        for age in [0, 1, 30] {
            let record = now.addingTimeInterval(-Double(age) * day)
            let span = OneRepMaxHistory.timeSpan(around: record, now: now)
            XCTAssertEqual(span.lowerBound, record.addingTimeInterval(-30 * day))
            XCTAssertEqual(span.upperBound, record.addingTimeInterval(30 * day))
        }
    }

    func testChartKeepsTheWorkoutsInsideItsTimeSpanOldestFirst() {
        func point(daysAgo: Double, _ estimate: Double) -> OneRepMaxHistory.Point {
            .init(date: now.addingTimeInterval(-daysAgo * day), estimate: estimate)
        }
        let record = point(daysAgo: 40, 120)
        let history = OneRepMaxHistory(
            record: record,
            workouts: [point(daysAgo: 1, 110), record, point(daysAgo: 79, 100), point(daysAgo: 81, 90)],
            now: now
        )
        XCTAssertEqual(history.points, [point(daysAgo: 79, 100), record, point(daysAgo: 1, 110)])
        XCTAssertEqual(history.record, record)
    }

    // MARK: Donations

    func testDonationIsRememberedAcrossLaunchesAndForgottenOnce() throws {
        let defaults = try makeDefaults()
        let workout = UUID()
        DonationMemory<String>(defaults: defaults).remember("donation", for: workout)

        let memoryAfterRelaunch = DonationMemory<String>(defaults: defaults)
        XCTAssertEqual(memoryAfterRelaunch.forget(workout), "donation")
        XCTAssertNil(memoryAfterRelaunch.forget(workout))
    }

    func testUnknownWorkoutLeavesOtherDonationsAlone() throws {
        let memory = DonationMemory<String>(defaults: try makeDefaults())
        let workout = UUID()
        memory.remember("donation", for: workout)
        XCTAssertNil(memory.forget(UUID()))
        XCTAssertEqual(memory.forget(workout), "donation")
    }

    func testOnlyTheLastFiveDonationsAreKept() throws {
        let memory = DonationMemory<String>(defaults: try makeDefaults())
        let workouts = (0..<7).map { _ in UUID() }
        for (index, workout) in workouts.enumerated() {
            memory.remember("donation \(index)", for: workout)
        }
        XCTAssertEqual(
            workouts.map { memory.forget($0) },
            [nil, nil, "donation 2", "donation 3", "donation 4", "donation 5", "donation 6"]
        )
    }

    func testDonatingAgainReplacesTheDonationOfThatWorkout() throws {
        let memory = DonationMemory<String>(defaults: try makeDefaults())
        let workout = UUID()
        memory.remember("first", for: workout)
        memory.remember("second", for: workout)
        XCTAssertEqual(memory.forget(workout), "second")
        XCTAssertNil(memory.forget(workout))
    }

    private func makeDefaults() throws -> UserDefaults {
        let suite = "SiriActionTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    // MARK: Chart values

    func testMeasurementTypes() {
        typealias MeasurementType = WorkoutExerciseChartData.MeasurementType
        XCTAssertEqual(
            MeasurementType.allCases.map(\.rawValue),
            ["oneRM", "totalWeight", "totalSets", "totalRepetitions"]
        )
        XCTAssertEqual(
            MeasurementType.allCases.map(\.title),
            ["Estimated 1RM", "Total Weight", "Total Sets", "Total Repetitions"]
        )
    }

    func testTimeFrameTitles() {
        typealias TimeFrame = WorkoutExerciseChartData.TimeFrame
        XCTAssertEqual(TimeFrame.allCases, [.week, .month, .threeMonths, .sixMonths, .year, .all])
        XCTAssertEqual(TimeFrame.progressCases, [.month, .threeMonths, .sixMonths, .year, .all])
        XCTAssertEqual(TimeFrame.allCases.map(\.title), ["Week", "Month", "3 Months", "6 Months", "Year", "All"])
        XCTAssertEqual(TimeFrame.allCases.map(\.compactTitle), ["1W", "1M", "3M", "6M", "1Y", "All"])
        XCTAssertEqual(TimeFrame.allCases.map(\.subtitle), [
            "Completed work from the past week",
            "Completed work from the past month",
            "Completed work from the past 3 months",
            "Completed work from the past 6 months",
            "Completed work from the past year",
            "All recorded history",
        ])
    }

    func testTimeFramesBeginThatLongAgoByTheCalendarAndHaveNoEnd() throws {
        try assertBegins(.week, .day, -7)
        try assertBegins(.month, .month, -1)
        try assertBegins(.threeMonths, .month, -3)
        try assertBegins(.sixMonths, .month, -6)
        try assertBegins(.year, .year, -1)
        XCTAssertNil(WorkoutExerciseChartData.TimeFrame.all.from)
        XCTAssertTrue(WorkoutExerciseChartData.TimeFrame.allCases.allSatisfy { $0.until == nil })
    }

    func testChartAxisBeginsWithTheTimeFrameElseTheEarliestDateElseNow() throws {
        let earliest = now.addingTimeInterval(-1000 * day)
        let month = WorkoutExerciseChartData.TimeFrame.month
        XCTAssertEqual(
            month.domainStart(earliestDate: earliest).timeIntervalSince(try XCTUnwrap(month.from)), 0, accuracy: 10
        )
        XCTAssertEqual(WorkoutExerciseChartData.TimeFrame.all.domainStart(earliestDate: earliest, now: now), earliest)
        XCTAssertEqual(WorkoutExerciseChartData.TimeFrame.all.domainStart(earliestDate: nil, now: now), now)
    }

    private func assertBegins(
        _ timeFrame: WorkoutExerciseChartData.TimeFrame,
        _ component: Calendar.Component,
        _ value: Int,
        line: UInt = #line
    ) throws {
        let from = try XCTUnwrap(timeFrame.from, line: line)
        let expected = try XCTUnwrap(Calendar.current.date(byAdding: component, value: value, to: Date()), line: line)
        XCTAssertEqual(from.timeIntervalSince(expected), 0, accuracy: 10, line: line)
    }
}
