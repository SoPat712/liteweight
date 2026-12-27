// A saved workout: what it trains, its exercises with the weights it starts with, and the workouts done from it.

import Charts
import CoreData
import SwiftUI
import WorkoutDataKit

struct SavedWorkoutDetailView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.managedObjectContext) private var managedObjectContext
    @EnvironmentObject private var exerciseStore: ExerciseStore
    @EnvironmentObject private var settingsStore: SettingsStore

    @ObservedObject var plan: TrainingPlan
    let canStartWorkout: Bool
    let isActiveWorkout: Bool
    let onEdit: () -> Void
    let onWorkoutStarted: () -> Void
    let onFailure: (Error) -> Void

    @State private var selectedMetric: WorkoutPlanTrendMetric = .volume
    /// Looked up when the page appears and after a save, since each one is a search through the history.
    @State private var startingWeights: [NSManagedObjectID: Double] = [:]

    private var planExercises: [PlanExercise] { plan.exercises }

    private var completedWorkouts: [Workout] {
        (plan.workouts?.compactMap { $0 as? Workout } ?? [])
            .filter { !$0.isCurrentWorkout && $0.hasCompletedSets }
            .sorted { ($0.start ?? .distantPast) > ($1.start ?? .distantPast) }
    }

    var body: some View {
        let workouts = completedWorkouts
        List {
            Section {
                header(workouts)
                startButton
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 16, trailing: 4))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            exerciseSection

            // One workout is a dot, not a trend.
            if workouts.count > 1 { progressSection(workouts) }

            if !workouts.isEmpty { recentSection(workouts) }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 0, for: .scrollContent)
        .contentMargins(.bottom, isActiveWorkout ? LiteweightTheme.floatingWorkoutBottomClearance : 24, for: .scrollContent)
        .modifier(LiteweightScrolledTitle(title: plan.displayTitle))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit", action: onEdit)
            }
        }
        .onAppear(perform: loadStartingWeights)
        .onReceive(NotificationCenter.default.publisher(
            for: .NSManagedObjectContextDidSave, object: managedObjectContext
        )) { _ in
            loadStartingWeights()
        }
    }

    // MARK: Header

    private func header(_ workouts: [Workout]) -> some View {
        let sets = planExercises.reduce(0) { $0 + $1.sets.count }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.displayTitle)
                    .font(.largeTitle.bold())
                    .foregroundStyle(LiteweightTheme.primaryText)
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                Text("**\(planExercises.count)** \(planExercises.count == 1 ? "exercise" : "exercises") · **\(sets)** \(sets == 1 ? "set" : "sets")")
                    .foregroundStyle(LiteweightTheme.secondaryText)
                history(workouts)
                    .foregroundStyle(LiteweightTheme.secondaryText)
                if let comment = plan.comment, !comment.isEmpty {
                    Text(comment)
                        .font(.subheadline)
                        .foregroundStyle(LiteweightTheme.primaryText)
                        .padding(.top, 4)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !dynamicTypeSize.isAccessibilitySize {
                LiteweightMuscleFigure(exerciseIDs: planExercises.compactMap(\.exerciseUuid), height: 118)
            }
        }
    }

    private func history(_ workouts: [Workout]) -> Text {
        guard let last = workouts.first?.start else { return Text("Never done") }
        return Text("Last done \(LiteweightFormat.daysAgo(last).lowercased())")
    }

    private var startButton: some View {
        let isEnabled = !planExercises.isEmpty && (isActiveWorkout || canStartWorkout)
        let isLocked = !isActiveWorkout && !canStartWorkout
        return Button(action: startWorkout) {
            StartButtonLabel(
                title: isActiveWorkout ? "Resume \(plan.displayTitle)"
                    : isLocked ? "Finish Current Workout First" : "Start \(plan.displayTitle)",
                systemImage: isLocked ? "lock.fill" : "play.fill",
                tint: isEnabled ? LiteweightTheme.onAccent : LiteweightTheme.secondaryText
            )
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .buttonStyle(.borderedProminent)
        .frame(minHeight: 50)
        .disabled(!isEnabled)
    }

    private func startWorkout() {
        if isActiveWorkout {
            onWorkoutStarted()
            return
        }
        guard canStartWorkout, !planExercises.isEmpty else { return }
        do {
            _ = try Workout.startNew(in: managedObjectContext, routine: plan)
            LiteweightHaptics.impact()
            onWorkoutStarted()
        } catch {
            onFailure(error)
        }
    }

    // MARK: Exercises

    private var exerciseSection: some View {
        Section("Exercises") {
            if planExercises.isEmpty {
                Button("Add Exercises", systemImage: "plus", action: onEdit)
            } else {
                ForEach(planExercises, id: \.id) { planExercise in
                    if let exercise = planExercise.exercise(in: exerciseStore.exercises) {
                        NavigationLink {
                            ExerciseDetailView(exercise: exercise)
                        } label: {
                            exerciseRow(planExercise, exercise: exercise)
                        }
                    } else {
                        exerciseRow(planExercise, exercise: nil)
                    }
                }
            }
        }
    }

    private func exerciseRow(_ planExercise: PlanExercise, exercise: Exercise?) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        let summary = planExercise.sets.map { $0.planned() }
            .summary(rest: planExercise.restTimerDurationValue, unit: settingsStore.weightUnit)
        return layout {
            if let exercise { ExerciseDiagramThumbnail(exercise: exercise, size: 40) }
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise?.title ?? "Unknown Exercise")
                    .font(.headline)
                    .foregroundStyle(LiteweightTheme.primaryText)
                Text(summary.isEmpty ? "No sets" : summary)
                    .font(.subheadline)
                    .foregroundStyle(LiteweightTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let weight = startingWeights[planExercise.objectID] {
                weightText(weight, prefix: planExercise.setTrackingType.weightPrefix)
                    .fixedSize()
            }
        }
        .padding(.vertical, 4)
    }

    private func weightText(_ kilograms: Double, prefix: String) -> Text {
        let unit = settingsStore.weightUnit
        let weight = WeightUnit.convert(weight: kilograms, from: .metric, to: unit)
        return Text(prefix + (unit.displayNumberFormatter.string(from: NSNumber(value: weight)) ?? "—"))
            .font(.liteweightMetric(.body, weight: .semibold))
            .foregroundColor(LiteweightTheme.primaryText)
            + Text(" \(unit.unit.symbol)")
            .font(.footnote)
            .foregroundColor(LiteweightTheme.secondaryText)
    }

    private func loadStartingWeights() {
        startingWeights = planExercises.reduce(into: [:]) { weights, exercise in
            weights[exercise.objectID] = PlanWeightPrefill.startingWeight(of: exercise, type: exercise.setTrackingType)
        }
    }

    // MARK: Workouts done

    private func recentSection(_ workouts: [Workout]) -> some View {
        Section("Recent Workouts") {
            ForEach(workouts.prefix(4), id: \.objectID) { workout in
                NavigationLink {
                    WorkoutDetailView(workout: workout)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(LiteweightFormat.listDate(workout.start))
                            .font(.headline)
                            .foregroundStyle(LiteweightTheme.primaryText)
                        WorkoutPreviewMetricLine(workout: workout)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func progressSection(_ workouts: [Workout]) -> some View {
        let points = workouts.prefix(8).reversed().map { workout in
            WorkoutPlanTrendPoint(
                id: workout.objectID,
                date: workout.start ?? .distantPast,
                value: metricValue(for: workout),
                duration: workout.duration,
                totalVolume: workout.trackedCompletedVolume,
                completedSets: workout.numberOfCompletedSets,
                repetitions: totalRepetitions(for: workout)
            )
        }
        return Section("Progress") {
            VStack(alignment: .leading, spacing: 12) {
                LiteweightSegmentedPicker(title: "Metric", selection: $selectedMetric,
                                          segments: WorkoutPlanTrendMetric.allCases.map { .init(value: $0, title: $0.title) })
                WorkoutPlanTrendChart(
                    points: points,
                    valueFormatter: chartValueLabel,
                    valueText: metricValueText,
                    metricTitle: selectedMetric.title,
                    metricColor: selectedMetric.color,
                    volumeFormatter: displayWeight
                )
            }
            .padding(.vertical, 6)
        }
    }

    private func metricValue(for workout: Workout) -> Double {
        switch selectedMetric {
        case .volume:
            return WeightUnit.convert(
                weight: workout.trackedCompletedVolume,
                from: .metric,
                to: settingsStore.weightUnit
            )
        case .repetitions:
            return Double(totalRepetitions(for: workout))
        case .duration:
            return (workout.duration ?? 0) / 60
        }
    }
    private func totalRepetitions(for workout: Workout) -> Int {
        workout.exercises
            .reduce(0) { $0 + $1.numberOfCompletedRepetitions }
    }
    private func chartValueLabel(_ value: Double) -> String {
        switch selectedMetric {
        case .volume:
            return (settingsStore.weightUnit.displayNumberFormatter.string(from: value as NSNumber) ?? "—")
                + " " + settingsStore.weightUnit.unit.symbol
        case .repetitions:
            return String(format: "%.0f", value)
        case .duration:
            if value >= 60 { return LiteweightFormat.decimal(value / 60) + "h" }
            return String(format: "%.0fm", value)
        }
    }
    private func metricValueText(_ value: Double) -> Text {
        switch selectedMetric {
        case .volume:
            return LiteweightChartText.value(settingsStore.weightUnit.displayNumberFormatter.string(from: value as NSNumber) ?? "—",
                                       unit: settingsStore.weightUnit.unit.symbol, tint: LiteweightTheme.metricVolume)
        case .repetitions:
            return LiteweightChartText.value(String(format: "%.0f", value), unit: "reps", tint: selectedMetric.color)
        case .duration:
            return LiteweightChartText.value(chartValueLabel(value), tint: selectedMetric.color)
        }
    }
    private func displayWeight(_ kilograms: Double) -> String {
        WeightUnit.format(weight: kilograms, from: .metric, to: settingsStore.weightUnit)
    }
}

// MARK: - Progress chart

private enum WorkoutPlanTrendMetric: String, CaseIterable, Identifiable {
    case volume
    case repetitions
    case duration

    var id: String { rawValue }

    var title: String {
        switch self {
        case .volume: return "Volume"
        case .repetitions: return "Reps"
        case .duration: return "Duration"
        }
    }

    var color: Color {
        switch self {
        case .volume: return LiteweightTheme.metricVolume
        case .repetitions: return LiteweightTheme.metricSets
        case .duration: return LiteweightTheme.metricTime
        }
    }

    var icon: String {
        switch self {
        case .volume: return "scalemass.fill"
        case .repetitions: return "arrow.triangle.2.circlepath"
        case .duration: return "timer"
        }
    }
}

private struct WorkoutPlanTrendPoint: Identifiable {
    let id: NSManagedObjectID
    let date: Date
    let value: Double
    let duration: TimeInterval?
    let totalVolume: Double
    let completedSets: Int
    let repetitions: Int
}

private struct WorkoutPlanTrendChart: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var hasAppeared = false
    let points: [WorkoutPlanTrendPoint]
    let valueFormatter: (Double) -> String
    let valueText: (Double) -> Text
    let metricTitle: String
    let metricColor: Color
    let volumeFormatter: (Double) -> String

    @State private var selectedPointID: WorkoutPlanTrendPoint.ID?

    private var selectedPoint: WorkoutPlanTrendPoint? {
        guard let selectedPointID else { return nil }
        return points.first { $0.id == selectedPointID }
    }

    private func dateLabel(_ date: Date) -> String {
        DateFormatter.relativeDateAndTime.string(from: date)
    }

    private func durationLabel(_ duration: TimeInterval?) -> String {
        guard let duration else { return "—" }
        return workoutDurationText(duration)
    }

    private var accessibilityValue: String {
        guard let selectedPoint,
              let index = points.firstIndex(where: { $0.id == selectedPoint.id }) else {
            let sessionLabel = points.count == 1 ? "1 session" : String(points.count) + " sessions"
            return sessionLabel + ". Select a session to hear its details."
        }

        return dateLabel(selectedPoint.date) + ", "
            + metricTitle + " " + valueFormatter(selectedPoint.value) + "; "
            + "duration " + durationLabel(selectedPoint.duration) + ", "
            + "volume " + volumeFormatter(selectedPoint.totalVolume) + ", "
            + String(selectedPoint.completedSets) + " sets, "
            + String(selectedPoint.repetitions) + " repetitions; session "
            + String(index + 1) + " of " + String(points.count)
    }

    private func adjustSelection(_ direction: AccessibilityAdjustmentDirection) {
        guard !points.isEmpty else { return }

        let currentIndex = selectedPointID.flatMap { id in
            points.firstIndex { $0.id == id }
        }
        let targetIndex: Int
        switch direction {
        case .increment:
            targetIndex = min((currentIndex ?? -1) + 1, points.count - 1)
        case .decrement:
            targetIndex = max((currentIndex ?? points.count) - 1, 0)
        @unknown default:
            return
        }

        withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
            selectedPointID = points[targetIndex].id
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let shown = selectedPoint ?? points.last {
                LiteweightChartHeader(
                    caption: selectedPoint == nil ? "Latest" : "Session",
                    value: valueText(shown.value),
                    detail: "\(dateLabel(shown.date)) · \(shown.completedSets) \(shown.completedSets == 1 ? "set" : "sets") · \(durationLabel(shown.duration))"
                )
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: shown.id)
            }
            chart
        }
    }

    private var chart: some View {
        Chart(points) { point in
            let emphasis = LiteweightChartEmphasis.opacity(isSelected: point.id == selectedPointID, hasSelection: selectedPointID != nil)
            LineMark(
                x: .value("Date", point.date),
                y: .value(metricTitle, hasAppeared || reduceMotion ? point.value : 0)
            )
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .foregroundStyle(metricColor.opacity(selectedPointID == nil ? 1 : LiteweightChartEmphasis.dimmed))

            PointMark(
                x: .value("Date", point.date),
                y: .value(metricTitle, hasAppeared || reduceMotion ? point.value : 0)
            )
            .symbolSize(point.id == selectedPointID ? 64 : 24)
            .foregroundStyle(metricColor.opacity(emphasis))

            if let selectedPoint, selectedPoint.id == point.id {
                LiteweightChartSelectionRule(date: selectedPoint.date)
            }
        }
        .chartYScale(domain: 0...max((points.map(\.value).max() ?? 0) * 1.1, 1))
        .opacity(!reduceMotion || hasAppeared ? 1 : 0)
        .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: hasAppeared)
        .onAppear { hasAppeared = true }
        .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: metricTitle)
        .liteweightValueAxis(.automatic(desiredCount: 3), label: valueFormatter)
        .liteweightDateAxis(.automatic(desiredCount: 3), format: .dateTime.month(.abbreviated).day())
        .chartXSelection(value: Binding(
            get: { selectedPoint?.date },
            set: { newDate in
                guard let newDate else {
                    selectedPointID = nil
                    return
                }
                selectedPointID = points.min {
                    abs($0.date.timeIntervalSince(newDate)) < abs($1.date.timeIntervalSince(newDate))
                }?.id
            }
        ))
        .liteweightHorizontalChartScrubbing { selectedPointID = nil }
        .frame(height: dynamicTypeSize.isAccessibilitySize ? 260 : 150)
        // Larger dates run into each other. The header above says the value and the day at full size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress chart with \(points.count) sessions")
        .accessibilityValue(accessibilityValue)
        .accessibilityAdjustableAction(adjustSelection)
    }
}
