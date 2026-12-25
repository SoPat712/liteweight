// Importing a routine that someone shared from Hevy: paste the link, then enter your own weights.

import SwiftUI
import UniformTypeIdentifiers
import WorkoutDataKit

struct HevyLinkImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let loader: HevyRoutineLoader
    /// A link to start with.
    var link = ""

    @State private var routine: HevyRoutineImport?
    @State private var height = PresentationDetent.medium

    var body: some View {
        NavigationStack {
            Group {
                if let routine {
                    HevyRoutineWeightsView(routine: routine)
                        .transition(.opacity)
                } else {
                    HevyLinkView(loader: loader, text: link) { loaded in
                        withAnimation(LiteweightMotion.fade) {
                            routine = loaded
                            height = .large
                        }
                    }
                    .transition(.opacity)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                }
            }
        }
        .liteweightScreen()
        .presentationDetents(routine == nil ? [.medium, .large] : [.large], selection: $height)
        .presentationDragIndicator(.visible)
        // Behind the number pad too, which has round corners.
        .presentationBackground(LiteweightTheme.background)
        .onAppear {
            if dynamicTypeSize.isAccessibilitySize { height = .large }
        }
    }
}

// MARK: - The link

private struct HevyLinkView: View {
    /// One try to load a link. Pasting the same link again is a new one.
    private struct Attempt: Equatable {
        let link: HevyRoutineLink
        let number: Int
        /// Someone who types isn't done when the text first looks like a link.
        let waits: Bool
    }

    @Environment(\.managedObjectContext) private var managedObjectContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var exerciseStore: ExerciseStore
    let loader: HevyRoutineLoader
    @State var text: String
    let onLoad: (HevyRoutineImport) -> Void

    @State private var attempt: Attempt?
    @State private var problem: String?
    @State private var canTryAgain = false

    private var isLoading: Bool { attempt != nil && problem == nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("In Hevy, open the routine, tap **Share** and copy the link. Then paste it here.")
                    .foregroundStyle(LiteweightTheme.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 16)
                linkField
                Group {
                    if let problem {
                        Text(problem)
                            .foregroundStyle(LiteweightTheme.danger)
                        if canTryAgain {
                            Button("Try Again") { use(text) }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.borderless)
                                .frame(minHeight: LiteweightTheme.controlHeight)
                        }
                    } else {
                        Text("liteweight only sends the link to Hevy, nothing about you or your training.")
                            .foregroundStyle(LiteweightTheme.secondaryText)
                    }
                }
                .font(.footnote)
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, LiteweightTheme.horizontalPadding)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .navigationTitle("Hevy Link")
        .navigationBarTitleDisplayMode(.inline)
        .animation(LiteweightMotion.fade, value: problem)
        .animation(LiteweightMotion.fade, value: isLoading)
        .task(id: attempt) { await load() }
        .onAppear {
            if !text.isEmpty, attempt == nil { use(text) }
        }
    }

    private var linkField: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            TextField("Link", text: typedText, prompt: Text(verbatim: "hevy.com/routine/…"))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { use(text) }
                .frame(minHeight: LiteweightTheme.controlHeight)
            if isLoading {
                ProgressView()
                    .frame(minWidth: LiteweightTheme.controlHeight, minHeight: LiteweightTheme.controlHeight)
                    .accessibilityLabel("Loading the routine")
            } else {
                // The system's own button reads the clipboard without asking each time.
                PasteButton(supportedContentTypes: [.url, .plainText], payloadAction: paste)
                    .labelStyle(.titleOnly)
                    .buttonBorderShape(.capsule)
                    .tint(LiteweightTheme.accent)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .background(LiteweightTheme.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var typedText: Binding<String> {
        Binding {
            text
        } set: { typed in
            guard typed != text else { return }
            text = typed
            problem = nil
            do {
                let link = try HevyRoutineLink(typed)
                if link != attempt?.link { start(link, waits: true) }
            } catch {
                attempt = nil
                // An unfinished link isn't a mistake yet, but a link to something else is.
                if error as? HevyRoutineError != .notALink { show(error) }
            }
        }
    }

    private func paste(_ providers: [NSItemProvider]) {
        Task {
            var pasted: [String] = []
            for provider in providers {
                if let url = await provider.pastedURL() { pasted.append(url) }
                if let string = await provider.pastedString() { pasted.append(string) }
            }
            guard let best = pasted.first(where: { (try? HevyRoutineLink($0)) != nil }) ?? pasted.first else { return }
            text = best
            use(best)
        }
    }

    private func use(_ text: String) {
        problem = nil
        do {
            start(try HevyRoutineLink(text), waits: false)
        } catch {
            attempt = nil
            show(error)
        }
    }

    private func start(_ link: HevyRoutineLink, waits: Bool) {
        attempt = Attempt(link: link, number: (attempt?.number ?? 0) + 1, waits: waits)
    }

    private func show(_ error: Error) {
        let message = error.localizedDescription
        problem = message
        canTryAgain = [.offline, .noAnswer].contains(error as? HevyRoutineError)
        AccessibilityNotification.Announcement(message).post()
    }

    private func load() async {
        guard let attempt, problem == nil else { return }
        do {
            if attempt.waits { try await Task.sleep(for: .milliseconds(700)) }
            let shared = try await loader.routine(for: attempt.link)
            let routine = HevyRoutineImport(shared, exerciseStore: exerciseStore, context: managedObjectContext)
            try Task.checkCancellation()
            onLoad(routine)
        } catch {
            if !Task.isCancelled { show(error) }
        }
    }
}

extension NSItemProvider {
    fileprivate func pastedURL() async -> String? {
        guard canLoadObject(ofClass: URL.self) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url?.absoluteString) }
        }
    }

    fileprivate func pastedString() async -> String? {
        guard canLoadObject(ofClass: String.self) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = loadObject(ofClass: String.self) { string, _ in continuation.resume(returning: string) }
        }
    }
}

// MARK: - The weights

private struct HevyRoutineWeightsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.managedObjectContext) private var managedObjectContext
    @EnvironmentObject private var exerciseStore: ExerciseStore
    @EnvironmentObject private var settingsStore: SettingsStore
    @State var routine: HevyRoutineImport

    /// What the fields show, by item. Nothing here means that the field still has last time's weight.
    @State private var texts: [Int: String] = [:]
    @State private var saveError: String?
    @FocusState private var focusedItem: Int?

    private var asksForWeights: Bool { routine.items.contains(where: \.asksForWeight) }

    var body: some View {
        List {
            Section {
                header
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 8))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            Section {
                ForEach($routine.items) { $item in
                    HevyWeightRow(
                        item: item,
                        text: text(for: $item),
                        unit: settingsStore.weightUnit,
                        focusedItem: $focusedItem
                    )
                }
            } header: {
                Text(asksForWeights ? "Your Weights" : "Exercises")
            } footer: {
                if asksForWeights { Text("Don't know one yet? Leave it empty.") }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .liteweightSelectsNumberOnFocus()
        .liteweightKeypadClearance()
        .modifier(LiteweightScrolledTitle(title: routine.title))
        .toolbar {
            if focusedItem != nil {
                LiteweightKeypadToolbar(done: { focusedItem = nil })
            }
        }
        .safeAreaInset(edge: .bottom) {
            // While typing, the space above the number pad belongs to the list.
            if focusedItem == nil { saveButton }
        }
        // Swiping down by accident would throw away what was typed.
        .interactiveDismissDisabled(!texts.isEmpty)
        .alert("Workout Not Saved", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "Please try again.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(routine.title)
                    .font(.largeTitle.bold())
                    .foregroundStyle(LiteweightTheme.primaryText)
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                Text("**\(routine.items.count)** \(routine.items.count == 1 ? "exercise" : "exercises") · **\(routine.numberOfSets)** \(routine.numberOfSets == 1 ? "set" : "sets")")
                    .foregroundStyle(LiteweightTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !dynamicTypeSize.isAccessibilitySize {
                LiteweightMuscleFigure(exerciseIDs: [], otherExercises: routine.items.map(\.previewExercise), height: 118)
            }
        }
    }

    private var saveButton: some View {
        Button(action: save) {
            Text("Save Workout")
                .font(.headline)
                .foregroundStyle(LiteweightTheme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(LiteweightTheme.accent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, LiteweightTheme.horizontalPadding)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func text(for item: Binding<HevyRoutineImport.Item>) -> Binding<String> {
        let id = item.wrappedValue.id
        let unit = settingsStore.weightUnit
        return Binding {
            texts[id] ?? item.wrappedValue.lastWeight.map(unit.fieldText) ?? ""
        } set: { typed in
            guard typed != text(for: item).wrappedValue else { return }
            let clean = WeightUnit.sanitizedDecimalInput(typed, maximumFractionDigits: WeightUnit.maximumFractionDigits)
            texts[id] = clean
            item.wrappedValue.enterWeight(clean, unit: unit)
        }
    }

    private func save() {
        do {
            try routine.save(into: managedObjectContext, exerciseStore: exerciseStore)
            dismiss()
            LiteweightToastCenter.shared.show(LiteweightToast(
                title: "Workout Saved", subtitle: routine.title, systemImage: "checkmark.circle.fill"
            ))
        } catch {
            saveError = error.localizedDescription
        }
    }
}

extension WeightUnit {
    fileprivate func fieldText(kilograms: Double) -> String {
        let weight = WeightUnit.convert(weight: kilograms, from: .metric, to: self)
        return numberFormatter.string(from: NSNumber(value: weight)) ?? ""
    }
}

private struct HevyWeightRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let item: HevyRoutineImport.Item
    @Binding var text: String
    let unit: WeightUnit
    let focusedItem: FocusState<Int?>.Binding

    private var isFocused: Bool { focusedItem.wrappedValue == item.id }
    private var isEmpty: Bool { text.isEmpty }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(LiteweightTheme.primaryText)
                Text(item.planned.sets.summary(rest: item.planned.rest, unit: unit))
                    .font(.subheadline)
                    .foregroundStyle(LiteweightTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if item.asksForWeight { weight }
        }
        .padding(.vertical, 4)
    }

    private var weight: some View {
        VStack(spacing: 3) {
            field
            Text(caption)
                .font(.caption)
                .foregroundStyle(LiteweightTheme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityHidden(true)
        }
        .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : 96)
    }

    private var caption: String {
        guard let last = item.lastWeight else { return item.isFirstTime ? "First time" : "None last time" }
        // Once there is another weight in the field, the old one moves down here.
        let lastText = unit.fieldText(kilograms: last)
        return text == lastText ? "Last time" : "Last time \(lastText)"
    }

    private var field: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if !item.trackingType.weightPrefix.isEmpty {
                Text(item.trackingType.weightPrefix).foregroundStyle(LiteweightTheme.secondaryText)
            }
            // The text sets the width, so the number and its unit stay in the middle together.
            Text(isEmpty ? "Add" : text)
                .font(.liteweightMetric(.title3))
                .foregroundStyle(LiteweightTheme.accent)
                .opacity(isEmpty && !isFocused ? 1 : 0)
                .accessibilityHidden(true)
                .padding(.horizontal, 2)
                .overlay {
                    TextField("", text: $text)
                        .font(.liteweightMetric(.title3))
                        .foregroundStyle(LiteweightTheme.primaryText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.center)
                        .focused(focusedItem, equals: item.id)
                        .accessibilityLabel("Weight for \(item.title)")
                        .accessibilityValue(isEmpty ? "Empty" : "\(text) \(unit.unit.symbol)")
                        .accessibilityHint(caption)
                }
            Text(unit.unit.symbol)
                .font(.subheadline)
                .foregroundStyle(LiteweightTheme.secondaryText)
                .accessibilityHidden(true)
        }
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 40)
        .background {
            let shape = RoundedRectangle(cornerRadius: LiteweightTheme.cornerRadius, style: .continuous)
            shape
                .fill(isEmpty || isFocused ? LiteweightTheme.accentSoft : LiteweightTheme.tertiaryFill)
                .overlay {
                    if isEmpty || isFocused {
                        shape.strokeBorder(LiteweightTheme.accent, lineWidth: isFocused ? 2 : 1.5)
                    }
                }
        }
        .contentShape(Rectangle())
        .onTapGesture { focusedItem.wrappedValue = item.id }
        .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: isFocused)
    }
}
