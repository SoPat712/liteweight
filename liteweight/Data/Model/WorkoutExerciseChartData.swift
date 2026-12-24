// What the charts of an exercise can show: the measurements, the time frames, and the value of one workout.

import Foundation
import WorkoutDataKit

enum WorkoutExerciseChartData {
    /// The raw values are stored on people's phones, so the cases can't be renamed.
    enum MeasurementType: String, CaseIterable {
        case oneRM
        case totalWeight
        case totalSets
        case totalRepetitions

        var title: String {
            switch self {
            case .oneRM: "Estimated 1RM"
            case .totalWeight: "Total Weight"
            case .totalSets: "Total Sets"
            case .totalRepetitions: "Total Repetitions"
            }
        }
    }

    enum TimeFrame: CaseIterable {
        case week
        case month
        case threeMonths
        case sixMonths
        case year
        case all

        static let progressCases = allCases.filter { $0 != .week }

        var title: String {
            switch self {
            case .week: "Week"
            case .month: "Month"
            case .threeMonths: "3 Months"
            case .sixMonths: "6 Months"
            case .year: "Year"
            case .all: "All"
            }
        }

        /// Stored on people's phones, so these can't change.
        var compactTitle: String {
            switch self {
            case .week: "1W"
            case .month: "1M"
            case .threeMonths: "3M"
            case .sixMonths: "6M"
            case .year: "1Y"
            case .all: "All"
            }
        }

        var subtitle: String {
            switch self {
            case .week: "Completed work from the past week"
            case .month: "Completed work from the past month"
            case .threeMonths: "Completed work from the past 3 months"
            case .sixMonths: "Completed work from the past 6 months"
            case .year: "Completed work from the past year"
            case .all: "All recorded history"
            }
        }

        var from: Date? {
            let length: DateComponents
            switch self {
            case .week: length = DateComponents(day: -7)
            case .month: length = DateComponents(month: -1)
            case .threeMonths: length = DateComponents(month: -3)
            case .sixMonths: length = DateComponents(month: -6)
            case .year: length = DateComponents(year: -1)
            case .all: return nil
            }
            return Calendar.current.date(byAdding: length, to: Date())
        }

        /// Always open, so that a workout finished a moment ago counts.
        var until: Date? { nil }

        /// Where the time axis of a chart begins.
        func domainStart(earliestDate: Date?, now: Date = Date()) -> Date {
            from ?? earliestDate ?? now
        }
    }

    /// Gives the function that turns one exercise of one workout into the value to draw, or nil when it has none.
    static func evaluator(for type: MeasurementType, weightUnit: WeightUnit) -> (WorkoutExercise) -> Double? {
        func converted(_ kilograms: Double) -> Double {
            WeightUnit.convert(weight: kilograms, from: .metric, to: weightUnit)
        }

        switch type {
        case .oneRM:
            return { workoutExercise in
                let sets = workoutExercise.workoutSets?.array as? [WorkoutSet] ?? []
                return sets.compactMap { $0.estimatedOneRepMax() }.max().map(converted)
            }
        case .totalWeight:
            return { $0.totalCompletedWeight.map(converted) }
        case .totalSets:
            return { exercise in exercise.numberOfCompletedSets.map(Double.init) }
        case .totalRepetitions:
            return { exercise in exercise.numberOfCompletedRepetitions.map(Double.init) }
        }
    }
}
