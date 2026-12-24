// Links that open the app from a widget, such as liteweight://startWorkout.

import Foundation

private let deepLinkScheme = "liteweight"

/// The raw value is the link's host.
enum DeepLink: String, CaseIterable {
    case startWorkout

    init?(url: URL) {
        // Hosts can arrive in lower case.
        guard url.isDeepLinkURL,
              let host = url.host(),
              let link = Self.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(host) == .orderedSame })
        else { return nil }
        self = link
    }

    static func url(for link: DeepLink) -> URL {
        URL(string: "\(deepLinkScheme)://\(link.rawValue)")!
    }
}

extension URL {
    var isDeepLinkURL: Bool {
        scheme?.caseInsensitiveCompare(deepLinkScheme) == .orderedSame
    }
}
