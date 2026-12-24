// The exercise charts pinned to Home.

import Combine
import Foundation
import WorkoutDataKit

struct PinnedChart: Hashable, Codable {
    let exerciseUuid: UUID
    let measurementType: WorkoutExerciseChartData.MeasurementType
}

// Coded as its raw value, which the standard library does for enums that have one.
extension WorkoutExerciseChartData.MeasurementType: Codable {}

final class PinnedChartsStore: ObservableObject {
    static let shared = PinnedChartsStore()

    let objectWillChange = ObservableObjectPublisher()

    private let defaults = UserDefaults.standard
    private let key = "pinnedChartsKey"

    private init() {}

    // Decoded on every read and never kept: restoring a backup changes the stored value without going through here.
    var pinnedCharts: [PinnedChart] {
        get {
            guard let data = defaults.data(forKey: key) else { return [] }
            return (try? JSONDecoder().decode([PinnedChart].self, from: data)) ?? []
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue.uniqed()) else {
                assertionFailure("Pinned charts are plain strings and can always be encoded.")
                return
            }
            objectWillChange.send()
            defaults.set(data, forKey: key)
        }
    }
}
