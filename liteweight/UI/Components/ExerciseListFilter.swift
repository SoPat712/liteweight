// The search behind an exercise list.

import Combine
import Foundation
import WorkoutDataKit

final class ExerciseListFilter: ObservableObject {
    @Published var query = ""
    /// What the list shows. A group with an empty title has no heading.
    @Published private(set) var groups: [ExerciseGroup]

    init(groups: [ExerciseGroup], store: ExerciseStore = .shared) {
        self.groups = groups

        let exercises = groups.flatMap(\.exercises)
        // A serial queue: searches finish in the order they began, so an older result never replaces a newer one.
        let searchQueue = DispatchQueue(label: "me.joshpatra.liteweight.exercise-search", qos: .userInitiated)

        $query
            .dropFirst() // the empty query at the start: `groups` is already right for it
            .debounce(for: .seconds(0.3), scheduler: DispatchQueue.main)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .removeDuplicates()
            .combineLatest(store.$lastPerformedDates)
            .receive(on: searchQueue)
            .map { query, lastPerformedDates in
                guard !query.isEmpty else { return groups }
                let matches = ExerciseStore.filter(
                    exercises: exercises,
                    using: query,
                    lastPerformedDates: lastPerformedDates
                )
                return [ExerciseGroup(title: "", exercises: matches)]
            }
            .receive(on: DispatchQueue.main)
            // Unlike `sink` or `assign(to:on:)`, this ends with the object and doesn't keep it alive.
            .assign(to: &$groups)
    }
}
