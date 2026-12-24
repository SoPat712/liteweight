// An array without its repeats.

import Foundation

public extension Array where Element: Hashable {
    /// The array without repeats. The first of each element stays, in the original order.
    func uniqed() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
