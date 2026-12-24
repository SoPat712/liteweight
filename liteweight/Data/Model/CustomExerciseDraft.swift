// What someone types to create an exercise of their own, or to change one.

import Foundation
import WorkoutDataKit

struct CustomExerciseDraft {
    enum Role: CaseIterable, Hashable {
        case primary
        case secondary

        var title: String {
            switch self {
            case .primary: return "Primary"
            case .secondary: return "Secondary"
            }
        }
    }

    struct Muscle: Hashable {
        var role: Role
        /// The name as the exercise data has it.
        var name: String

        var shortTitle: String {
            Exercise.commonMuscleName(for: name)?.capitalized ?? "Other"
        }
    }

    var title = ""
    var description = ""
    var type = Exercise.ExerciseType.other
    /// One step per line.
    var stepsText = ""
    /// One tip per line.
    var tipsText = ""
    var muscles: Set<Muscle> = []

    init() {}

    init(exercise: Exercise) {
        title = exercise.title
        description = exercise.description ?? ""
        type = exercise.type
        stepsText = exercise.steps.joined(separator: "\n")
        tipsText = exercise.tips.joined(separator: "\n")
        muscles = Set(
            exercise.primaryMuscle.map { Muscle(role: .primary, name: $0) }
                + exercise.secondaryMuscle.map { Muscle(role: .secondary, name: $0) }
        )
    }
}

// MARK: - Text

extension CustomExerciseDraft {
    var cleanTitle: String { Self.trimmed(title) }

    var cleanDescription: String? {
        let text = Self.trimmed(description)
        return text.isEmpty ? nil : text
    }

    var steps: [String] { Self.items(in: stepsText) }

    var tips: [String] { Self.items(in: tipsText) }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func items(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { trimmed(String($0)) }
            .filter { !$0.isEmpty }
    }
}

// MARK: - Muscles

extension CustomExerciseDraft {
    var hasPrimaryMuscle: Bool {
        muscles.contains { $0.role == .primary }
    }

    /// Always in the same order: a set has none of its own, so rows would jump around.
    func muscles(_ role: Role) -> [Muscle] {
        muscles
            .filter { $0.role == role }
            .sorted { ($0.shortTitle, $0.name) < ($1.shortTitle, $1.name) }
    }

    /// The form in which an exercise stores its muscles.
    func muscleNames(_ role: Role) -> [String] {
        muscles(role).map(\.name)
    }

    var muscleSummary: String {
        var parts: [String] = []
        let primary = distinctShortTitles(.primary)
        if !primary.isEmpty {
            parts.append(primary.joined(separator: ", "))
        }
        let secondary = distinctShortTitles(.secondary)
        if !secondary.isEmpty {
            parts.append("+\(secondary.count) secondary")
        }
        return parts.isEmpty ? "None" : parts.joined(separator: " · ")
    }

    private func distinctShortTitles(_ role: Role) -> [String] {
        muscles(role).map(\.shortTitle).reduce(into: []) { titles, title in
            // Sorted by title, so equal ones are neighbours.
            if titles.last != title {
                titles.append(title)
            }
        }
    }
}

// MARK: - Checks

extension CustomExerciseDraft {
    /// `editing` is the exercise being changed, which may keep its name.
    func titleProblem(among exercises: [Exercise], editing: UUID? = nil) -> String? {
        let title = cleanTitle
        guard !title.isEmpty else { return nil }
        let isTaken = exercises.contains { exercise in
            exercise.uuid != editing
                && Self.trimmed(exercise.title).caseInsensitiveCompare(title) == .orderedSame
        }
        return isTaken ? "An exercise with this name already exists." : nil
    }

    func canSave(among exercises: [Exercise], editing: UUID? = nil) -> Bool {
        !cleanTitle.isEmpty
            && hasPrimaryMuscle
            && titleProblem(among: exercises, editing: editing) == nil
    }
}
