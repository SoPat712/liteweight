// Tests the stored settings, the weight units, the rest alert's sound rule and the names of backup files.

import Combine
import SwiftUI
import UserNotifications
import XCTest
@testable import liteweight

final class SettingsAndBackupFileTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var directory: URL!

    override func setUpWithError() throws {
        suiteName = "SettingsAndBackupFileTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SettingsAndBackupFileTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        try FileManager.default.removeItem(at: directory)
        directory = nil
    }

    // MARK: - Settings table

    func testEveryKeyHasTheNameOfItsProperty() {
        XCTAssertEqual(Set(UserDefaults.SettingsKeys.allCases.map(\.rawValue)), [
            "weightUnit", "liteweightAppearance", "defaultRestTime", "defaultRestTimeDumbbellBased",
            "defaultRestTimeBarbellBased", "keepRestTimerRunning", "autoBackup", "watchCompanion", "healthTestMode",
            "autoStartRestTimer", "keepScreenAwakeDuringWorkout", "showPlateCalculator", "showWarmUpCalculator",
            "logRPE", "prefillPreviousValues", "supersetAutoScroll", "inlineSetTimer", "workoutSounds",
            "workoutHaptics", "personalRecordAlerts"
        ])
    }

    func testRestTimes() {
        checkSetting("defaultRestTime", \.defaultRestTime, \.defaultRestTime, default: 90, other: 75)
        checkSetting(
            "defaultRestTimeDumbbellBased", \.defaultRestTimeDumbbellBased, \.defaultRestTimeDumbbellBased,
            default: 150, other: 120.5
        )
        checkSetting(
            "defaultRestTimeBarbellBased", \.defaultRestTimeBarbellBased, \.defaultRestTimeBarbellBased,
            default: 180, other: 240
        )
    }

    func testSwitchesThatStartOn() {
        checkSetting(
            "keepRestTimerRunning", \.keepRestTimerRunning, \.keepRestTimerRunning, default: true, other: false
        )
        checkSetting("watchCompanion", \.watchCompanion, \.watchCompanion, default: true, other: false)
        checkSetting("autoStartRestTimer", \.autoStartRestTimer, \.autoStartRestTimer, default: true, other: false)
        checkSetting("showPlateCalculator", \.showPlateCalculator, \.showPlateCalculator, default: true, other: false)
        checkSetting(
            "showWarmUpCalculator", \.showWarmUpCalculator, \.showWarmUpCalculator, default: true, other: false
        )
        checkSetting("logRPE", \.logRPE, \.logRPE, default: true, other: false)
        checkSetting(
            "prefillPreviousValues", \.prefillPreviousValues, \.prefillPreviousValues, default: true, other: false
        )
        checkSetting("supersetAutoScroll", \.supersetAutoScroll, \.supersetAutoScroll, default: true, other: false)
        checkSetting("inlineSetTimer", \.inlineSetTimer, \.inlineSetTimer, default: true, other: false)
        checkSetting("workoutSounds", \.workoutSounds, \.workoutSounds, default: true, other: false)
        checkSetting("workoutHaptics", \.workoutHaptics, \.workoutHaptics, default: true, other: false)
        checkSetting(
            "personalRecordAlerts", \.personalRecordAlerts, \.personalRecordAlerts, default: true, other: false
        )
    }

    func testSwitchesThatStartOff() {
        checkSetting("autoBackup", \.autoBackup, \.autoBackup, default: false, other: true)
        checkSetting(
            "keepScreenAwakeDuringWorkout", \.keepScreenAwakeDuringWorkout, \.keepScreenAwakeDuringWorkout,
            default: false, other: true
        )
    }

    func testTheWatchFollowsTheLoggingSettings() throws {
        let watchSuite = suiteName + ".watch"
        let watch = try XCTUnwrap(UserDefaults(suiteName: watchSuite))
        defer { watch.removePersistentDomain(forName: watchSuite) }

        XCTAssertFalse(LoggingSetting.store(LoggingSetting.values(in: defaults), in: watch), "Both start with the same settings")
        defaults.logRPE = false
        defaults.autoStartRestTimer = false
        defaults.prefillPreviousValues = false
        defaults.supersetAutoScroll = false
        defaults.personalRecordAlerts = false
        XCTAssertTrue(LoggingSetting.store(LoggingSetting.values(in: defaults), in: watch))
        for setting in LoggingSetting.allCases {
            XCTAssertFalse(setting.isOn(in: watch), setting.rawValue)
        }
        XCTAssertFalse(LoggingSetting.store(LoggingSetting.values(in: defaults), in: watch), "Nothing new")

        // An iPhone with an older version sends only some of them.
        XCTAssertTrue(LoggingSetting.store(["logRPE": true], in: watch))
        XCTAssertTrue(LoggingSetting.logRPE.isOn(in: watch))
        XCTAssertFalse(LoggingSetting.autoStartRestTimer.isOn(in: watch))
    }

    func testHealthTestModeExistsOnlyInDebugBuilds() {
        #if DEBUG
        checkSetting("healthTestMode", \.healthTestMode, \.healthTestMode, default: false, other: true)
        #else
        let key = UserDefaults.SettingsKeys.healthTestMode.rawValue
        defaults.set(true, forKey: key)
        XCTAssertFalse(defaults.healthTestMode)
        defaults.removeObject(forKey: key)

        let store = SettingsStore(userDefaults: defaults)
        var announcements = 0
        let observation = store.objectWillChange.sink { announcements += 1 }
        store.healthTestMode = true
        defaults.healthTestMode = true
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertFalse(store.healthTestMode)
        XCTAssertEqual(announcements, 0)
        observation.cancel()
        #endif
    }

    func testAppearanceSetting() {
        checkSetting(
            "liteweightAppearance", \.liteweightAppearance, \.appearance,
            default: .system, other: .dark, storedOther: "dark"
        )

        defaults.set("sepia", forKey: "liteweightAppearance")
        XCTAssertEqual(defaults.liteweightAppearance, .system)
        XCTAssertEqual(defaults.string(forKey: "liteweightAppearance"), "sepia")
    }

    func testWeightUnitFollowsTheRegionOnceAndIsThenKept() {
        let regional: WeightUnit = Locale.current.measurementSystem == .us ? .imperial : .metric
        let other: WeightUnit = regional == .metric ? .imperial : .metric

        XCTAssertEqual(defaults.weightUnit, regional)
        XCTAssertEqual(defaults.string(forKey: "weightUnit"), regional.rawValue)

        defaults.set(other.rawValue, forKey: "weightUnit")
        XCTAssertEqual(defaults.weightUnit, other)

        for invalid in [5, "stone"] as [Any] {
            defaults.set(invalid, forKey: "weightUnit")
            XCTAssertEqual(defaults.weightUnit, regional)
            XCTAssertEqual(defaults.string(forKey: "weightUnit"), regional.rawValue)
        }

        checkStore(\.weightUnit, key: "weightUnit", other: other, storedOther: other.rawValue)
    }

    func testSyncFinishedWorkoutsWithHealth() {
        let key = "liteweight.finishWorkout.syncWithHealth"
        XCTAssertTrue(defaults.syncFinishedWorkoutsWithHealth)
        XCTAssertNil(defaults.object(forKey: key))

        defaults.syncFinishedWorkoutsWithHealth = false
        XCTAssertFalse(defaults.syncFinishedWorkoutsWithHealth)
        XCTAssertEqual(defaults.object(forKey: key) as? Bool, false)

        defaults.set("no", forKey: key)
        XCTAssertTrue(defaults.syncFinishedWorkoutsWithHealth)
    }

    func testAppearanceTexts() {
        XCTAssertEqual(LiteweightAppearance.allCases.map(\.id), ["system", "light", "dark"])
        XCTAssertEqual(LiteweightAppearance.allCases.map(\.title), ["System", "Light", "Dark"])
        XCTAssertEqual(LiteweightAppearance.allCases.map(\.subtitle), [
            "Match the system setting", "Always use Light appearance", "Always use Dark appearance"
        ])
        XCTAssertEqual(LiteweightAppearance.allCases.map(\.systemImage), ["iphone", "sun.max.fill", "moon.fill"])
        XCTAssertEqual(LiteweightAppearance.allCases.map(\.colorScheme), [nil, .light, .dark])
    }

    // MARK: - Settings store

    func testStoreAnnouncesAChangeAfterARestore() {
        let store = SettingsStore(userDefaults: defaults)
        let announced = expectation(description: "The store announces a change")
        let observation = store.objectWillChange.sink {
            XCTAssertTrue(Thread.isMainThread)
            announced.fulfill()
        }
        // Behind the store's back, as a restore does it.
        defaults.set(false, forKey: "logRPE")

        DispatchQueue.global().async {
            NotificationCenter.default.post(name: SettingsStore.restoredFromBackupNotification, object: nil)
        }
        wait(for: [announced], timeout: 10)
        XCTAssertFalse(store.logRPE)
        observation.cancel()
    }

    func testNotificationNames() {
        XCTAssertEqual(SettingsStore.restoredFromBackupNotification.rawValue, "liteweight.settingsRestoredFromBackup")
        XCTAssertEqual(SettingsStore.healthTestModeEnabledNotification.rawValue, "liteweight.healthTestModeEnabled")
    }

    #if DEBUG
    func testTurningHealthTestModeOnIsPostedBeforeTheSetterReturns() {
        let store = SettingsStore(userDefaults: defaults)
        var posts = 0
        let observation = NotificationCenter.default
            .publisher(for: SettingsStore.healthTestModeEnabledNotification, object: store)
            .sink { _ in
                posts += 1
                XCTAssertTrue(store.healthTestMode)
            }
        store.healthTestMode = true
        XCTAssertEqual(posts, 1)
        store.healthTestMode = false
        XCTAssertEqual(posts, 1)
        observation.cancel()
    }

    func testPreviewStoresHaveTheirUnitAndLeaveOtherDefaultsAlone() {
        let suiteNames = WeightUnit.allCases.map { "liteweight.preview.\($0.rawValue)" }
        defer { suiteNames.forEach { defaults.removePersistentDomain(forName: $0) } }

        XCTAssertEqual(SettingsStore.preview(.metric).weightUnit, .metric)
        XCTAssertEqual(SettingsStore.preview(.imperial).weightUnit, .imperial)
        XCTAssertNil(defaults.object(forKey: "weightUnit"))
    }
    #endif

    // MARK: - Weight unit

    func testWeightUnitTextsAndSteps() {
        XCTAssertEqual(WeightUnit.allCases.map(\.rawValue), ["metric", "imperial"])
        XCTAssertEqual(WeightUnit.allCases.map(\.title), ["Metric (kg)", "Imperial (lb)"])
        XCTAssertEqual(WeightUnit.allCases.map(\.unit), [.kilograms, .pounds])
        XCTAssertEqual(WeightUnit.allCases.map(\.barbellIncrement), [2.5, 5])
        XCTAssertEqual(WeightUnit.allCases.map(\.barbellWeight), [20, 45])
        XCTAssertEqual(WeightUnit.allCases.map(\.adjustmentStep), [2.5, 2.5])
    }

    func testConvertingThereAndBackGivesTheSameNumber() {
        for weight in [20, 127.5, 123980323.59392] {
            let pounds = WeightUnit.convert(weight: weight, from: .metric, to: .imperial)
            XCTAssertEqual(WeightUnit.convert(weight: pounds, from: .imperial, to: .metric), weight)
        }
        for weight in [45, 900, 123980323.59392] {
            let kilograms = WeightUnit.convert(weight: weight, from: .imperial, to: .metric)
            XCTAssertEqual(WeightUnit.convert(weight: kilograms, from: .metric, to: .imperial), weight)
        }
        XCTAssertEqual(WeightUnit.convert(weight: 100, from: .metric, to: .imperial), 220.462, accuracy: 0.001)
        XCTAssertEqual(WeightUnit.convert(weight: 100, from: .metric, to: .metric), 100)
    }

    func testNumberFormatters() {
        let cases: [(NumberFormatter, english: String, german: String)] = [
            (WeightUnit.metric.numberFormatter, "1234.568", "1234,568"),
            (WeightUnit.metric.displayNumberFormatter, "1,234.568", "1.234,568"),
            (WeightUnit.metric.estimateNumberFormatter, "1,234.6", "1.234,6")
        ]
        for (formatter, english, german) in cases {
            formatter.locale = Locale(identifier: "en_US")
            XCTAssertEqual(formatter.string(from: 1234.5678), english)
            XCTAssertEqual(formatter.string(from: 60), "60")
            formatter.locale = Locale(identifier: "de_DE")
            XCTAssertEqual(formatter.string(from: 1234.5678), german)
        }
    }

    func testMassFormatterKeepsTheUnitItIsGiven() {
        let english = WeightUnit.metric.formatter(locale: Locale(identifier: "en_US"))
        let german = WeightUnit.imperial.formatter(locale: Locale(identifier: "de_DE"))
        let kilograms = Measurement(value: 1234.5, unit: UnitMass.kilograms)
        let pounds = Measurement(value: 225, unit: UnitMass.pounds)
        XCTAssertEqual(plainSpaces(english.string(from: kilograms)), "1,234.5 kg")
        XCTAssertEqual(plainSpaces(english.string(from: pounds)), "225 lb")
        XCTAssertEqual(plainSpaces(german.string(from: kilograms)), "1.234,5 kg")
    }

    func testEveryFormatterIsANewObject() {
        let unit = WeightUnit.metric
        XCTAssertFalse(unit.numberFormatter === unit.numberFormatter)
        XCTAssertFalse(unit.displayNumberFormatter === unit.displayNumberFormatter)
        XCTAssertFalse(unit.estimateNumberFormatter === unit.estimateNumberFormatter)
        XCTAssertFalse(unit.formatter === unit.formatter)
        let locale = Locale(identifier: "en_US")
        XCTAssertFalse(unit.formatter(locale: locale) === unit.formatter(locale: locale))
    }

    func testFormattedWeights() {
        let english = Locale(identifier: "en_US")
        let german = Locale(identifier: "de_DE")
        XCTAssertEqual(
            plainSpaces(WeightUnit.format(weight: 100, from: .metric, to: .metric, locale: english)), "100 kg"
        )
        XCTAssertEqual(
            plainSpaces(WeightUnit.format(weight: 100, from: .metric, to: .imperial, locale: english)), "220.462 lb"
        )
        XCTAssertEqual(
            plainSpaces(WeightUnit.format(weight: 1234.5, from: .metric, to: .metric, locale: german)), "1.234,5 kg"
        )
        XCTAssertEqual(
            WeightUnit.format(weight: 60, from: .metric, to: .metric),
            WeightUnit.format(weight: 60, from: .metric, to: .metric, locale: .current)
        )
    }

    func testFormattingOnManyThreadsWhileTheLocaleChanges() {
        let locales = ["en_US", "de_DE"].map(Locale.init(identifier:))
        let expected = locales.map { WeightUnit.format(weight: 1234.5, from: .metric, to: .metric, locale: $0) }
        let finished = expectation(description: "All weights are formatted")
        finished.expectedFulfillmentCount = 400
        DispatchQueue.global().async {
            DispatchQueue.concurrentPerform(iterations: 400) { index in
                let text = WeightUnit.format(weight: 1234.5, from: .metric, to: .metric, locale: locales[index % 2])
                XCTAssertEqual(text, expected[index % 2])
                finished.fulfill()
            }
        }
        // From the main thread, since the app's screens listen to it as well.
        for _ in 0..<20 {
            NotificationCenter.default.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        }
        wait(for: [finished], timeout: 10)
    }

    // MARK: - Typed weights

    func testTypedWeightsWithAPoint() {
        checkInput([
            "": "", "100": "100", "102.5": "102.5", "12.": "12.", ".5": "0.5", ".": "0.", "1.2.3": "1.23",
            "1.23456": "1.234", "1,234.5 lb": "1234.5", "-20 kg": "20", "abc": "", "٤٢.٥": "42.5", "10²": "10"
        ], decimalSeparator: ".", groupingSeparator: ",")
    }

    func testTypedWeightsWithACommaWhereThePointGroups() {
        checkInput([
            "82,5": "82,5", "82.5": "82,5", ",5": "0,5", ".5": "0,5", "1.005": "1005", "12.005.250": "12005250",
            "1.005 kg": "1005", "1.005,5": "1005,5", "1.0055": "1,005", "1005.250": "1005,250", "1,5,5": "1,55"
        ], decimalSeparator: ",", groupingSeparator: ".")
    }

    func testTypedWeightsWithACommaWhereASpaceGroups() {
        checkInput([
            "1.005": "1,005", "1 005,5": "1005,5", "1.005,5": "1005,5"
        ], decimalSeparator: ",", groupingSeparator: "\u{202F}")
    }

    func testTypedWeightsWithoutDecimals() {
        checkInput([
            "12": "12", "12.7": "12", "12.": "12", ".5": "", "1,234": "1234"
        ], maximumFractionDigits: 0, decimalSeparator: ".", groupingSeparator: ",")
    }

    // MARK: - Rest alert

    func testRestAlertSoundNeedsBothSettings() {
        for (appSounds, systemSound, plays) in [
            (true, .enabled, true), (false, .enabled, false), (true, .disabled, false),
            (true, .notSupported, false), (false, .disabled, false)
        ] as [(Bool, UNNotificationSetting, Bool)] {
            let result = NotificationManager.shouldPlayRestTimerSound(
                appSoundsEnabled: appSounds, systemSoundSetting: systemSound
            )
            XCTAssertEqual(result, plays)
        }
    }

    // MARK: - Backup files

    func testFolderNames() throws {
        let identifier = try XCTUnwrap(UUID(uuidString: "3F2A0000-1111-4222-8333-444455556666"))
        XCTAssertEqual(BackupFileStore.folderName(device: "iPhone", identifier: identifier), "iPhone 3F2A")
        XCTAssertEqual(BackupFileStore.folderName(device: "Gym/Phone: 2", identifier: nil), "GymPhone 2")
        XCTAssertEqual(BackupFileStore.folderName(device: "a\\b/c:d*e?f\"g<h>i|j", identifier: nil), "abcdefghij")
        XCTAssertEqual(BackupFileStore.folderName(device: "Gym\nPhone\tTwo\r\n3", identifier: nil), "Gym Phone Two 3")
        XCTAssertEqual(BackupFileStore.folderName(device: "Gym\u{FFFF}Phone 👩‍💻", identifier: nil), "GymPhone 👩‍💻")
    }

    func testFolderNameNeverLeadsOutOfTheBackupFolder() {
        for device in ["", "/", ".", "..", "../.."] {
            XCTAssertEqual(BackupFileStore.folderName(device: device, identifier: nil), "Unknown Device")
        }
    }

    func testOneFileADayWrittenOverTheEarlierOne() throws {
        let morning = try date(2026, 12, 23, hour: 8)
        let evening = try date(2026, 12, 23, hour: 21)
        let nextDay = try date(2026, 12, 24, hour: 8)

        let first = try writeBackup("first", date: morning)
        XCTAssertEqual(first.lastPathComponent, "2026-12-23.\(LiteweightBackup.backupFilenameExtension)")
        XCTAssertEqual(try writeBackup("second", date: evening), first)
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "second")

        let third = try writeBackup("third", date: nextDay)
        XCTAssertEqual(third.lastPathComponent, "2026-12-24.\(LiteweightBackup.backupFilenameExtension)")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 2)
    }

    func testBackupsAfterARestoreLeaveTheFileOfThatDayAlone() throws {
        let morning = try date(2026, 12, 23, hour: 8)
        let evening = try date(2026, 12, 23, hour: 21)
        let nextDay = try date(2026, 12, 24, hour: 8)

        let replaced = try writeBackup("replaced by the restore", date: morning)
        BackupFileStore.noteRestore(date: morning, defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: "backup.restoreDay"), "2026-12-23")

        let later = try writeBackup("restored", date: evening)
        XCTAssertEqual(later.lastPathComponent, "2026-12-23 after restore.\(LiteweightBackup.backupFilenameExtension)")
        XCTAssertEqual(try String(contentsOf: replaced, encoding: .utf8), "replaced by the restore")

        let next = try writeBackup("next day", date: nextDay)
        XCTAssertEqual(next.lastPathComponent, "2026-12-24.\(LiteweightBackup.backupFilenameExtension)")
    }

    func testListingReadsTheSubfoldersNewestFirst() throws {
        let fileExtension = LiteweightBackup.backupFilenameExtension
        try makeFile("Phone A/2026-12-20.\(fileExtension)", text: "old", created: date(2026, 12, 20, hour: 8))
        try makeFile("Phone B/2026-12-22.\(fileExtension)", text: "newest", created: date(2026, 12, 22, hour: 8))
        try makeFile("Phone A/2026-12-21.\(fileExtension)", text: "newer", created: date(2026, 12, 21, hour: 8))
        try makeFile("Phone A/shopping.txt", text: "no backup", created: date(2026, 12, 23, hour: 8))
        try makeFile("2026-12-23.\(fileExtension)", text: "in no subfolder", created: date(2026, 12, 23, hour: 8))

        let listing = try BackupFileStore.readBackups(in: directory)
        XCTAssertFalse(listing.isDownloading)
        XCTAssertEqual(listing.backups.map(\.deviceName), ["Phone B", "Phone A", "Phone A"])
        XCTAssertEqual(listing.backups.map(\.fileSize), [6, 5, 3])
        XCTAssertEqual(listing.backups.first?.creationDate, try date(2026, 12, 22, hour: 8))
    }

    func testOnlyThisDevicesOldDailyBackupsAreOld() throws {
        func backup(_ path: String) -> BackupFile {
            let url = directory.appendingPathComponent(path).appendingPathExtension(LiteweightBackup.backupFilenameExtension)
            // The same date for all, as after a download from iCloud.
            return BackupFile(url: url, creationDate: Date(timeIntervalSince1970: 0), fileSize: 1,
                              deviceName: url.deletingLastPathComponent().lastPathComponent)
        }
        let newest = (1...29).map { backup(String(format: "iPhone 3F2A/2026-12-%02d", $0)) }
        let earlier = [backup("iPhone/2026-11-30"), backup("iPhone/2026-11-29"), backup("iPhone 3F2A/2026-11-28 after restore"),
                       backup("iPhone 3F2A/2026-11-28")]
        let others = [backup("iPhone 77B1/2025-01-01"), backup("iPhone/before the new phone")]
        let folders: Set = ["iPhone 3F2A", "iPhone"]

        XCTAssertEqual(BackupFileStore.oldBackups(among: (others + earlier + newest).shuffled(), folders: folders).map(\.url),
                       earlier.dropFirst().map(\.url))
        XCTAssertTrue(BackupFileStore.oldBackups(among: newest + others + earlier.prefix(1), folders: folders).isEmpty)
    }

    // MARK: - Helpers

    /// Checks one row of the settings table on the defaults and on the store.
    private func checkSetting<Value: Equatable>(
        _ key: String,
        _ property: ReferenceWritableKeyPath<UserDefaults, Value>,
        _ storeProperty: ReferenceWritableKeyPath<SettingsStore, Value>,
        default defaultValue: Value,
        other: Value,
        storedOther: Any? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(defaults[keyPath: property], defaultValue, "\(key) by default", file: file, line: line)
        XCTAssertNil(defaults.object(forKey: key), "\(key) is stored by reading it", file: file, line: line)

        defaults[keyPath: property] = other
        XCTAssertEqual(defaults[keyPath: property], other, "\(key) after writing", file: file, line: line)
        XCTAssertEqual(
            defaults.object(forKey: key) as? NSObject, (storedOther ?? other) as? NSObject,
            "\(key) as stored", file: file, line: line
        )

        for wrong in ["yes", Data([1])] as [Any] {
            defaults.set(wrong, forKey: key)
            XCTAssertEqual(defaults[keyPath: property], defaultValue, "\(key) of a wrong type", file: file, line: line)
        }

        checkStore(storeProperty, key: key, other: other, storedOther: storedOther ?? other, file: file, line: line)
    }

    /// Checks that the store reads the defaults and announces a change once, on this thread, before it is stored.
    private func checkStore<Value: Equatable>(
        _ property: ReferenceWritableKeyPath<SettingsStore, Value>,
        key: String,
        other: Value,
        storedOther: Any,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let store = SettingsStore(userDefaults: defaults)
        defaults.removeObject(forKey: key)
        let original = store[keyPath: property]
        XCTAssertNotEqual(original, other, file: file, line: line)

        var valuesWhenAnnounced: [Value] = []
        let observation = store.objectWillChange.sink { valuesWhenAnnounced.append(store[keyPath: property]) }
        store[keyPath: property] = other
        XCTAssertEqual(valuesWhenAnnounced, [original], "\(key) is announced first", file: file, line: line)
        XCTAssertEqual(store[keyPath: property], other, "\(key) from the store", file: file, line: line)
        XCTAssertEqual(
            defaults.object(forKey: key) as? NSObject, storedOther as? NSObject,
            "\(key) as stored by the store", file: file, line: line
        )
        observation.cancel()

        defaults.removeObject(forKey: key)
        XCTAssertEqual(store[keyPath: property], original, "\(key) changed elsewhere", file: file, line: line)
    }

    private func checkInput(
        _ expectations: [String: String],
        maximumFractionDigits: Int = 3,
        decimalSeparator: String,
        groupingSeparator: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for (input, expected) in expectations {
            let result = WeightUnit.sanitizedDecimalInput(
                input,
                maximumFractionDigits: maximumFractionDigits,
                decimalSeparator: decimalSeparator,
                groupingSeparator: groupingSeparator
            )
            XCTAssertEqual(result, expected, "from \"\(input)\"", file: file, line: line)
        }
    }

    /// Some locales separate the number and the unit with a space that doesn't break.
    private func plainSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int) throws -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: hour)
        return try XCTUnwrap(Calendar(identifier: .gregorian).date(from: components))
    }

    private func writeBackup(_ text: String, date: Date) throws -> URL {
        try BackupFileStore.writeBackup(data: Data(text.utf8), directory: directory, date: date, defaults: defaults)
    }

    private func makeFile(_ path: String, text: String, created: Date) throws {
        let url = directory.appendingPathComponent(path)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try fileManager.setAttributes([.creationDate: created], ofItemAtPath: url.path)
    }
}
