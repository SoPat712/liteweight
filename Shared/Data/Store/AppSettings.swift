// The app's settings as properties of the user defaults shared by the app, its widgets and its extensions.

import Foundation
import SwiftUI

enum LiteweightAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var subtitle: String {
        switch self {
        case .system: return "Match the system setting"
        case .light: return "Always use Light appearance"
        case .dark: return "Always use Dark appearance"
        }
    }

    var systemImage: String {
        switch self {
        case .system: return "iphone"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

extension UserDefaults {
    /// The keys are part of existing installs and backups: renaming a case loses the person's setting.
    enum SettingsKeys: String, CaseIterable {
        case weightUnit
        case liteweightAppearance
        case defaultRestTime
        case defaultRestTimeDumbbellBased
        case defaultRestTimeBarbellBased
        case keepRestTimerRunning
        case autoBackup
        case watchCompanion
        case healthTestMode
        case autoStartRestTimer
        case keepScreenAwakeDuringWorkout
        case showPlateCalculator
        case showWarmUpCalculator
        case logRPE
        case prefillPreviousValues
        case supersetAutoScroll
        case inlineSetTimer
        case workoutSounds
        case workoutHaptics
        case personalRecordAlerts
    }

    /// The stored value, or nil when there is none of this type.
    private func stored<Value>(_ key: SettingsKeys) -> Value? {
        object(forKey: key.rawValue) as? Value
    }

    private func store(_ value: Any, as key: SettingsKeys) {
        set(value, forKey: key.rawValue)
    }
}

extension UserDefaults {
    var weightUnit: WeightUnit {
        get {
            if let unit = stored(.weightUnit).flatMap(WeightUnit.init(rawValue:)) {
                return unit
            }
            // Stored at once, so that changing the region later doesn't change the unit.
            let unit: WeightUnit = Locale.current.measurementSystem == .us ? .imperial : .metric
            store(unit.rawValue, as: .weightUnit)
            return unit
        }
        set { store(newValue.rawValue, as: .weightUnit) }
    }

    var liteweightAppearance: LiteweightAppearance {
        get { stored(.liteweightAppearance).flatMap(LiteweightAppearance.init(rawValue:)) ?? .system }
        set { store(newValue.rawValue, as: .liteweightAppearance) }
    }

    /// Lets a debug build try the Apple Health export. A release build ignores what a debug build stored.
    var healthTestMode: Bool {
        get {
            #if DEBUG
            return stored(.healthTestMode) ?? false
            #else
            return false
            #endif
        }
        set {
            #if DEBUG
            store(newValue, as: .healthTestMode)
            #endif
        }
    }

    var syncFinishedWorkoutsWithHealth: Bool {
        get { object(forKey: Self.syncFinishedWorkoutsWithHealthKey) as? Bool ?? true }
        set { set(newValue, forKey: Self.syncFinishedWorkoutsWithHealthKey) }
    }

    private static let syncFinishedWorkoutsWithHealthKey = "liteweight.finishWorkout.syncWithHealth"
}

// The rest of the settings only differ in their name, their type and what they are without a stored value.
extension UserDefaults {
    var defaultRestTime: TimeInterval {
        get { stored(.defaultRestTime) ?? 90 }
        set { store(newValue, as: .defaultRestTime) }
    }
    var defaultRestTimeDumbbellBased: TimeInterval {
        get { stored(.defaultRestTimeDumbbellBased) ?? 150 }
        set { store(newValue, as: .defaultRestTimeDumbbellBased) }
    }
    var defaultRestTimeBarbellBased: TimeInterval {
        get { stored(.defaultRestTimeBarbellBased) ?? 180 }
        set { store(newValue, as: .defaultRestTimeBarbellBased) }
    }
    var keepRestTimerRunning: Bool {
        get { stored(.keepRestTimerRunning) ?? true }
        set { store(newValue, as: .keepRestTimerRunning) }
    }
    var autoBackup: Bool {
        get { stored(.autoBackup) ?? false }
        set { store(newValue, as: .autoBackup) }
    }
    var watchCompanion: Bool {
        get { stored(.watchCompanion) ?? true }
        set { store(newValue, as: .watchCompanion) }
    }
    var autoStartRestTimer: Bool {
        get { stored(.autoStartRestTimer) ?? true }
        set { store(newValue, as: .autoStartRestTimer) }
    }
    var keepScreenAwakeDuringWorkout: Bool {
        get { stored(.keepScreenAwakeDuringWorkout) ?? false }
        set { store(newValue, as: .keepScreenAwakeDuringWorkout) }
    }
    var showPlateCalculator: Bool {
        get { stored(.showPlateCalculator) ?? true }
        set { store(newValue, as: .showPlateCalculator) }
    }
    var showWarmUpCalculator: Bool {
        get { stored(.showWarmUpCalculator) ?? true }
        set { store(newValue, as: .showWarmUpCalculator) }
    }
    var logRPE: Bool {
        get { stored(.logRPE) ?? true }
        set { store(newValue, as: .logRPE) }
    }
    var prefillPreviousValues: Bool {
        get { stored(.prefillPreviousValues) ?? true }
        set { store(newValue, as: .prefillPreviousValues) }
    }
    var supersetAutoScroll: Bool {
        get { stored(.supersetAutoScroll) ?? true }
        set { store(newValue, as: .supersetAutoScroll) }
    }
    var inlineSetTimer: Bool {
        get { stored(.inlineSetTimer) ?? true }
        set { store(newValue, as: .inlineSetTimer) }
    }
    var workoutSounds: Bool {
        get { stored(.workoutSounds) ?? true }
        set { store(newValue, as: .workoutSounds) }
    }
    var workoutHaptics: Bool {
        get { stored(.workoutHaptics) ?? true }
        set { store(newValue, as: .workoutHaptics) }
    }
    var personalRecordAlerts: Bool {
        get { stored(.personalRecordAlerts) ?? true }
        set { store(newValue, as: .personalRecordAlerts) }
    }
}
