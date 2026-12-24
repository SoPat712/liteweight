// Gives SwiftUI the app's settings as an observable object with bindings.

import Combine
import Foundation

/// Every setting of `UserDefaults` is a property here under the same name: `settings.logRPE`, `$settings.logRPE`.
/// Nothing is kept in memory, because a restore or another process may change the defaults at any time.
@dynamicMemberLookup
final class SettingsStore: ObservableObject {
    /// Posted after a restored backup replaced the stored settings.
    static let restoredFromBackupNotification = Notification.Name("liteweight.settingsRestoredFromBackup")

    /// Posted by debug builds, with the store as object, when the Health test mode was turned on.
    static let healthTestModeEnabledNotification = Notification.Name("liteweight.healthTestModeEnabled")

    let objectWillChange = ObservableObjectPublisher()

    private let userDefaults: UserDefaults
    private var restoreObservation: AnyCancellable?

    init(userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
        restoreObservation = NotificationCenter.default
            .publisher(for: Self.restoredFromBackupNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    subscript<Value>(dynamicMember setting: ReferenceWritableKeyPath<UserDefaults, Value>) -> Value {
        get { userDefaults[keyPath: setting] }
        set {
            objectWillChange.send()
            userDefaults[keyPath: setting] = newValue
        }
    }

    var appearance: LiteweightAppearance {
        get { self.liteweightAppearance }
        set { self.liteweightAppearance = newValue }
    }

    var healthTestMode: Bool {
        get { userDefaults.healthTestMode }
        set {
            #if DEBUG
            objectWillChange.send()
            userDefaults.healthTestMode = newValue
            if newValue {
                NotificationCenter.default.post(name: Self.healthTestModeEnabledNotification, object: self)
            }
            #endif
        }
    }
}

#if DEBUG
extension SettingsStore {
    /// A store for SwiftUI previews that leaves the app's own settings alone.
    static func preview(_ unit: WeightUnit) -> SettingsStore {
        let suiteName = "liteweight.preview.\(unit.rawValue)"
        guard let userDefaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("No user defaults for \(suiteName)")
        }
        userDefaults.removePersistentDomain(forName: suiteName)
        userDefaults.weightUnit = unit
        return SettingsStore(userDefaults: userDefaults)
    }
}
#endif
