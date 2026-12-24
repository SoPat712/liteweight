// Gives any value an identity, for `.sheet(item:)`.

import Foundation

struct SheetItem<Value>: Identifiable {
    /// New for every item, so that an equal value presents a new sheet too.
    let id = UUID()
    let value: Value
}
