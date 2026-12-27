// Which tab is open, and whether the workout is shown in full.

import SwiftUI

/// For views that only change the tab or open the workout: reading SceneState
/// from the environment does not subscribe, so tab switches don't re-render them.
private struct SceneStateReferenceKey: EnvironmentKey {
    static let defaultValue = SceneState()
}

extension EnvironmentValues {
    var sceneStateReference: SceneState {
        get { self[SceneStateReferenceKey.self] }
        set { self[SceneStateReferenceKey.self] = newValue }
    }
}

/// Manual summary choice survives logger presentation changes in this scene.
/// An unseen workout has no entry and therefore starts expanded.
final class WorkoutSummaryState: ObservableObject {
    @Published var collapsedWorkouts: Set<String> = []
}

final class SceneState: ObservableObject {
    @Published var selectedTab: Tab = .workout
    @Published var isCurrentWorkoutExpanded = true
    /// Not @Published: toggling the logger summary must re-render only the
    /// logger, not every tab that observes this scene state.
    let workoutSummary = WorkoutSummaryState()

    /// Goes to the workout in progress. Assigning a published value redraws every tab even when it stays the same.
    func showCurrentWorkout() {
        if selectedTab != .workout { selectedTab = .workout }
        if !isCurrentWorkoutExpanded { isCurrentWorkoutExpanded = true }
    }

    enum Tab: Int, Hashable {
        case home = 0
        case history = 1
        case workout = 2
        case exercises = 3
        case settings = 4
    }
}
