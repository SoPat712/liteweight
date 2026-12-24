// Changes an exercise of your own.

import SwiftUI
import WorkoutDataKit

struct EditCustomExerciseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var exerciseStore: ExerciseStore
    @State private var draft: CustomExerciseDraft
    @State private var saveFailure: CustomExerciseSaveFailure?
    @State private var isSelectingMuscles = false
    private let exercise: Exercise
    
    init(exercise: Exercise) {
        self.exercise = exercise
        _draft = State(initialValue: CustomExerciseDraft(exercise: exercise))
    }

    private var titleProblem: String? {
        draft.titleProblem(among: exerciseStore.exercises, editing: exercise.uuid)
    }

    private func saveExercise() {
        do {
            try exerciseStore.updateCustomExercise(
                with: exercise.uuid,
                title: draft.cleanTitle,
                description: draft.cleanDescription,
                primaryMuscle: draft.muscleNames(.primary),
                secondaryMuscle: draft.muscleNames(.secondary),
                type: draft.type,
                steps: draft.steps,
                tips: draft.tips
            )
            dismiss()

            let feedbackGenerator = UINotificationFeedbackGenerator()
            feedbackGenerator.prepare()
            feedbackGenerator.notificationOccurred(.success)
        } catch {
            saveFailure = CustomExerciseSaveFailure(error: error)
        }
    }
    
    var body: some View {
        NavigationStack {
            EditCustomExerciseView(
                draft: $draft,
                titleValidationMessage: titleProblem,
                onSelectMuscles: { isSelectingMuscles = true }
            )
            .navigationTitle("Edit Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: saveExercise)
                        .fontWeight(.semibold)
                        .disabled(!draft.canSave(among: exerciseStore.exercises, editing: exercise.uuid))
                }
            }
            .navigationDestination(isPresented: $isSelectingMuscles) {
                MuscleSelectionView(
                    muscles: Exercise.muscleNames,
                    selection: $draft.muscles
                )
                .navigationTitle("Select Muscles")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .sheet(item: $saveFailure) { failure in
            LiteweightStatusSheet(
                headerTitle: "Edit Exercise",
                title: "Could not save changes",
                message: failure.error.localizedDescription,
                systemImage: "exclamationmark.triangle.fill",
                tint: .red
            )
        }
    }
}
