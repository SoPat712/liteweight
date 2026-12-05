//
//  EditCurrentWorkoutTimeView.swift
//  liteweight
//
//  Workout Duration: the running clock, a start-time ruler with the logged sets on it, and
//  one Save (build 145). The old sheet was a stock list whose Done quietly threw away edits
//  that only Apply saved.
//

import SwiftUI
import WorkoutDataKit

struct EditCurrentWorkoutTimeView: View {
    @ObservedObject private var workout: Workout

    private let onCancel: () -> Void
    private let onApply: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var draftStart: Date
    @State private var draftEnd: Date
    @State private var tracksAutomatically: Bool
    /// The ruler's left edge. Only a tap (a chip or an exact time) moves it, never a drag,
    /// so the marks never slide under a finger.
    @State private var rulerStart: Date
    @State private var pickingStart = false
    @State private var pickingEnd = false
    /// One tick per minute while scrubbing, never faster than the Taptic Engine stays crisp.
    @State private var stepFeedback = 0
    @State private var lastStepFeedback = Date.distantPast
    /// Nil until the sheet measures itself; until then it opens at the height it had last
    /// time at this text size.
    @State private var contentHeight: CGFloat?
    @MainActor private static var measuredHeights: [DynamicTypeSize: CGFloat] = [:]

    /// The ruler's right edge: now, as of opening, so the ruler holds still while you drag.
    private let openedAt: Date
    /// When each logged set was ticked off, oldest first.
    private let setTimes: [Date]

    init(workout: Workout, onCancel: @escaping () -> Void, onApply: @escaping () -> Void) {
        self.workout = workout
        self.onCancel = onCancel
        self.onApply = onApply

        let now = Date()
        let start = min(workout.safeStart, now)
        let end = min(max(workout.safeEnd, start), now)
        let exercises = workout.workoutExercises?.array as? [WorkoutExercise] ?? []
        let times = exercises
            .flatMap { $0.workoutSets?.array as? [WorkoutSet] ?? [] }
            .filter(\.isCompleted)
            .compactMap(\.completedAt)
            .filter { $0 <= now }
            .sorted()

        openedAt = now
        setTimes = times
        _draftStart = State(initialValue: start)
        _draftEnd = State(initialValue: end)
        _tracksAutomatically = State(initialValue: workout.end == nil)
        _rulerStart = State(initialValue: WorkoutStartRulerScale.lowerBound(start: start, firstSet: times.first, upper: now))
    }

    private var scale: WorkoutStartRulerScale { .init(lower: rulerStart, upper: openedAt) }

    /// A start may not pass the end, or now.
    private var latestStart: Date {
        tracksAutomatically ? Date() : min(max(draftEnd, draftStart), Date())
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                clock
                startCard
                runningCard
                Button("Pick an Exact Date and Time") { pickingStart = true }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LiteweightTheme.accent)
                    .frame(minHeight: LiteweightTheme.controlHeight)
                saveButton
            }
            .padding(.horizontal, LiteweightTheme.horizontalPadding)
            .padding(.top, 18) // Clears the drag indicator.
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { height in
                if contentHeight != height { contentHeight = height }
                Self.measuredHeights[dynamicTypeSize] = height
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(
            dynamicTypeSize.isAccessibilitySize
                // 560 pt is its height at the default text size with sets logged.
                ? [.large] : [.height(contentHeight ?? Self.measuredHeights[dynamicTypeSize] ?? 560)]
        )
        .presentationDragIndicator(.visible)
        .presentationBackground(LiteweightTheme.background)
        .presentationContentInteraction(.scrolls)
        .sensoryFeedback(.selection, trigger: stepFeedback) { _, _ in SettingsStore.shared.workoutHaptics }
        .sensoryFeedback(.selection, trigger: tracksAutomatically)
        .onChange(of: draftStart) { _, newStart in
            if !tracksAutomatically, draftEnd < newStart { draftEnd = newStart }
        }
        .onChange(of: tracksAutomatically) { _, automatic in
            guard !automatic else { return }
            // Stopping the clock usually means you finished a while ago: end at the last set.
            let now = Date()
            if let last = setTimes.last, last > draftStart {
                draftEnd = min(last, now)
            } else {
                draftEnd = max(now, draftStart)
            }
        }
        .sheet(isPresented: $pickingStart) {
            LiteweightDateTimePickerSheet(
                title: "Workout started",
                subtitle: "Sets and elapsed time count from the start.",
                initialDate: draftStart,
                range: Date.distantPast...latestStart
            ) { date in
                setStart(date)
            }
        }
        .sheet(isPresented: $pickingEnd) {
            LiteweightDateTimePickerSheet(
                title: "Workout ended",
                subtitle: "The clock stops here.",
                initialDate: draftEnd,
                range: draftStart...Date()
            ) { date in
                draftEnd = max(date, draftStart)
            }
        }
    }

    // MARK: - Pieces

    private var header: some View {
        let cancel = Button("Cancel", action: onCancel)
            .font(.body.weight(.medium))
            .liteweightGlassButtonStyle()
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        let title = Text("Workout Duration")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
        // The title sits centred beside Cancel while it fits there, and under it at large sizes.
        return ViewThatFits(in: .horizontal) {
            ZStack {
                title.lineLimit(1).fixedSize().padding(.horizontal, 100)
                HStack {
                    cancel
                    Spacer(minLength: 0)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                cancel
                title.fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: LiteweightTheme.controlHeight)
    }

    @ViewBuilder
    private var clock: some View {
        // Only a running clock ticks (build 132's rule: nothing redraws unless it's counting).
        if tracksAutomatically {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                clockFace(end: context.date)
            }
        } else {
            clockFace(end: max(draftEnd, draftStart))
        }
    }

    private func clockFace(end: Date) -> some View {
        let duration = Self.durationTitle(end.timeIntervalSince(draftStart))
        return VStack(spacing: 4) {
            Text(duration)
                .font(.liteweightMetric(.largeTitle))
                .foregroundStyle(LiteweightTheme.metricTime)
                .contentTransition(.identity)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(LiteweightTheme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Duration")
        .accessibilityValue("\(Self.spokenDuration(end.timeIntervalSince(draftStart))), \(caption)")
    }

    private var caption: String {
        let start = timeTitle(draftStart)
        if tracksAutomatically { return "Started \(start), still running" }
        return "\(start) to \(timeTitle(max(draftEnd, draftStart)))"
    }

    private var startCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Started")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(LiteweightTheme.secondaryText)
                Spacer(minLength: 8)
                Text(timeTitle(draftStart))
                    .font(.liteweightMetric(.title3))
                    .foregroundStyle(LiteweightTheme.metricTime)
                    .contentTransition(reduceMotion ? .opacity : .numericText())
                    .multilineTextAlignment(.trailing)
            }

            if scale.showsRuler {
                WorkoutStartRuler(
                    start: draftStart,
                    scale: scale,
                    fillEnd: tracksAutomatically ? openedAt : max(draftEnd, draftStart),
                    setTimes: setTimes,
                    showsNow: tracksAutomatically
                ) { date in
                    let clamped = min(max(date, rulerStart), latestStart)
                    guard clamped != draftStart else { return }
                    draftStart = clamped
                    let now = Date()
                    if now.timeIntervalSince(lastStepFeedback) >= 0.06 {
                        lastStepFeedback = now
                        stepFeedback += 1
                    }
                }
            }

            chips

            Text(setTimes.isEmpty || !scale.showsRuler
                 ? "Sets and elapsed time count from the start."
                 : "Drag to move the start. The orange dots are the sets you've logged.")
                .font(.footnote)
                .foregroundStyle(LiteweightTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(LiteweightTheme.surface, in: RoundedRectangle(cornerRadius: LiteweightTheme.heroCornerRadius, style: .continuous))
    }

    private struct Chip: Identifiable {
        let title: String
        let spoken: String
        let isOn: Bool
        let date: Date
        var id: String { title }
    }

    private var chips: some View {
        var items: [Chip] = []
        if let first = setTimes.first {
            items.append(Chip(title: "First set", spoken: "Start at your first set",
                              isOn: Self.sameMinute(draftStart, first), date: first))
        }
        items.append(Chip(title: "−5 min", spoken: "5 minutes earlier", isOn: false,
                          date: draftStart.addingTimeInterval(-5 * 60)))
        items.append(Chip(title: "−10 min", spoken: "10 minutes earlier", isOn: false,
                          date: draftStart.addingTimeInterval(-10 * 60)))
        if tracksAutomatically {
            items.append(Chip(title: "Now", spoken: "Start now", isOn: Self.sameMinute(draftStart, Date()), date: Date()))
        }
        // One row while it fits, then two by two.
        let half = (items.count + 1) / 2
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chipButtons(items) }
            VStack(spacing: 6) {
                HStack(spacing: 6) { chipButtons(Array(items.prefix(half))) }
                HStack(spacing: 6) { chipButtons(Array(items.dropFirst(half))) }
            }
        }
    }

    private func chipButtons(_ items: [Chip]) -> some View {
        ForEach(items) { item in
            Button {
                setStart(item.date)
            } label: {
                Text(item.title)
                    .font(.liteweightMetric(.footnote, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(item.isOn ? LiteweightTheme.topBar : LiteweightTheme.primaryText)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(item.isOn ? LiteweightTheme.metricTime : LiteweightTheme.tertiaryFill, in: Capsule())
                    .frame(minHeight: LiteweightTheme.controlHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.spoken)
            .accessibilityAddTraits(item.isOn ? .isSelected : [])
        }
    }

    private var runningCard: some View {
        VStack(spacing: 0) {
            SettingsToggle("Keep running", systemImage: "stopwatch", tint: LiteweightTheme.metricTime,
                           isOn: $tracksAutomatically)
                .toggleStyle(.switch)
                .tint(LiteweightTheme.accent)
                .frame(minHeight: 52)

            if !tracksAutomatically {
                Divider()
                Button { pickingEnd = true } label: {
                    HStack(spacing: 12) {
                        SettingsRowLabel("Ended", systemImage: "flag.checkered", tint: LiteweightTheme.metricTime)
                        Text(timeTitle(max(draftEnd, draftStart)))
                            .font(.liteweightMetric(.callout, weight: .semibold))
                            .foregroundStyle(LiteweightTheme.primaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(LiteweightTheme.tertiaryFill, in: Capsule())
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ended")
                .accessibilityValue(timeTitle(max(draftEnd, draftStart)))
                .accessibilityHint("Changes when the workout ended")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .background(LiteweightTheme.surface, in: RoundedRectangle(cornerRadius: LiteweightTheme.heroCornerRadius, style: .continuous))
        .animation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion), value: tracksAutomatically)
    }

    private var saveButton: some View {
        Button(action: apply) {
            Text("Save")
                .font(.headline)
                .foregroundStyle(LiteweightTheme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(LiteweightTheme.accent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    // MARK: - Actions

    private func setStart(_ date: Date) {
        let clamped = min(date, latestStart)
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
            draftStart = clamped
            // A start before the ruler opens it further; one inside leaves it where it is.
            if clamped < rulerStart {
                rulerStart = WorkoutStartRulerScale.lowerBound(start: clamped, firstSet: nil, upper: openedAt)
            }
        }
    }

    private func apply() {
        workout.start = draftStart
        workout.end = tracksAutomatically ? nil : max(draftEnd, draftStart)
        onApply()
    }

    // MARK: - Formatting

    private func timeTitle(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDate(date, inSameDayAs: openedAt) { return time }
        return "\(date.formatted(.dateTime.month(.abbreviated).day())), \(time)"
    }

    private static func sameMinute(_ lhs: Date, _ rhs: Date) -> Bool {
        Calendar.current.compare(lhs, to: rhs, toGranularity: .minute) == .orderedSame
    }

    private static let durationFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .positional
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.zeroFormattingBehavior = .dropLeading
        return formatter
    }()

    private static let spokenFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.hour, .minute]
        return formatter
    }()

    /// The logger pill's format: "0:42", "38:12", "1:11:02".
    static func durationTitle(_ interval: TimeInterval) -> String {
        let duration = max(0, interval)
        if duration < 60 { return String(format: "0:%02d", Int(duration)) }
        return durationFormatter.string(from: duration) ?? "0:00"
    }

    private static func spokenDuration(_ interval: TimeInterval) -> String {
        spokenFormatter.string(from: max(60, interval)) ?? ""
    }
}

// MARK: - Ruler

/// Whole minutes from `lower` to `upper` on the Workout Duration ruler.
struct WorkoutStartRulerScale {
    let lower: Date
    let upper: Date
    var calendar: Calendar = .current

    /// Past four hours the marks get too fine to drag; the chips and exact picker take over.
    static let maximumSpan: TimeInterval = 4 * 60 * 60

    /// Ten minutes before the earlier of the start and the first set, on a 5-minute mark,
    /// showing at least the last 30 minutes.
    static func lowerBound(start: Date, firstSet: Date?, upper: Date, calendar: Calendar = .current) -> Date {
        let earliest = min(start, firstSet ?? start, upper).addingTimeInterval(-10 * 60)
        return floorToFiveMinutes(min(earliest, upper.addingTimeInterval(-30 * 60)), calendar: calendar)
    }

    static func floorToFiveMinutes(_ date: Date, calendar: Calendar = .current) -> Date {
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        parts.minute = (parts.minute ?? 0) / 5 * 5
        return calendar.date(from: parts) ?? date
    }

    var span: TimeInterval { max(upper.timeIntervalSince(lower), 0) }
    var showsRuler: Bool { span > 0 && span <= Self.maximumSpan }
    /// One-minute ticks up to 90 minutes, five-minute ticks beyond.
    var tickMinutes: Int { span <= 90 * 60 ? 1 : 5 }
    /// Tall ticks on every 5-minute mark, or every half hour on a long ruler.
    var majorMinutes: Int { tickMinutes == 1 ? 5 : 30 }

    func position(of date: Date, width: CGFloat) -> CGFloat {
        guard span > 0 else { return 0 }
        let fraction = min(max(date.timeIntervalSince(lower) / span, 0), 1)
        return width * fraction
    }

    /// The whole minute nearest `x`, never past `upper`.
    func date(at x: CGFloat, width: CGFloat) -> Date {
        let fraction = min(max(Double(x / max(width, 1)), 0), 1)
        let minutes = min((fraction * span / 60).rounded(), (span / 60).rounded(.down))
        return lower.addingTimeInterval(minutes * 60)
    }

    func ticks() -> [(date: Date, isMajor: Bool)] {
        guard showsRuler else { return [] }
        var result: [(date: Date, isMajor: Bool)] = []
        var date = lower
        while date <= upper {
            let minute = calendar.component(.minute, from: date)
            result.append((date: date, isMajor: minute % majorMinutes == 0))
            date = date.addingTimeInterval(TimeInterval(tickMinutes * 60))
        }
        return result
    }

    /// At most five labels on round times, none in the last fifth, which belongs to "Now"
    /// (at the larger text sizes a label any closer ran into it).
    func labels() -> [Date] {
        guard showsRuler else { return [] }
        let interval = [5, 10, 15, 20, 30, 60].first { span / 60 / Double($0) <= 4.5 } ?? 60
        let cutoff = upper.addingTimeInterval(-span / 5)
        var result: [Date] = []
        var date = lower
        while date < cutoff {
            let minute = calendar.component(.minute, from: date)
            if minute % interval == 0 && (interval < 60 || minute == 0) { result.append(date) }
            date = date.addingTimeInterval(5 * 60)
        }
        return result
    }
}

/// Ticks from `scale.lower` to now, filled while the workout runs; orange dots for the logged
/// sets; a marker at the start that follows a drag. Built like the rest timer's ruler.
private struct WorkoutStartRuler: View {
    let start: Date
    let scale: WorkoutStartRulerScale
    let fillEnd: Date
    let setTimes: [Date]
    let showsNow: Bool
    let onScrub: (Date) -> Void

    @State private var width: CGFloat = 1

    private static let labelFormat = Date.FormatStyle()
        .hour(.defaultDigits(amPM: .omitted))
        .minute(.twoDigits)

    var body: some View {
        let ticks = scale.ticks()
        let labels = scale.labels()
        let fillStart = start
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    for tick in ticks {
                        let x = scale.position(of: tick.date, width: size.width)
                        let height: CGFloat = tick.isMajor ? 24 : 12
                        let inside = tick.date >= fillStart && tick.date <= fillEnd
                        let rect = CGRect(x: x - 1, y: 30 - height, width: 2, height: height)
                        context.fill(Path(roundedRect: rect, cornerRadius: 1),
                                     with: .color(inside ? LiteweightTheme.metricTime : LiteweightTheme.tertiaryFill))
                    }
                    for time in setTimes where time >= scale.lower && time <= scale.upper {
                        let x = scale.position(of: time, width: size.width)
                        context.fill(Path(ellipseIn: CGRect(x: x - 3, y: 35, width: 6, height: 6)),
                                     with: .color(LiteweightTheme.metricSets))
                    }
                }

                Capsule()
                    .fill(LiteweightTheme.metricTime)
                    .frame(width: 4, height: 34)
                    .overlay(Capsule().stroke(LiteweightTheme.surface, lineWidth: 2))
                    .position(x: scale.position(of: start, width: width), y: 15)

                ForEach(labels, id: \.self) { label in
                    Text(label.formatted(Self.labelFormat))
                        .font(.liteweightMetric(.caption2, weight: .semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(LiteweightTheme.secondaryText)
                        .fixedSize()
                        .position(x: max(scale.position(of: label, width: width), 14), y: 54)
                }
                if showsNow {
                    Text("Now")
                        .font(.caption2.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(LiteweightTheme.secondaryText)
                        .fixedSize()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .position(x: width / 2, y: 54)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onAppear { self.width = width }
            .onChange(of: width) { _, newWidth in self.width = newWidth }
        }
        .frame(height: 64)
        .liteweightHorizontalScrub { location in
            onScrub(scale.date(at: location.x, width: width))
        } onEnded: { }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Start time")
        .accessibilityValue(start.formatted(date: .omitted, time: .shortened))
        .accessibilityHint("Swipe up or down to move the start by a minute")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onScrub(start.addingTimeInterval(60))
            case .decrement: onScrub(start.addingTimeInterval(-60))
            default: return
            }
        }
    }
}

#if DEBUG
struct EditCurrentWorkoutTimeView_Previews: PreviewProvider {
    static var previews: some View {
        Text("Logger")
            .sheet(isPresented: .constant(true)) {
                EditCurrentWorkoutTimeView(workout: MockWorkoutData.metricRandom.currentWorkout, onCancel: {}, onApply: {})
            }
    }
}
#endif
