// Encodes JSON for files that people open and read themselves.

import Foundation
import WorkoutDataKit

extension JSONEncoder {
    /// `exercises` are where the encoded workouts find the names of their exercises.
    static func readable(exercises: [Exercise]) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        if let key = CodingUserInfoKey.exercisesKey {
            encoder.userInfo[key] = exercises
        }
        return encoder
    }
}
