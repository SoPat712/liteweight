// The form for an exercise of your own, and the list to choose its muscles from.

import SwiftUI
import WorkoutDataKit

struct CustomExerciseSaveFailure: Identifiable {
    let id = UUID()
    let error: Error
}

struct EditCustomExerciseView: View {
    @Binding var draft: CustomExerciseDraft
    @State private var selectionFeedback = 0
    var titleValidationMessage: String? = nil
    var onSelectMuscles: () -> Void = {}
    
    var body: some View {
        Form {
            Section {
                TextField("Name", text: $draft.title)
                    .textInputAutocapitalization(.words)

                if #available(iOS 16, *) {
                    TextField("Description", text: $draft.description, axis: .vertical)
                        .lineLimit(1...4)
                } else {
                    TextField("Description", text: $draft.description)
                }
            } header: {
                Text("Exercise")
            } footer: {
                if let titleValidationMessage {
                    Text(titleValidationMessage)
                        .foregroundStyle(.orange)
                }
            }

            Section {
                Button(action: onSelectMuscles) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Muscles")
                            .foregroundStyle(LiteweightTheme.primaryText)
                        Spacer(minLength: 8)
                        Text(draft.muscleSummary)
                            .foregroundStyle(LiteweightTheme.secondaryText)
                            .multilineTextAlignment(.trailing)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LiteweightTheme.secondaryText)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: LiteweightTheme.controlHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Muscles")
                .accessibilityValue(draft.muscleSummary)
                .accessibilityHint("Choose primary and secondary muscles")

                Picker(selection: Binding(
                    get: { draft.type },
                    set: {
                        guard draft.type != $0 else { return }
                        draft.type = $0
                        selectionFeedback += 1
                    }
                )) {
                    ForEach(Exercise.ExerciseType.allCases, id: \.self) { type in
                        Text(type.title.capitalized).tag(type)
                    }
                } label: {
                    Text("Equipment")
                        .foregroundStyle(LiteweightTheme.primaryText)
                }
                .pickerStyle(.menu)
                .tint(LiteweightTheme.secondaryText)
                .accessibilityLabel("Equipment")
                .sensoryFeedback(.selection, trigger: selectionFeedback) { _, _ in SettingsStore.shared.workoutHaptics }
            } header: {
                Text("Classification")
            } footer: {
                Text(draft.hasPrimaryMuscle
                     ? "Equipment controls rest defaults and barbell tools."
                     : "A primary muscle is required to power muscle maps and statistics.")
            }

            Section {
                instructionField("Steps", prompt: "One instruction per line", text: $draft.stepsText)
                instructionField("Coach Cues", prompt: "One coaching cue per line", text: $draft.tipsText)
            } header: {
                Text("Instructions (Optional)")
            } footer: {
                Text("Steps and cues appear in the exercise’s How To section.")
            }
        }
    }

    private func instructionField(_ title: String, prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(LiteweightTheme.primaryText)
            // iOS 17 minimum: the vertical TextField is always there (an iOS 15 TextEditor
            // fallback here could crash on iOS 17–25 when built with the iOS 27 SDK).
            TextField(prompt, text: text, axis: .vertical)
                .lineLimit(3...3)
                .accessibilityLabel(title)
        }
    }
}

struct MuscleSelectionView: View {
    private struct MuscleOption: Identifiable, Hashable {
        let id: String
        let title: String
        let aliases: [String]
    }

    var muscles: [String]
    @Binding var selection: Set<CustomExerciseDraft.Muscle>

    @State private var activeRole: CustomExerciseDraft.Role = .primary
    @State private var search = ""

    private var options: [MuscleOption] {
        let grouped = Dictionary(grouping: muscles) { muscle in
            canonicalName(for: muscle)
        }

        return grouped.map { name, aliases in
            MuscleOption(
                id: name,
                title: name.capitalized,
                aliases: aliases.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            )
        }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private var filteredOptions: [MuscleOption] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return options }
        return options.filter { option in
            option.title.localizedCaseInsensitiveContains(query) ||
                option.aliases.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private var primaryCount: Int {
        selectedOptionCount(for: .primary)
    }

    private var secondaryCount: Int {
        selectedOptionCount(for: .secondary)
    }

    var body: some View {
        List {
            Section {
                LiteweightSegmentedPicker(title: "Adding As", selection: $activeRole,
                                          segments: CustomExerciseDraft.Role.allCases.map {
                    .init(value: $0, title: $0.title)
                })
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            } footer: {
                Text("\(primaryCount) primary · \(secondaryCount) secondary. A muscle can only have one role.")
            }

            Section(search.isEmpty ? "All Muscles" : "Results") {
                if filteredOptions.isEmpty {
                    ContentUnavailableView.search(text: search)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(filteredOptions) { option in
                        muscleRow(option)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: "Search Muscles")
    }

    private func muscleRow(_ option: MuscleOption) -> some View {
        let selectedRole = role(for: option)

        return Button {
            toggle(option)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .foregroundStyle(.primary)
                    if let selectedRole {
                        Text(selectedRole.title)
                            .font(.caption)
                            .foregroundStyle(.tint)
                    }
                }

                Spacer()

                if selectedRole != nil {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.tint)
                }
            }
        }
        .accessibilityValue(selectedRole.map { "Selected as \($0.title.lowercased())" } ?? "Not selected")
        .accessibilityHint("Adds or removes this muscle as \(activeRole.title.lowercased())")
    }

    private func canonicalName(for muscle: String) -> String {
        (Exercise.commonMuscleName(for: muscle) ?? muscle)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private func role(
        for option: MuscleOption
    ) -> CustomExerciseDraft.Role? {
        if selection.contains(where: { canonicalName(for: $0.name) == option.id && $0.role == .primary }) {
            return .primary
        }
        if selection.contains(where: { canonicalName(for: $0.name) == option.id && $0.role == .secondary }) {
            return .secondary
        }
        return nil
    }

    private func selectedOptionCount(
        for role: CustomExerciseDraft.Role
    ) -> Int {
        Set(selection.compactMap { muscle in
            muscle.role == role ? canonicalName(for: muscle.name) : nil
        }).count
    }

    private func toggle(_ option: MuscleOption) {
        let existing = selection.filter { canonicalName(for: $0.name) == option.id }
        let wasSelectedForActiveRole = existing.contains { $0.role == activeRole }
        let preservedRawValue = existing.first?.name

        selection.subtract(existing)

        if !wasSelectedForActiveRole {
            let representative = preservedRawValue
                ?? option.aliases.first(where: { $0.localizedCaseInsensitiveCompare(option.id) == .orderedSame })
                ?? option.aliases.first

            if let representative = representative {
                selection.insert(
                    CustomExerciseDraft.Muscle(role: activeRole, name: representative)
                )
            }
        }

        if SettingsStore.shared.workoutHaptics {
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }
}
