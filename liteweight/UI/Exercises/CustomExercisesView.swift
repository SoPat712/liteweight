// The screen in Settings that lists the exercises the person made, to look at, create, edit and delete them.

import CoreData
import SwiftUI
import UIKit
import WorkoutDataKit

struct CustomExercisesView: View {
    @EnvironmentObject private var exerciseStore: ExerciseStore
    @Environment(\.managedObjectContext) private var managedObjectContext

    @State private var sheet: CustomExercisesSheet?
    // Two values, so that the question keeps its name while it closes.
    @State private var deletionCandidate: Exercise?
    @State private var isAskingToDelete = false
    @State private var deletionCount = 0
    @State private var unreportedFailure: String?
    @State private var coverage = PresentationCoverage()

    var body: some View {
        let exercises = exerciseStore.orderedByRecency(exerciseStore.customExercises)

        // The list stays in place when it is empty: swapping it for the empty state would take the sheets and the
        // question attached to it along.
        List {
            if !exercises.isEmpty {
                Section {
                    ForEach(exercises) { exercise in
                        row(for: exercise)
                    }
                } header: {
                    Text("Your Library")
                } footer: {
                    Text(summary(count: exercises.count))
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollDisabled(exercises.isEmpty)
        .overlay {
            if exercises.isEmpty {
                ViewThatFits(in: .vertical) {
                    emptyState
                    ScrollView { emptyState }
                }
            }
        }
        .background(PresentationCoverageReader(coverage: coverage))
        .navigationTitle("Custom Exercises")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Create Exercise", systemImage: "plus") {
                    sheet = .create
                }
                .accessibilityHint("Opens the custom exercise editor")
            }
        }
        .sheet(item: $sheet) { sheet in
            content(of: sheet)
        }
        .confirmationDialog(
            Text("Delete \(deletionCandidate?.title ?? "")?"),
            isPresented: $isAskingToDelete,
            titleVisibility: .visible,
            presenting: deletionCandidate
        ) { exercise in
            Button("Delete Exercise", role: .destructive) {
                delete(exercise)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes the custom exercise and every workout set that uses it. This cannot be undone.")
        }
        .sensoryFeedback(.success, trigger: deletionCount) { _, _ in SettingsStore.shared.workoutHaptics }
        .task(id: unreportedFailure) {
            await reportFailure()
        }
    }

    private func row(for exercise: Exercise) -> some View {
        NavigationLink {
            ExerciseDetailView(exercise: exercise)
        } label: {
            ExerciseLibraryRow(exercise: exercise)
        }
        .swipeActions(edge: .trailing) {
            // Red by tint and not by role: for a destructive swipe the list takes the row away at once, although the
            // question is still open.
            Button("Delete", systemImage: "trash") {
                askToDelete(exercise)
            }
            .tint(.red)

            Button("Edit", systemImage: "pencil") {
                sheet = .edit(exercise)
            }
            .tint(.accentColor)
        }
        .contextMenu {
            Button("Edit Exercise", systemImage: "pencil") {
                sheet = .edit(exercise)
            }
            Button("Delete Exercise", systemImage: "trash", role: .destructive) {
                askToDelete(exercise)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Custom Exercises", systemImage: "dumbbell.fill")
        } description: {
            Text("Create an exercise to start building your library.")
        } actions: {
            Button("Create Exercise") {
                sheet = .create
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
    }

    @ViewBuilder
    private func content(of sheet: CustomExercisesSheet) -> some View {
        switch sheet {
        case .create:
            CreateCustomExerciseSheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        case .edit(let exercise):
            EditCustomExerciseSheet(exercise: exercise)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        case .deletionFailure(let message):
            LiteweightStatusSheet(
                headerTitle: "Custom Exercises",
                title: "Could not delete exercise",
                message: message,
                systemImage: "exclamationmark.triangle.fill",
                tint: .red
            )
        }
    }

    private func summary(count: Int) -> String {
        count == 1
            ? "1 custom exercise · private to liteweight"
            : "\(count) custom exercises · private to liteweight"
    }

    private func askToDelete(_ exercise: Exercise) {
        deletionCandidate = exercise
        isAskingToDelete = true
    }

    private func delete(_ exercise: Exercise) {
        do {
            try CustomExerciseDeletion(store: exerciseStore, context: managedObjectContext).delete(exercise)
            deletionCount += 1
        } catch {
            unreportedFailure = error.localizedDescription
        }
    }

    /// A sheet that is presented while the question is still closing gets lost, and SwiftUI doesn't say when that
    /// is gone. UIKit knows, so this waits for that and not for a guessed time.
    private func reportFailure() async {
        guard let message = unreportedFailure else { return }
        while coverage.isCovered {
            do {
                try await Task.sleep(for: .milliseconds(20))
            } catch {
                return
            }
        }
        sheet = .deletionFailure(message)
        unreportedFailure = nil
    }
}

private enum CustomExercisesSheet: Identifiable {
    case create
    case edit(Exercise)
    case deletionFailure(String)

    var id: String {
        switch self {
        case .create: "create"
        case .edit(let exercise): exercise.uuid.uuidString
        case .deletionFailure: "deletionFailure"
        }
    }
}

/// Deletes a custom exercise and everything logged with it, or changes nothing.
struct CustomExerciseDeletion {
    let store: ExerciseStore
    let context: NSManagedObjectContext

    func delete(_ exercise: Exercise) throws {
        let customExercises = store.customExercises
        var hasTouchedStore = false
        do {
            // Changes that were waiting in the context aren't part of this. Saved first, they survive a rollback.
            try saveChanges()

            let request = NSFetchRequest<WorkoutExercise>(entityName: "WorkoutExercise")
            request.predicate = NSPredicate(
                format: "%K == %@", #keyPath(WorkoutExercise.exerciseUuid), exercise.uuid as NSUUID
            )
            try context.fetch(request).forEach(context.delete)

            // A saved context can't be taken back but the store can, so the context goes last.
            hasTouchedStore = true
            try store.deleteCustomExercise(with: exercise.uuid)
            try saveChanges()
        } catch {
            context.rollback()
            if hasTouchedStore {
                restore(customExercises)
            }
            throw error
        }
    }

    private func saveChanges() throws {
        if context.hasChanges {
            try context.save()
        }
    }

    private func restore(_ customExercises: [Exercise]) {
        // The file was written a moment ago or refused that as well. If it can't be written now, nothing more can be done.
        try? store.replaceCustomExercises(with: customExercises)
    }
}

/// Whether a question or a sheet is on top of a view, including one that is still closing.
@MainActor
private final class PresentationCoverage {
    fileprivate weak var controller: UIViewController?

    var isCovered: Bool {
        // Also finds what a parent controller presents, such as the one SwiftUI uses for the whole screen.
        controller?.presentedViewController != nil
    }
}

private struct PresentationCoverageReader: UIViewControllerRepresentable {
    let coverage: PresentationCoverage

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        coverage.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
