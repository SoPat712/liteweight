// Array helpers that drop repeats and sort by how often an element occurs.

import Foundation

public extension Array where Element: Hashable {
    /// The array without repeats. The first of each element stays, in the original order.
    func uniqed() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }

    /// The same elements, rarest first. Elements that occur equally often keep their original order.
    func sortedByFrequency() -> [Element] {
        var counts = [Element: Int]()
        for element in self {
            counts[element, default: 0] += 1
        }
        // The position breaks ties, because the standard sort doesn't promise to be stable.
        return enumerated()
            .map { (count: counts[$0.element, default: 0], position: $0.offset, element: $0.element) }
            .sorted { ($0.count, $0.position) < ($1.count, $1.position) }
            .map(\.element)
    }
}
