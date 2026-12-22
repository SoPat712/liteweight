import XCTest
import Dispatch
@testable import liteweight

final class LoggerAssistTests: XCTestCase {
    func testBarbellWithoutSavedSetupShowsPlateHint() {
        XCTAssertEqual(LoggerAssist.plateHintPresentation(
            isBarbell: true, equipment: ["barbell"], hasSavedSetup: false, showPlateCalculator: true
        ), .hint)
    }

    func testMachineWithoutSavedSetupShowsPlateSetupChip() {
        let equipment = [
            "machine", "chest machine", "machine: bench press", "machine: chest", "machine: butterfly",
            "smith machine", "lever", "lever machine", "leverage", "leverage machine",
            "sled", "sled machine", "t-bar machine", "plate-loaded", "plate loaded machine",
            " Smith Machine "
        ]
        for item in equipment {
            XCTAssertEqual(LoggerAssist.plateHintPresentation(
                isBarbell: false, equipment: [item], hasSavedSetup: false, showPlateCalculator: true
            ), .setUpChip, item)
        }
    }

    func testSavedMachineSetupShowsPlateHint() {
        let savedSetups = ["leg-press": PlateLoadout(mode: .machine(35), unit: .pound)]
        XCTAssertEqual(LoggerAssist.plateHintPresentation(
            isBarbell: false, equipment: ["sled machine"], hasSavedSetup: savedSetups["leg-press"] != nil,
            showPlateCalculator: true
        ), .hint)
    }

    func testSavedSetupInEveryModeShowsHintForOtherEquipment() {
        let savedSetups: [String: PlateLoadout] = [
            "bar": .standard(for: .pound),
            "no-bar": .init(mode: .noBar, loadedSides: .one, unit: .pound),
            "machine": .init(mode: .machine(0), unit: .pound)
        ]
        for key in savedSetups.keys {
            for equipment in [["dumbbell"], ["cable"], []] {
                XCTAssertEqual(LoggerAssist.plateHintPresentation(
                    isBarbell: false, equipment: equipment, hasSavedSetup: savedSetups[key] != nil,
                    showPlateCalculator: true
                ), .hint, key)
            }
        }
    }

    func testNonPlateEquipmentWithoutSavedSetupShowsNothing() {
        let equipment = [
            ["dumbbell"], ["cable"], ["body weight"], [], ["pin-stack machine"],
            ["machine", "cable"], ["machine", "pin-loaded"], ["machine", "weight stack"],
            ["selectorized machine"], ["elliptical machine"], ["skierg machine"], ["stepmill machine"]
        ]
        for items in equipment {
            XCTAssertEqual(LoggerAssist.plateHintPresentation(
                isBarbell: false, equipment: items, hasSavedSetup: false, showPlateCalculator: true
            ), .none, items.joined(separator: ", "))
        }
    }

    func testExplicitPlateLoadedEquipmentCanShowChipAlongsideCable() {
        XCTAssertEqual(LoggerAssist.plateHintPresentation(
            isBarbell: false, equipment: ["cable", "plate-loaded machine"], hasSavedSetup: false,
            showPlateCalculator: true
        ), .setUpChip)
    }

    func testPlateCalculatorOffHidesEveryPlateHintAndSetupChip() {
        for isBarbell in [false, true] {
            for hasSavedSetup in [false, true] {
                for equipment in [["barbell"], ["machine"], ["dumbbell"], ["cable"], []] {
                    XCTAssertEqual(LoggerAssist.plateHintPresentation(
                        isBarbell: isBarbell, equipment: equipment, hasSavedSetup: hasSavedSetup,
                        showPlateCalculator: false
                    ), .none)
                }
            }
        }
    }

    func testDecimalInputInEnglishLocale() {
        let locale = Locale(identifier: "en_US")
        let cases = [
            ("1,005", "1005"), ("1005", "1005"), ("102.5", "102.5"), (".5", "0.5"),
            ("1,005.25", "1005.25"), ("10,25", "1025")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(WeightUnit.sanitizedDecimalInput(
                input, maximumFractionDigits: 3,
                decimalSeparator: locale.decimalSeparator!, groupingSeparator: locale.groupingSeparator!
            ), expected, input)
        }
    }

    func testDecimalInputInGermanLocale() {
        let locale = Locale(identifier: "de_DE")
        let cases = [
            ("1.005", "1005"), ("2,5", "2,5"), ("2.5", "2,5"), (".5", "0,5"),
            ("1.005,25", "1005,25"), ("1.005.250", "1005250")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(WeightUnit.sanitizedDecimalInput(
                input, maximumFractionDigits: 3,
                decimalSeparator: locale.decimalSeparator!, groupingSeparator: locale.groupingSeparator!
            ), expected, input)
        }
    }

    func testDecimalInputCapsFractionDigits() {
        let cases = [
            ("102.56789", ".", ",", 3, "102.567"),
            ("2,56789", ",", ".", 2, "2,56"),
            ("2.56789", ",", ".", 2, "2,56"),
            ("102.5", ".", ",", 0, "102")
        ]
        for (input, decimal, grouping, maximum, expected) in cases {
            XCTAssertEqual(WeightUnit.sanitizedDecimalInput(
                input, maximumFractionDigits: maximum,
                decimalSeparator: decimal, groupingSeparator: grouping
            ), expected, input)
        }
    }

    func testDecimalInputDropsOtherCharactersAndExtraSeparators() {
        XCTAssertEqual(WeightUnit.sanitizedDecimalInput(
            " \n1,005.2.5 lb\t", maximumFractionDigits: 3,
            decimalSeparator: ".", groupingSeparator: ","
        ), "1005.25")
    }

    func testEntryNumberFormatterKeepsThousandsUngrouped() {
        for identifier in ["en_US", "de_DE"] {
            let formatter = WeightUnit.imperial.numberFormatter
            formatter.locale = Locale(identifier: identifier)
            XCTAssertFalse(formatter.usesGroupingSeparator)
            XCTAssertEqual(formatter.string(from: NSNumber(value: 1005)), "1005")
        }
    }

    func testCachedWeightFormattersMatchFreshFormattersAcrossUnitsAndLocales() {
        let values: [Double] = [-1234.5678, -0.0, 0, 1.005, 2.5, 1005, 1_234_567.89, .infinity, -.infinity, .nan]
        for identifier in ["en_US", "de_DE", "fr_FR", "ar_EG", "hi_IN"] {
            let locale = Locale(identifier: identifier)
            for unit in WeightUnit.allCases {
                for grouped in [false, true] {
                    let expected = freshNumberFormatter(unit: unit, locale: locale, grouped: grouped)
                    let actual = unit.numberFormatter(locale: locale, grouped: grouped)
                    for value in values {
                        let number = NSNumber(value: value)
                        XCTAssertEqual(actual.string(from: number), expected.string(from: number), identifier)
                    }
                    let input = expected.string(from: NSNumber(value: 1234.567)) ?? ""
                    XCTAssertEqual(actual.number(from: input), expected.number(from: input), identifier)
                }
                let expected = freshMeasurementFormatter(unit: unit, locale: locale)
                let actual = unit.formatter(locale: locale)
                for source in WeightUnit.allCases {
                    for value in values {
                        let measurement = Measurement(value: value, unit: source.unit).converted(to: unit.unit)
                        let text = expected.string(from: measurement)
                        XCTAssertEqual(actual.string(from: measurement), text, identifier)
                        for _ in 0..<2 {
                            XCTAssertEqual(WeightUnit.format(weight: value, from: source, to: unit, locale: locale),
                                           text, identifier)
                        }
                    }
                }
            }
        }
    }

    func testCallerFormatterChangesDoNotAffectOtherReads() {
        for unit in WeightUnit.allCases {
            let entry = unit.numberFormatter
            let display = unit.displayNumberFormatter
            let measurement = unit.formatter
            entry.locale = Locale(identifier: "de_DE")
            entry.minimumFractionDigits = 5
            entry.maximumFractionDigits = 5
            display.numberStyle = .scientific
            display.usesGroupingSeparator = false
            measurement.unitOptions = .naturalScale
            measurement.unitStyle = .long
            measurement.numberFormatter.maximumFractionDigits = 1

            let number = NSNumber(value: 1234.567)
            let expectedEntry = freshNumberFormatter(unit: unit, locale: .current, grouped: false)
            let expectedDisplay = freshNumberFormatter(unit: unit, locale: .current, grouped: true)
            let expectedMeasurement = freshMeasurementFormatter(unit: unit, locale: .current)
            XCTAssertEqual(unit.numberFormatter.string(from: number), expectedEntry.string(from: number))
            XCTAssertEqual(unit.displayNumberFormatter.string(from: number), expectedDisplay.string(from: number))
            let value = Measurement(value: number.doubleValue, unit: unit.unit)
            XCTAssertEqual(unit.formatter.string(from: value), expectedMeasurement.string(from: value))
            XCTAssertEqual(WeightUnit.format(weight: number.doubleValue, from: unit, to: unit),
                           expectedMeasurement.string(from: value))
            XCTAssertEqual(entry.minimumFractionDigits, 5)
            XCTAssertEqual(display.numberStyle, .scientific)
            XCTAssertEqual(measurement.numberFormatter.maximumFractionDigits, 1)
        }
    }

    func testWeightFormattersSupportConcurrentReadsAndLocaleInvalidation() {
        let locales = [Locale(identifier: "en_US"), Locale(identifier: "de_DE"), Locale(identifier: "fr_FR")]
        DispatchQueue.concurrentPerform(iterations: 24) { index in
            let unit = WeightUnit.allCases[index % WeightUnit.allCases.count]
            let locale = locales[index % locales.count]
            let value = Measurement(value: Double(index) + 1234.567, unit: UnitMass.kilograms).converted(to: unit.unit)
            let expected = self.freshMeasurementFormatter(unit: unit, locale: locale).string(from: value)
            XCTAssertEqual(WeightUnit.format(weight: value.value, from: unit, to: unit, locale: locale), expected)
            let copy = unit.formatter(locale: locale)
            XCTAssertEqual(copy.string(from: value), expected)
            copy.numberFormatter.maximumFractionDigits = 0
            if index.isMultiple(of: 4) {
                NotificationCenter.default.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
            }
            XCTAssertEqual(WeightUnit.format(weight: value.value, from: unit, to: unit, locale: locale), expected)
        }
    }

    private func freshNumberFormatter(unit: WeightUnit, locale: Locale, grouped: Bool) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.allowsFloats = true
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = unit.minimumFractionDigits
        formatter.maximumFractionDigits = unit.maximumFractionDigits
        if grouped {
            formatter.numberStyle = .decimal
            formatter.usesGroupingSeparator = true
        }
        return formatter
    }

    private func freshMeasurementFormatter(unit: WeightUnit, locale: Locale) -> MeasurementFormatter {
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitOptions = .providedUnit
        formatter.numberFormatter = freshNumberFormatter(unit: unit, locale: locale, grouped: true)
        return formatter
    }

    /// The logger names the nearest load when the enabled plates can't make the weight.
    func testClosestPlateLoadForAWeightThePlatesCannotMake() {
        var inventory = PlateInventory()
        for weight in [1.25, 0.75, 0.25] { inventory.setEnabled(false, weight: weight, unit: .pound) }
        let bar = PlateLoadout(mode: .barbell(45), unit: .pound)
        func closest(_ target: Double) -> Double {
            PlateLoadSolver.closest(to: target, loadout: bar, inventory: inventory).loadedTotal
        }
        XCTAssertEqual(closest(140), 140)
        XCTAssertEqual(closest(142.5), 140, "A tie takes the lighter load")
        XCTAssertEqual(closest(144), 145)
        XCTAssertEqual(closest(20), 45, "Never less than the bar")
        XCTAssertEqual(PlateLoadSolver.closest(to: 142.5, loadout: bar, inventory: PlateInventory()).loadedTotal, 142.5)
    }

    private typealias Values = SetValuePrefill.Values
    private typealias Input = SetValuePrefill.SetInput

    private func filled(_ current: [Input], previous: [Input] = [], type: SetTrackingType = .weightReps) -> [Values] {
        SetValuePrefill.resolve(currentSets: current, previousSets: previous, trackingType: type)
    }

    func testNewerPlanWeightWinsOverLastLift() {
        XCTAssertEqual(PlanWeightPrefill.resolve(planWeight: 65, editedAt: Date(timeIntervalSince1970: 20),
                                                lastWeight: 70, lastEnd: Date(timeIntervalSince1970: 10)), 65)
    }

    func testNewerLastLiftWinsOverPlanWeight() {
        XCTAssertEqual(PlanWeightPrefill.resolve(planWeight: 65, editedAt: Date(timeIntervalSince1970: 10),
                                                lastWeight: 70, lastEnd: Date(timeIntervalSince1970: 20)), 70)
    }

    func testPlanWithoutEditTimeFollowsLastLift() {
        XCTAssertEqual(PlanWeightPrefill.resolve(planWeight: 65, editedAt: nil,
                                                lastWeight: 70, lastEnd: Date(timeIntervalSince1970: 10)), 70)
    }

    func testPlanWeightWithoutHistoryStaysPlanWeight() {
        XCTAssertEqual(PlanWeightPrefill.resolve(planWeight: 65, editedAt: nil,
                                                lastWeight: nil, lastEnd: nil), 65)
        XCTAssertEqual(PlanWeightPrefill.resolve(planWeight: 65, editedAt: nil,
                                                lastWeight: nil, lastEnd: Date(timeIntervalSince1970: 10)), 65)
        XCTAssertEqual(PlanWeightPrefill.resolve(planWeight: 65, editedAt: nil,
                                                lastWeight: 70, lastEnd: nil), 65)
    }

    func testBlankPlanWeightHasNoTargetEvenWithHistory() {
        XCTAssertNil(PlanWeightPrefill.resolve(planWeight: nil, editedAt: Date(timeIntervalSince1970: 20),
                                              lastWeight: 70, lastEnd: Date(timeIntervalSince1970: 30)))
    }

    func testEqualPlanAndLiftDatesKeepPlanWeight() {
        let date = Date(timeIntervalSince1970: 10)
        XCTAssertEqual(PlanWeightPrefill.resolve(planWeight: 65, editedAt: date, lastWeight: 70, lastEnd: date), 65)
    }

    func testPlanWeightHistoryMatchesOrdinalWithinEachKind() {
        let history: [PlanWeightPrefill.HistorySet] = [
            .init(weight: 20, isWarmup: true), .init(weight: 70, isWarmup: false),
            .init(weight: 30, isWarmup: true), .init(weight: 75, isWarmup: false)
        ]
        let warmups = [true, true, false, true, false, false]
        XCTAssertEqual(warmups.indices.map {
            PlanWeightPrefill.matchingWeight(at: $0, planWarmups: warmups, history: history, type: .weightReps)
        }, [20, 30, 70, 30, 75, 75])
        XCTAssertNil(PlanWeightPrefill.matchingWeight(at: 0, planWarmups: [true],
            history: [.init(weight: 70, isWarmup: false)], type: .weightReps))
    }

    func testPlanWeightHistoryRequiresValidMatchingWeight() {
        let history: [PlanWeightPrefill.HistorySet] = [
            .init(weight: 70, isWarmup: false), .init(weight: nil, isWarmup: false)
        ]
        XCTAssertNil(PlanWeightPrefill.matchingWeight(at: 1, planWarmups: [false, false], history: history, type: .weightReps))
        for type in [SetTrackingType.weightReps, .weightDuration, .weightDistance] {
            XCTAssertNil(PlanWeightPrefill.matchingWeight(at: 0, planWarmups: [false],
                history: [.init(weight: 0, isWarmup: false)], type: type))
        }
        for type in [SetTrackingType.assistedBodyweight, .weightedBodyweight] {
            XCTAssertEqual(PlanWeightPrefill.matchingWeight(at: 0, planWarmups: [false],
                history: [.init(weight: 0, isWarmup: false)], type: type), 0)
            XCTAssertNil(PlanWeightPrefill.matchingWeight(at: 0, planWarmups: [false],
                history: [.init(weight: nil, isWarmup: false)], type: type))
        }
    }

    func testTypedWeightBeatsARepeatedResolvedTargetButChangedTargetWins() {
        XCTAssertEqual(filled([
            .init(values: .init(weight: 80), userEnteredFields: [.weight], targets: .init(weight: 70)),
            .init(targets: .init(weight: 70)), .init(targets: .init(weight: 75))
        ]).map(\.weight), [80, 80, 75])
    }

    func testSetTwoCopiesSetOneEvenWhenItIsNotCompleted() {
        let current: [Input] = [
            .init(values: .init(weight: 140, repetitions: 5), userEnteredFields: [.weight, .reps]), .init()
        ]
        XCTAssertEqual(filled(current)[1], .init(weight: 140, repetitions: 5))
        XCTAssertEqual(current[1].values, Values()) // The rule is pure.
    }

    func testSetThreeCopiesEditedSetTwoInsteadOfCompletedSetOne() {
        XCTAssertEqual(filled([
            .init(values: .init(weight: 140, repetitions: 5), isCompleted: true),
            .init(values: .init(weight: 135, repetitions: 7), userEnteredFields: [.weight, .reps]), .init()
        ])[2], .init(weight: 135, repetitions: 7))
    }

    func testFirstSetCopiesLastSessionsFirstWorkingSetSkippingWarmups() {
        let previous: [Input] = [
            .init(values: .init(weight: 40, repetitions: 10), isWarmup: true),
            .init(values: .init(weight: 140, repetitions: 5)),
            .init(values: .init(weight: 135, repetitions: 8))
        ]
        XCTAssertEqual(filled([.init(), .init(), .init()], previous: previous),
                       Array(repeating: Values(weight: 140, repetitions: 5), count: 3))
    }

    func testFirstWarmupCopiesLastSessionsFirstWarmup() {
        XCTAssertEqual(filled([.init(isWarmup: true)], previous: [
            .init(values: .init(weight: 140, repetitions: 5)),
            .init(values: .init(weight: 40, repetitions: 10), isWarmup: true),
            .init(values: .init(weight: 60, repetitions: 8), isWarmup: true)
        ]).first, .init(weight: 40, repetitions: 10))
    }

    func testNeverDoneStaysEmptyForEveryTrackingType() {
        for type in SetTrackingType.allCases {
            XCTAssertEqual(filled([.init(), .init(), .init()], type: type), [Values(), Values(), Values()], type.rawValue)
        }
    }

    func testTypedWeightIsKeptWhileRepetitionsFill() {
        XCTAssertEqual(filled([
            .init(values: .init(weight: 145), userEnteredFields: [.weight])
        ], previous: [.init(values: .init(weight: 140, repetitions: 5))]).first,
                       .init(weight: 145, repetitions: 5))
    }

    func testSavedWorkoutTargetsAreKeptIndependently() {
        XCTAssertEqual(filled([
            .init(targets: .init(repetitions: 5)),
            .init(targets: .init(weight: 150, repetitions: 8)), .init()
        ], previous: [.init(values: .init(weight: 140, repetitions: 10))]), [
            .init(weight: 140, repetitions: 5), .init(weight: 150, repetitions: 8), .init(weight: 150, repetitions: 8)
        ])
    }

    func testPlusMinusLandOnTheStepGrid() {
        XCTAssertEqual(ValueStep.next(from: 139, direction: 1, step: 2.5), 140)
        XCTAssertEqual(ValueStep.next(from: 139, direction: -1, step: 2.5), 137.5)
        XCTAssertEqual(ValueStep.next(from: 140, direction: 1, step: 2.5), 142.5)
        XCTAssertEqual(ValueStep.next(from: 140, direction: -1, step: 2.5), 137.5)
        XCTAssertEqual(ValueStep.next(from: 137.49999, direction: 1, step: 2.5), 140)
        XCTAssertEqual(ValueStep.next(from: 0, direction: 1, step: 2.5), 2.5)
    }

    func testLoggedRepsBeatARepeatedTarget() {
        let target = Values(repetitions: 12)
        XCTAssertEqual(filled([
            .init(values: .init(weight: 100, repetitions: 10), targets: target, isCompleted: true),
            .init(targets: target), .init(targets: target)
        ]), [
            .init(weight: 100, repetitions: 10), .init(weight: 100, repetitions: 10), .init(weight: 100, repetitions: 10)
        ])
    }

    func testChangedTargetStillWinsOverLoggedReps() {
        XCTAssertEqual(filled([
            .init(values: .init(weight: 100, repetitions: 11), targets: .init(repetitions: 12), isCompleted: true),
            .init(targets: .init(repetitions: 10)), .init(targets: .init(repetitions: 8))
        ]), [
            .init(weight: 100, repetitions: 11), .init(weight: 100, repetitions: 10), .init(weight: 100, repetitions: 8)
        ])
    }

    func testLoggedWeightBeatsARepeatedWeightTarget() {
        let target = Values(weight: 150, repetitions: 5)
        XCTAssertEqual(filled([
            .init(values: .init(weight: 145, repetitions: 5), targets: target, isCompleted: true), .init(targets: target)
        ])[1], .init(weight: 145, repetitions: 5))
    }

    func testTypedRepsBeatARepeatedTarget() {
        let target = Values(repetitions: 12)
        XCTAssertEqual(filled([
            .init(values: .init(repetitions: 9), userEnteredFields: [.reps], targets: target), .init(targets: target)
        ])[1].repetitions, 9)
    }

    func testWorkingTargetAfterWarmupTakesNoWarmupWeight() {
        XCTAssertEqual(filled([
            .init(values: .init(weight: 45, repetitions: 10), isCompleted: true, isWarmup: true),
            .init(targets: .init(repetitions: 12))
        ])[1], .init(repetitions: 12))
    }

    func testHistoryDoesNotBeatRepeatedTargets() {
        let target = Values(repetitions: 12)
        XCTAssertEqual(filled([.init(targets: target), .init(targets: target)],
                              previous: [.init(values: .init(weight: 140, repetitions: 5))]),
                       [.init(weight: 140, repetitions: 12), .init(weight: 140, repetitions: 12)])
    }

    func testTypedValueBeatsSavedTargetIncludingExplicitZeroAndEmpty() {
        XCTAssertEqual(filled([
            .init(values: .init(weight: 0), userEnteredFields: [.weight, .reps], targets: .init(weight: 140, repetitions: 5))
        ]).first, .init(weight: 0))
    }

    func testChangingSetOneUpdatesAutomaticFollowersButNotTypedFields() {
        var current: [Input] = [
            .init(values: .init(weight: 140, repetitions: 5), userEnteredFields: [.weight, .reps]),
            .init(), .init(values: .init(weight: 130), userEnteredFields: [.weight]), .init()
        ]
        XCTAssertEqual(filled(current)[1], .init(weight: 140, repetitions: 5))
        current[0].values = .init(weight: 150, repetitions: 6)
        XCTAssertEqual(filled(current), [
            .init(weight: 150, repetitions: 6), .init(weight: 150, repetitions: 6),
            .init(weight: 130, repetitions: 6), .init(weight: 130, repetitions: 6)
        ])
    }

    func testWorkingSetAfterWarmupsFollowsWorkingSetsNotWarmups() {
        XCTAssertEqual(filled([
            .init(values: .init(weight: 40, repetitions: 10), isCompleted: true, isWarmup: true), .init()
        ], previous: [.init(values: .init(weight: 140, repetitions: 5))])[1], .init(weight: 140, repetitions: 5))
    }

    func testWarmupAfterWorkingSetsFollowsWarmupsNotWorkingSets() {
        let current: [Input] = [
            .init(values: .init(weight: 50, repetitions: 10), isCompleted: true, isWarmup: true),
            .init(values: .init(weight: 140, repetitions: 5), isCompleted: true),
            .init(isWarmup: true)
        ]
        XCTAssertEqual(filled(current)[2], .init(weight: 50, repetitions: 10))
        // With no warm-up this workout, last time's first warm-up, never this workout's working set.
        XCTAssertEqual(filled([.init(values: .init(weight: 140, repetitions: 5), isCompleted: true), .init(isWarmup: true)],
                              previous: [.init(values: .init(weight: 40, repetitions: 8), isWarmup: true)])[1],
                       .init(weight: 40, repetitions: 8))
        XCTAssertEqual(filled([.init(values: .init(weight: 140, repetitions: 5), isCompleted: true), .init(isWarmup: true)])[1],
                       Values())
    }

    func testWorkingSetsChainAcrossAWarmupBetweenThem() {
        XCTAssertEqual(filled([
            .init(values: .init(weight: 140, repetitions: 5), isCompleted: true),
            .init(values: .init(weight: 60, repetitions: 10), isCompleted: true, isWarmup: true),
            .init()
        ])[2], .init(weight: 140, repetitions: 5))
    }

    func testEmptyPredecessorIsNotSkippedForHistory() {
        XCTAssertEqual(filled([
            .init(values: .init(weight: 140, repetitions: 5), isCompleted: true),
            .init(userEnteredFields: [.weight, .reps]), .init()
        ], previous: [.init(values: .init(weight: 135, repetitions: 8))])[2], Values())
    }

    func testDurationAndDistanceFillAndRespectIndependentEntries() {
        let previous: [Input] = [.init(values: .init(weight: 20, duration: 90, distance: 500))]
        XCTAssertEqual(filled([
            .init(values: .init(distance: 750), userEnteredFields: [.distance]), .init()
        ], previous: previous, type: .distanceDuration), [
            .init(duration: 90, distance: 750), .init(duration: 90, distance: 750)
        ])
        XCTAssertEqual(filled([.init(targets: .init(duration: 60)), .init()], previous: previous, type: .weightDuration),
                       [.init(weight: 20, duration: 60), .init(weight: 20, duration: 60)])
        XCTAssertEqual(filled([.init(), .init()], previous: previous, type: .weightDistance),
                       [.init(weight: 20, distance: 500), .init(weight: 20, distance: 500)])
    }

    func testCompletedSetsKeepExactlyTheirLoggedValues() {
        let values = Values(weight: 0, repetitions: 3, duration: 30, distance: 100)
        XCTAssertEqual(filled([.init(values: values, targets: .init(weight: 140, repetitions: 5), isCompleted: true)],
                              previous: [.init(values: .init(weight: 145, repetitions: 8))]), [values])
    }

    func testMissingMatchingHistoryKindStaysEmpty() {
        XCTAssertEqual(filled([.init(isWarmup: true)], previous: [.init(values: .init(weight: 140, repetitions: 5))]), [Values()])
    }

    func testLoggerOwnershipAndFrozenTargetsSurvivePreferenceTransport() throws {
        let id = UUID().uuidString
        var preferences = SetTrackingPreferences()
        preferences.loggerFields = [id: .init(fields: [.weight], targets: .init(repetitions: 5, duration: 60), updatedAt: 10)]
        let received = try XCTUnwrap(SetTrackingPreferences(payload: preferences.dictionaryRepresentation))
        XCTAssertEqual(received.loggerFields?[id]?.fields, [.weight])
        XCTAssertEqual(received.loggerFields?[id]?.targets, .init(repetitions: 5, duration: 60))
    }

    func testConcurrentDeviceEditsAndDelayedInitializationCannotUntypeFields() {
        let id = UUID().uuidString
        var phone = SetTrackingPreferences()
        phone.loggerFields = [id: .init(fields: [.weight], updatedAt: 10)]
        var watch = SetTrackingPreferences()
        watch.loggerFields = [id: .init(fields: [.reps], updatedAt: 20)]
        var delayed = SetTrackingPreferences()
        delayed.loggerFields = [id: .init(fields: [], updatedAt: 30)]
        let merged = phone.merging(watch).merging(delayed)
        XCTAssertEqual(merged.loggerFields?[id]?.fields, [.weight, .reps])
        XCTAssertTrue(merged.hasSameContent(as: delayed.merging(watch).merging(phone)))
    }

    func testReplacingAnExerciseForgetsWhatWasTypedBeforeOnBothDevices() {
        let id = UUID().uuidString
        var watch = SetTrackingPreferences()
        watch.loggerFields = [id: .init(fields: [.weight], updatedAt: 10)]
        var phone = SetTrackingPreferences()
        phone.loggerFields = [id: .init(fields: [], targets: .init(), updatedAt: 20, clearedAt: 20)]
        XCTAssertEqual(phone.merging(watch).loggerFields?[id]?.fields, [])
        XCTAssertEqual(watch.merging(phone).loggerFields?[id]?.fields, [])
        XCTAssertFalse(watch.hasSameContent(as: phone))
        // Typed for the new exercise.
        watch.loggerFields = [id: .init(fields: [.reps], updatedAt: 30)]
        XCTAssertEqual(phone.merging(watch).loggerFields?[id]?.fields, [.reps])
    }

    func testNewWorkoutProvenanceReplacesOldSessionInEitherMergeOrder() {
        let oldSet = UUID().uuidString, newSet = UUID().uuidString
        var old = SetTrackingPreferences()
        old.loggerWorkoutID = UUID()
        old.loggerWorkoutStartedAt = 10
        old.loggerFields = [oldSet: .init(fields: [.weight], updatedAt: 11)]
        var current = SetTrackingPreferences()
        current.loggerWorkoutID = UUID()
        current.loggerWorkoutStartedAt = 20
        current.loggerFields = [newSet: .init(fields: [.reps], updatedAt: 21)]
        for merged in [old.merging(current), current.merging(old)] {
            XCTAssertEqual(merged.loggerWorkoutID, current.loggerWorkoutID)
            XCTAssertNil(merged.loggerFields?[oldSet])
            XCTAssertEqual(merged.loggerFields?[newSet]?.fields, [.reps])
        }
    }

    func testHitEveryTargetUsesRangeMinimumForNextWeight() {
        let sets: [LoggerAssist.PreviousSet] = [
            .init(weight: 200, repetitions: 8, minTarget: 5, maxTarget: 8),
            .init(weight: 200, repetitions: 9, minTarget: 5, maxTarget: 8)
        ]
        XCTAssertEqual(LoggerAssist.suggestion(previousWorkingSets: sets, workingSetIndex: 1, increment: 5),
                       .init(weight: 205, repetitions: 5))
    }

    func testSingleTargetKeepsPreviousRepetitions() {
        let sets: [LoggerAssist.PreviousSet] = [.init(weight: 200, repetitions: 6, minTarget: 5, maxTarget: 5)]
        XCTAssertEqual(LoggerAssist.suggestion(previousWorkingSets: sets, workingSetIndex: 0, increment: 5),
                       .init(weight: 205, repetitions: 6))
    }

    func testAnyMissedTargetSuppressesSuggestion() {
        let sets: [LoggerAssist.PreviousSet] = [
            .init(weight: 200, repetitions: 8, minTarget: 5, maxTarget: 8),
            .init(weight: 200, repetitions: 7, minTarget: 5, maxTarget: 8)
        ]
        XCTAssertNil(LoggerAssist.suggestion(previousWorkingSets: sets, workingSetIndex: 0, increment: 5))
    }

    func testNoTargetsWithDropOffSuppressesSuggestion() {
        let sets: [LoggerAssist.PreviousSet] = [
            .init(weight: 200, repetitions: 5), .init(weight: 200, repetitions: 4)
        ]
        XCTAssertNil(LoggerAssist.suggestion(previousWorkingSets: sets, workingSetIndex: 0, increment: 5))
    }

    func testNoTargetsWithoutDropOffUsesSameNumberedWorkingSet() {
        let sets: [LoggerAssist.PreviousSet] = [
            .init(weight: 195, repetitions: 5), .init(weight: 200, repetitions: 6)
        ]
        XCTAssertEqual(LoggerAssist.suggestion(previousWorkingSets: sets, workingSetIndex: 1, increment: 5),
                       .init(weight: 205, repetitions: 6))
        XCTAssertNil(LoggerAssist.suggestion(previousWorkingSets: sets, workingSetIndex: 2, increment: 5))
    }

    func testBodyweightAddsOneRep() {
        let sets: [LoggerAssist.PreviousSet] = [
            .init(weight: 0, repetitions: 10), .init(weight: 0, repetitions: 10)
        ]
        XCTAssertEqual(LoggerAssist.suggestion(previousWorkingSets: sets, workingSetIndex: 0, increment: 5),
                       .init(weight: 0, repetitions: 11))
    }

    func testBarbell225PoundsUsesStandardEnabledPlates() {
        let sets = LoggerAssist.warmupSets(workingWeight: 225, increment: 5,
                                          barbell: .standard(for: .pound))
        XCTAssertEqual(sets.map(\.weight), [45, 112.5, 157.5, 190])
        XCTAssertEqual(sets.map(\.repetitions), [10, 5, 3, 2])
    }

    func testDumbbell60PoundsRoundsDownToIncrement() {
        let sets = LoggerAssist.warmupSets(workingWeight: 60, increment: 5)
        XCTAssertEqual(sets.map(\.weight), [30, 40, 50])
        XCTAssertEqual(sets.map(\.repetitions), [8, 4, 2])
    }

    func testUnitConversionRoundoffDoesNotLoseAnIncrement() {
        XCTAssertEqual(LoggerAssist.warmupSets(workingWeight: Double(60).nextDown, increment: 5).map(\.weight),
                       [30, 40, 50])
    }

    func testWeightWithinOnePlatePairOfBarDropsBarOnly() {
        XCTAssertTrue(LoggerAssist.warmupSets(workingWeight: 47.5, increment: 5,
                                              barbell: .standard(for: .pound)).isEmpty)
        XCTAssertTrue(LoggerAssist.warmupSets(workingWeight: 45, increment: 5,
                                              barbell: .standard(for: .pound)).isEmpty)
    }

    func testKilogramBarbellAndDumbbell() {
        let barbell = LoggerAssist.warmupSets(workingWeight: 100, increment: 2.5,
                                             barbell: .standard(for: .kilogram))
        XCTAssertEqual(barbell.map(\.weight), [20, 50, 70, 85])
        XCTAssertEqual(barbell.map(\.repetitions), [10, 5, 3, 2])
        XCTAssertEqual(LoggerAssist.warmupSets(workingWeight: 24, increment: 2.5).map(\.weight),
                       [10, 15, 20])
    }

    func testLimitedInventoryDropsDuplicateLoads() {
        var inventory = PlateInventory()
        for weight in PlateInventory.availablePlates(for: .pound) {
            inventory.setEnabled(weight == 45, weight: weight, unit: .pound)
        }
        let sets = LoggerAssist.warmupSets(workingWeight: 225, increment: 5,
                                          barbell: .standard(for: .pound), inventory: inventory)
        XCTAssertEqual(sets.map(\.weight), [45, 135])
        XCTAssertEqual(sets.map(\.repetitions), [10, 3])
    }
}

/// Which logger cards fold and what a folded card says (builds 140–141).
final class LoggerFoldTests: XCTestCase {
    private let supersetA = UUID()

    private func context(
        _ groups: [[Int]], focus: Int?, supersets: [Int: UUID] = [:], unfinished: Set<Int>
    ) -> (current: Set<Int>, upNext: Int?) {
        LoggerFold.context(
            groups: groups, focusedID: focus,
            supersetID: { supersets[$0] }, hasIncompleteSet: { unfinished.contains($0) }
        )
    }

    func testWithoutAFocusedSetEverythingFolds() {
        let result = context([[1], [2], [3]], focus: nil, unfinished: [])
        XCTAssertEqual(result.current, [])
        XCTAssertNil(result.upNext)
    }

    func testFocusOutsideTheCardsFoldsEverything() {
        let result = context([[1], [2]], focus: 9, unfinished: [1, 2])
        XCTAssertEqual(result.current, [])
        XCTAssertNil(result.upNext)
    }

    func testFocusedExerciseIsCurrentAndUpNextSkipsFinishedOnes() {
        let result = context([[1], [2], [3], [4]], focus: 2, unfinished: [2, 4])
        XCTAssertEqual(result.current, [2])
        XCTAssertEqual(result.upNext, 4)
    }

    func testUpNextNeverPointsBackwards() {
        // An unfinished exercise above the focused one isn't "up next".
        let result = context([[1], [2], [3]], focus: 2, unfinished: [1, 2])
        XCTAssertEqual(result.current, [2])
        XCTAssertNil(result.upNext)
    }

    func testAdjacentSupersetStaysOpenTogether() {
        let result = context(
            [[1], [2, 3], [4]], focus: 3, supersets: [2: supersetA, 3: supersetA], unfinished: [2, 3, 4]
        )
        XCTAssertEqual(result.current, [2, 3])
        XCTAssertEqual(result.upNext, 4)
    }

    func testSupersetSplitByReorderingStaysOpenTogether() {
        // Focus alternates between 1 and 3 even though 2 sits between them in the list.
        let supersets = [1: supersetA, 3: supersetA]
        let first = context([[1], [2], [3], [4]], focus: 1, supersets: supersets, unfinished: [1, 2, 3, 4])
        XCTAssertEqual(first.current, [1, 3])
        XCTAssertEqual(first.upNext, 2)

        let second = context([[1], [2], [3], [4]], focus: 3, supersets: supersets, unfinished: [1, 2, 3, 4])
        XCTAssertEqual(second.current, [1, 3])
        XCTAssertEqual(second.upNext, 4)
    }

    func testUpNextSkipsAnOpenSupersetPartner() {
        let result = context(
            [[1], [2], [3], [4]], focus: 1, supersets: [1: supersetA, 3: supersetA], unfinished: [1, 3, 4]
        )
        XCTAssertEqual(result.upNext, 4)
    }

    func testFoldingRules() {
        XCTAssertTrue(LoggerFold.isFolded(isCurrent: false, isOpenedByHand: false, hasSets: true))
        XCTAssertFalse(LoggerFold.isFolded(isCurrent: true, isOpenedByHand: false, hasSets: true))
        XCTAssertFalse(LoggerFold.isFolded(isCurrent: false, isOpenedByHand: true, hasSets: true))
        XCTAssertFalse(LoggerFold.isFolded(isCurrent: false, isOpenedByHand: false, hasSets: false))
    }

    func testMetaTitle() {
        XCTAssertEqual(LoggerFold.metaTitle(setCount: 4, completedCount: 0, volumeTitle: nil, restTitle: "1:30"),
                       "4 sets · 1:30 rest")
        XCTAssertEqual(LoggerFold.metaTitle(setCount: 1, completedCount: 0, volumeTitle: nil, restTitle: nil), "1 set")
        XCTAssertEqual(LoggerFold.metaTitle(setCount: 4, completedCount: 2, volumeTitle: "900 lb", restTitle: "1:30"),
                       "2 of 4 sets · 900 lb")
        XCTAssertEqual(LoggerFold.metaTitle(setCount: 5, completedCount: 5, volumeTitle: "3,840 lb", restTitle: nil),
                       "5 sets · 3,840 lb")
        // Bodyweight or timed sets have no volume.
        XCTAssertEqual(LoggerFold.metaTitle(setCount: 3, completedCount: 1, volumeTitle: nil, restTitle: nil),
                       "1 of 3 sets")
        XCTAssertEqual(LoggerFold.metaTitle(setCount: 1, completedCount: 1, volumeTitle: nil, restTitle: nil), "1 set")
    }
}

/// The Workout Duration ruler (build 145): where it opens, how it snaps, its ticks and labels.
final class WorkoutStartRulerTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()

    private func time(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: hour, minute: minute, second: second))!
    }

    func testOpensTenMinutesBeforeTheEarlierOfStartAndFirstSet() {
        let upper = time(18, 20, 30)
        XCTAssertEqual(WorkoutStartRulerScale.lowerBound(start: time(17, 42, 37), firstSet: time(17, 44), upper: upper,
                                                         calendar: calendar), time(17, 30))
        XCTAssertEqual(WorkoutStartRulerScale.lowerBound(start: time(17, 42), firstSet: time(17, 35), upper: upper,
                                                         calendar: calendar), time(17, 25))
    }

    func testShowsAtLeastHalfAnHour() {
        XCTAssertEqual(WorkoutStartRulerScale.lowerBound(start: time(18, 15), firstSet: nil, upper: time(18, 20, 30),
                                                         calendar: calendar), time(17, 50))
    }

    func testSnapsToWholeMinutesAndNeverPassesTheEnd() {
        let scale = WorkoutStartRulerScale(lower: time(17, 30), upper: time(18, 20, 30), calendar: calendar)
        XCTAssertEqual(scale.date(at: 0, width: 300), time(17, 30))
        XCTAssertEqual(scale.date(at: -40, width: 300), time(17, 30))
        XCTAssertEqual(scale.date(at: 300, width: 300), time(18, 20))
        XCTAssertEqual(scale.date(at: 900, width: 300), time(18, 20))
        let x = scale.position(of: time(17, 42), width: 300)
        XCTAssertEqual(scale.date(at: x, width: 300), time(17, 42))
        XCTAssertEqual(scale.date(at: x + 1, width: 300), time(17, 42))
    }

    func testPositionsStayOnTheRuler() {
        let scale = WorkoutStartRulerScale(lower: time(17, 30), upper: time(18, 30), calendar: calendar)
        XCTAssertEqual(scale.position(of: time(17, 0), width: 300), 0)
        XCTAssertEqual(scale.position(of: time(18, 0), width: 300), 150, accuracy: 0.001)
        XCTAssertEqual(scale.position(of: time(19, 0), width: 300), 300)
    }

    func testMinuteTicksUpToNinetyMinutesWithTallFiveMinuteMarks() {
        let scale = WorkoutStartRulerScale(lower: time(17, 30), upper: time(18, 20, 30), calendar: calendar)
        let ticks = scale.ticks()
        XCTAssertEqual(ticks.count, 51)
        XCTAssertEqual(ticks.filter { $0.isMajor }.count, 11)
        XCTAssertTrue(ticks[0].isMajor)
        XCTAssertFalse(ticks[1].isMajor)
    }

    func testLongWorkoutsUseFiveMinuteTicksAndHalfHourMarks() {
        let scale = WorkoutStartRulerScale(lower: time(16, 0), upper: time(18, 30), calendar: calendar)
        XCTAssertEqual(scale.tickMinutes, 5)
        XCTAssertEqual(scale.ticks().count, 31)
        XCTAssertEqual(scale.ticks().filter { $0.isMajor }.count, 6)
    }

    func testRulerGivesWayPastFourHours() {
        XCTAssertTrue(WorkoutStartRulerScale(lower: time(14, 30), upper: time(18, 30), calendar: calendar).showsRuler)
        XCTAssertFalse(WorkoutStartRulerScale(lower: time(14, 25), upper: time(18, 30), calendar: calendar).showsRuler)
        XCTAssertTrue(WorkoutStartRulerScale(lower: time(14, 25), upper: time(18, 30), calendar: calendar).ticks().isEmpty)
    }

    func testLabelsAreRoundTimesClearOfNow() {
        let scale = WorkoutStartRulerScale(lower: time(17, 30), upper: time(18, 20, 30), calendar: calendar)
        let labels = scale.labels()
        XCTAssertEqual(labels, [time(17, 30), time(17, 45), time(18, 0)])
        XCTAssertLessThanOrEqual(labels.count, 5)
        // Eleven minutes before "Now" on an 81-minute ruler is too close: it ran into it.
        let late = WorkoutStartRulerScale(lower: time(12, 10), upper: time(13, 31), calendar: calendar).labels()
        XCTAssertEqual(late, [time(12, 20), time(12, 40), time(13, 0)])
        let hours = WorkoutStartRulerScale(lower: time(14, 35), upper: time(18, 30), calendar: calendar).labels()
        XCTAssertEqual(hours, [time(15, 0), time(16, 0), time(17, 0)])
    }

    func testDurationTitleMatchesTheLoggerPill() {
        XCTAssertEqual(EditCurrentWorkoutTimeView.durationTitle(42), "0:42")
        XCTAssertEqual(EditCurrentWorkoutTimeView.durationTitle(38 * 60 + 12), "38:12")
        XCTAssertEqual(EditCurrentWorkoutTimeView.durationTitle(71 * 60 + 2), "1:11:02")
        XCTAssertEqual(EditCurrentWorkoutTimeView.durationTitle(-5), "0:00")
    }
}
