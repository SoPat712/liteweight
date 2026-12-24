// A titled section of exercises, and how a list of exercises is split into sections by muscle group.

import Foundation

public struct ExerciseGroup: Identifiable {
    public let title: String
    public let exercises: [Exercise]

    public var id: String { title }

    public init(title: String, exercises: [Exercise]) {
        self.title = title
        self.exercises = exercises
    }

    /// One section per muscle group, by name, each with its exercises by title. Exercises with equal
    /// titles keep the order they came in.
    public static func byMuscle(_ exercises: [Exercise]) -> [ExerciseGroup] {
        Dictionary(grouping: exercises, by: \.muscleGroup)
            .map { group, members in
                ExerciseGroup(title: group, exercises: members.sorted { $0.title < $1.title })
            }
            .sorted { $0.title < $1.title }
    }
}
