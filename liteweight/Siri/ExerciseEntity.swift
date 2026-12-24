// The exercise that Siri and Shortcuts can pick, and how they look one up.

import AppIntents
import WorkoutDataKit

struct ExerciseEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Exercise"
    static let defaultQuery = ExerciseEntityQuery()

    let id: UUID
    let title: String

    init(_ exercise: Exercise) {
        id = exercise.uuid
        title = exercise.title
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }
}

struct ExerciseEntityQuery: EntityStringQuery {
    private static let maximumResults = 30
    private static let maximumStarters = 10

    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [ExerciseEntity] {
        identifiers
            .compactMap { ExerciseStore.shared.find(with: $0) }
            .map { ExerciseEntity($0) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [ExerciseEntity] {
        let store = ExerciseStore.shared
        return ExerciseStore
            .filter(exercises: store.shownExercises, using: string, lastPerformedDates: store.lastPerformedDates)
            .prefix(Self.maximumResults)
            .map { ExerciseEntity($0) }
    }

    @MainActor
    func suggestedEntities() async throws -> [ExerciseEntity] {
        let exercises = ExerciseStore.shared.shownExercises
        let lastPerformedDates = ExerciseStore.shared.lastPerformedDates

        let performed = exercises
            .compactMap { exercise in lastPerformedDates[exercise.uuid].map { (exercise: exercise, date: $0) } }
            .sorted { $0.date > $1.date }
            .prefix(Self.maximumResults)
            .map { ExerciseEntity($0.exercise) }

        return performed.isEmpty ? starters(from: exercises) : performed
    }

    /// The big barbell lifts, for someone who hasn't logged anything yet.
    private func starters(from exercises: [Exercise]) -> [ExerciseEntity] {
        let lifts = ["Bench Press", "Squat", "Deadlift"]
        return exercises
            .lazy
            .filter { exercise in
                exercise.title.contains("Barbell") && lifts.contains { exercise.title.contains($0) }
            }
            .prefix(Self.maximumStarters)
            .map { ExerciseEntity($0) }
    }
}
