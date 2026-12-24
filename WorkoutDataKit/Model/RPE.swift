// The ratings of perceived exertion that a set can have.

import Foundation

public enum RPE {
    public static let allowedValues: [Double] = Array(stride(from: 5, through: 10, by: 0.5))
}
