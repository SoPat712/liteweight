//
//  SettingsView.swift
//  liteweight
//
//  Created by Karim Abou Zeid on 11.07.19.
//  Rebuilt as liteweight's private profile and device hub.
//

import SwiftUI
import MessageUI
import CoreData
import WorkoutDataKit

struct SettingsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.managedObjectContext) private var managedObjectContext
    @EnvironmentObject private var settingsStore: SettingsStore
    @State private var workoutCount: Int?
    @State private var firstWorkoutDate: Date?

    private struct ActionAlert: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }
    @State private var actionAlert: ActionAlert?

    private enum FeedbackPresentation: String, Identifiable {
        case composer
        case options

        var id: String { rawValue }
    }
    @State private var feedbackPresentation: FeedbackPresentation?

    var body: some View {
        NavigationStack {
            settingsRoot
            .liteweightTabTitle("Settings")
            .sheet(item: $actionAlert) { alert in
                LiteweightStatusSheet(
                    headerTitle: "liteweight",
                    title: alert.title,
                    message: alert.message,
                    systemImage: "info.circle.fill",
                    tint: LiteweightTheme.accent
                )
            }
            .sheet(item: $feedbackPresentation) { presentation in
                switch presentation {
                case .composer:
                    FeedbackMailComposer(
                        recipients: ["liteweight@joshpatra.me"],
                        subject: "liteweight feedback"
                    ) { error in
                        feedbackPresentation = nil
                        guard let error else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            actionAlert = ActionAlert(
                                title: "Could Not Send Feedback",
                                message: error.localizedDescription
                            )
                        }
                    }

                case .options:
                    FeedbackOptionsSheet(emailAddress: "liteweight@joshpatra.me")
                }
            }
        }
    }

    private var settingsRoot: some View {
        List {
            Section {
                NavigationLink(destination: AboutView()) {
                    SettingsHeaderCard(workoutCount: workoutCount, firstWorkoutDate: firstWorkoutDate)
                }
            }

            Section {
                WeightUnitSettingsRow(icon: SettingsSubpageIconTile(systemImage: "scalemass.fill", style: .orange))
                settingsLink(
                    "Appearance",
                    detail: settingsStore.appearance.title,
                    icon: "circle.lefthalf.filled",
                    tile: .indigo,
                    destination: AppearanceSettingsView()
                )
                settingsLink("Workout Preferences", icon: "slider.horizontal.3", tile: .blue, destination: GeneralSettingsView())
                settingsLink("Sounds & Haptics", icon: "speaker.wave.2.fill", tile: .pink, destination: SoundsSettingsView())
            } header: {
                Text("General")
            } footer: {
                Text("The weight unit applies to workouts, charts, plates and exports.")
            }

            Section("Connections") {
                if HealthSettingsView.isSupported {
                    settingsLink("Apple Health", icon: "heart.fill", tile: .health, destination: HealthSettingsView())
                }
                if WatchSettingsView.isSupported {
                    settingsLink("Apple Watch", icon: "applewatch", tile: .watch, destination: WatchSettingsView())
                }
            }

            Section("Your Data") {
                settingsLink("Import & Export", icon: "arrow.up.arrow.down", tile: .green, destination: BackupAndExportView())
            }

            Section("Help") {
                Button { WelcomeGuideController.shared.replay() } label: {
                    settingsRow("Welcome Guide", icon: "questionmark", tile: .blue)
                }
                .accessibilityHint("Shows the welcome pages again.")
                Button(action: showTipsAgain) {
                    settingsRow("Show Tips Again", icon: "lightbulb.fill", tile: .orange)
                }
                .accessibilityHint("Brings back every tip you've closed.")
            }

            Section {
                Button(action: sendFeedback) {
                    settingsRow("Send Feedback", icon: "paperplane.fill", tile: .blue)
                }

                Link(destination: LiteweightLinks.support) {
                    settingsRow("Help & Support", icon: "lifepreserver.fill", tile: .green)
                }
                .accessibilityHint("Opens in your browser")

                if let writeReview = LiteweightLinks.writeReview {
                    Button { openReview(writeReview) } label: {
                        settingsRow("Rate liteweight", icon: "star.fill", tile: .yellow)
                    }
                }
            } header: {
                Text("Support")
            } footer: {
                #if !DEBUG
                Text(versionString).foregroundStyle(LiteweightTheme.secondaryText)
                #endif
            }

            #if DEBUG
            Section {
                settingsLink("Developer Settings", icon: "hammer.fill", tile: .darkGray, destination: DeveloperSettings())
            } header: {
                Text("Development")
            } footer: {
                Text(versionString).foregroundStyle(LiteweightTheme.secondaryText)
            }
            #endif
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: LiteweightTheme.floatingWorkoutBottomClearance - 36)
        }
        .liteweightScreen()
        .task { loadWorkoutStats() }
    }

    private var versionString: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "liteweight \(version) (\(build))"
    }

    private func loadWorkoutStats() {
        let predicate = NSPredicate(format: "\(#keyPath(Workout.isCurrentWorkout)) != %@", NSNumber(booleanLiteral: true))
        let countRequest: NSFetchRequest<Workout> = Workout.fetchRequest()
        countRequest.predicate = predicate
        workoutCount = try? managedObjectContext.count(for: countRequest)

        let firstRequest: NSFetchRequest<Workout> = Workout.fetchRequest()
        firstRequest.predicate = predicate
        firstRequest.sortDescriptors = [NSSortDescriptor(keyPath: \Workout.start, ascending: true)]
        firstRequest.fetchLimit = 1
        firstWorkoutDate = (try? managedObjectContext.fetch(firstRequest))?.first?.start
    }

    private func settingsLink<Destination: View>(
        _ title: String,
        detail: String? = nil,
        icon: String,
        tile: SettingsSubpageIconTile.Style,
        destination: Destination
    ) -> some View {
        NavigationLink(destination: destination) {
            settingsRow(title, detail: detail, icon: icon, tile: tile)
        }
    }

    private func settingsRow(
        _ title: String,
        detail: String? = nil,
        icon: String,
        tile: SettingsSubpageIconTile.Style
    ) -> some View {
        HStack(spacing: 14) {
            SettingsSubpageIconTile(systemImage: icon, style: tile)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail {
                        Text(detail)
                            .foregroundStyle(LiteweightTheme.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(title)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail)
                        .foregroundStyle(LiteweightTheme.secondaryText)
                }
            }
        }
        .font(.body)
        .foregroundStyle(LiteweightTheme.primaryText)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
    }

    private func openReview(_ url: URL) {
        UIApplication.shared.open(url, options: [:]) { opened in
            guard !opened else { return }
            DispatchQueue.main.async {
                actionAlert = ActionAlert(
                    title: "Could Not Open the App Store",
                    message: "You can rate liteweight from its App Store page when the store is available."
                )
            }
        }
    }

    private func sendFeedback() {
        feedbackPresentation = MFMailComposeViewController.canSendMail() ? .composer : .options
    }

    private func showTipsAgain() {
        LiteweightTips.showAgain()
        LiteweightToastCenter.shared.show(LiteweightToast(
            title: "Tips Are Back", subtitle: "Each one shows the next time you reach it.",
            systemImage: "lightbulb.fill", style: .info))
    }
}

/// iOS Settings-style glyph tile: a white symbol on a colored rounded square.
private struct SettingsSubpageIconTile: View {
    enum Style {
        case indigo, orange, blue, pink, green, yellow, gray, darkGray, health, watch

        var fill: Color {
            switch self {
            case .indigo: return LiteweightTheme.accent
            case .orange: return LiteweightTheme.metricSets
            case .blue: return LiteweightTheme.accent
            case .pink: return LiteweightTheme.metricEffort
            case .green: return LiteweightTheme.metricVolume
            case .yellow: return LiteweightTheme.metricRecord
            case .gray: return LiteweightTheme.secondaryText
            case .darkGray: return LiteweightTheme.secondaryText
            case .health: return LiteweightTheme.diagramCanvas
            case .watch: return LiteweightTheme.mediaBackdrop
            }
        }

        var glyph: Color {
            self == .health ? LiteweightTheme.metricEffort : LiteweightTheme.onAccent
        }

        /// White and near-black tiles need an edge to separate from the cell.
        var needsEdge: Bool { self == .health || self == .watch }
    }

    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 30
    let systemImage: String
    let style: Style

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(style.fill)
            .overlay {
                if style.needsEdge {
                    RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                        .strokeBorder(LiteweightTheme.outline, lineWidth: 1)
                }
            }
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.55, weight: .semibold))
                    .foregroundStyle(style.glyph)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct SettingsHeaderCard: View {
    @ScaledMetric(relativeTo: .title3) private var iconSize: CGFloat = 56
    let workoutCount: Int?
    let firstWorkoutDate: Date?

    private var countTitle: String? {
        guard let workoutCount else { return nil }
        return workoutCount == 1 ? "1 workout" : "\(workoutCount.formatted()) workouts"
    }

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: iconSize * 0.25, style: .continuous)
                .fill(LinearGradient(
                    colors: [LiteweightTheme.accent.opacity(0.78), LiteweightTheme.accent],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .overlay {
                    Image(systemName: "dumbbell.fill")
                        .font(.system(size: iconSize * 0.46, weight: .semibold))
                        .foregroundStyle(LiteweightTheme.onAccent)
                }
                .frame(width: iconSize, height: iconSize)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("liteweight")
                    .font(.headline)
                    .foregroundStyle(LiteweightTheme.primaryText)
                if let countTitle {
                    Text(countTitle + (firstWorkoutDate.map { " since \($0.formatted(.dateTime.month(.abbreviated).year()))" } ?? ""))
                        .font(.liteweightMetric(.subheadline, weight: .semibold))
                        .foregroundStyle(LiteweightTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens About liteweight")
    }
}

private struct FeedbackMailComposer: UIViewControllerRepresentable {
    let recipients: [String]
    let subject: String
    let onFinish: (Error?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients(recipients)
        controller.setSubject(subject)
        return controller
    }

    func updateUIViewController(_ uiViewController: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onFinish: (Error?) -> Void

        init(onFinish: @escaping (Error?) -> Void) {
            self.onFinish = onFinish
        }

        func mailComposeController(
            _ controller: MFMailComposeViewController,
            didFinishWith result: MFMailComposeResult,
            error: Error?
        ) {
            onFinish(error)
        }
    }
}

private struct FeedbackOptionsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let emailAddress: String
    @State private var copied = false
    @State private var mailLaunchFailed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Open Default Mail App", action: openMailApp)

                    Button(
                        copied ? "Address Copied" : "Copy \(emailAddress)"
                    ) {
                        UIPasteboard.general.string = emailAddress
                        copied = true
                    }
                } header: {
                    Text("Send Feedback")
                } footer: {
                    if mailLaunchFailed {
                        Text("No email app could open this message; copy the address instead.")
                            .foregroundStyle(LiteweightTheme.danger)
                    } else {
                        Text("Mail isn’t set up. Use another app or copy the address.")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Send Feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.success, trigger: copied)
    }

    private func openMailApp() {
        guard let mailURL else {
            mailLaunchFailed = true
            return
        }

        UIApplication.shared.open(mailURL, options: [:]) { opened in
            DispatchQueue.main.async {
                if opened {
                    dismiss()
                } else {
                    mailLaunchFailed = true
                }
            }
        }
    }

    private var mailURL: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = emailAddress
        components.queryItems = [URLQueryItem(name: "subject", value: "liteweight feedback")]
        return components.url
    }
}

private struct AppearanceSettingsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var settingsStore: SettingsStore

    var body: some View {
        List {
            Section {
                // Display & Brightness style: tap a preview of the screen itself.
                HStack(alignment: .top, spacing: 12) {
                    ForEach(LiteweightAppearance.allCases) { appearance in
                        let isSelected = settingsStore.appearance == appearance
                        Button { select(appearance) } label: {
                            VStack(spacing: 8) {
                                AppearancePreview(appearance: appearance)
                                    .frame(height: 118)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(isSelected ? LiteweightTheme.accent : .clear, lineWidth: 2.5)
                                    }
                                Text(appearance.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(LiteweightTheme.primaryText)
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(isSelected ? LiteweightTheme.accent : LiteweightTheme.secondaryText)
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(appearance.title)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 8)
            } header: {
                Text("Theme")
            } footer: {
                Text(settingsStore.appearance.subtitle)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Appearance")
        .animation(LiteweightMotion.preferred(LiteweightMotion.fade, reduceMotion: reduceMotion), value: settingsStore.appearance)
    }

    private func select(_ appearance: LiteweightAppearance) {
        guard settingsStore.appearance != appearance else { return }
        settingsStore.appearance = appearance
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

/// A miniature liteweight screen drawn with the real theme roles in a forced color scheme.
private struct AppearancePreview: View {
    let appearance: LiteweightAppearance

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Group {
            switch appearance {
            case .light: MiniScreen().environment(\.colorScheme, .light)
            case .dark: MiniScreen().environment(\.colorScheme, .dark)
            case .system:
                HStack(spacing: 0) {
                    MiniScreen().environment(\.colorScheme, .light)
                    MiniScreen().environment(\.colorScheme, .dark)
                }
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(LiteweightTheme.outline, lineWidth: 1) }
        .accessibilityHidden(true)
    }

    private struct MiniScreen: View {
        var body: some View {
            ZStack(alignment: .top) {
                LiteweightTheme.background
                VStack(spacing: 6) {
                    Capsule().fill(LiteweightTheme.accent).frame(height: 10)
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(LiteweightTheme.surface)
                            .frame(height: 18)
                    }
                }
                .padding(10)
            }
        }
    }
}

struct LicensesAttributionsView: View {
    private struct AttributionLink {
        let title: String
        let url: URL
    }

    var body: some View {
        List {
            Section {
                attributionSectionContent(
                    message: "Exercise metadata includes OpenGym’s community-written catalog, with AGPL-3.0 descriptions, instructions and corrections. Original ExerciseDB text from Hasan Emir Yıldırım’s dataset retains its MIT notice. These notices and source details are bundled with liteweight’s catalog.",
                    license: "AGPL-3.0 / MIT",
                    links: [
                        AttributionLink(title: "OpenGym Catalog", url: URL(string: "https://github.com/DuarteSantos8/openGym/tree/main/catalogue")!),
                        AttributionLink(title: "Catalog Notices", url: URL(string: "https://github.com/DuarteSantos8/openGym/blob/main/NOTICE.md")!),
                        AttributionLink(title: "Dataset Source", url: URL(string: "https://github.com/hasaneyldrm/exercises-dataset")!)
                    ]
                )
            } header: {
                Text("Exercise Catalogue")
            }

            Section {
                attributionSectionContent(
                    message: "liteweight caches ExerciseDB’s Gym Visual media on this device, with still images for lists and animations for demonstrations. Later launches fetch missing originals over Wi-Fi for the exercises in your workouts. \(Exercise.mediaAttribution). Media rights are separate from catalog text licenses; OpenGym’s separately licensed artwork is not included.",
                    license: "Cached media",
                    links: [
                        AttributionLink(title: "Gym Visual", url: URL(string: "https://gymvisual.com/")!),
                        AttributionLink(title: "ExerciseDB", url: URL(string: "https://exercisedb.dev/")!)
                    ]
                )
            } header: {
                Text("Exercise Images & Animations")
            }

            Section {
                attributionSectionContent(
                    message: "Front and back muscle highlighting uses MuscleMap 1.6.4 by Melih Colpan.",
                    license: "MIT",
                    links: [
                        AttributionLink(title: "MuscleMap Source", url: URL(string: "https://github.com/melihcolpan/MuscleMap")!)
                    ]
                )
            } header: {
                Text("Muscle Maps")
            }

            Section {
                attributionSectionContent(
                    message: "Some charts are drawn with Charts by Daniel Cohen Gindi and Philipp Jahoda.",
                    license: "Apache 2.0",
                    links: [
                        AttributionLink(title: "Charts Source", url: URL(string: "https://github.com/danielgindi/Charts")!)
                    ]
                )
            } header: {
                Text("Charts")
            }

            Section("License Texts") {
                ForEach(LicenseDocument.allCases) { document in
                    NavigationLink(document.title) { LicenseTextView(document: document) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Licenses & Attributions")
        .navigationBarTitleDisplayMode(.inline)
        .labeledContentStyle(SettingsValueStyle())
    }

    @ViewBuilder
    private func attributionSectionContent(
        message: String,
        license: String,
        links: [AttributionLink]
    ) -> some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(LiteweightTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)

        LabeledContent("License", value: license)

        ForEach(Array(links.enumerated()), id: \.offset) { _, link in
            Link(destination: link.url) {
                Text(link.title)
                    .foregroundStyle(LiteweightTheme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The license files built into the app, so the full texts are there without a connection.
enum LicenseDocument: String, CaseIterable, Identifiable {
    case liteweight, notices, charts, openGym

    var id: String { rawValue }

    var title: String {
        switch self {
        case .liteweight: return "liteweight and Iron (GPL v3)"
        case .notices: return "Third-Party Notices"
        case .charts: return "Charts (Apache 2.0)"
        case .openGym: return "OpenGym Catalog (AGPL v3)"
        }
    }

    var url: URL? {
        switch self {
        case .liteweight: return Bundle.main.url(forResource: "LICENSE", withExtension: nil)
        case .notices: return Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md")
        case .charts: return Bundle.main.url(forResource: "Charts-Apache-2.0", withExtension: "txt")
        case .openGym:
            return Bundle(for: ExerciseStore.self).url(
                forResource: "OpenGym-AGPL-3.0", withExtension: "txt", subdirectory: "everkinetic-data/Licenses")
        }
    }

    struct Block: Equatable {
        let text: String
        var isHeading = false
    }

    /// The files are wrapped at about 75 characters, which breaks badly on a phone: each paragraph is
    /// joined back into one line, and Markdown's heading and quote marks are dropped.
    static func blocks(of text: String) -> [Block] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { line -> String in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix(">") else { return trimmed }
                return trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
            }
            .split(separator: "", omittingEmptySubsequences: true)
            .flatMap { lines -> [Block] in
                var blocks: [Block] = []
                var paragraph: [String] = []
                func endParagraph() {
                    if !paragraph.isEmpty { blocks.append(Block(text: paragraph.joined(separator: " "))) }
                    paragraph = []
                }
                for line in lines {
                    if line.hasPrefix("#") {
                        endParagraph()
                        let title = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                        blocks.append(Block(text: title, isHeading: true))
                    } else {
                        paragraph.append(line)
                    }
                }
                endParagraph()
                return blocks
            }
    }
}

private struct LicenseTextView: View {
    let document: LicenseDocument
    @State private var blocks: [LicenseDocument.Block] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    Text(block.text)
                        .font(block.isHeading ? .headline : .footnote)
                        .foregroundStyle(block.isHeading ? LiteweightTheme.primaryText : LiteweightTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(block.isHeading ? .isHeader : [])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .contentMargins(.bottom, LiteweightTheme.floatingWorkoutBottomClearance, for: .scrollContent)
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
        .liteweightScreen()
        .task {
            guard blocks.isEmpty, let url = document.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            blocks = LicenseDocument.blocks(of: text)
        }
    }
}

struct WorkoutCalendarView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var exerciseStore: ExerciseStore
    @Environment(\.managedObjectContext) private var context
    @ObservedObject private var history = TrainingHistoryStore.shared

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var dayDiameter: CGFloat = 34
    @State private var selectedDay: TrainingDay?
    @State private var visibleMonth = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
    @State private var availableWidth: CGFloat = 0

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    /// At large text sizes the month shrinks to the screen's width instead of clipping its last
    /// columns (build 118); below 36 pt days it scrolls sideways.
    private var gridWidth: CGFloat? {
        guard dynamicTypeSize.isAccessibilitySize else { return nil }
        let preferred = 7 * max(44, dayDiameter + 10) + 36
        guard availableWidth > 0 else { return preferred }
        return min(preferred, max(7 * 36 + 24, availableWidth))
    }

    private var circleDiameter: CGFloat {
        guard let gridWidth else { return dayDiameter }
        return min(dayDiameter, (gridWidth - 24) / 7 - 2)
    }

    private var weekdays: [String] {
        let calendar = Calendar.current
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        guard !symbols.isEmpty else { return [] }
        let firstIndex = max(min(calendar.firstWeekday - 1, symbols.count - 1), 0)
        return Array(symbols[firstIndex...]) + Array(symbols[..<firstIndex])
    }

    private var monthTitle: String {
        visibleMonth.formatted(.dateTime.month(.wide).year())
    }

    private var completedWorkouts: [TrainingSessionSnapshot] { history.snapshot.sessions }
    private var monthWorkouts: [TrainingSessionSnapshot] {
        guard let interval = Calendar.current.dateInterval(of: .month, for: visibleMonth) else { return [] }
        return completedWorkouts.filter { interval.contains($0.date) }
    }
    private var trainingStreak: Int { history.snapshot.streak() }

    private var restDayCount: Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let lastWorkoutDate = completedWorkouts
            .map(\.date)
            .map({ calendar.startOfDay(for: $0) })
            .filter({ $0 <= today })
            .max() else { return 0 }

        return max(calendar.dateComponents([.day], from: lastWorkoutDate, to: today).day ?? 0, 0)
    }

    private var calendarCells: [Date?] {
        let calendar = Calendar.current
        guard let range = calendar.range(of: .day, in: .month, for: visibleMonth),
              let first = calendar.date(from: calendar.dateComponents([.year, .month], from: visibleMonth)) else { return [] }
        let leading = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: leading) + range.compactMap { day in
            calendar.date(byAdding: .day, value: day - 1, to: first)
        }
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    HStack {
                        Button("Previous Month", systemImage: "chevron.left") { shiftMonth(-1) }
                            .labelStyle(.iconOnly)

                        Spacer()

                        Text(monthTitle)
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)

                        Spacer()

                        Button("Next Month", systemImage: "chevron.right") { shiftMonth(1) }
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)

                    if dynamicTypeSize.isAccessibilitySize {
                        ScrollView(.horizontal) { calendarGrid }
                            .scrollIndicators(.hidden)
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
                    } else {
                        calendarGrid
                    }
                }
            } footer: {
                Text("^[\(monthWorkouts.count) workout](inflect: true) in \(monthTitle).")
            }

            Section("Momentum") {
                LabeledContent("Streak") {
                    Text("^[\(trainingStreak) week](inflect: true)")
                        .font(.liteweightMetric(.body, weight: .semibold))
                }
                LabeledContent("Rest Days") {
                    Text("^[\(restDayCount) day](inflect: true)")
                        .font(.liteweightMetric(.body, weight: .semibold))
                }
            }

            Section("This Month") {
                if monthWorkouts.isEmpty {
                    Text("Finished sessions in \(monthTitle) will appear here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(monthWorkouts) { workout in
                        NavigationLink(destination: WorkoutDetailView(workout: context.object(with: workout.id) as! Workout)) {
                            CalendarWorkoutRow(workout: context.object(with: workout.id) as! Workout, showsDate: true)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Calendar")
        .task { history.observe(in: context) }
        .navigationDestination(item: $selectedDay) { day in TrainingDayRecapView(date: day.date) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Today") {
                    withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
                        visibleMonth = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
                    }
                }
            }
        }
    }

    private var calendarGrid: some View {
        VStack(spacing: 6) {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, weekday in
                    Text(weekday.uppercased()).font(.caption2.weight(.semibold))
                        .foregroundStyle(LiteweightTheme.secondaryText).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(calendarCells.enumerated()), id: \.offset) { _, date in calendarDay(date) }
            }
        }
        .frame(width: gridWidth)
    }

    private func shiftMonth(_ direction: Int) {
        guard let month = Calendar.current.date(byAdding: .month, value: direction, to: visibleMonth) else { return }
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) { visibleMonth = month }
    }

    @ViewBuilder private func calendarDay(_ date: Date?) -> some View {
        if let date {
            let sessions = history.snapshot.byDay[Calendar.current.startOfDay(for: date)] ?? []
            let group = sessions.max { $0.setCount < $1.setCount }?.muscleGroups(in: exerciseStore.exercisesByUUID).first
            Button { selectedDay = TrainingDay(date: date) } label: {
                calendarDayContent(date, workoutCount: sessions.count, group: group)
            }
            .buttonStyle(.borderless)
            .accessibilityHint("Opens the daily recap")
        } else {
            Color.clear.frame(minHeight: LiteweightTheme.controlHeight)
        }
    }

    /// A trained day wears the color of the muscle group it trained most.
    private func calendarDayContent(_ date: Date, workoutCount: Int, group: String?) -> some View {
        let isToday = Calendar.current.isDateInToday(date)

        return ZStack {
            if workoutCount > 0 {
                Circle().fill(group.map { LiteweightTheme.muscle($0) } ?? LiteweightTheme.accent)
            } else if isToday {
                Circle().strokeBorder(LiteweightTheme.accent, lineWidth: 1.5)
            }

            Text("\(Calendar.current.component(.day, from: date))")
                .font(.liteweightMetric(.subheadline, weight: workoutCount > 0 || isToday ? .bold : .semibold))
                .foregroundStyle(workoutCount > 0 ? LiteweightTheme.onAccent : (isToday ? LiteweightTheme.accent : LiteweightTheme.primaryText))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 3)
        }
        .frame(width: circleDiameter, height: circleDiameter)
        .frame(maxWidth: .infinity, minHeight: max(LiteweightTheme.controlHeight, circleDiameter + 10))
        .contentShape(Rectangle())
        .accessibilityLabel(
            "\(date.formatted(date: .long, time: .omitted)), \(workoutCount) workout\(workoutCount == 1 ? "" : "s")"
                + (group.map { ", mostly \(HomeWeekSummary.displayName($0).lowercased())" } ?? "")
        )
    }
}

private struct WorkoutCalendarDayView: View {
    let date: Date
    let workouts: [Workout]

    var body: some View {
        List {
            Section {
                LabeledContent("Sessions") { Text("\(workouts.count)").font(.liteweightMetric(.body, weight: .semibold)) }
                LabeledContent("Completed Sets") {
                    Text("\(workouts.reduce(0) { $0 + ($1.numberOfCompletedSets ?? 0) })")
                        .font(.liteweightMetric(.body, weight: .semibold))
                }
                LabeledContent("Time") {
                    Text(Workout.durationFormatter.string(from: workouts.reduce(0) { $0 + ($1.duration ?? 0) }) ?? "0m")
                        .font(.liteweightMetric(.body, weight: .semibold))
                }
            }

            Section("Workouts") {
                ForEach(workouts) { workout in
                    NavigationLink(destination: WorkoutDetailView(workout: workout)) {
                        CalendarWorkoutRow(workout: workout, showsDate: false)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(date.formatted(date: .abbreviated, time: .omitted))
    }
}

/// A finished workout: title, date and its metric line. Calendar and Apple Health share it.
struct CalendarWorkoutRow: View {
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var exerciseStore: ExerciseStore

    @ObservedObject var workout: Workout
    let showsDate: Bool

    private var durationText: String {
        guard let duration = workout.duration else { return "—" }
        return Workout.durationFormatter.string(from: duration) ?? "—"
    }

    private var volumeText: String {
        WeightUnit.format(
            weight: workout.trackedCompletedVolume,
            from: .metric,
            to: settingsStore.weightUnit
        )
    }

    private var timestampText: String {
        guard let start = workout.start else { return "Unknown date" }
        if showsDate {
            return start.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        }
        return start.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(workout.displayTitle(in: exerciseStore.exercises))
                .lineLimit(1)
            Text(timestampText)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(durationText) · \(workout.numberOfCompletedSets ?? 0) sets · \(volumeText)")
                .font(.liteweightMetric(.caption, weight: .semibold))
                .foregroundStyle(LiteweightTheme.secondaryText)
        }
    }
}

#if DEBUG
struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView()
            .mockEnvironment(weightUnit: .metric)
    }
}
#endif
