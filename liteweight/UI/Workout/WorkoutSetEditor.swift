//
//  WorkoutSetEditor.swift
//  Sunrise Fit
//
//  Created by Karim Abou Zeid on 29.06.19.
//  Copyright © 2019 Karim Abou Zeid Software. All rights reserved.
//

import SwiftUI
import WorkoutDataKit

struct WarmupRecommendation: Identifiable, Hashable {
    let percentage: Double
    let weight: Double
    let repetitions: Int

    var id: String { "\(percentage)-\(weight)-\(repetitions)" }
}

/// Competition plate colors use the existing semantic palette.
enum PlateAppearance {
    static func color(for weight: Double, unit: WeightUnit) -> Color {
        switch (unit, weight) {
        case (.metric, 25), (.metric, 2.5), (.imperial, 55), (.imperial, 5): return LiteweightTheme.metricHeartRate
        case (.metric, 20), (.imperial, 45): return LiteweightTheme.accent
        case (.metric, 15), (.imperial, 35): return LiteweightTheme.metricRecord
        case (.metric, 10), (.imperial, 25): return LiteweightTheme.metricVolume
        case (.metric, 5), (.imperial, 10): return LiteweightTheme.diagramCanvas
        default: return LiteweightTheme.secondaryText
        }
    }

    static func height(for weight: Double, unit: WeightUnit, maximum: CGFloat) -> CGFloat {
        maximum * PlateProportions.height(for: weight, unit: unit.plateLoadUnit)
    }

    static func width(for weight: Double, unit: WeightUnit) -> CGFloat {
        let heaviest: Double = unit == .metric ? 25 : 45
        let ratio = min(max(weight / heaviest, 0.16), 1)
        return 7 + 7 * ratio
    }
}

extension WeightUnit {
    var plateLoadUnit: WatchWorkoutWeightUnit { self == .metric ? .kilogram : .pound }
}

private enum PlateCalculatorMode: String, CaseIterable, Identifiable {
    case bar, noBar, machine
    var id: Self { self }
    var title: String {
        switch self { case .bar: return "Bar"; case .noBar: return "No Bar"; case .machine: return "Machine" }
    }
}

private struct BarbellLoadDiagram: View {
    let platesPerSide: [(weight: Double, count: Int)]
    let unit: WeightUnit
    let loadout: PlateLoadout

    var body: some View {
        Canvas { context, size in
            let center = size.width / 2
            let noBar = loadout.mode == .noBar
            let grip = noBar ? 20 : max(size.width * 0.22, 44)
            let room = max((size.width - grip) / 2 - 12, 0)
            // Large counts retain their real value in a label above three representative plates.
            let groups = platesPerSide.filter { $0.weight.isFinite && $0.weight > 0 && $0.count > 0 }.map { plate in
                let count = plate.count > 4 ? 3 : plate.count
                let width = PlateAppearance.width(for: plate.weight, unit: unit)
                let stackWidth = CGFloat(count) * width + CGFloat(count - 1) * 2
                let labelSize = plate.count > 4 ? context.resolve(
                    Text("×\(plate.count)").font(.liteweightMetric(.caption2, weight: .bold))
                ).measure(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)) : .zero
                return (plate: plate, count: count, plateWidth: width, stackWidth: stackWidth,
                        width: max(stackWidth, labelSize.width) + 2, labelHeight: labelSize.height)
            }
            let natural = groups.reduce(CGFloat.zero) { $0 + $1.width }
            let scale = natural > room ? room / natural : 1
            let labelHeight = groups.map { $0.labelHeight }.max() ?? 0
            let labelBand = labelHeight > 0 ? min(size.height, labelHeight * scale + 2) : 0
            let plateMaximum = max(size.height - labelBand, 0)
            let midY = labelBand + plateMaximum / 2
            func fill(_ rect: CGRect, _ color: Color, radius: CGFloat = 2) {
                context.fill(Path(roundedRect: rect, cornerRadius: radius, style: .continuous), with: .color(color))
            }
            // Sleeves and horns stop a little past the outermost plate, as on a real bar;
            // an empty side keeps a short stub. Lengths run from the collar side of the grip.
            let outerPadding = groups.last.map { ($0.width - 2 - $0.stackWidth) / 2 } ?? 0
            let stackExtent = (natural - outerPadding) * scale
            func sleeveLength(loaded: Bool) -> CGFloat {
                min(max(6 + (loaded ? stackExtent : 0) + 12, 30), (size.width - grip) / 2)
            }
            let left = sleeveLength(loaded: loadout.loadedSides == .both)
            let right = sleeveLength(loaded: true)
            if isMachine {
                // Both horns share the barbell's centerline and plate layout.
                fill(CGRect(x: center - grip / 2 - left, y: midY - 3, width: left, height: 6), LiteweightTheme.secondaryText)
                fill(CGRect(x: center + grip / 2, y: midY - 3, width: right, height: 6), LiteweightTheme.secondaryText)
                drawMachine(context: context, size: size, width: grip)
            } else if !noBar {
                fill(CGRect(x: center - grip / 2 - left, y: midY - 3, width: grip + left + right, height: 6), LiteweightTheme.secondaryText)
            }
            let sides: [CGFloat] = loadout.loadedSides == .both ? [-1, 1] : [1]
            for side in sides {
                let inner = center + side * grip / 2
                if !noBar {
                    fill(CGRect(x: side > 0 ? inner : inner - 6, y: midY - 14, width: 6, height: 28), LiteweightTheme.secondaryText)
                }
                var offset = inner + side * (noBar ? 0 : 6)
                for group in groups {
                    let width = group.plateWidth * scale
                    let height = PlateAppearance.height(for: group.plate.weight, unit: unit, maximum: plateMaximum)
                    let padding = (group.width - 2 - group.stackWidth) / 2
                    var plateOffset = offset + side * padding * scale
                    for _ in 0..<group.count {
                        let x = side > 0 ? plateOffset + 2 * scale : plateOffset - 2 * scale - width
                        let rect = CGRect(x: x, y: midY - height / 2, width: width, height: height)
                        fill(rect, PlateAppearance.color(for: group.plate.weight, unit: unit))
                        context.stroke(Path(roundedRect: rect, cornerRadius: 2, style: .continuous), with: .color(LiteweightTheme.outline), lineWidth: 0.5)
                        plateOffset += side * (width + 2 * scale)
                    }
                    if group.plate.count > 4 {
                        var labelContext = context
                        labelContext.translateBy(x: offset + side * (group.width / 2 + 1) * scale,
                                                 y: midY - height / 2 - 2)
                        labelContext.scaleBy(x: scale, y: scale)
                        labelContext.draw(
                            Text("×\(group.plate.count)")
                                .font(.liteweightMetric(.caption2, weight: .bold))
                                .foregroundColor(LiteweightTheme.secondaryText),
                            at: .zero, anchor: .bottom
                        )
                    }
                    offset += side * group.width * scale
                }
            }
        }
        .frame(height: 92)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(loadout.mode == .noBar ? "Plate stack" : (isMachine ? "Front view of a plate-loaded machine with backrest, footplate and left and right plate horns" : "Barbell diagram"))
        .accessibilityValue("\(loadout.loadedSides == .both ? "Each side" : "One side"): " + (platesPerSide.isEmpty ? "No plates" : platesPerSide.map { "\($0.count) times \($0.weight.formatted()) \(unit.unit.symbol)" }.joined(separator: ", ")))
    }

    private func drawMachine(context: GraphicsContext, size: CGSize, width: CGFloat) {
        // Head-on silhouette fits entirely inside the space reserved for the bar grip.
        let bounds = CGRect(x: (size.width - width) / 2, y: 4, width: width, height: size.height - 8)
        func panel(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
            let rect = CGRect(x: bounds.minX + x * bounds.width, y: bounds.minY + y * bounds.height,
                              width: w * bounds.width, height: h * bounds.height)
            context.fill(Path(roundedRect: rect, cornerRadius: 2, style: .continuous), with: .color(color))
        }
        // Uprights and crossmembers sit behind the centered carriage and pads.
        panel(0.09, 0.04, 0.06, 0.90, LiteweightTheme.secondaryText)
        panel(0.85, 0.04, 0.06, 0.90, LiteweightTheme.secondaryText)
        panel(0.09, 0.04, 0.82, 0.04, LiteweightTheme.secondaryText)
        panel(0, 0.92, 1, 0.04, LiteweightTheme.secondaryText)
        panel(0, 0.42, 1, 0.16, LiteweightTheme.tertiaryFill)
        panel(0.27, 0.15, 0.46, 0.40, LiteweightTheme.secondaryText)
        panel(0.21, 0.57, 0.58, 0.08, LiteweightTheme.secondaryText)
        panel(0.14, 0.72, 0.72, 0.14, LiteweightTheme.primaryText)
    }

    private var isMachine: Bool { if case .machine = loadout.mode { return true }; return false }
}

/// Reused by the calculator and Workout Preferences; inventory is shared across exercises.
struct PlateInventoryRows: View {
    let unit: WeightUnit
    @Binding var inventory: PlateInventory
    @State private var selectionFeedback = 0

    var body: some View {
        ForEach(PlateInventory.availablePlates(for: unit.plateLoadUnit), id: \.self) { weight in
            Toggle(isOn: Binding(
                get: { inventory.isEnabled(weight, unit: unit.plateLoadUnit) },
                set: {
                    guard inventory.isEnabled(weight, unit: unit.plateLoadUnit) != $0 else { return }
                    inventory.setEnabled($0, weight: weight, unit: unit.plateLoadUnit)
                    selectionFeedback += 1
                }
            )) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(PlateAppearance.color(for: weight, unit: unit))
                        .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).stroke(LiteweightTheme.outline, lineWidth: 0.5))
                        .frame(width: 12, height: 24)
                        .accessibilityHidden(true)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(weight.formatted()).font(.liteweightMetric(.body, weight: .semibold))
                        Text(unit.unit.symbol).font(.footnote).foregroundStyle(LiteweightTheme.secondaryText)
                    }
                }
            }
            .accessibilityLabel("\(weight.formatted()) \(unit.unit.symbol) plates")
            .tint(LiteweightTheme.accent)
        }
        .sensoryFeedback(.selection, trigger: selectionFeedback) { _, _ in SettingsStore.shared.workoutHaptics }
    }
}

struct PlateCalculatorView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let unit: WeightUnit
    let exerciseKey: String?
    let onClose: () -> Void
    let onApply: (Double) -> Void
    private let initialTarget: Double
    private let savesInitialSetup: Bool

    @State private var targetWeight: Double
    @State private var loadout: PlateLoadout
    @State private var inventory: PlateInventory
    @State private var selectionFeedback = 0
    @State private var drafts: [WeightField: String] = [:]
    @FocusState private var focusedField: WeightField?

    private enum WeightField: Hashable { case target, base }

    init(unit: WeightUnit, initialTarget: Double, exerciseKey: String? = nil, initialMode: PlateLoadout.Mode? = nil,
         onClose: @escaping () -> Void = {}, onApply: @escaping (Double) -> Void) {
        self.unit = unit
        self.exerciseKey = exerciseKey
        self.onClose = onClose
        self.onApply = onApply
        let target = initialTarget.isFinite ? min(max(initialTarget, 0), 2000) : 0
        self.initialTarget = target
        _targetWeight = State(initialValue: target)
        let savedSetup = exerciseKey.flatMap { PlateCalculatorPreferences.load().loadouts[$0] }
        let initialSetup = savedSetup?.converted(to: unit.plateLoadUnit)
            ?? initialMode.map { PlateLoadout(mode: $0, unit: unit.plateLoadUnit) }
            ?? PlateLoadout.standard(for: unit.plateLoadUnit)
        savesInitialSetup = savedSetup == nil && initialMode != nil
        _loadout = State(initialValue: initialSetup)
        _inventory = State(initialValue: PlateInventory.load())
    }

    /// Compatibility for the live logger hint, including the user's enabled inventory.
    static func platesPerSide(for targetWeight: Double, unit: WeightUnit, barWeight: Double) -> [(weight: Double, count: Int)] {
        PlateLoadSolver.solve(target: targetWeight,
                              loadout: PlateLoadout(mode: .barbell(barWeight), unit: unit.plateLoadUnit),
                              inventory: .load()).platesPerSide.map { ($0.weight, $0.count) }
    }

    private var solution: PlateLoadSolution { PlateLoadSolver.solve(target: targetWeight, loadout: loadout, inventory: inventory) }
    private var platesPerSide: [(weight: Double, count: Int)] { solution.platesPerSide.map { ($0.weight, $0.count) } }
    private var targetStep: Double { unit.barbellIncrement }
    private var sideTitle: String { loadout.loadedSides == .both ? "Plates Per Side" : "Plates on One Side" }
    private var emptyTitle: String {
        switch loadout.mode { case .barbell: return "Empty bar"; case .noBar: return "No plates"; case .machine: return "Starting weight only" }
    }
    private var mode: PlateCalculatorMode {
        switch loadout.mode { case .barbell: return .bar; case .noBar: return .noBar; case .machine: return .machine }
    }
    private var modeBinding: Binding<PlateCalculatorMode> {
        Binding(get: { mode }, set: { mode in
            guard self.mode != mode else { return }
            switch mode {
            case .bar: loadout.mode = .barbell(unit.barbellWeight)
            case .noBar: loadout.mode = .noBar
            case .machine: loadout.mode = .machine(0)
            }
            if dynamicTypeSize.isAccessibilitySize { selectionFeedback += 1 }
        })
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 16) {
                    VStack(spacing: 2) {
                        LiteweightMetricValue(value: weightTitle(solution.loadedTotal), unit: unit.unit.symbol, style: .largeTitle)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                        Text(abs(solution.loadedTotal - targetWeight) < 0.001 ? "Loads your target exactly" : "Loaded toward \(weightTitle(targetWeight)) \(unit.unit.symbol)")
                            .font(.footnote).foregroundStyle(LiteweightTheme.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Loaded weight")
                    .accessibilityValue("\(weightTitle(solution.loadedTotal)) \(unit.unit.symbol)")
                    BarbellLoadDiagram(platesPerSide: platesPerSide, unit: unit, loadout: loadout)
                    Text(platesPerSide.isEmpty ? emptyTitle : "\(weightTitle(solution.plateWeightPerSide)) \(unit.unit.symbol) \(loadout.loadedSides == .both ? "per side" : "on one side")")
                        .font(.footnote.weight(.medium)).foregroundStyle(LiteweightTheme.secondaryText)
                        .contentTransition(reduceMotion ? .opacity : .numericText())
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .listRowSeparator(.hidden)
                weightRow("Target", accessibilityLabel: "Target weight", field: .target, value: targetWeight,
                          onIncrement: targetWeight >= 2000 ? nil : { adjustTarget(by: targetStep) },
                          onDecrement: targetWeight <= 0 ? nil : { adjustTarget(by: -targetStep) })
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Includes the bar or machine. Done saves a changed target.")
                    if targetWeight < loadout.baseWeight {
                        Text("Your target is lighter than the \(mode == .machine ? "machine’s starting weight" : "bar on its own").")
                    } else if solution.shortfall > 0.001 {
                        Text("\(weightTitle(solution.shortfall)) \(unit.unit.symbol) short of your target with these plates.")
                    }
                }
            }

            if !platesPerSide.isEmpty {
                Section(sideTitle) {
                    ForEach(platesPerSide, id: \.weight) { plate in
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(PlateAppearance.color(for: plate.weight, unit: unit))
                                .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).stroke(LiteweightTheme.outline, lineWidth: 0.5))
                                .frame(width: 12, height: 24).accessibilityHidden(true)
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 8) {
                                    LiteweightMetricValue(value: weightTitle(plate.weight), unit: unit.unit.symbol, style: .title2).fixedSize()
                                    Spacer(minLength: 4)
                                    Text("× \(plate.count)").font(.liteweightMetric(.title2)).foregroundStyle(LiteweightTheme.secondaryText)
                                        .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(plate.count))).fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    LiteweightMetricValue(value: weightTitle(plate.weight), unit: unit.unit.symbol, style: .title2)
                                    Text("× \(plate.count)").font(.liteweightMetric(.title2)).foregroundStyle(LiteweightTheme.secondaryText)
                                        .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(plate.count)))
                                }
                            }
                        }
                        .frame(minHeight: LiteweightTheme.controlHeight)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(plate.count) times \(weightTitle(plate.weight)) \(unit.unit.symbol) \(loadout.loadedSides == .both ? "per side" : "on one side")")
                    }
                }
            }

            Section {
                if dynamicTypeSize.isAccessibilitySize {
                    equipmentPicker.pickerStyle(.menu)
                } else {
                    LiteweightSegmentedPicker(title: "Equipment", selection: modeBinding,
                                              segments: PlateCalculatorMode.allCases.map { .init(value: $0, title: $0.title) })
                    // The picker fills the row, so the separator starts at its track, not under "Bar".
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                }
                if mode != .noBar {
                    weightRow(mode == .bar ? "Bar" : "Starting Weight",
                              accessibilityLabel: mode == .bar ? "Bar weight" : "Machine starting weight",
                              field: .base, value: loadout.baseWeight,
                              onIncrement: loadout.baseWeight >= 2000 ? nil : { adjustBase(by: 0.5) },
                              onDecrement: loadout.baseWeight <= 0 ? nil : { adjustBase(by: -0.5) })
                }
                Picker("Loaded Sides", selection: Binding(
                    get: { loadout.loadedSides },
                    set: {
                        guard loadout.loadedSides != $0 else { return }
                        loadout.loadedSides = $0
                        selectionFeedback += 1
                    }
                )) {
                    Text("Both Sides").tag(PlateLoadout.LoadedSides.both)
                    Text("One Side").tag(PlateLoadout.LoadedSides.one)
                }
            } header: { Text("Setup") } footer: {
                Text(exerciseKey == nil ? "One Side suits a landmine." : "Saved for this exercise. One Side suits a landmine.")
            }

            Section {
                PlateInventoryRows(unit: unit, inventory: $inventory)
            } header: { Text("Available Plates") } footer: {
                Text("The plates at your gym, for every exercise.")
                if inventory.enabledPlates(for: unit.plateLoadUnit).isEmpty {
                    Text("No plates enabled. Only the starting weight can be loaded.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .liteweightKeypadClearance()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                // Opening this just to read the plates must not round the set's weight.
                Button("Done") {
                    if savesInitialSetup { loadout.save(exerciseKey: exerciseKey) }
                    if targetWeight != initialTarget { onApply(solution.loadedTotal) } else { onClose() }
                }
            }
            LiteweightKeypadToolbar(done: { focusedField = nil })
        }
        .onChange(of: focusedField) { drafts = [:] }
        .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: targetWeight)
        .sensoryFeedback(.selection, trigger: selectionFeedback) { _, _ in SettingsStore.shared.workoutHaptics }
        .onChange(of: loadout) { loadout.save(exerciseKey: exerciseKey) }
        .onChange(of: inventory) { inventory.save() }
        .onAppear { inventory = .load() }
    }

    private var equipmentPicker: some View {
        Picker("Equipment", selection: modeBinding) {
            ForEach(PlateCalculatorMode.allCases) { Text($0.title).tag($0) }
        }
    }

    /// Layout depends on text size only, never on the value's width: a value that reflowed
    /// the row moved the segmented control under the finger tapping − or +.
    private func weightRow(_ title: String, accessibilityLabel: String, field: WeightField, value: Double,
                           onIncrement: (() -> Void)?, onDecrement: (() -> Void)?) -> some View {
        let input = HStack(alignment: .firstTextBaseline, spacing: 4) {
            // The hidden template reserves the width of the longest stepped value.
            Text("0000.5").font(.liteweightMetric(.title2, weight: .bold)).hidden()
                .overlay(alignment: .trailing) {
                    TextField(weightTitle(value), text: draftBinding(field, value: value))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .font(.liteweightMetric(.title2, weight: .bold))
                        .foregroundStyle(LiteweightTheme.primaryText)
                        .focused($focusedField, equals: field)
                        .accessibilityLabel(accessibilityLabel)
                        .accessibilityValue("\(weightTitle(value)) \(unit.unit.symbol)")
                }
            Text(unit.unit.symbol).font(.footnote.weight(.semibold)).foregroundStyle(LiteweightTheme.secondaryText)
        }
        let stepper = LiteweightStepper.init(onIncrement: onIncrement, onDecrement: onDecrement, hidesLabel: true) { Text(title) }
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue("\(weightTitle(value)) \(unit.unit.symbol)")
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    HStack(spacing: 8) { input; Spacer(minLength: 8); stepper }
                }
            } else {
                HStack(spacing: 8) {
                    Text(title).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    input
                    stepper
                }
            }
        }
        .frame(minHeight: LiteweightTheme.controlHeight)
    }

    /// Typing applies each valid value live. A partial entry ("", "44.") stays as typed;
    /// a − or + press replaces it with the stepped value.
    private func draftBinding(_ field: WeightField, value: Double) -> Binding<String> {
        Binding(
            get: {
                guard focusedField == field, let draft = drafts[field] else { return weightTitle(value) }
                guard let parsed = Self.parseWeight(draft) else { return draft }
                return min(max(parsed, 0), 2000) == value ? draft : weightTitle(value)
            },
            set: { text in
                drafts[field] = text
                guard let parsed = Self.parseWeight(text) else { return }
                let clamped = min(max(parsed, 0), 2000)
                switch field {
                case .target: targetWeight = clamped
                case .base: setBase(clamped)
                }
            })
    }

    private static let weightInputFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()

    private static func parseWeight(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let value = weightInputFormatter.number(from: trimmed)?.doubleValue
            ?? Double(trimmed.replacingOccurrences(of: ",", with: "."))
        return value.flatMap { $0.isFinite ? $0 : nil }
    }

    private func adjustTarget(by amount: Double) {
        let next = min(max(targetWeight + amount, 0), 2000)
        guard next != targetWeight else { return }
        targetWeight = next
        stepFeedback()
    }
    private func adjustBase(by amount: Double) {
        let value = min(max(loadout.baseWeight + amount, 0), 2000)
        guard value != loadout.baseWeight else { return }
        setBase(value)
        stepFeedback()
    }
    private func setBase(_ value: Double) {
        guard value != loadout.baseWeight else { return }
        switch loadout.mode { case .barbell: loadout.mode = .barbell(value); case .machine: loadout.mode = .machine(value); case .noBar: break }
    }
    private func stepFeedback() {
        LiteweightSoundPlayer.shared.play(.tick)
    }
    private func weightTitle(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...3))) }
}

struct WarmupCalculatorView: View {
    @ObservedObject private var loadoutsCache = PlateCalculatorStorageKeys.loadoutsCache
    @ObservedObject private var inventoryCache = PlateCalculatorStorageKeys.inventoryCache
    let unit: WeightUnit
    let workingWeight: Double
    var exerciseKey: String? = nil
    let onAdd: ([WarmupRecommendation]) -> Void

    private var loadout: PlateLoadout? {
        exerciseKey.flatMap { PlateLoadout.loadAll()[$0] }
    }

    private var workingSetWeight: Double {
        // Keep the legacy sheet's bar floor, but allow lighter No Bar setups.
        loadout == nil ? max(workingWeight, unit.barbellWeight) : workingWeight
    }

    private var recommendations: [WarmupRecommendation] {
        WarmupPlan.recommendations(workingWeight: workingSetWeight, unit: unit.plateLoadUnit,
                                   loadout: loadout, inventory: PlateInventory.load()).map {
            WarmupRecommendation(percentage: $0.percentage, weight: $0.weight, repetitions: $0.repetitions)
        }
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Working Set") {
                    Text("\(String(format: "%g", workingSetWeight)) \(unit.unit.symbol)")
                        .font(.liteweightMetric(.title2, weight: .bold))
                }
            } footer: {
                Text(loadout == nil ? "Warm-up weights are rounded to your barbell increment."
                     : "Warm-up weights use your exercise setup and available plates.")
            }

            if recommendations.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No Warm-Up Needed",
                        systemImage: "checkmark.circle",
                        description: Text(loadout == nil ? "This working set is already at the selected bar weight."
                                          : "Your setup has no lighter warm-up weights for this working set.")
                    )
                    .listRowBackground(Color.clear)
                }
            } else {
                Section("Warm-Up Sets") {
                    ForEach(recommendations) { item in
                        LabeledContent {
                            Text("^[\(item.repetitions) rep](inflect: true)")
                                .font(.liteweightMetric(.title2, weight: .bold))
                                .foregroundStyle(LiteweightTheme.secondaryText)
                        } label: {
                            Text("\(item.weight, specifier: "%g") \(unit.unit.symbol)")
                                .font(.liteweightMetric(.title2, weight: .bold))
                            Text("\(Int(item.percentage * 100))% of working set")
                                .font(.liteweightMetric(.caption, weight: .semibold))
                        }
                    }
                }

                Section {
                    Button("Add \(recommendations.count) Warm-Up Sets") {
                        onAdd(recommendations)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}
