// Debug builds once kept Apple Health's test mode switched on; this switches it off a single time.

import Foundation

extension SettingsStore {
    static func resetHealthTestModeForRealUseIfNeeded(defaults: UserDefaults = .appGroup) {
        #if DEBUG
        let resetKey = "healthTestModeRealUseReset.v1"
        guard !defaults.bool(forKey: resetKey) else { return }
        defaults.removeObject(forKey: UserDefaults.SettingsKeys.healthTestMode.rawValue)
        defaults.set(true, forKey: resetKey)
        #endif
    }
}
