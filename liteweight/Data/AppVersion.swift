// The app's version and build number, for showing and for reports.

import Foundation

enum AppVersion {
    static let number = infoText("CFBundleShortVersionString")
    static let build = infoText("CFBundleVersion")

    static var text: String { "\(number) (\(build))" }

    private static func infoText(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?"
    }
}
