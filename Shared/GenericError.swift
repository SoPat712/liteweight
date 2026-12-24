// An error that is only a text to show.

import Foundation

struct GenericError: LocalizedError {
    let description: String

    var errorDescription: String? { description }
}
