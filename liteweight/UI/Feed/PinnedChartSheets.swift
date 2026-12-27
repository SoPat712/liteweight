// The two sheets behind the pinned charts on Home: one puts them in order, the other pins a new one.

import SwiftUI
import WorkoutDataKit

struct PinnedChartEditSheet: View {
    @EnvironmentObject private var pinnedChartsStore: PinnedChartsStore
    @EnvironmentObject private var exerciseStore: ExerciseStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(pinnedChartsStore.pinnedCharts, id: \.self) { chart in
                    PinnedChartRow(
                        exerciseTitle: exerciseStore.find(with: chart.exerciseUuid)?.title ?? "Unknown Exercise",
                        measurementTitle: chart.measurementType.title
                    )
                }
                .onDelete { offsets in
                    pinnedChartsStore.pinnedCharts.remove(atOffsets: offsets)
                    LiteweightHaptics.selection()
                }
                .onMove { offsets, destination in
                    pinnedChartsStore.pinnedCharts.move(fromOffsets: offsets, toOffset: destination)
                }
            }
            .environment(\.editMode, .constant(.active))
            .overlay {
                if pinnedChartsStore.pinnedCharts.isEmpty {
                    ViewThatFits(in: .vertical) {
                        emptyState
                        ScrollView { emptyState }
                    }
                }
            }
            .navigationTitle("Edit Charts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "No Pinned Charts",
            systemImage: "chart.xyaxis.line",
            description: Text("Pin an exercise chart from Home to keep it close at hand.")
        )
    }
}

private struct PinnedChartRow: View {
    let exerciseTitle: String
    let measurementTitle: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))

        layout {
            Text(exerciseTitle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(measurementTitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(isStacked ? .leading : .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

struct PinnedChartSelectorSheet: View {
    private let onSelection: (PinnedChart) -> Void

    @EnvironmentObject private var pinnedChartsStore: PinnedChartsStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var filter: ExerciseListFilter
    @State private var hasSelected = false

    init(exercises: [Exercise], onSelection: @escaping (PinnedChart) -> Void) {
        self.onSelection = onSelection
        // Grouped inside the autoclosure, which runs only once however often the view behind the sheet is redrawn.
        _filter = StateObject(wrappedValue: ExerciseListFilter(groups: ExerciseGroup.byMuscle(exercises)))
    }

    var body: some View {
        NavigationStack {
            List {
                ExerciseRecencyListContent(exerciseGroups: filter.groups) { exercise in
                    PinnedChartCandidateRow(
                        exercise: exercise,
                        unpinnedMeasurements: {
                            .unpinned(for: exercise.uuid, in: pinnedChartsStore.pinnedCharts)
                        },
                        onChoice: { measurement in
                            select(PinnedChart(exerciseUuid: exercise.uuid, measurementType: measurement))
                        }
                    )
                }
            }
            .listStyle(.insetGrouped)
            .overlay {
                if !filter.query.isEmpty, filter.groups.allSatisfy(\.exercises.isEmpty) {
                    ContentUnavailableView.search(text: filter.query)
                }
            }
            .navigationTitle("Pin Chart")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $filter.query, prompt: "Search exercises")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func select(_ chart: PinnedChart) {
        guard !hasSelected else { return }
        hasSelected = true
        onSelection(chart)
        dismiss()
    }
}

/// One exercise and the question which of its charts to pin. Each row asks for itself, since the same exercise can be in
/// the list twice, and the question then comes from the row that was tapped.
private struct PinnedChartCandidateRow: View {
    let exercise: Exercise
    let unpinnedMeasurements: () -> [WorkoutExerciseChartData.MeasurementType]
    let onChoice: (WorkoutExerciseChartData.MeasurementType) -> Void

    // Fixed while the question is open: the choice changes what is pinned, and the buttons shouldn't change with it.
    @State private var choices: [WorkoutExerciseChartData.MeasurementType] = []
    @State private var isAsking = false
    @State private var isFullyPinned = false

    var body: some View {
        Button {
            choices = unpinnedMeasurements()
            if choices.isEmpty {
                isFullyPinned = true
            } else {
                isAsking = true
            }
        } label: {
            ExerciseLibraryRow(exercise: exercise)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .confirmationDialog(Text(exercise.title), isPresented: $isAsking, titleVisibility: .visible) {
            ForEach(choices, id: \.self) { measurement in
                Button(measurement.title) { onChoice(measurement) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(Text(exercise.title), isPresented: $isFullyPinned) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("All charts of this exercise are pinned already.")
        }
    }
}

extension [WorkoutExerciseChartData.MeasurementType] {
    static func unpinned(for exerciseUuid: UUID, in charts: [PinnedChart]) -> Self {
        WorkoutExerciseChartData.MeasurementType.allCases.filter { measurement in
            !charts.contains(PinnedChart(exerciseUuid: exerciseUuid, measurementType: measurement))
        }
    }
}
