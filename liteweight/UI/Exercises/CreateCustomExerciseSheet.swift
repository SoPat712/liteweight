// Creates an exercise of your own.

import SwiftUI
import WorkoutDataKit

struct CreateCustomExerciseSheet: View {
    @Environment(\.dismiss) private var systemDismiss
    @EnvironmentObject var exerciseStore: ExerciseStore
    private let onDismiss: (() -> Void)?
    @State private var draft = CustomExerciseDraft()
    @State private var saveFailure: CustomExerciseSaveFailure?
    @State private var isSelectingMuscles = false

    init(
        onDismiss: (() -> Void)? = nil
    ) {
        self.onDismiss = onDismiss
    }

    private var titleProblem: String? {
        draft.titleProblem(among: exerciseStore.exercises)
    }

    private func saveExercise() {
        do {
            try exerciseStore.createCustomExercise(
                title: draft.cleanTitle,
                description: draft.cleanDescription,
                primaryMuscle: draft.muscleNames(.primary),
                secondaryMuscle: draft.muscleNames(.secondary),
                type: draft.type,
                steps: draft.steps,
                tips: draft.tips
            )
            close()

            let feedbackGenerator = UINotificationFeedbackGenerator()
            feedbackGenerator.prepare()
            feedbackGenerator.notificationOccurred(.success)
        } catch {
            saveFailure = CustomExerciseSaveFailure(error: error)
        }
    }

    private func close() {
        if let onDismiss {
            onDismiss()
        } else {
            systemDismiss()
        }
    }
    
    var body: some View {
        NavigationStack {
            EditCustomExerciseView(
                draft: $draft,
                titleValidationMessage: titleProblem,
                onSelectMuscles: { isSelectingMuscles = true }
            )
            .navigationTitle("Create Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: close)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: saveExercise)
                        .fontWeight(.semibold)
                        .disabled(!draft.canSave(among: exerciseStore.exercises))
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
                headerTitle: "Create Exercise",
                title: "Could not save exercise",
                message: failure.error.localizedDescription,
                systemImage: "exclamationmark.triangle.fill",
                tint: .red
            )
        }
    }
}
