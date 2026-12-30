//
//  CurrentWorkoutView.swift
//  liteweight
//
//  liteweight's native inline workout logger for focused, one-handed set entry.
//

import SwiftUI
import StoreKit
import AVKit
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import CoreData
import MuscleMap
import WorkoutDataKit
import TipKit

private struct PersonalRecordBanner: Identifiable, Equatable {
    let id = UUID()
    let exerciseTitle: String
    let detail: String
}

#if DEBUG
@MainActor
private enum LoggerAssistDemoState {
    static var preparedWorkouts = Set<NSManagedObjectID>()
}

@MainActor
private enum LoggerAnimationTourState {
    static var startedWorkouts = Set<NSManagedObjectID>()
}

private let loggerAnimationTourCommand = Notification.Name("liteweightTourCommand")

@MainActor
private final class LoggerAnimationTourReply {
    var action: (@MainActor () -> Void)?
    var skipReason = "target row is unavailable"
}
#endif

/// Sensor ticks invalidate only this row, not the sets, charts or muscle paths. A new reading replaces the old one
/// without rolling its digits, because it can arrive while the list or a sheet is moving.
private struct WorkoutWatchMetricsView: View {
    @ObservedObject var store: WatchWorkoutMetricsStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let workoutID: UUID?
    /// Heart rate and energy fly between this row and the collapsed pill like the summary numbers.
    var morphNamespace: Namespace.ID?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let metrics = store.latest.flatMap { $0.workoutID == workoutID ? $0 : nil }
            let heartRate = metrics?.currentHeartRate(at: context.date)
            let energy = metrics?.currentActiveEnergy(at: context.date)
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        reading(heartRate, unit: "bpm", symbol: "heart.fill", tint: LiteweightTheme.metricHeartRate,
                                name: "Heart rate", spokenUnit: "beats per minute")
                        reading(energy, unit: "active kcal", symbol: "flame.fill", tint: LiteweightTheme.metricEnergy,
                                name: "Estimated active energy", spokenUnit: "active kilocalories")
                    }
                } else {
                    HStack(spacing: 12) {
                        reading(heartRate, unit: "bpm", symbol: "heart.fill", tint: LiteweightTheme.metricHeartRate,
                                name: "Heart rate", spokenUnit: "beats per minute")
                            .summaryMorph(morphID("heartRate", when: heartRate), in: morphNamespace)
                        reading(energy, unit: "active kcal", symbol: "flame.fill", tint: LiteweightTheme.metricEnergy,
                                name: "Estimated active energy", spokenUnit: "active kilocalories")
                            .summaryMorph(morphID("energy", when: energy), in: morphNamespace)
                    }
                }
            }
        }
    }

    /// The pill shows a vital only when it has a reading, so only then is there a partner to fly to.
    private func morphID(_ id: String, when value: Double?) -> String? {
        morphNamespace != nil && value != nil ? id : nil
    }

    private func reading(_ value: Double?, unit: String, symbol: String, tint: Color,
                         name: String, spokenUnit: String) -> some View {
        let number = value?.formatted(.number.precision(.fractionLength(0))) ?? "—"
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(number)
                .font(.liteweightMetric(.subheadline, weight: .semibold))
                .foregroundStyle(value == nil ? LiteweightTheme.secondaryText : tint)
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: value == nil)
            Text(unit)
                .font(.caption.weight(.semibold))
                .foregroundStyle(LiteweightTheme.secondaryText)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value == nil ? "Waiting for a current Watch reading" : "\(number) \(spokenUnit)")
    }
}

// MARK: - Session summary, shared with a finished workout

/// One number in the session summary. The live logger and a finished workout
/// both use it, so Duration, Volume and Sets read the same before and after.
struct WorkoutSummaryMetric: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let label: String
    let value: String
    let tint: Color
    var unit: String? = nil
    var systemImage: String? = nil
    /// The running clock. A clock that springs every second keeps the screen redrawing.
    var ticks = false
    /// Lets the digits roll up or down with the change.
    var numericValue: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(label)
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 8, weight: .semibold))
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            LiteweightMetricValue(value: value, unit: unit, tint: tint, animatesChanges: !ticks)
                .contentTransition(ticks ? .identity : reduceMotion ? .opacity : numericValue.map { ContentTransition.numericText(value: $0) } ?? .numericText())
                .animation(ticks ? nil : LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: value)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The summary at accessibility text sizes: label leading, number trailing.
struct WorkoutSummaryAccessibleRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 24
    let label: String
    let value: String
    let tint: Color

    var body: some View {
        // A long volume moves under its label at the largest sizes instead of being cut off.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                labelText
                Spacer(minLength: 0)
                valueText
            }
            VStack(alignment: .leading, spacing: 0) {
                labelText
                valueText
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .frame(minHeight: max(rowHeight, LiteweightTheme.controlHeight))
        .accessibilityElement(children: .combine)
    }

    private var labelText: some View {
        Text(label).foregroundStyle(LiteweightTheme.secondaryText)
    }

    private var valueText: some View {
        Text(value).font(.liteweightMetric(.subheadline)).foregroundStyle(tint)
            .contentTransition(reduceMotion ? .opacity : .numericText())
    }
}

/// Front and back figures with the muscles of completed sets in accent (§3.4).
struct WorkoutSummaryMuscleFigure: View {
    let muscles: (primary: [Muscle], secondary: [Muscle])
    var height: CGFloat = 54

    static func muscles(in workoutExercises: [WorkoutExercise],
                        catalog: [Exercise]) -> (primary: [Muscle], secondary: [Muscle]) {
        var primary: [Muscle] = []
        var secondary: [Muscle] = []
        for workoutExercise in workoutExercises {
            let sets = workoutExercise.sets
            guard sets.contains(where: \.isCompleted),
                  let exercise = workoutExercise.exercise(in: catalog) else { continue }
            for muscle in exercise.primaryMuscle.compactMap(liteweightMapMuscle) where !primary.contains(muscle) {
                primary.append(muscle)
            }
            for muscle in exercise.secondaryMuscle.compactMap(liteweightMapMuscle)
                where !primary.contains(muscle) && !secondary.contains(muscle) {
                secondary.append(muscle)
            }
        }
        return (primary, secondary)
    }

    var body: some View {
        HStack(spacing: 2) {
            figure(side: .front)
            figure(side: .back)
        }
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityRepresentation {
            Text(muscles.primary.isEmpty && muscles.secondary.isEmpty
                 ? "No muscles logged yet"
                 : "Muscles trained in completed sets")
                .accessibilityAddTraits(.isImage)
        }
    }

    private func figure(side: BodySide) -> some View {
        let style = BodyViewStyle(
            defaultFillColor: Color(.tertiaryLabel).opacity(0.35),
            strokeColor: Color(.separator),
            strokeWidth: 0.5,
            selectionColor: LiteweightTheme.accent,
            selectionStrokeColor: LiteweightTheme.accent,
            selectionStrokeWidth: 1,
            headColor: Color(.tertiaryLabel).opacity(0.45),
            hairColor: Color(.quaternaryLabel)
        )
        return BodyView(gender: .male, side: side, style: style)
            .decorative()
            .highlight(muscles.secondary, color: LiteweightTheme.accent, opacity: 0.42)
            .highlight(muscles.primary, color: LiteweightTheme.accent)
    }
}

/// Stable callbacks into the current logger, refreshed every body evaluation without publishing.
/// The callbacks capture the logger, so `reset()` drops them when it disappears to break that cycle.
@MainActor
@dynamicMemberLookup
fileprivate final class LoggerActions {
    struct Handlers {
        var workoutTitle: Binding<String> = .constant("")
        var workoutComment: Binding<String> = .constant("")
        var arrangeExercises: (WorkoutExercise) -> Void = { _ in }
        var showExercise: (Exercise) -> Void = { _ in }
        var editNote: (WorkoutExercise, Bool, Bool) -> Void = { _, _, _ in }
        var replaceExercise: (WorkoutExercise) -> Void = { _ in }
        var configureSuperset: (WorkoutExercise) -> Void = { _ in }
        var removeExercise: (WorkoutExercise) -> Void = { _ in }
        var addSet: (WorkoutExercise) -> Void = { _ in }
        var addWarmups: (WorkoutSet, Bool) -> Void = { _, _ in }
        var openPlates: (WorkoutSet, PlateLoadout.Mode?) -> Void = { _, _ in }
        var openWarmups: (WorkoutSet) -> Void = { _ in }
        var toggleCompleted: (WorkoutSet, WorkoutExercise) -> Void = { _, _ in }
        var deleteSet: (WorkoutSet, WorkoutExercise) -> Bool = { _, _ in false }
        var changed: () -> Bool = { false }
        var editorSheetChanged: (Bool) -> Void = { _ in }
        var completionFlow: (WorkoutSet) -> Void = { _ in }
        var valueEdited: (WorkoutSet, SetTrackingType.Column) -> Void = { _, _ in }
        var rpeChanged: () -> Bool = { false }
        var rpeDismissed: (WorkoutSet) -> Void = { _ in }
        var setTrackingType: (SetTrackingType, WorkoutExercise) -> Void = { _, _ in }
        var setRest: (TimeInterval?, WorkoutExercise) -> Void = { _, _ in }
        var useDefaultRest: (WorkoutExercise) -> Void = { _ in }
        var showRest: (WorkoutExercise) -> Void = { _ in }
        var toggleRestRuler: (WorkoutExercise) -> Void = { _ in }
        var setComment: (String, WorkoutExercise) -> Void = { _, _ in }
        var getOpenSwipeID: () -> NSManagedObjectID? = { nil }
        var setOpenSwipeID: (NSManagedObjectID?) -> Void = { _ in }
        var restRemainingTime: () -> TimeInterval? = { nil }
        var suggestion: (WorkoutSet, WorkoutExercise, [WorkoutSet], SetTrackingType) -> LoggerAssist.Suggestion? = { _, _, _, _ in nil }
        var restContent: () -> AnyView = { AnyView(EmptyView()) }
        var toggleFold: (WorkoutExercise) -> Void = { _ in }
    }

    private var handlers = Handlers()
    let arrangement = LoggerArrangement()

    subscript<Value>(dynamicMember keyPath: WritableKeyPath<Handlers, Value>) -> Value {
        get { handlers[keyPath: keyPath] }
        set { handlers[keyPath: keyPath] = newValue }
    }

    func reset() {
        arrangement.reset()
        arrangement.host = .init()
        handlers = Handlers()
    }

    var titleBinding: Binding<String> {
        Binding(get: { self.workoutTitle.wrappedValue }, set: { self.workoutTitle.wrappedValue = $0 })
    }

    var commentBinding: Binding<String> {
        Binding(get: { self.workoutComment.wrappedValue }, set: { self.workoutComment.wrappedValue = $0 })
    }
}

private struct LoggerSetSnapshot: Equatable {
    let set: WorkoutSet
    let values: SetValuePrefill.Values
    let tag: WorkoutSetTag?
    let isCompleted: Bool
    let minTarget: Int?
    let maxTarget: Int?
    let fields: Set<SetTrackingType.Column>
    let targets: SetValuePrefill.Values

    init(_ set: WorkoutSet, fields: Set<SetTrackingType.Column> = [], targets: SetValuePrefill.Values = .init()) {
        self.set = set
        values = .init(weight: set.weight?.doubleValue, repetitions: set.repetitions?.intValue,
                       duration: set.durationValue, distance: set.distanceValue)
        tag = set.tagValue
        isCompleted = set.isCompleted
        minTarget = set.minTargetRepetitionsValue.map(Int.init)
        maxTarget = set.maxTargetRepetitionsValue.map(Int.init)
        self.fields = fields
        self.targets = targets
    }

    var prefillInput: SetValuePrefill.SetInput {
        .init(values: values, userEnteredFields: fields, targets: targets,
              isCompleted: isCompleted, isWarmup: tag == .warmUp)
    }
}

private struct LoggerExerciseInput: Equatable {
    let exerciseID: UUID?
    let exercise: Exercise?
    let sets: [LoggerSetSnapshot]
    let history: [LoggerSetSnapshot]
    let prefillHistory: [LoggerSetSnapshot]
    let trackingOverride: SetTrackingType?
    let exerciseNote: String?
    let planNote: String?
    let workoutNote: String?
    let canEditPlanNote: Bool
    let restDuration: TimeInterval
    let hasCustomRest: Bool
    let weightUnit: WeightUnit
    let logRPE: Bool
    let showPlateCalculator: Bool
    let showWarmUpCalculator: Bool
    let showsRecords: Bool
}

/// How one exercise card draws: only the exercise holding the open set (and its superset
/// partners) stays open; finished and upcoming exercises fold to a summary until tapped (build 140).
/// The rest strip's last live values. Skip or Stop clears the timer before the strip has
/// finished leaving, and it read "00:00 · Rest of 00:00" on its way out (fixed in build 141).
/// A reference, so remembering never triggers a redraw.
private final class LoggerRestStripMemory {
    var remaining: TimeInterval = 0
    var duration: TimeInterval = 0
    /// When a running rest was due to end; a rest that ran out still leaves on "0:00".
    var end: Date?
}

/// Cuts the list off at the header, and lets it run on to the bottom edge of the screen.
private struct LoggerListClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 200))
    }
}

private struct LoggerCardFold: Equatable {
    var isFolded = false
    /// An exercise the person opened by hand shows a fold button in its header.
    var isOpenedByHand = false
    var isCurrent = false
    var isUpNext = false
}

/// Changes when the rest is started, stopped, paused or adjusted, but not as it counts down. The countdowns roll
/// their digits on these changes only: rolling every second redrew the logger almost without a break, which made
/// a sheet stutter as it was dragged.
private struct RestPillTimerSnapshot: Equatable {
    let end: Date?
    let duration: TimeInterval?
    let isPaused: Bool
    var pausedRemaining: TimeInterval? = nil
}

private struct LoggerRestPresentation: Equatable {
    let timer: RestPillTimerSnapshot
    let setID: NSManagedObjectID?
    let showsRuler: Bool
    let ringPulses: Bool
    let highlighted: Bool
    let highlightRequest: Int
    let tipGeneration: Int
}

/// The captured value lets a model binding refresh without rebuilding its field
/// when an unrelated sheet or logger state changes.
private struct LoggerTextField: View, Equatable {
    let placeholder: String
    @Binding var text: String
    let axis: Axis
    /// Between other buttons only the text itself starts editing, not the empty space after it.
    let fitsText: Bool
    private let value: String

    init(_ placeholder: String, text: Binding<String>, axis: Axis = .horizontal, fitsText: Bool = false) {
        self.placeholder = placeholder
        _text = text
        self.axis = axis
        self.fitsText = fitsText
        value = text.wrappedValue
    }

    @State private var isEditing = false
    @FocusState private var isFocused: Bool
    /// A multi-line field sits 2 pt taller than its text; idle text keeps that height so nothing moves on tap.
    @ScaledMetric(relativeTo: .subheadline) private var verticalFieldExtra: CGFloat = 2

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.placeholder == rhs.placeholder && lhs.value == rhs.value && lhs.axis == rhs.axis && lhs.fitsText == rhs.fitsText
    }

    /// An idle field draws as text: one live text field per exercise was re-measured and updated
    /// on nearly every logger layout, stalling sheets and the header. A tap swaps in the real
    /// field with the keyboard up, and it goes back to text when it loses focus (build 134).
    var body: some View {
        if isEditing {
            TextField(placeholder, text: $text, axis: axis)
                .focused($isFocused)
                .onAppear { DispatchQueue.main.async { isFocused = true } }
                .onChange(of: isFocused) { _, focused in
                    if !focused { isEditing = false }
                }
        } else {
            Text(value.isEmpty ? placeholder : value)
                .foregroundStyle(value.isEmpty ? AnyShapeStyle(Color(uiColor: .placeholderText)) : AnyShapeStyle(.foreground))
                .padding(.bottom, axis == .vertical ? verticalFieldExtra : 0)
                .frame(maxWidth: fitsText ? nil : .infinity, minHeight: fitsText ? LiteweightTheme.controlHeight : nil,
                       alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { isEditing = true }
                .accessibilityValue(value)
                .accessibilityHint("Double tap to edit")
                .accessibilityAddTraits(.isButton)
        }
    }
}

struct CurrentWorkoutView: View {
    @Environment(\.managedObjectContext) private var managedObjectContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var workoutSummaryState: WorkoutSummaryState
    @EnvironmentObject private var restTimerStore: RestTimerStore
    @EnvironmentObject private var exerciseStore: ExerciseStore
    @EnvironmentObject private var settingsStore: SettingsStore
    @StoredSetting(LiteweightTips.generationKey) private var tipGeneration = 0

    @ObservedObject var workout: Workout
    @ObservedObject private var trackingPreferencesCache = SetTrackingPreferences.cache
    @ObservedObject private var exerciseNotesCache = ExerciseNotes.cache
    @ObservedObject private var watchConnection = WatchConnectionManager.shared
    let onMinimize: () -> Void

    @State private var activeSheet: SheetType?
    @State private var noteEditor: NoteEditor?

    private struct NoteEditor: Identifiable {
        let exercise: WorkoutExercise
        let isRoutine: Bool
        var showsAllNotes = false
        var id: String { "\(exercise.objectID.uriRepresentation())-\(isRoutine)-\(showsAllNotes)" }
    }
    @State private var showingExerciseSelector = false
    @State private var showingFinishEditor = false
    /// Deleting the last letter while typing mustn't take the field away.
    @State private var keepsTitleField = false
    @State private var keepsNotesField = false
    @State private var showingDiscardConfirmation = false
    @State private var showingFinishDiscardConfirmation = false
    @State private var finishTitle = ""
    /// What the finish screen filled in by itself. Anything different was entered by hand, and stays after going
    /// back to log one more set.
    @State private var finishDefaults: (workoutID: NSManagedObjectID, named: String?, title: String, start: Date, effort: Double)?
    @State private var sessionEffort = 0.0
    @State private var finishRecap = FinishWorkoutRecap()
    @State private var finishMediaItem: PhotosPickerItem?
    @State private var finishMediaURL: URL?
    @State private var finishMediaKind = FinishWorkoutMediaKind.image
    @State private var isLoadingFinishMedia = false
    @State private var finishMediaError: String?
    @State private var finishStartDate = Date()
    @State private var showingFinishStartDateEditor = false
    @State private var finishDuration: TimeInterval = 0
    @State private var updateLinkedRoutine = false
    @State private var syncWithHealth = true
    @State private var showingVisibilityInfo = false
    /// Height of the collapsed glass summary pill plus its top padding and a gap.
    @ScaledMetric(relativeTo: .caption) private var summaryLineHeight: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var accessibleSummaryRowHeight: CGFloat = 24
    @ScaledMetric(relativeTo: .subheadline) private var accessibleSyncBannerHeight: CGFloat = 56
    @State private var collapsedSummaryMeasuredHeight: CGFloat = 46
    /// The summary morphs between the big header and the floating pill.
    @Namespace private var summaryMorph
    /// Scrolled away from the top: the summary shows as the pill (iOS 18+).
    @State private var isScrolledPastSummary = false
    /// The big summary was asked for while scrolled; it stays until the logger is back at the top.
    @State private var keepsSummaryExpanded = false
    private var collapsedSummaryClearance: CGFloat {
        max(collapsedSummaryMeasuredHeight, usesAccessibilityHeaderLayout ? summaryLineHeight * 3 + 20 : 46) + 16
    }
    @State private var isFinishingWorkout = false
    @State private var persistenceError: String?
    @State private var restTimerEditorExercise: WorkoutExercise?
    @State private var exercisePendingRemoval: WorkoutExercise?
    @State private var exercisePendingReplacement: WorkoutExercise?
    @State private var supersetExercise: WorkoutExercise?
    @State private var selectedExerciseDetail: Exercise?
    @State private var personalRecordBanner: PersonalRecordBanner?
    /// A record lands harder than an ordinary logged set (build 121).
    @State private var recordFeedback = 0
    @State private var scrollRequest: LoggerScrollRequest?
    @State private var pendingCompletion: PendingLoggerCompletion?
    @State private var isFocusTransitionActive = false
    @State private var waitsForRPEDismissal = false
    @State private var hasDeferredLoggerChanges = false
    @State private var deferredCompletionEffects: [WorkoutSet] = []
    @ObservedObject private var prefillPreferences = SetTrackingPreferences.cache
    @State private var historySetsByExercise: [NSManagedObjectID: [WorkoutSet]] = [:]
    @State private var prefillHistorySetsByExercise: [NSManagedObjectID: [WorkoutSet]] = [:]
    @State private var routineNoteSourcesByExercise: [NSManagedObjectID: PlanExercise] = [:]
    @State private var loggerHistoryNeedsRefresh = false
    @State private var openSwipeSetID: NSManagedObjectID?
    /// Finished or upcoming exercises the person opened by hand; cleared when the open set
    /// moves to another exercise, so everything that isn't "now" folds again (build 140).
    @State private var openedExerciseIDs: Set<NSManagedObjectID> = []
    @State private var loggerActions = LoggerActions()
    @State private var runningSetTimers: [NSManagedObjectID: Date] = [:]
    @State private var restPillExerciseID: NSManagedObjectID?
    @State private var restPillSetID: NSManagedObjectID?
    @State private var isRestPillVisible = false
    @State private var restRingPulses = false
    @State private var restEndFeedback = 0
    @State private var restReadyPulse = 0
    @State private var restReadySetID: NSManagedObjectID?
    @State private var loggerViewport = CGRect.zero
    @State private var showsSetEditorSheet = false
    @State private var showsRunningRestRuler = false
    @State private var restLengthClampFeedback = 0
    // Local action counters keep Watch and Live Activity updates silent on iPhone.
    @State private var actionFeedback = 0
    @State private var deleteFeedback = 0
    @State private var restStripHighlightRequest = 0
    @State private var restStripHighlighted = false
    @State private var restStripMemory = LoggerRestStripMemory()
    @State private var recentExerciseSuggestions: [RecentExerciseSuggestion] = []
    #if DEBUG
    @State private var inspectionMetricsTimer: Timer?
    /// The tour's control: an empty sheet, so sheet steps can be compared with the system's own cost.
    @State private var showsTourEmptySheet = false
    #endif

    private let loggerHorizontalInset: CGFloat = 10

    private struct PendingLoggerCompletion {
        let id = UUID()
        let set: WorkoutSet
        let focus: WorkoutSetFocus?
        var suggestion: LoggerAssist.Suggestion? = nil
    }

    private struct LoggerScrollRequest: Equatable {
        enum Target: Equatable {
            case object(NSManagedObjectID)
            case restStrip
            #if DEBUG
            case tourTop
            #endif
        }

        let id = UUID()
        let target: Target?
        var completionID: UUID? = nil
        /// While the list is out of sight behind the rows of the reorder mode.
        var isImmediate = false
    }

    private var holdsCompletionLayout: Bool {
        pendingCompletion != nil && !isFocusTransitionActive
    }

    private var defersLoggerEffects: Bool {
        pendingCompletion != nil || waitsForRPEDismissal || isFocusTransitionActive
    }

    private struct RecentExerciseSuggestion: Identifiable {
        let exercise: Exercise
        let date: Date
        let setCount: Int
        let topWeight: Double
        let repetitions: Int
        let duration: TimeInterval?

        var id: UUID { exercise.uuid }
    }

    private struct ExerciseCardGroup: Identifiable {
        var exercises: [WorkoutExercise]
        var id: NSManagedObjectID { exercises[0].objectID }
        var isSuperset: Bool { exercises.count > 1 && exercises[0].supersetUuid != nil }
    }

    init(workout: Workout, onMinimize: @escaping () -> Void = {}) {
        self.workout = workout
        self.onMinimize = onMinimize
    }

    private enum SheetType: Identifiable {
        case workoutTime
        case restTimer
        case workoutOptions
        case plates(WorkoutSet, initialMode: PlateLoadout.Mode? = nil)
        case warmups(WorkoutSet)

        var id: String {
            switch self {
            case .workoutTime: return "workout-time"
            case .restTimer: return "rest-timer"
            case .workoutOptions: return "workout-options"
            case .plates(let set, _): return "plates-\(set.objectID.uriRepresentation().absoluteString)"
            case .warmups(let set): return "warmups-\(set.objectID.uriRepresentation().absoluteString)"
            }
        }
    }

    private var workoutExercises: [WorkoutExercise] {
        workout.exercises
    }

    /// Presentation only: preserve the model's order and superset focus behavior.
    private var exerciseCardGroups: [ExerciseCardGroup] {
        var groups: [ExerciseCardGroup] = []
        for exercise in workoutExercises {
            if let supersetID = exercise.supersetUuid,
               let last = groups.last,
               last.exercises.last?.supersetUuid == supersetID {
                groups[groups.count - 1].exercises.append(exercise)
            } else {
                groups.append(ExerciseCardGroup(exercises: [exercise]))
            }
        }
        return groups
    }

    /// The open set's exercise and its superset partners stay open; the first unfinished
    /// exercise after them is "up next". With no open set, nothing is current (`LoggerFold`).
    private func loggerFoldContext(
        groups: [ExerciseCardGroup], currentExerciseID: NSManagedObjectID?
    ) -> (current: Set<NSManagedObjectID>, upNext: NSManagedObjectID?) {
        let exercises = Dictionary(
            groups.flatMap(\.exercises).map { ($0.objectID, $0) }, uniquingKeysWith: { first, _ in first }
        )
        return LoggerFold.context(
            groups: groups.map { $0.exercises.map(\.objectID) },
            focusedID: currentExerciseID,
            supersetID: { exercises[$0]?.supersetUuid },
            hasIncompleteSet: { id in
                exercises[id].map { workoutSets(for: $0).contains { !$0.isCompleted } } ?? false
            }
        )
    }

    private var exercisePendingRemovalTitle: String {
        exercisePendingRemoval?.exercise(in: exerciseStore.exercises)?.title ?? "this exercise"
    }

    private var usesAccessibilityHeaderLayout: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    private var workoutTopBarHeight: CGFloat {
        usesAccessibilityHeaderLayout ? 64 : 56
    }

    private var watchSyncBannerHeight: CGFloat {
        guard showsWatchSyncBanner else { return 0 }
        return usesAccessibilityHeaderLayout ? accessibleSyncBannerHeight : 56
    }

    private var usesWatchForWorkout: Bool {
        (settingsStore.watchCompanion || workout.wasStartedOnWatch) && watchConnection.isPaired
    }

    /// Live heart rate and energy while the Watch is in reach.
    #if DEBUG
    /// DEBUG `-liteweightSeedWatchVitals` shows made-up Watch heart rate and energy, for screenshots.
    private static let seedsWatchVitals = ProcessInfo.processInfo.arguments.contains("-liteweightSeedWatchVitals")
    #endif

    private var showsWatchMetrics: Bool {
        #if DEBUG
        if Self.seedsWatchVitals { return true }
        #endif
        return usesWatchForWorkout && watchConnection.isWatchAppInstalled && watchConnection.isReachable
    }

    /// Only after 30 s of queued changes for a Watch that's in this workout.
    private var showsWatchSyncWarning: Bool {
        usesWatchForWorkout && watchConnection.hasStalledWatchChanges(for: workout)
    }

    /// The line above the summary holds live readings or the out-of-sync
    /// warning. Otherwise a Watch symbol in the summary row shows the connection.
    private var showsWatchSyncBanner: Bool {
        showsWatchMetrics || showsWatchSyncWarning
    }

    /// The summary row's Watch symbol while the line above is hidden, or nil.
    private var watchStatusSymbol: (systemImage: String, tint: Color, value: String)? {
        guard usesWatchForWorkout, !showsWatchSyncBanner else { return nil }
        guard watchConnection.isWatchAppInstalled else {
            return ("applewatch.slash", LiteweightTheme.warning, "liteweight isn't installed on Apple Watch")
        }
        return ("applewatch", LiteweightTheme.secondaryText,
                watchConnection.isActivated ? "Out of reach. Changes sync when it's back." : "Connecting")
    }

    private let muscleMapHeight: CGFloat = 54
    private let workoutSummaryVerticalPadding: CGFloat = 12

    /// Derived from the muscle map rather than hardcoded: the header is clipped,
    /// so a summary shorter than its tallest child visibly cuts the body figures.
    private var workoutSummaryHeight: CGFloat {
        usesAccessibilityHeaderLayout
            ? max(accessibleSummaryRowHeight, LiteweightTheme.controlHeight) * 3 + workoutSummaryVerticalPadding * 2 + 12
            : muscleMapHeight + workoutSummaryVerticalPadding * 2
    }

    private var sessionHeaderExpandedHeight: CGFloat {
        watchSyncBannerHeight + workoutSummaryHeight
    }

    private var workoutTitle: Binding<String> {
        Binding(
            get: { workout.title ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                workout.title = trimmed.isEmpty ? nil : value
                save()
            }
        )
    }

    private var workoutComment: Binding<String> {
        Binding(
            get: { workout.comment ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                workout.comment = trimmed.isEmpty ? nil : value
                save()
            }
        )
    }

    private func refreshedLoggerActions() -> LoggerActions {
        let actions = loggerActions
        actions.workoutTitle = workoutTitle
        actions.workoutComment = workoutComment
        actions.arrangeExercises = {
            actionFeedback += 1
            actions.arrangement.begin(around: $0.objectID)
        }
        actions.arrangement.host = .init(
            viewport: { visibleLoggerViewport },
            order: { workoutExercises.map(\.objectID) },
            canBegin: { pendingCompletion == nil && !isFocusTransitionActive },
            willBegin: {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                openSwipeSetID = nil
            },
            save: saveExerciseOrder,
            showInList: { scrollRequest = LoggerScrollRequest(target: .object($0), isImmediate: true) }
        )
        actions.showExercise = { exercise in
            guard !actions.arrangement.coversCards else { return }
            selectedExerciseDetail = exercise
        }
        actions.editNote = { exercise, isRoutine, showsAllNotes in
            noteEditor = NoteEditor(exercise: exercise, isRoutine: isRoutine, showsAllNotes: showsAllNotes)
        }
        actions.replaceExercise = { exercise in
            exercisePendingReplacement = exercise
            showingExerciseSelector = true
        }
        actions.configureSuperset = { supersetExercise = $0 }
        actions.removeExercise = { exercisePendingRemoval = $0 }
        actions.addSet = { _ = addSet(to: $0) }
        actions.addWarmups = { addSuggestedWarmupSets(before: $0, isBarbell: $1) }
        actions.openPlates = { activeSheet = .plates($0, initialMode: $1) }
        actions.openWarmups = { activeSheet = .warmups($0) }
        actions.toggleCompleted = { toggleCompleted($0, in: $1) }
        actions.deleteSet = { deleteSet($0, from: $1) }
        actions.changed = saveLoggerEdit
        actions.editorSheetChanged = { showsSetEditorSheet = $0 }
        actions.completionFlow = { advanceToNextSet(after: $0) }
        actions.valueEdited = { SetTrackingPreferences.markLoggerField($1, for: $0.uuid) }
        actions.rpeChanged = {
            waitsForRPEDismissal = true
            hasDeferredLoggerChanges = true
            deferScheduledWatchWork()
            return true
        }
        actions.rpeDismissed = { finishRPEPresentation(for: $0) }
        actions.setTrackingType = { _ = setTrackingType($0, for: $1) }
        actions.setRest = { _ = setRestTimer($0, for: $1) }
        actions.useDefaultRest = { if setRestTimer(nil, for: $0) { actionFeedback += 1 } }
        actions.showRest = { _ in
            actionFeedback += 1
            restStripHighlightRequest += 1
            scrollRequest = LoggerScrollRequest(target: .restStrip)
        }
        actions.toggleRestRuler = { toggleDefaultRestRuler(for: $0) }
        actions.setComment = { value, exercise in exerciseCommentBinding(for: exercise).wrappedValue = value }
        actions.getOpenSwipeID = { openSwipeSetID }
        actions.setOpenSwipeID = { openSwipeSetID = $0 }
        actions.restRemainingTime = { restTimerStore.restTimerRemainingTime }
        actions.suggestion = { loggerSuggestion(for: $0, in: $1, historySets: $2, trackingType: $3) }
        actions.restContent = { AnyView(activeRestTimerContent) }
        actions.toggleFold = { exercise in
            // The end of the hold that opened the rows also counts as a tap on the card.
            guard !actions.arrangement.coversCards else { return }
            actionFeedback += 1
            withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
                if openedExerciseIDs.contains(exercise.objectID) {
                    openedExerciseIDs.remove(exercise.objectID)
                } else {
                    openedExerciseIDs.insert(exercise.objectID)
                }
            }
        }
        return actions
    }

    var body: some View {
        let focus = holdsCompletionLayout ? pendingCompletion?.focus : WorkoutSetFocus.next(in: workout)
        let actions = refreshedLoggerActions()
        let preferences = SetTrackingPreferences.load()
        let activeRestExerciseID = activeRestTimerExercise?.objectID
        NavigationStack {
            ZStack {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    VStack(spacing: 0) {
                        workoutTopBar
                        if !workoutExercises.isEmpty {
                            WorkoutSessionProgressBar(workout: workout, focusedExerciseID: focus?.exerciseID) { exerciseID in
                                if actions.arrangement.isActive {
                                    actions.arrangement.finish(showing: exerciseID)
                                } else {
                                    scrollRequest = LoggerScrollRequest(target: .object(exerciseID))
                                }
                            }
                            .padding(.horizontal, LiteweightTheme.horizontalPadding)
                            .padding(.top, 2)
                            .padding(.bottom, 8)
                        }
                        if !isSessionHeaderCollapsed {
                            sessionHeader
                                .transition(.opacity)
                        }
                    }
                    .background(.bar)
                    // Whichever side the numbers fly to draws on top: the header while it expands
                    // (otherwise they rose from the pill under the cards), the pill while it collapses.
                    .zIndex(isSessionHeaderCollapsed ? 0 : 1)
                    ZStack(alignment: .top) {
                        VStack(spacing: 0) {
                            ZStack(alignment: .top) {
                                ScrollViewReader { scrollProxy in
                                    ScrollView {
                                        // All set anchors exist before a guided scroll. A lazy
                                        // group required a second, competing materialization scroll.
                                        VStack(spacing: 0) {
                                            // Kept as a stack: the metadata is often empty, and the tour scrolls to it.
                                            VStack(spacing: 0) { workoutMetadata }
                                                #if DEBUG
                                                .id("liteweight-tour-top")
                                                #endif

                                            if workoutExercises.isEmpty {
                                                emptyWorkoutState
                                            } else {
                                                let cardGroups = exerciseCardGroups
                                                let foldContext = loggerFoldContext(
                                                    groups: cardGroups, currentExerciseID: focus?.exerciseID
                                                )
                                                ForEach(cardGroups) { group in
                                                    exerciseCardGroup(
                                                        group, focusedSetID: focus?.setID, preferences: preferences,
                                                        activeRestExerciseID: activeRestExerciseID,
                                                        currentExerciseIDs: foldContext.current,
                                                        upNextExerciseID: foldContext.upNext, actions: actions
                                                    )
                                                }
                                            }

                                            if !workoutExercises.isEmpty {
                                                Button {
                                                    showingExerciseSelector = true
                                                } label: {
                                                    Label("Add Exercises", systemImage: "plus")
                                                        .frame(maxWidth: .infinity)
                                                }
                                                .liteweightProminentGlassButtonStyle()
                                                .buttonBorderShape(.capsule)
                                                .controlSize(.large)
                                                .padding(.horizontal, loggerHorizontalInset)
                                                .padding(.top, 18)
                                            }

                                            workoutBottomActions
                                        }
                                    }
                                    // Reserve the pill's height at the scroll top, but keep its
                                    // glass floating over the viewport as content scrolls behind it.
                                    .contentMargins(.top, isSessionHeaderCollapsed ? collapsedSummaryClearance : 0, for: .scrollContent)
                                    // The open set's box goes on under its number with − and +.
                                    .liteweightKeypadClearance(below: 72)
                                    .modifier(LoggerScrollBand(onChange: updateSummaryForScroll))
                                    // A plain clip stops at the safe area and cut the cards off above
                                    // the home indicator.
                                    .clipShape(LoggerListClip())
                                    .modifier(LoggerArrangeBackground(arrangement: actions.arrangement))
                                    .onGeometryChange(for: CGRect.self) { proxy in
                                        let frame = proxy.frame(in: .global)
                                        return CGRect(x: frame.minX.rounded(), y: frame.minY.rounded(),
                                                      width: frame.width.rounded(), height: frame.height.rounded())
                                    } action: { frame in
                                        if loggerViewport != frame { loggerViewport = frame }
                                    }
                                    .onChange(of: scrollRequest) { _, request in
                                        guard let request else { return }
                                        performLoggerScroll(request, using: scrollProxy)
                                    }
                                    .onChange(of: focus?.exerciseID) { _, _ in
                                        // Moving on to another exercise folds whatever was opened by hand.
                                        guard !openedExerciseIDs.isEmpty else { return }
                                        withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
                                            openedExerciseIDs.removeAll()
                                        }
                                    }
                                }
                                LoggerArrangeLayer(
                                    arrangement: actions.arrangement, items: { arrangeItems },
                                    horizontalInset: loggerHorizontalInset
                                )
                                .clipShape(LoggerListClip())
                                if isSessionHeaderCollapsed {
                                    collapsedWorkoutSummaryPill
                                        .onGeometryChange(for: CGFloat.self) { proxy in
                                            proxy.size.height.rounded(.up)
                                        } action: { height in
                                            let measuredHeight = max(46, height)
                                            if collapsedSummaryMeasuredHeight != measuredHeight {
                                                collapsedSummaryMeasuredHeight = measuredHeight
                                            }
                                        }
                                        .padding(.horizontal, LiteweightTheme.horizontalPadding)
                                        .padding(.top, 8)
                                        // Grows from the top as the big summary folds away; its numbers fly in.
                                        .transition(reduceMotion ? .opacity : .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
                                        .zIndex(1)
                                }
                            }
                            .background(LoggerHoldGesture(arrangement: actions.arrangement))
                        }

                        if let banner = personalRecordBanner {
                            personalRecordBannerView(banner)
                                .padding(.horizontal, LiteweightTheme.horizontalPadding)
                                .padding(.top, isSessionHeaderCollapsed ? collapsedSummaryClearance : 8)
                                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                                .zIndex(3)
                        }
                    }
                }
                .navigationBarHidden(true)
                .navigationDestination(item: $selectedExerciseDetail) { exercise in
                    ExerciseDetailView(exercise: exercise)
                }
            }
        }
        #if DEBUG
        .sheet(isPresented: $showsTourEmptySheet) {
            Text("Empty").presentationDetents([.medium])
        }
        #endif
        .sheet(item: $noteEditor) { target in
            noteEditorSheet(target)
        }
        .sheet(isPresented: $showingExerciseSelector) {
            persistenceAlert(AddExercisesSheet(
                exercises: exerciseStore.shownExercises,
                recentExercises: AddExercisesSheet.loadRecentExercises(
                    context: managedObjectContext,
                    exercises: exerciseStore.shownExercises
                ),
                title: exercisePendingReplacement == nil ? "Add Exercise" : "Replace Exercise",
                actionTitle: exercisePendingReplacement == nil ? "Add" : "Replace",
                maximumSelectionCount: exercisePendingReplacement == nil ? nil : 1,
                onDismiss: {
                    guard persistenceError == nil else { return }
                    showingExerciseSelector = false
                    exercisePendingReplacement = nil
                },
                shouldDismiss: { persistenceError == nil },
                onAdd: { _ = applyExerciseSelection($0) }
            ))
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)        }
        .sheet(isPresented: $showingFinishEditor) {
            finishWorkoutSheet
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)                .interactiveDismissDisabled(isLoadingFinishMedia || isFinishingWorkout)
        }
        .sheet(item: $activeSheet) { sheet in
            persistenceAlert(sheetView(sheet))
        }
        // An alert, not a confirmation dialog: this is irreversible, so it should
        // dim the log behind it and demand an explicit choice.
        .alert("Discard this workout?", isPresented: $showingDiscardConfirmation) {
            Button("Discard Workout", role: .destructive) {
                showingDiscardConfirmation = false
                cancelWorkout()
            }
            Button("Cancel", role: .cancel) {
                showingDiscardConfirmation = false
            }
        } message: {
            Text("The workout, its notes, and every logged set will be permanently deleted.")
        }
        .alert("Workout Not Saved", isPresented: Binding(
            get: {
                persistenceError != nil
                    && !showingFinishEditor
                    && !showingExerciseSelector
                    && activeSheet == nil
                    && noteEditor == nil
            },
            set: { if !$0 { persistenceError = nil } }
        )) {
            Button("OK", role: .cancel) { persistenceError = nil }
        } message: {
            Text(persistenceError ?? "Please try again.")
        }
        .alert(
            "Remove \(exercisePendingRemovalTitle)?",
            isPresented: Binding(
                get: { exercisePendingRemoval != nil },
                set: { if !$0 { exercisePendingRemoval = nil } }
            )
        ) {
            Button("Remove Exercise", role: .destructive) {
                guard let workoutExercise = exercisePendingRemoval else { return }
                exercisePendingRemoval = nil
                DispatchQueue.main.async {
                    deleteWorkoutExercise(workoutExercise)
                }
            }
            Button("Cancel", role: .cancel) {
                exercisePendingRemoval = nil
            }
        } message: {
            Text("Every set logged for this exercise in the current workout will be removed.")
        }
        .sheet(item: $supersetExercise) { source in
            persistenceAlert(WorkoutSupersetSheet(
                source: source,
                exercises: workoutExercises,
                onSave: { partnerIDs in configureSuperset(for: source, partnerIDs: partnerIDs) },
                onRemove: source.supersetUuid == nil ? nil : { removeFromSuperset(source) }
            ))
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .liteweightScreen()
        .liteweightSelectsNumberOnFocus()
        .onAppear {
            // Back after `reset()` without a body update (a covered logger reappearing).
            _ = refreshedLoggerActions()
            refreshLoggerHistory()
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
            refreshRecentExerciseSuggestions()
            #if DEBUG
            if Self.seedsWatchVitals, let id = workout.uuid {
                watchConnection.liveMetrics.receive(WatchWorkoutMetrics(
                    workoutID: id, state: .running, heartRate: 128, heartRateDate: Date(),
                    activeEnergyKilocalories: 212), workoutID: id)
            }
            if ProcessInfo.processInfo.arguments.contains("-liteweightDemoLoggerAssist") {
                prepareLoggerAssistDemo()
            }
            if ProcessInfo.processInfo.arguments.contains("-liteweightInspectAddExercises") {
                showingExerciseSelector = true
            } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectFinishWorkout") {
                showingFinishEditor = true
            } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectWorkoutDuration") {
                activeSheet = .workoutTime
            } else if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-liteweightInspectLoggerSheet"),
                      ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
                // Opens one logger sheet for screenshots: restTimer, workoutOptions, plates, warmups, notes,
                // superset or arrange.
                let firstSet = (workoutExercises.first?.workoutSets?.array as? [WorkoutSet])?.first
                switch ProcessInfo.processInfo.arguments[index + 1] {
                case "restTimer": activeSheet = .restTimer
                case "workoutOptions": activeSheet = .workoutOptions
                case "plates": if let firstSet { activeSheet = .plates(firstSet) }
                case "warmups": if let firstSet { activeSheet = .warmups(firstSet) }
                case "notes":
                    if let exercise = workoutExercises.first {
                        noteEditor = NoteEditor(exercise: exercise, isRoutine: false, showsAllNotes: false)
                    }
                case "superset": supersetExercise = workoutExercises.first
                case "arrange": loggerActions.arrangement.begin()
                default: break
                }
            } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectCollapsedSummary") {
                workoutSummaryState.collapsedWorkouts.insert(workoutSummaryKey)
                if let workoutID = workout.uuid {
                    inspectionMetricsTimer?.invalidate()
                    inspectionMetricsTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
                        watchConnection.liveMetrics.receive(
                            WatchWorkoutMetrics(workoutID: workoutID, state: .running, heartRate: 188,
                                                heartRateDate: Date(), activeEnergyKilocalories: 1024),
                            workoutID: workoutID
                        )
                    }
                    inspectionMetricsTimer?.fire()
                }
            }
            #endif
            applyIdleTimerPreference()
        }
        #if DEBUG
        .task { await runAnimationTourIfRequested() }
        .task { await applyFoldInspectionFlags() }
        #endif
        .onDisappear {
            #if DEBUG
            inspectionMetricsTimer?.invalidate()
            inspectionMetricsTimer = nil
            #endif
            flushDeferredLoggerChanges()
            UIApplication.shared.isIdleTimerDisabled = false
            loggerActions.reset()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            // A minimize/background transition must never leave the batched log
            // dependent on an animation callback to reach durable storage.
            flushDeferredLoggerChanges()
        }
        .onReceive(managedObjectContext.changesPublisher) { changes in
            // Child-set edits (including Watch events) do not always invalidate
            // an observed Workout. Refresh aggregates on edits, not clock ticks.
            let changed = changes.inserted.union(changes.updated).union(changes.deleted)
            // A set can be completed from the Lock Screen or the Watch while its row isn't on screen.
            for case let set as WorkoutSet in changed where set.isDeleted || set.isCompleted {
                SetStopwatches.starts[set.objectID] = nil
            }
            if changed.contains(where: { object in
                if let exercise = object as? WorkoutExercise {
                    return exercise.isDeleted || exercise.workout == workout
                }
                if let set = object as? WorkoutSet {
                    return set.isDeleted || set.workoutExercise?.workout == workout
                }
                return false
            }) {
                workout.objectWillChange.send()
            }
        }
        .onChange(of: settingsStore.keepScreenAwakeDuringWorkout) { _, _ in
            applyIdleTimerPreference()
        }
        .onChange(of: exerciseStore.lastPerformedDates) { _, _ in
            refreshLoggerHistory()
            refreshRecentExerciseSuggestions()
        }
        .onChange(of: workoutExercises.map(\.objectID)) { _, ids in
            loggerActions.arrangement.adopt(ids)
            refreshLoggerHistory()
            if workoutExercises.isEmpty { refreshRecentExerciseSuggestions() }
        }
        .task(id: pendingCompletion == nil ? restPillTimerSnapshot : nil) {
            await updateRestPillPresentation()
        }
        .onReceive(restTimerStore.didExpire) { _ in
            guard activeSheet == nil, noteEditor == nil, !showingExerciseSelector,
                  !showingFinishEditor, !loggerActions.arrangement.isActive, supersetExercise == nil,
                  selectedExerciseDetail == nil, !showingDiscardConfirmation,
                  !showingFinishDiscardConfirmation, !showsSetEditorSheet,
                  persistenceError == nil, exercisePendingRemoval == nil,
                  let focus = WorkoutSetFocus.next(in: workout) else { return }
            restReadySetID = focus.setID
            restReadyPulse += 1
            UIAccessibility.post(notification: .announcement, argument: "Rest over. Next set ready.")
        }
        .sensoryFeedback(.impact(weight: .light), trigger: restEndFeedback) { _, _ in
            settingsStore.workoutHaptics && !NotificationManager.watchOwnsRestAlerts
        }
        .sensoryFeedback(.error, trigger: restLengthClampFeedback) { _, _ in settingsStore.workoutHaptics }
        .sensoryFeedback(.selection, trigger: actionFeedback) { _, _ in settingsStore.workoutHaptics }
        .sensoryFeedback(.impact(weight: .medium), trigger: deleteFeedback) { _, _ in settingsStore.workoutHaptics }
        .sensoryFeedback(.error, trigger: persistenceError) { _, error in error != nil && settingsStore.workoutHaptics }
        .sensoryFeedback(.impact(weight: .heavy), trigger: recordFeedback) { _, _ in settingsStore.workoutHaptics }
    }

    #if DEBUG
    /// Screenshot routes for folded exercises (build 140): `-liteweightOpenFoldedExercises` opens
    /// every exercise as if tapped; `-liteweightInspectLoggerEnd` scrolls to the last exercise.
    @MainActor
    private func applyFoldInspectionFlags() async {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-liteweightOpenFoldedExercises") {
            openedExerciseIDs = Set(workoutExercises.map(\.objectID))
        }
        if arguments.contains("-liteweightInspectLoggerEnd"), let last = workoutExercises.last {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            scrollRequest = LoggerScrollRequest(target: .object(last.objectID))
        }
    }

    @MainActor
    private func runAnimationTourIfRequested() async {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-liteweightAnimationTour"),
              !LoggerAnimationTourState.startedWorkouts.contains(workout.objectID) else { return }
        LoggerAnimationTourState.startedWorkouts.insert(workout.objectID)
        var repeats = 4
        if let index = arguments.firstIndex(of: "-liteweightAnimationTourRepeats"),
           arguments.indices.contains(index + 1) {
            if let value = Int(arguments[index + 1]), value > 0 {
                repeats = value
            } else {
                print("FRAMEMETER TOUR invalid repeat count; using 4")
            }
        }

        do {
            try await Task.sleep(for: .seconds(3))
            for index in 0..<repeats {
                try Task.checkCancellation()
                guard !workout.isDeleted, workout.isCurrentWorkout else {
                    print("FRAMEMETER TOUR SKIP remaining steps: workout is no longer active")
                    break
                }
                print("FRAMEMETER TOUR repeat \(index + 1)/\(repeats)")
                // `-liteweightAnimationTourSheetsOnly` repeats just the sheets, header and scrolls, and
                // `-liteweightAnimationTourSetsOnly` just Log Set, RPE, rest and unlog, for profiling.
                // `-liteweightAnimationTourFoldOnly` repeats just the build 140 fold steps.
                if arguments.contains("-liteweightAnimationTourFoldOnly") {
                    try await runAnimationTourFoldSteps()
                    continue
                }
                if !arguments.contains("-liteweightAnimationTourSheetsOnly") {
                    try await runAnimationTourSetSteps()
                }
                if !arguments.contains("-liteweightAnimationTourSetsOnly") {
                    try await runAnimationTourSheetSteps()
                }
            }
            LiteweightFrameMeter.shared.flush()
            print("FRAMEMETER TOUR DONE")
        } catch {
            LiteweightFrameMeter.shared.end()
            LiteweightFrameMeter.shared.flush()
            print("FRAMEMETER TOUR CANCELLED")
        }
    }

    @MainActor
    private func runAnimationTourStep(
        _ label: String, milliseconds: Double, action: @MainActor () -> Void
    ) async throws {
        try Task.checkCancellation()
        // `-liteweightAnimationTourSteps a,b` runs only the named steps, to profile one animation.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-liteweightAnimationTourSteps"), arguments.indices.contains(index + 1),
           !arguments[index + 1].split(separator: ",").contains(Substring(label)) {
            return
        }
        LiteweightFrameMeter.shared.begin(label)
        action()
        do {
            try await Task.sleep(for: LiteweightMotion.duration(milliseconds: milliseconds + 350))
        } catch {
            LiteweightFrameMeter.shared.end()
            throw error
        }
        LiteweightFrameMeter.shared.end()
        try await Task.sleep(for: .milliseconds(600))
    }

    /// Asks the set's row for the action behind a tour command; nil (after logging why) when the
    /// row isn't on screen or the command doesn't apply.
    @MainActor
    private func animationTourRowAction(_ command: String, set: WorkoutSet, meterLabel: String) -> (@MainActor () -> Void)? {
        let reply = LoggerAnimationTourReply()
        NotificationCenter.default.post(
            name: loggerAnimationTourCommand, object: nil,
            userInfo: ["command": command, "setID": set.objectID.uriRepresentation().absoluteString, "reply": reply]
        )
        if reply.action == nil { print("FRAMEMETER TOUR SKIP \(meterLabel): \(reply.skipReason)") }
        return reply.action
    }

    @MainActor
    @discardableResult
    private func runAnimationTourRowStep(
        _ label: String, set: WorkoutSet, milliseconds: Double, meterLabel: String? = nil
    ) async throws -> Bool {
        let meterLabel = meterLabel ?? label
        guard let action = animationTourRowAction(label, set: set, meterLabel: meterLabel) else { return false }
        try await runAnimationTourStep(meterLabel, milliseconds: milliseconds, action: action)
        return true
    }

    /// Runs a row command outside the frame meter, to set up or undo a measured step.
    @MainActor
    private func performAnimationTourRowCommand(_ command: String, set: WorkoutSet, milliseconds: Double) async throws -> Bool {
        scrollRequest = LoggerScrollRequest(target: .object(set.objectID))
        try await Task.sleep(for: LiteweightMotion.duration(milliseconds: 700))
        guard let action = animationTourRowAction(command, set: set, meterLabel: "fold setup \(command)") else { return false }
        action()
        try await Task.sleep(for: LiteweightMotion.duration(milliseconds: milliseconds + 350))
        return true
    }

    /// Logs a set the way the user would (Log Set, then swiping the RPE sheet away), unmeasured.
    @MainActor
    private func logAnimationTourSetUnmeasured(_ set: WorkoutSet) async throws -> Bool {
        let requestsRPE = settingsStore.logRPE && set.rpeValue == nil && set.tagValue != .warmUp
        guard try await performAnimationTourRowCommand("logSet", set: set, milliseconds: requestsRPE ? 950 : 1_180) else {
            return false
        }
        if requestsRPE {
            guard try await performAnimationTourRowCommand("rpeSheetOut", set: set, milliseconds: 1_070) else { return false }
        }
        if restTimerStore.restTimerRemainingTime != nil { stopActiveRestTimer() }
        return set.isCompleted
    }

    /// Build 140 folds. Logs the current exercise down to its last set (unmeasured), then measures:
    /// logging that last set (the card folds as the next one opens, after the RPE sheet when it's
    /// on), tapping the folded card open and closed, and undoing the last set (the card reopens).
    /// Everything it logged is undone, so each repeat starts from the same workout.
    @MainActor
    private func runAnimationTourFoldSteps() async throws {
        let groups = exerciseCardGroups
        guard let focus = WorkoutSetFocus.next(in: workout),
              let group = groups.first(where: { $0.exercises.contains { $0.objectID == focus.exerciseID } }),
              let exercise = group.exercises.first(where: { $0.objectID == focus.exerciseID }) else {
            print("FRAMEMETER TOUR SKIP fold steps: no incomplete set")
            return
        }
        let groupIDs = Set(group.exercises.map(\.objectID))
        func remaining() -> [WorkoutSet] {
            group.exercises.flatMap { workoutSets(for: $0) }.filter { !$0.isCompleted && !$0.isDeleted }
        }
        func focusedSet() -> WorkoutSet? {
            guard let next = WorkoutSetFocus.next(in: workout), groupIDs.contains(next.exerciseID) else { return nil }
            return group.exercises.flatMap { workoutSets(for: $0) }.first { $0.objectID == next.setID }
        }
        var logged: [WorkoutSet] = []
        defer { if !logged.isEmpty { print("FRAMEMETER TOUR fold logged \(logged.count) setup sets") } }
        while remaining().count > 1, let set = focusedSet() {
            guard try await logAnimationTourSetUnmeasured(set) else {
                print("FRAMEMETER TOUR SKIP fold steps: could not log a setup set")
                try await undoAnimationTourFoldSets(logged)
                return
            }
            logged.append(set)
        }
        guard let last = focusedSet() else {
            print("FRAMEMETER TOUR SKIP fold steps: the exercise has no set left to log")
            try await undoAnimationTourFoldSets(logged)
            return
        }

        scrollRequest = LoggerScrollRequest(target: .object(last.objectID))
        try await Task.sleep(for: LiteweightMotion.duration(milliseconds: 1_000))
        let requestsRPE = settingsStore.logRPE && last.rpeValue == nil && last.tagValue != .warmUp
        // With RPE on, the row splits this window into fold.rpeSheetIn, and the fold itself
        // happens in fold.rpeSheetOut, when the swipe-away advances to the next exercise.
        guard try await runAnimationTourRowStep(
            "logSet", set: last, milliseconds: requestsRPE ? 950 : 1_180, meterLabel: "fold.logSet"
        ) else {
            try await undoAnimationTourFoldSets(logged)
            return
        }
        if requestsRPE {
            try await runAnimationTourRowStep("rpeSheetOut", set: last, milliseconds: 1_070, meterLabel: "fold.rpeSheetOut")
        }
        if restTimerStore.restTimerRemainingTime != nil { stopActiveRestTimer() }
        logged.append(last)
        guard last.isCompleted else {
            print("FRAMEMETER TOUR SKIP fold taps: the last set did not complete")
            try await undoAnimationTourFoldSets(logged)
            return
        }

        scrollRequest = LoggerScrollRequest(target: .object(exercise.objectID))
        try await Task.sleep(for: LiteweightMotion.duration(milliseconds: 1_000))
        try await runAnimationTourStep("fold.tapOpen", milliseconds: 420) { loggerActions.toggleFold(exercise) }
        try await runAnimationTourStep("fold.tapClose", milliseconds: 420) { loggerActions.toggleFold(exercise) }

        // Undo needs the rows on screen: open the card by hand first (unmeasured).
        loggerActions.toggleFold(exercise)
        try await Task.sleep(for: LiteweightMotion.duration(milliseconds: 770))
        scrollRequest = LoggerScrollRequest(target: .object(last.objectID))
        try await Task.sleep(for: LiteweightMotion.duration(milliseconds: 1_000))
        if try await runAnimationTourRowStep("unlog", set: last, milliseconds: 650, meterLabel: "fold.unlogLast") {
            logged.removeLast()
        }
        try await undoAnimationTourFoldSets(logged)
    }

    @MainActor
    private func undoAnimationTourFoldSets(_ sets: [WorkoutSet]) async throws {
        for set in sets.reversed() where set.isCompleted && !set.isDeleted {
            if !(try await performAnimationTourRowCommand("unlog", set: set, milliseconds: 650)) {
                print("FRAMEMETER TOUR fold could not undo a setup set; later repeats start further along")
            }
        }
    }

    @MainActor
    private func runAnimationTourSetSteps() async throws {
        // Use the logger's ordering, including alternating superset rounds.
        guard let focus = WorkoutSetFocus.next(in: workout),
              let set = workoutExercises.flatMap({ workoutSets(for: $0) }).first(where: { $0.objectID == focus.setID }) else {
            print("FRAMEMETER TOUR SKIP openSet, closeSet, logSet, rpeSheetIn, rpeSheetOut, restStripOut, unlog: no incomplete set")
            return
        }
        scrollRequest = LoggerScrollRequest(target: .object(set.objectID))
        try await Task.sleep(for: LiteweightMotion.duration(milliseconds: 1_000))
        try await runAnimationTourRowStep("openSet", set: set, milliseconds: 420)
        try await runAnimationTourRowStep("closeSet", set: set, milliseconds: 420)

        let requestsRPE = settingsStore.logRPE && set.rpeValue == nil && set.tagValue != .warmUp
        // The row splits this window into rpeSheetIn when it requests the sheet.
        // Without RPE, include the 530ms close and the 650ms guided scroll.
        let logged = try await runAnimationTourRowStep("logSet", set: set, milliseconds: requestsRPE ? 950 : 1_180)
        guard logged, set.isCompleted else {
            print("FRAMEMETER TOUR SKIP rpeSheetIn, rpeSheetOut, restStripOut, unlog: Log Set was unavailable or did not complete")
            return
        }
        if !requestsRPE {
            print("FRAMEMETER TOUR SKIP rpeSheetIn: RPE is disabled, already rated, or a warm-up")
        }
        // `-liteweightAnimationTourHoldRPE 20` keeps the sheet up that many seconds, to profile what goes on behind it.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-liteweightAnimationTourHoldRPE"), arguments.indices.contains(index + 1),
           let seconds = Double(arguments[index + 1]) {
            try await runAnimationTourStep("rpeSheetHold", milliseconds: seconds * 1_000) { }
        }
        try await runAnimationTourRowStep("rpeSheetOut", set: set, milliseconds: 1_070)

        // Undo cancels rest itself. Exercise the strip's actual Skip path first
        // so restStripOut measures a visible removal rather than an empty window.
        if isRestPillVisible {
            try await runAnimationTourStep("restStripOut", milliseconds: 420) {
                actionFeedback += 1
                stopActiveRestTimer()
            }
        } else {
            if restTimerStore.restTimerRemainingTime != nil { stopActiveRestTimer() }
            print("FRAMEMETER TOUR SKIP restStripOut: no visible rest strip (auto-start disabled or rest expired)")
        }
        try await runAnimationTourRowStep("unlog", set: set, milliseconds: 650)
    }

    @MainActor
    private func runAnimationTourSheetSteps() async throws {
        guard activeSheet == nil, !showsSetEditorSheet, !showingExerciseSelector, !showingFinishEditor,
              noteEditor == nil, persistenceError == nil else {
            print("FRAMEMETER TOUR SKIP sheets, header and scroll: another presentation is still active")
            return
        }
        try await runAnimationTourStep("emptySheetIn", milliseconds: 420) { showsTourEmptySheet = true }
        try await runAnimationTourStep("emptySheetOut", milliseconds: 420) { showsTourEmptySheet = false }
        try await runAnimationTourStep("restSheetIn", milliseconds: 420) {
            actionFeedback += 1
            activeSheet = .restTimer
        }
        try await runAnimationTourStep("restSheetOut", milliseconds: 420) { activeSheet = nil }

        scrollRequest = LoggerScrollRequest(target: .tourTop)
        try await Task.sleep(for: LiteweightMotion.duration(milliseconds: 1_000))
        if isSessionHeaderCollapsed {
            setSessionHeaderCollapsed(false)
            try await Task.sleep(for: LiteweightMotion.duration(milliseconds: 770))
        }
        try await runAnimationTourStep("headerCollapse", milliseconds: 420) { setSessionHeaderCollapsed(true) }
        try await runAnimationTourStep("headerExpand", milliseconds: 420) { setSessionHeaderCollapsed(false) }

        try await runAnimationTourStep("addExercisesIn", milliseconds: 420) { showingExerciseSelector = true }
        try await runAnimationTourStep("addExercisesOut", milliseconds: 420) {
            showingExerciseSelector = false
            exercisePendingReplacement = nil
        }
        if !workoutExercises.isEmpty {
            // Include the finish sheet's 2.5s confetti and staggered entrances.
            try await runAnimationTourStep("finishIn", milliseconds: 2_600) { showingFinishEditor = true }
            try await runAnimationTourStep("finishOut", milliseconds: 420) { showingFinishEditor = false }
        } else {
            print("FRAMEMETER TOUR SKIP finishIn, finishOut: Finish is disabled without exercises")
        }

        let exercises = workoutExercises.filter { !$0.isDeleted }
        let focusedExerciseID = WorkoutSetFocus.next(in: workout)?.exerciseID
        let currentIndex = exercises.firstIndex(where: { $0.objectID == focusedExerciseID }) ?? 0
        if let next = exercises.dropFirst(currentIndex + 1).first {
            try await runAnimationTourStep("scrollNextExercise", milliseconds: 650) {
                scrollRequest = LoggerScrollRequest(target: .object(next.objectID))
            }
            try await runAnimationTourStep("scrollTop", milliseconds: 650) {
                scrollRequest = LoggerScrollRequest(target: .tourTop)
            }
        } else {
            print("FRAMEMETER TOUR SKIP scrollNextExercise, scrollTop: no following exercise")
        }
    }

    /// Launch with the sample-data flags, then open the active workout. Only
    /// sample sets are changed; production workouts and preferences stay intact.
    @MainActor
    private func prepareLoggerAssistDemo() {
        guard !LoggerAssistDemoState.preparedWorkouts.contains(workout.objectID), workout.importSource == "sample",
              let exercise = workoutExercises.first(where: { $0.exercise(in: exerciseStore.exercises)?.type == .barbell })
        else { return }
        let previous = latestHistorySets(for: exercise)
        guard previous.first?.workoutExercise?.workout?.importSource == "sample" else { return }
        let unit = settingsStore.weightUnit
        let weight = WeightUnit.convert(weight: unit == .imperial ? 200 : 90, from: unit, to: .metric)
        let saved = persistMutation {
            exercise.restTimerDurationValue = 5
            for set in previous where set.tagValue != .warmUp {
                set.weightValue = weight
                (set.minTargetRepetitionsValue, set.maxTargetRepetitionsValue) = (5, 5)
                set.repetitionsValue = 5
                set.isCompleted = true
            }
            for set in workoutSets(for: exercise) {
                set.tagValue = nil
                set.weightValue = weight
                set.repetitionsValue = 5
                set.isCompleted = false
                set.completedAt = nil
                set.rpeValue = 8
            }
        }
        if saved {
            LoggerAssistDemoState.preparedWorkouts.insert(workout.objectID)
            restTimerStore.cancel()
            workout.objectWillChange.send()
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
            scrollRequest = LoggerScrollRequest(target: .object(exercise.objectID))
        }
    }
    #endif

    private func applyIdleTimerPreference() {
        UIApplication.shared.isIdleTimerDisabled = settingsStore.keepScreenAwakeDuringWorkout
    }

    @ViewBuilder
    private func noteEditorSheet(_ target: NoteEditor) -> some View {
        if target.showsAllNotes {
            WorkoutExerciseNotesSheet(
                exerciseNote: ExerciseNotes.note(for: target.exercise.exerciseUuid),
                planNote: target.exercise.routineNote,
                workoutNote: target.exercise.comment,
                canEditExercise: target.exercise.exerciseUuid != nil,
                canEditPlan: target.exercise.routineNoteSource() != nil,
                exerciseEditor: {
                    persistentNoteEditor(NoteEditor(exercise: target.exercise, isRoutine: false))
                },
                planEditor: {
                    persistentNoteEditor(NoteEditor(exercise: target.exercise, isRoutine: true))
                },
                onSaveWorkout: { text in
                    guard !target.exercise.isDeleted else { return false }
                    target.exercise.comment = text.isEmpty ? nil : text
                    return save()
                }
            )
        } else {
            persistentNoteEditor(target)
        }
    }

    private func persistentNoteEditor(_ target: NoteEditor) -> ExerciseNoteEditorSheet {
        ExerciseNoteEditorSheet(
            title: target.isRoutine ? "Workout Plan Note" : "Exercise Note",
            subtitle: target.isRoutine
                ? "Shown whenever you start from this saved workout."
                : "Shown in every workout that includes this exercise.",
            text: target.isRoutine ? (target.exercise.routineNote ?? "")
                : (ExerciseNotes.note(for: target.exercise.exerciseUuid) ?? "")
        ) { text in
            guard !target.exercise.isDeleted else { return false }
            if target.isRoutine {
                guard let source = target.exercise.routineNoteSource() else { return false }
                let saved = persistMutation { source.comment = text.isEmpty ? nil : text }
                if saved {
                    persistenceError = nil
                    workout.objectWillChange.send()
                    WatchConnectionManager.shared.syncCurrentWorkoutSnapshot()
                }
                return saved
            }
            guard let exerciseID = target.exercise.exerciseUuid else { return false }
            ExerciseNotes.setNote(text, for: exerciseID)
            return true
        }
    }

    private func persistenceAlert<Content: View>(_ content: Content) -> some View {
        content.alert("Workout Not Saved", isPresented: Binding(
            get: { persistenceError != nil },
            set: { if !$0 { persistenceError = nil } }
        )) {
            Button("OK", role: .cancel) { persistenceError = nil }
        } message: {
            Text(persistenceError ?? "Please try again.")
        }
    }

    @ViewBuilder
    private func sheetView(_ sheet: SheetType) -> some View {
        switch sheet {
        case .workoutTime:
            // Its own header (Cancel), one Save and a height that fits it (build 145).
            EditCurrentWorkoutTimeView(workout: workout, onCancel: { activeSheet = nil }) {
                if save() { activeSheet = nil }
            }

        case .restTimer:
            LiteweightUtilitySheet(
                title: "Rest Timer",
                subtitle: "",
                systemImage: "timer",
                onClose: { activeSheet = nil }
            ) {
                RestTimerView()
                    .environmentObject(restTimerStore)
            }
            // Running and selector states now use one bottom-sheet language;
            // their contextual actions are the only visual difference.
            .presentationDetents([.height(RestTimerSheetLayout.height)])
            .presentationDragIndicator(.visible)

        case .workoutOptions:
            NavigationStack {
                GeneralSettingsView()
                    .contentMargins(.horizontal, loggerHorizontalInset, for: .scrollContent)
                    .font(.body)
                    .navigationTitle("Workout Options")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { activeSheet = nil }
                        }
                    }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)

        case .plates(let set, let initialMode):
            utilitySheet(
                title: "Plate Calculator",
                subtitle: "",
                systemImage: "plusminus",
                detents: [.large],
                showsDone: false
            ) {
                PlateCalculatorView(
                    unit: settingsStore.weightUnit,
                    initialTarget: max(displayWeight(for: set), settingsStore.weightUnit.barbellWeight),
                    exerciseKey: set.workoutExercise?.exerciseUuid?.uuidString,
                    initialMode: initialMode,
                    onClose: { activeSheet = nil },
                    onApply: { value in
                        let metricWeight = WeightUnit.convert(
                            weight: value,
                            from: settingsStore.weightUnit,
                            to: .metric
                        )
                        let saved = persistMutation {
                            set.weightValue = metricWeight
                            SetTrackingPreferences.markLoggerField(.weight, for: set.uuid)
                        }
                        if saved {
                            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
                            activeSheet = nil
                        }
                    }
                )
            }

        case .warmups(let set):
            utilitySheet(
                title: "Warm-Up Calculator",
                subtitle: "",
                systemImage: "flame",
                detents: [.large]
            ) {
                WarmupCalculatorView(
                    unit: settingsStore.weightUnit,
                    workingWeight: displayWeight(for: set),
                    exerciseKey: set.workoutExercise?.exerciseUuid?.uuidString
                        ?? set.workoutExercise?.exercise(in: exerciseStore.exercises)?.title,
                    onAdd: { recommendations in addWarmupSets(recommendations, before: set) }
                )
            }
        }
    }

    private func utilitySheet<Content: View>(
        title: String,
        subtitle: String,
        systemImage: String,
        detents: Set<PresentationDetent>,
        showsDone: Bool = true,
        @ViewBuilder content: () -> Content
    ) -> some View {
        LiteweightUtilitySheet(
            title: title,
            subtitle: subtitle,
            systemImage: systemImage,
            showsDone: showsDone,
            onClose: { activeSheet = nil },
            content: content
        )
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .presentationContentInteraction(.scrolls)    }

    /// The logger is presented as a sheet, so it owns its own bar. Glass over the
    /// scrolling set list is the one place a floating layer belongs here; an
    /// opaque fill made this read as a third stacked panel above the header.
    private var workoutTopBar: some View {
        HStack(spacing: 10) {
            Button(action: onMinimize) {
                Image(systemName: "chevron.down")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: LiteweightTheme.iconButtonSize, height: LiteweightTheme.controlHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Minimize Workout")

            if !usesAccessibilityHeaderLayout {
                if showsWorkoutTitle {
                    workoutTitleField
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                } else {
                    Text("Log Workout")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }

            Spacer(minLength: 4)

            restTimerTopBarButton

            Button { showingFinishEditor = true } label: {
                Text("Finish")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 34) // With the small control's padding, the timer's 44 pt.
            }
                .liteweightProminentGlassButtonStyle()
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: LiteweightTheme.controlHeight, minHeight: LiteweightTheme.controlHeight)
                .contentShape(Rectangle())
                .layoutPriority(2)
                .disabled(workoutExercises.isEmpty)
        }
        .padding(.horizontal, LiteweightTheme.horizontalPadding)
        .frame(height: workoutTopBarHeight)
    }

    /// Timer control beside Finish: a compact timer glyph, the live countdown once a rest is running, and
    /// red overtime after it with "Count Past Zero".
    private var restTimerTopBarButton: some View {
        Button {
            actionFeedback += 1
            activeSheet = .restTimer
        } label: {
            if restTimerIsCounting || restOvertime != nil {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    restTimerTopBarLabel
                }
            } else {
                restTimerTopBarLabel
            }
        }
        .buttonStyle(.plain)
        .frame(minWidth: LiteweightTheme.controlHeight, minHeight: LiteweightTheme.controlHeight)
        .background(restTimerTopBarTint.opacity(0.18), in: Capsule())
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .tint(restTimerTopBarTint)
        .animation(LiteweightMotion.preferred(LiteweightMotion.fade, reduceMotion: reduceMotion), value: restTimerStore.isPaused)
        .accessibilityLabel("Rest timer")
    }

    @ViewBuilder
    private var restTimerTopBarLabel: some View {
        if let overtime = restOvertime {
            Text(restTimerOvertimeText(overtime))
                .font(.liteweightMetric(.subheadline, weight: .semibold))
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(LiteweightTheme.danger)
                .contentTransition(.identity)
                .padding(.horizontal, 10)
                .accessibilityValue("Over by \(restTimerText(overtime.rounded(.down)))")
        } else if let remaining = restTimerStore.restTimerRemainingTime, remaining > 0 {
            Text(restTimerCountdownText(remaining))
                .font(.liteweightMetric(.subheadline, weight: .semibold))
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(restTimerTint)
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: restPillTimerSnapshot)
                .padding(.horizontal, 10)
                .accessibilityValue(remaining <= 0 ? "Finished" : restTimerTimeText(remaining))
        } else {
            Image(systemName: "timer")
                .font(.body.weight(.semibold))
                .foregroundStyle(LiteweightTheme.metricTime)
                .frame(width: 32, height: 32)
        }
    }

    private var restTimerIsCounting: Bool {
        !restTimerStore.isPaused && restTimerStore.restTimerEnd != nil
            && (restTimerStore.restTimerRemainingTime ?? 0) > 0
    }

    /// Overtime counts while a set is still to come; after the last one there is nothing to be late for.
    private var restOvertime: TimeInterval? {
        guard let overtime = restTimerStore.restTimerOvertime, WorkoutSetFocus.next(in: workout) != nil else { return nil }
        return overtime
    }

    private var restTimerTopBarTint: Color {
        restOvertime == nil ? restTimerTint : LiteweightTheme.danger
    }

    /// Paused rest keeps the warning tint so it reads differently from a live countdown.
    private var restTimerTint: Color {
        restTimerStore.isPaused ? LiteweightTheme.warning : LiteweightTheme.metricTime
    }

    private func personalRecordBannerView(_ banner: PersonalRecordBanner) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "medal.fill")
                .foregroundStyle(.yellow)

            VStack(alignment: .leading, spacing: 1) {
                Text("Personal Record")
                    .font(.footnote.weight(.semibold))
                Text("\(banner.exerciseTitle) · \(banner.detail)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .liteweightLiquidGlassPill(tint: .clear)
        .shadow(color: Color.black.opacity(0.16), radius: 16, x: 0, y: 7)
        .accessibilityElement(children: .combine)
        .task(id: banner.id) {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) { personalRecordBanner = nil }
        }
    }

    /// Options and discard share one row of matching glass buttons so the end of
    /// the log does not trail off into a lone red text link.
    private var workoutBottomActions: some View {
        HStack(spacing: 10) {
            Button {
                activeSheet = .workoutOptions
            } label: {
                Label("Options", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity)
            }
            .liteweightGlassButtonStyle()

            Button(role: .destructive) {
                showingDiscardConfirmation = true
            } label: {
                Label("Discard", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .liteweightGlassButtonStyle()
            .tint(.red)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .padding(.horizontal, loggerHorizontalInset)
        .padding(.top, 10)
        .padding(.bottom, 28)
    }

    private var sessionHeader: some View {
        VStack(spacing: 0) {
            if showsWatchSyncBanner { watchSyncBanner }
            workoutSummary
                .frame(height: workoutSummaryHeight)
        }
        // A plain conditional swap with the compact pill. An offset-and-clip reveal
        // let individual children linger outside the clip during the transition.
        .frame(height: sessionHeaderExpandedHeight)
    }

    private var watchSyncColor: Color {
        showsWatchMetrics ? LiteweightTheme.success : LiteweightTheme.warning
    }

    private var watchSyncTitle: String {
        workout.wasStartedOnWatch ? "Apple Watch offline · changes queued" : "Watch offline · changes queued"
    }

    private var workoutSummaryKey: String {
        workout.uuid?.uuidString ?? workout.objectID.uriRepresentation().absoluteString
    }

    /// Collapsed by hand at the top; remembered for this workout.
    private var isSummaryPinnedCollapsed: Bool {
        workoutSummaryState.collapsedWorkouts.contains(workoutSummaryKey)
    }

    /// Always the pill since build 137: the big summary took too much room, and
    /// swapping the two at the top of the scroll made the list jump. The expanded
    /// header's code stays for now so the change is one line to undo.
    private var isSessionHeaderCollapsed: Bool { true }

    private func setSessionHeaderCollapsed(_ collapsed: Bool) {
        guard collapsed != isSessionHeaderCollapsed else { return }
        actionFeedback += 1

        withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
            if collapsed {
                // Scrolled: hand back to the scroll. At the top: pin the pill.
                if isScrolledPastSummary { keepsSummaryExpanded = false }
                else if !isSummaryPinnedCollapsed { workoutSummaryState.collapsedWorkouts.insert(workoutSummaryKey) }
            } else {
                if isSummaryPinnedCollapsed { workoutSummaryState.collapsedWorkouts.remove(workoutSummaryKey) }
                if isScrolledPastSummary { keepsSummaryExpanded = true }
            }
        }
    }

    /// Band 0 is the top, 2 is scrolled; 1 between them changes nothing, so the
    /// summary doesn't flicker at the threshold.
    private func updateSummaryForScroll(_ band: Int) {
        // Nothing swaps at the top of the scroll any more (build 137), so no state changes here.
        guard !isSessionHeaderCollapsed else { return }
        let scrolled: Bool
        switch band {
        case 0: scrolled = false
        case 2: scrolled = true
        default: return
        }
        guard scrolled != isScrolledPastSummary else { return }
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
            isScrolledPastSummary = scrolled
            if !scrolled { keepsSummaryExpanded = false }
        }
    }

    private var watchSyncBanner: some View {
        let color = watchSyncColor
        let showsMetrics = showsWatchMetrics

        return HStack(spacing: 9) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
                .accessibilityLabel(showsMetrics ? "Watch connected" : watchSyncTitle)
            if showsMetrics {
                WorkoutWatchMetricsView(store: watchConnection.liveMetrics, workoutID: workout.uuid,
                                        morphNamespace: summaryMorph)
            } else {
                Text(watchSyncTitle)
                    .font(.subheadline)
                    .lineLimit(usesAccessibilityHeaderLayout ? 2 : 1)
                    .minimumScaleFactor(0.85)
            }
            Spacer()
            if !showsMetrics {
                Image(systemName: "applewatch")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }

            Button {
                setSessionHeaderCollapsed(!isSessionHeaderCollapsed)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(isSessionHeaderCollapsed ? 180 : 0))
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .controlSize(.small)
            .frame(width: LiteweightTheme.controlHeight, height: LiteweightTheme.controlHeight)
            .contentShape(Circle())
            .accessibilityLabel(isSessionHeaderCollapsed ? "Expand workout summary" : "Collapse workout summary")
        }
        .padding(.leading, LiteweightTheme.horizontalPadding)
        .padding(.trailing, LiteweightTheme.horizontalPadding)
        .frame(height: watchSyncBannerHeight)
    }

    private var workoutSummary: some View {
        let work = workMetric
        return Group {
            if usesAccessibilityHeaderLayout {
                VStack(spacing: 6) {
                    workoutDurationSummary
                    HStack(spacing: 8) {
                        accessibleSummaryRow(work.label, value: work.title, tint: work.tint)
                        watchStatusBadge
                    }
                    workoutSetsSummary
                }
            } else {
                GeometryReader { proxy in
                    // Duration/volume need more room than the set count. Explicit
                    // columns and gutters keep changing numbers inside their column.
                    let mapWidth: CGFloat = 64
                    let metricWidth = max(0, proxy.size.width - mapWidth - 36)
                    HStack(alignment: .top, spacing: 12) {
                        workoutDurationSummary
                            .summaryMorph("duration", in: summaryMorph)
                            .frame(width: metricWidth * 0.43, alignment: .leading)
                        summaryValue(work.label, work.number, tint: work.tint, unit: work.unit,
                                     numericValue: work.label == "Volume" ? work.volume : nil)
                            .summaryMorph("volume", in: summaryMorph)
                            .frame(width: metricWidth * 0.41, alignment: .leading)
                        workoutSetsSummary
                            .summaryMorph("sets", in: summaryMorph)
                            .frame(width: metricWidth * 0.16, alignment: .leading)
                        liveMuscleMap
                            .frame(width: mapWidth)
                            // In the summary's side margin, clear of the figures.
                            .overlay(alignment: .topTrailing) { watchStatusBadge.offset(x: 12, y: -2) }
                    }
                    .frame(height: proxy.size.height, alignment: .top)
                }
            }
        }
        .padding(.horizontal, LiteweightTheme.horizontalPadding)
        .padding(.vertical, workoutSummaryVerticalPadding)
    }

    /// Keep the summary collapse action available when the idle sync line is hidden.
    private var workoutSetsSummary: some View {
        Group {
            if showsWatchSyncBanner {
                setsSummaryValue
            } else {
                Button { setSessionHeaderCollapsed(true) } label: {
                    setsSummaryValue
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Collapse workout summary")
                .accessibilityValue("\(workout.numberOfCompletedSets) sets")
            }
        }
    }

    private var setsSummaryValue: some View {
        Group {
            if usesAccessibilityHeaderLayout {
                HStack(spacing: 6) {
                    accessibleSummaryRow("Sets", value: "\(workout.numberOfCompletedSets)", tint: LiteweightTheme.metricSets)
                    if !showsWatchSyncBanner {
                        Image(systemName: "chevron.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LiteweightTheme.secondaryText)
                            .accessibilityHidden(true)
                    }
                }
            } else {
                summaryValue(
                    "Sets", "\(workout.numberOfCompletedSets)", tint: LiteweightTheme.metricSets,
                    systemImage: showsWatchSyncBanner ? nil : "chevron.up",
                    numericValue: Double(workout.numberOfCompletedSets)
                )
                .frame(minHeight: LiteweightTheme.controlHeight)
                .contentShape(Rectangle())
            }
        }
    }

    /// Only the clock refreshes each second. Metrics and the two muscle paths
    /// refresh when the model changes, rather than on every clock tick.
    private var workoutDurationSummary: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { _ in
            let title = workoutDurationTitle
            Button(action: { activeSheet = .workoutTime }) {
                if usesAccessibilityHeaderLayout {
                    accessibleSummaryRow("Duration", value: title, tint: LiteweightTheme.metricTime)
                } else {
                    summaryValue("Duration", title, tint: LiteweightTheme.metricTime, systemImage: "pencil", ticks: true)
                        .frame(minHeight: LiteweightTheme.controlHeight)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit workout duration")
            .accessibilityValue(title)
        }
    }

    private func accessibleSummaryRow(_ title: String, value: String, tint: Color) -> some View {
        WorkoutSummaryAccessibleRow(label: title, value: value, tint: tint)
    }

    private var collapsedWorkoutSummaryPill: some View {
        let work = workMetric
        let volume = collapsedVolume(work)
        let sets = collapsedSets
        let volumeTitle = work.title
        let setCount = workout.numberOfCompletedSets
        return Button(action: { activeSheet = .workoutTime }) {
            HStack(spacing: 10) {
                collapsedSummaryContent(volume: volume, sets: sets)

                pillWatchStatus
            }
            .font(.caption)
            .contentTransition(reduceMotion ? .opacity : .numericText())
            .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: volumeTitle)
            .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: setCount)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(LiteweightPillShape())
        }
        .buttonStyle(.plain)
        // The opaque backing prevents labels in scrolling cards bleeding through.
        .background(LiteweightTheme.surface, in: LiteweightPillShape())
        .liteweightLiquidGlassPill(tint: .clear)
        // At accessibility sizes the four stacked lines make the pill tall; its shape turns to
        // rounded corners there, so the clip no longer cuts off the clock's first digit.
        .clipShape(LiteweightPillShape())
        .shadow(color: LiteweightTheme.outline.opacity(0.16), radius: 16, x: 0, y: 7)
        .accessibilityRepresentation {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let vitals = collapsedSummaryVitals(at: context.date)
                Button("Edit workout duration", action: { activeSheet = .workoutTime })
                    .accessibilityValue(
                        ["\(workoutDurationTitle), \(volumeTitle), \(setCount) \(setCount == 1 ? "set" : "sets")",
                         vitals.heartRate.map { "\($0) beats per minute" },
                         vitals.energy.map { "\($0) active kilocalories" }]
                            .compactMap { $0 }
                            .joined(separator: ", ")
                    )
            }
        }
    }

    /// Fresh vitals choose the fit layout; the model's metric views are already built.
    private func collapsedSummaryContent(volume: LiteweightMetricValue, sets: LiteweightMetricValue) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let durationTitle = workoutDurationTitle
            let (heartRate, energy) = collapsedSummaryVitals(at: context.date)
            let hasVitals = heartRate != nil || energy != nil

            Group {
                if usesAccessibilityHeaderLayout {
                    // Two readings to a line keeps the pill half as tall (2026-12-04);
                    // at the largest sizes the clock keeps its partner, shrinking a little, and
                    // the rest stack: three lines at most.
                    let clock = Text(durationTitle)
                        .font(.liteweightMetric(.subheadline, weight: .semibold))
                        .foregroundStyle(LiteweightTheme.metricTime)
                        .contentTransition(.identity)
                        // An hour or more ("1:11:06") shrinks further rather than losing its seconds.
                        .minimumScaleFactor(0.6)
                    let vitals = collapsedVitals(heartRate: heartRate, energy: energy, morphs: false)
                    ViewThatFits(in: .horizontal) {
                        VStack(alignment: .leading, spacing: 2) {
                            accessibleSummaryPair(clock, sets)
                            if hasVitals { accessibleSummaryPair(volume, vitals) } else { volume }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            accessibleSummaryPair(clock, sets)
                            volume
                            if hasVitals { vitals }
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    // The vitals replace the dots so the row doesn't reflow as numbers grow.
                    // If the type is too large for them, they give way to the expanded header.
                    // Only the row meant to show carries the morph IDs, so the two
                    // candidates never both claim them.
                    // Time and totals lead; the Watch's readings sit at the far edge. If the
                    // type is too large for both, the readings give way.
                    ViewThatFits(in: .horizontal) {
                        if hasVitals {
                            HStack(spacing: 0) {
                                collapsedSummaryRow(durationTitle, volume: volume, sets: sets,
                                                    heartRate: nil, energy: nil, showsDots: false, morphs: false)
                                Spacer(minLength: 12)
                                collapsedVitals(heartRate: heartRate, energy: energy, morphs: false)
                            }
                        }
                        collapsedSummaryRow(durationTitle, volume: volume, sets: sets,
                                            heartRate: nil, energy: nil, showsDots: false, morphs: false)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: heartRate == nil)
            .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: energy == nil)
        }
    }

    private func accessibleSummaryPair(_ leading: some View, _ trailing: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            leading
            Spacer(minLength: 16)
            trailing
        }
    }

    private func collapsedSummaryVitals(at date: Date) -> (heartRate: String?, energy: String?) {
        let metrics = watchConnection.liveMetrics.latest.flatMap { $0.workoutID == workout.uuid ? $0 : nil }
        let heartRate = metrics?.currentHeartRate(at: date)
            .map { $0.formatted(.number.precision(.fractionLength(0))) }
        let energy = metrics?.currentActiveEnergy(at: date)
            .map { $0.formatted(.number.precision(.fractionLength(0))) }
        return (heartRate, energy)
    }

    private func collapsedSummaryRow(
        _ durationTitle: String,
        volume: LiteweightMetricValue,
        sets: LiteweightMetricValue,
        heartRate: String?,
        energy: String?,
        showsDots: Bool,
        morphs: Bool
    ) -> some View {
        HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(durationTitle)
                    .font(.liteweightMetric(.body, weight: .bold))
                    .foregroundStyle(LiteweightTheme.metricTime)
                    .contentTransition(.identity)
                // Tapping the pill edits the duration, as the big summary's pencil did.
                Image(systemName: "pencil")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(LiteweightTheme.metricTime.opacity(0.7))
            }
            .summaryMorph(morphs ? "duration" : nil, in: summaryMorph)
            if showsDots { collapsedSummaryDot }
            volume
                .summaryMorph(morphs ? "volume" : nil, in: summaryMorph)
            if showsDots { collapsedSummaryDot }
            sets
                .summaryMorph(morphs ? "sets" : nil, in: summaryMorph)
            if heartRate != nil || energy != nil {
                collapsedVitals(heartRate: heartRate, energy: energy, morphs: morphs)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    /// What the big summary's Watch line said, as one symbol at the pill's far edge.
    @ViewBuilder
    private var pillWatchStatus: some View {
        if showsWatchSyncWarning && !showsWatchMetrics {
            Image(systemName: "applewatch")
                .font(.caption.weight(.semibold))
                .foregroundStyle(LiteweightTheme.warning)
                .accessibilityLabel(watchSyncTitle)
        } else {
            watchStatusBadge
        }
    }

    private var collapsedSummaryDot: some View {
        Text("•")
            .foregroundStyle(.tertiary)
    }

    private func collapsedVitals(heartRate: String?, energy: String?, morphs: Bool) -> some View {
        HStack(spacing: 6) {
            if let heartRate {
                collapsedVital(heartRate, symbol: "heart.fill", tint: LiteweightTheme.metricHeartRate)
                    .summaryMorph(morphs ? "heartRate" : nil, in: summaryMorph)
            }
            if let energy {
                collapsedVital(energy, symbol: "flame.fill", tint: LiteweightTheme.metricEnergy)
                    .summaryMorph(morphs ? "energy" : nil, in: summaryMorph)
            }
        }
    }

    private func collapsedVital(_ number: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
            Text(number)
                .font(.liteweightMetric(.subheadline, weight: .semibold))
        }
        .foregroundStyle(tint)
    }

    private func collapsedVolume(_ work: WorkMetric) -> LiteweightMetricValue {
        LiteweightMetricValue(
            value: work.number, unit: work.unit,
            style: .subheadline, weight: .semibold, unitStyle: .caption,
            tint: work.tint
        )
    }

    private var collapsedSets: LiteweightMetricValue {
        let setCount = workout.numberOfCompletedSets
        return LiteweightMetricValue(
            value: "\(setCount)", unit: setCount == 1 ? "set" : "sets",
            style: .subheadline, weight: .semibold, unitStyle: .caption,
            tint: LiteweightTheme.metricSets
        )
    }

    private func summaryValue(
        _ label: String,
        _ value: String,
        tint: Color,
        unit: String? = nil,
        systemImage: String? = nil,
        ticks: Bool = false,
        numericValue: Double? = nil
    ) -> some View {
        WorkoutSummaryMetric(label: label, value: value, tint: tint, unit: unit,
                             systemImage: systemImage, ticks: ticks, numericValue: numericValue)
    }

    private var completedExerciseMuscles: (primary: [Muscle], secondary: [Muscle]) {
        WorkoutSummaryMuscleFigure.muscles(in: workoutExercises, catalog: exerciseStore.exercises)
    }

    private var liveMuscleMap: some View {
        WorkoutSummaryMuscleFigure(muscles: completedExerciseMuscles, height: muscleMapHeight)
    }

    /// The Watch's state while the line above the summary is hidden.
    @ViewBuilder
    private var watchStatusBadge: some View {
        if let status = watchStatusSymbol {
            Image(systemName: status.systemImage)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(status.tint)
                .accessibilityElement()
                .accessibilityLabel("Apple Watch")
                .accessibilityValue(status.value)
        }
    }

    private var showsWorkoutTitle: Bool { workout.title != nil || keepsTitleField }

    private var workoutTitleField: some View {
        LoggerTextField(suggestedWorkoutTitle, text: loggerActions.titleBinding, fitsText: !usesAccessibilityHeaderLayout)
            .equatable()
            .font(.headline)
            .accessibilityLabel("Workout title")
            .onAppear { keepsTitleField = true }
    }

    @ViewBuilder
    private var workoutMetadata: some View {
        // The title is in the top bar, except at the largest text sizes, where the bar has no room for it.
        let showsTitle = usesAccessibilityHeaderLayout && showsWorkoutTitle
        if showsTitle || workout.comment != nil || workout.wasStartedOnWatch || keepsNotesField {
            VStack(spacing: 0) {
                if workout.wasStartedOnWatch {
                    Label("Also on Apple Watch", systemImage: "applewatch")
                        .font(.subheadline)
                        .foregroundStyle(LiteweightTheme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                }
                if showsTitle {
                    workoutTitleField
                        .padding(.vertical, 11)
                }
                if workout.comment != nil || keepsNotesField {
                    LoggerTextField("Workout notes", text: loggerActions.commentBinding)
                        .equatable()
                        .font(.subheadline)
                        .foregroundColor(LiteweightTheme.secondaryText)
                        .padding(.vertical, 11)
                        .onAppear { keepsNotesField = true }
                }
            }
            .padding(.horizontal, LiteweightTheme.horizontalPadding)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private var emptyWorkoutState: some View {
        if workout.wasStartedOnWatch {
            ContentUnavailableView {
                Label("Waiting for Apple Watch…", systemImage: "applewatch")
            } description: {
                Text("Your workout is running on Apple Watch. Exercises and logged sets appear here as they sync.")
            } actions: {
                Button("Add Exercises") { showingExerciseSelector = true }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 24)
        } else if recentExerciseSuggestions.isEmpty {
            originalEmptyWorkoutState
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Tap to add · uses your last weights")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LiteweightTheme.secondaryText)
                    .padding(.horizontal, 10)

                VStack(spacing: 0) {
                    ForEach(recentExerciseSuggestions) { suggestion in
                        recentExerciseRow(suggestion)
                    }
                }
                .padding(.vertical, 4)
                .background(LiteweightTheme.surface, in: RoundedRectangle(
                    cornerRadius: LiteweightTheme.heroCornerRadius, style: .continuous
                ))

                Button { showingExerciseSelector = true } label: {
                    // No extra padding: the same height as Options and Discard below it (build 139).
                    Text("Browse All Exercises")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .tint(LiteweightTheme.accent)
            }
            .padding(.horizontal, loggerHorizontalInset)
            .padding(.top, 16)
        }
    }

    private var originalEmptyWorkoutState: some View {
        ContentUnavailableView {
            Label("Start with an Exercise", systemImage: "figure.strengthtraining.traditional")
        } description: {
            Text("Add exercises, then log weight, reps, and effort directly on this screen.")
        } actions: {
            Button("Add Exercises") { showingExerciseSelector = true }
                .liteweightProminentGlassButtonStyle()
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 24)
    }

    private func recentExerciseRow(_ suggestion: RecentExerciseSuggestion) -> some View {
        Button {
            _ = applyExerciseSelection([suggestion.exercise])
        } label: {
            HStack(spacing: 12) {
                ExerciseDiagramThumbnail(exercise: suggestion.exercise, size: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(suggestion.exercise.title)
                        .font(.headline)
                        .foregroundStyle(LiteweightTheme.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(recentExerciseSubtitle(suggestion))
                        .font(.liteweightMetric(.subheadline, weight: .regular))
                        .foregroundStyle(LiteweightTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "plus")
                    .font(.body.weight(.bold))
                    .foregroundStyle(LiteweightTheme.accent)
                    .frame(width: 34, height: 34)
                    .background(LiteweightTheme.accentSoft, in: Circle())
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: LiteweightTheme.controlHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(suggestion.exercise.title)")
        .accessibilityValue(recentExerciseSubtitle(suggestion))
        .accessibilityHint("Fills values from the preceding set or your last session")
    }

    private func recentExerciseSubtitle(_ suggestion: RecentExerciseSuggestion) -> String {
        let date = ExerciseRecencyCaption.title(for: suggestion.date)
        if let duration = suggestion.duration {
            return "\(date) · \(suggestion.setCount) × \(restTimerTimeText(duration))"
        }
        let weight = WeightUnit.format(weight: suggestion.topWeight, from: .metric, to: settingsStore.weightUnit)
        return "\(date) · \(suggestion.setCount) × \(weight) × \(suggestion.repetitions)"
    }

    private func refreshRecentExerciseSuggestions() {
        guard workoutExercises.isEmpty else { return }
        let existingIDs = Set(workoutExercises.compactMap(\.exerciseUuid))
        let candidates = AddExercisesSheet.loadRecentExercises(
            context: managedObjectContext, exercises: exerciseStore.shownExercises
        ).filter { !existingIDs.contains($0.uuid) }.prefix(5)

        // At most five latest-session fetches, outside body evaluation. Never scan history.
        recentExerciseSuggestions = candidates.compactMap { exercise in
            let request = WorkoutExercise.historyFetchRequest(of: exercise.uuid)
            request.fetchLimit = 1
            request.relationshipKeyPathsForPrefetching = ["workout", "workoutSets"]
            guard let history = try? managedObjectContext.fetch(request).first,
                  let date = history.workout?.start else { return nil }
            let sets = workoutSets(for: history).filter(\.isCompleted)
            guard let topSet = sets.max(by: { lhs, rhs in
                lhs.weightValue == rhs.weightValue
                    ? lhs.repetitionsValue < rhs.repetitionsValue
                    : lhs.weightValue < rhs.weightValue
            }) else { return nil }
            let duration = sets.allSatisfy { $0.durationValue != nil && $0.distanceValue == nil }
                ? sets.compactMap(\.durationValue).max() : nil
            return RecentExerciseSuggestion(
                exercise: exercise, date: date, setCount: sets.count,
                topWeight: topSet.weightValue, repetitions: Int(topSet.repetitionsValue), duration: duration
            )
        }
    }

    private func exerciseCardGroup(
        _ group: ExerciseCardGroup, focusedSetID: NSManagedObjectID?, preferences: SetTrackingPreferences,
        activeRestExerciseID: NSManagedObjectID?, currentExerciseIDs: Set<NSManagedObjectID>,
        upNextExerciseID: NSManagedObjectID?, actions: LoggerActions
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if group.isSuperset {
                Label("SUPERSET", systemImage: "link")
                    .font(.footnote.bold())
                    .foregroundStyle(LiteweightTheme.accent)
                    .padding(.leading, 6)
                    .padding(.bottom, 4)
            }
            VStack(spacing: 6) {
                ForEach(Array(group.exercises.enumerated()), id: \.element.objectID) { index, exercise in
                    let input = loggerExerciseInput(for: exercise, preferences: preferences)
                    let setIDs = Set(input.sets.map { $0.set.objectID })
                    let focusedID = focusedSetID.flatMap { setIDs.contains($0) ? $0 : nil }
                    let pendingID = holdsCompletionLayout ? pendingCompletion?.set.objectID : nil
                    let completionID = pendingID.flatMap { setIDs.contains($0) ? $0 : nil }
                    let readyID = restReadySetID.flatMap { setIDs.contains($0) ? $0 : nil }
                    let isCurrent = currentExerciseIDs.contains(exercise.objectID)
                    let isOpenedByHand = !isCurrent && openedExerciseIDs.contains(exercise.objectID)
                    LoggerExerciseCard(
                        workoutExercise: exercise, input: input,
                        fold: LoggerCardFold(
                            isFolded: LoggerFold.isFolded(
                                isCurrent: isCurrent, isOpenedByHand: isOpenedByHand, hasSets: !input.sets.isEmpty
                            ),
                            isOpenedByHand: isOpenedByHand, isCurrent: isCurrent,
                            isUpNext: upNextExerciseID == exercise.objectID
                        ),
                        supersetLetter: group.isSuperset ? supersetLetter(at: index) : nil,
                        focusedSetID: focusedID, pendingCompletionSetID: completionID,
                        pendingSuggestion: completionID == nil ? nil : pendingCompletion?.suggestion,
                        restReadySetID: readyID, restReadyPulse: readyID == nil ? 0 : restReadyPulse,
                        loggerViewport: focusedID == nil ? .zero : visibleLoggerViewport,
                        openSwipeSetID: openSwipeSetID.flatMap { setIDs.contains($0) ? $0 : nil },
                        showsRestRuler: restTimerEditorExercise?.objectID == exercise.objectID,
                        timer: activeRestExerciseID == exercise.objectID ? restPillTimerSnapshot : nil,
                        rest: isRestPillVisible && restPillExerciseID == exercise.objectID
                            ? LoggerRestPresentation(
                                timer: restPillTimerSnapshot, setID: restPillSetID,
                                showsRuler: showsRunningRestRuler, ringPulses: restRingPulses,
                                highlighted: restStripHighlighted, highlightRequest: restStripHighlightRequest,
                                tipGeneration: tipGeneration
                            ) : nil,
                        actions: actions
                    )
                    .equatable()
                }
            }
            .padding(.leading, group.isSuperset ? 10 : 0)
            .overlay(alignment: .leading) {
                if group.isSuperset {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(LiteweightTheme.accent)
                        .frame(width: 4)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, loggerHorizontalInset)
        .padding(.top, 10)
    }

    private func loggerExerciseInput(
        for workoutExercise: WorkoutExercise, preferences: SetTrackingPreferences
    ) -> LoggerExerciseInput {
        let exercise = workoutExercise.exerciseUuid.flatMap { exerciseStore.exercisesByUUID[$0] }
        let plan = cachedRoutineNoteSource(for: workoutExercise)
        let planNote = plan?.comment?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sets = workoutSets(for: workoutExercise).map { set in
            let entry = set.uuid.flatMap { preferences.loggerFields?[$0.uuidString] }
            let targets = entry?.targets ?? .init(repetitions: workout.plan == nil ? nil
                : (set.maxTargetRepetitionsValue.map(Int.init) ?? set.minTargetRepetitionsValue.map(Int.init)))
            return LoggerSetSnapshot(set, fields: entry?.fields ?? [], targets: targets)
        }
        let defaultRest = settingsStore.restTime(for: exercise?.type)
        return LoggerExerciseInput(
            exerciseID: workoutExercise.exerciseUuid, exercise: exercise, sets: sets,
            history: latestHistorySets(for: workoutExercise).map { LoggerSetSnapshot($0) },
            prefillHistory: !settingsStore.prefillPreviousValues ? []
                : (prefillHistorySetsByExercise[workoutExercise.objectID] ?? []).map { LoggerSetSnapshot($0) },
            trackingOverride: workoutExercise.exerciseUuid.flatMap { preferences.overrides[$0.uuidString]?.type },
            exerciseNote: ExerciseNotes.note(for: workoutExercise.exerciseUuid),
            planNote: planNote?.isEmpty == false ? planNote : nil, workoutNote: workoutExercise.comment,
            canEditPlanNote: plan != nil,
            restDuration: workoutExercise.restTimerDurationValue ?? defaultRest,
            hasCustomRest: workoutExercise.restTimerDurationValue != nil,
            weightUnit: settingsStore.weightUnit, logRPE: settingsStore.logRPE,
            showPlateCalculator: settingsStore.showPlateCalculator, showWarmUpCalculator: settingsStore.showWarmUpCalculator,
            showsRecords: settingsStore.personalRecordAlerts
        )
    }

    /// The rows of the reorder mode, with the letters and checks the cards have.
    private var arrangeItems: [LoggerArrangeItem] {
        exerciseCardGroups.flatMap { group in
            group.exercises.enumerated().map { index, workoutExercise in
                let exercise = workoutExercise.exerciseUuid.flatMap { exerciseStore.exercisesByUUID[$0] }
                let sets = workoutSets(for: workoutExercise)
                let completed = sets.filter(\.isCompleted).count
                let count = LoggerFold.metaTitle(
                    setCount: sets.count, completedCount: completed, volumeTitle: nil, restTitle: nil
                )
                return LoggerArrangeItem(
                    id: workoutExercise.objectID, exercise: exercise, title: exercise?.title ?? "Unknown Exercise",
                    detail: workoutExercise.supersetUuid == nil ? count : "\(count) · Superset",
                    isFinished: !sets.isEmpty && completed == sets.count,
                    supersetLetter: group.isSuperset ? supersetLetter(at: index) : nil
                )
            }
        }
    }

    private func supersetLetter(at index: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return index < letters.count ? String(letters[index]) : String(index + 1)
    }

    private var activeRestTimerExercise: WorkoutExercise? {
        guard restTimerStore.restTimerRemainingTime != nil else { return nil }

        return workoutExercises.max { lhs, rhs in
            latestCompletedSetDate(in: lhs) < latestCompletedSetDate(in: rhs)
        } ?? workoutExercises.first
    }

    private func latestCompletedSetDate(in workoutExercise: WorkoutExercise) -> Date {
        workoutSets(for: workoutExercise)
            .compactMap(\.completedAt)
            .max() ?? .distantPast
    }

    private var restPillTimerSnapshot: RestPillTimerSnapshot {
        RestPillTimerSnapshot(
            end: restTimerStore.restTimerEnd,
            duration: restTimerStore.restTimerDuration,
            isPaused: restTimerStore.isPaused,
            pausedRemaining: restTimerStore.isPaused ? restTimerStore.restTimerRemainingTime : nil
        )
    }

    private var restPillTransition: AnyTransition {
        reduceMotion ? .opacity : .liteweightUnfold
    }

    private var visibleLoggerViewport: CGRect {
        let topInset = isSessionHeaderCollapsed ? collapsedSummaryClearance : 0
        return CGRect(x: loggerViewport.minX, y: loggerViewport.minY + topInset,
                      width: loggerViewport.width, height: max(0, loggerViewport.height - topInset))
    }

    /// External timer changes keep their existing presentation. A local log
    /// inserts the strip with the focus/scroll transaction instead of this task.
    @MainActor
    private func updateRestPillPresentation() async {
        guard pendingCompletion == nil else { return }
        let snapshot = restPillTimerSnapshot
        guard let remaining = restTimerStore.restTimerRemainingTime, remaining > 0,
              let exercise = activeRestTimerExercise else {
            withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
                isRestPillVisible = false
                showsRunningRestRuler = false
            }
            return
        }

        guard !Task.isCancelled else { return }

        restRingPulses = false
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
            restPillExerciseID = exercise.objectID
            restPillSetID = workoutSets(for: exercise)
                .filter(\.isCompleted)
                .max { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }?
                .objectID
            isRestPillVisible = true
        }

        guard !snapshot.isPaused, let end = snapshot.end else { return }
        do {
            try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
        } catch { return }
        guard !Task.isCancelled, restPillTimerSnapshot == snapshot else { return }

        // Pulse during removal, without holding the pill or delaying the next action.
        restEndFeedback += 1
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
            restRingPulses = true
        }
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
            isRestPillVisible = false
            showsRunningRestRuler = false
        }
    }

    private var activeRestTimerContent: some View {
        VStack(spacing: 10) {
            VStack(spacing: 0) {
                activeRestTimerStrip
                    .scaleEffect(reduceMotion || !restStripHighlighted ? 1 : 1.03)
                    .opacity(reduceMotion && restStripHighlighted ? 0.7 : 1)
                // In the layout, not a bubble: right after Log Set the RPE sheet may be up.
                LiteweightInlineTip(tip: RestTimerTip(generation: tipGeneration), arrowEdge: .top, topSpacing: 8)
            }
            if showsRunningRestRuler {
                RestLengthRuler(value: Binding(
                    get: { restTimerStore.restTimerDuration ?? 90 }, set: { _ in }
                )) { duration in
                    if restTimerStore.setTotalRestLength(duration) { restLengthClampFeedback += 1 }
                    WorkoutLiveActivityManager.shared.refreshRestTimer(for: workout)
                }
                .transition(restPillTransition)
            }
        }
        .id("active-rest-strip")
        .task(id: restStripHighlightRequest) {
            guard restStripHighlightRequest > 0 else { return }
            withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
                restStripHighlighted = true
            }
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
                restStripHighlighted = false
            }
        }
    }

    @ViewBuilder
    private var activeRestTimerStrip: some View {
        if restTimerIsCounting {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                activeRestTimerStripContent
            }
        } else {
            activeRestTimerStripContent
        }
    }

    private var activeRestTimerStripContent: some View {
        let memory = restStripMemory
        if let live = restTimerStore.restTimerRemainingTime {
            memory.remaining = live
            memory.duration = restTimerStore.restTimerDuration ?? 0
            memory.end = restTimerStore.isPaused ? nil : restTimerStore.restTimerEnd
        } else if let end = memory.end, end <= Date() {
            memory.remaining = 0
        }
        let remaining = memory.remaining
        let duration = memory.duration
        let countdown = restTimerCountdownText(remaining)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                activeRestTimerReadout(remaining: remaining, duration: duration, countdown: countdown)
                activeRestTimerControls
            }
            VStack(alignment: .leading, spacing: 8) {
                activeRestTimerReadout(remaining: remaining, duration: duration, countdown: countdown)
                activeRestTimerControls
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(
            restTimerStore.isPaused ? LiteweightTheme.warning.opacity(0.18) : LiteweightTheme.metricTimeContainer,
            in: RoundedRectangle(cornerRadius: LiteweightTheme.heroCornerRadius, style: .continuous)
        )
        .animation(LiteweightMotion.preferred(LiteweightMotion.fade, reduceMotion: reduceMotion), value: restTimerStore.isPaused)
    }

    private func activeRestTimerReadout(remaining: TimeInterval, duration: TimeInterval, countdown: String) -> some View {
        Button {
            actionFeedback += 1
            RestTimerTip(generation: tipGeneration).invalidate(reason: .actionPerformed)
            withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
                showsRunningRestRuler.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                LiteweightRestRing(progress: duration > 0 ? remaining / duration : 0, duration: duration, tint: restTimerTint)
                    .scaleEffect(reduceMotion || !restRingPulses ? 1 : 1.12)
                    .opacity(reduceMotion && restRingPulses ? 0.5 : 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(countdown)
                        .font(.liteweightMetric(.title3))
                        .foregroundStyle(restTimerTint)
                        .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
                        .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: restPillTimerSnapshot)
                    Text("Rest of \(restTimerTimeText(duration))")
                        .font(.caption2)
                        .foregroundStyle(restTimerTint)
                }
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
            }
            .frame(minHeight: LiteweightTheme.controlHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(restTimerStore.isPaused ? "Rest timer paused" : "Rest timer")
        .accessibilityValue("\(countdown) remaining of \(restTimerTimeText(duration))")
        .accessibilityHint("Shows rest length")
    }

    private var activeRestTimerControls: some View {
        HStack(spacing: 0) {
            activeTimerControl(title: "−15", label: "Subtract 15 seconds") {
                adjustActiveRestTimer(by: -15)
            }
            Spacer(minLength: 4)
            activeTimerControl(
                systemImage: restTimerStore.isPaused ? "play.fill" : "pause.fill",
                label: restTimerStore.isPaused ? "Resume rest timer" : "Pause rest timer",
                tint: restTimerTint
            ) {
                restTimerStore.isPaused ? restTimerStore.resume() : restTimerStore.pause()
                WorkoutLiveActivityManager.shared.refreshRestTimer(for: workout)
            }
            Spacer(minLength: 4)
            activeTimerControl(title: "+15", label: "Add 15 seconds") {
                adjustActiveRestTimer(by: 15)
            }
            Spacer(minLength: 4)
            activeTimerControl(systemImage: "forward.end.fill", label: "Skip rest", action: stopActiveRestTimer)
        }
        .frame(minWidth: LiteweightTheme.iconButtonSize * 4 + 12)
    }

    private func restTimerTimeText(_ remaining: TimeInterval) -> String {
        restTimerText(abs(remaining.rounded(.up)))
    }

    private func restTimerCountdownText(_ remaining: TimeInterval) -> String {
        restTimerTimeText(max(remaining, 0))
    }

    private func activeTimerControl(
        title: String = "",
        systemImage: String? = nil,
        label: String,
        tint: Color = LiteweightTheme.primaryText,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            actionFeedback += 1
            action()
        } label: {
            Group {
                if let systemImage {
                    Image(systemName: systemImage)
                } else {
                    Text(title)
                }
            }
            .font(.liteweightMetric(.caption))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(width: LiteweightTheme.iconButtonSize, height: LiteweightTheme.iconButtonSize)
            .background(LiteweightTheme.field, in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
        .accessibilityLabel(label)
    }

    private func adjustActiveRestTimer(by interval: TimeInterval) {
        restTimerStore.adjust(by: interval, feedback: true)
        WorkoutLiveActivityManager.shared.refreshRestTimer(for: workout)
    }

    private func stopActiveRestTimer() {
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
            showsRunningRestRuler = false
        }
        restTimerStore.cancel()
        WorkoutLiveActivityManager.shared.refreshRestTimer(for: workout)
    }

    private func toggleDefaultRestRuler(for workoutExercise: WorkoutExercise) {
        actionFeedback += 1
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
            restTimerEditorExercise = restTimerEditorExercise?.objectID == workoutExercise.objectID
                ? nil : workoutExercise
        }
    }

    private var finishWorkoutSheet: some View {
        NavigationStack {
            Form {
                finishHeaderSection
                finishSummarySection
                finishEffortSection
                finishSessionSection
                finishRecordsSection
                finishSyncSection
                finishTitleSection
                finishTimingSection
                finishNotesSection
                finishMediaSection
                finishExerciseSummarySection
                finishDiscardSection
            }
            .contentMargins(.horizontal, loggerHorizontalInset, for: .scrollContent)
            // The app icon's plates burst once over the top of the recap (build 121).
            .overlay(alignment: .top) {
                if !reduceMotion { FinishPlateConfetti() }
            }
            .safeAreaInset(edge: .bottom) {
                finishSaveButton
            }
            .navigationTitle("Workout Complete")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingFinishEditor = false }
                        .disabled(isFinishingWorkout)
                }
            }
        }
        .onAppear(perform: prepareFinishEditor)
        .alert("Workout Not Saved", isPresented: Binding(
            get: { persistenceError != nil && showingFinishEditor },
            set: { if !$0 { persistenceError = nil } }
        )) {
            Button("OK", role: .cancel) { persistenceError = nil }
        } message: {
            Text(persistenceError ?? "Please try again.")
        }
        .alert("Discard this workout?", isPresented: $showingFinishDiscardConfirmation) {
            Button("Discard Workout", role: .destructive) {
                showingFinishDiscardConfirmation = false
                cancelWorkout()
            }
            Button("Cancel", role: .cancel) { showingFinishDiscardConfirmation = false }
        } message: {
            Text("This workout and its logged sets will be permanently deleted.")
        }
        .onChange(of: finishMediaItem) { _, item in
            guard let item = item else { return }
            Task { await importFinishMedia(item) }
        }
        .sheet(isPresented: $showingVisibilityInfo) {
            finishVisibilityInfoSheet
        }
        .sheet(isPresented: $showingFinishStartDateEditor) {
            LiteweightDateTimePickerSheet(
                title: "Workout started",
                subtitle: "Duration stays the same; liteweight adjusts the finish time automatically.",
                initialDate: finishStartDate,
                range: Date.distantPast...Date()
            ) { newDate in
                finishStartDate = newDate
            }
        }
    }

    private var finishSaveButton: some View {
        Button(action: finishWorkout) {
            Text(isFinishingWorkout ? "Saving…" : "Save Workout")
                .font(.headline)
                .foregroundStyle(LiteweightTheme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(LiteweightTheme.accent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isLoadingFinishMedia || isFinishingWorkout)
        .opacity(isLoadingFinishMedia || isFinishingWorkout ? 0.5 : 1)
        .padding(.horizontal, loggerHorizontalInset)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var finishHeaderSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                // TEMPORARY: the plate mark stands in until the new logo (build 121).
                LiteweightPlateMark(scale: 1.3)
                    .frame(minWidth: 44, minHeight: 44)

                VStack(alignment: .leading, spacing: 4) {
                    Text(finishTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? suggestedWorkoutTitle : finishTitle)
                        .font(.title2.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(finishDateRange)
                        .font(.subheadline)
                        .foregroundStyle(LiteweightTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var finishDateRange: String {
        if Calendar.current.isDate(finishStartDate, inSameDayAs: finishEndDate) {
            return "\(finishStartDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · \(finishStartDate.formatted(date: .omitted, time: .shortened))–\(finishEndDate.formatted(date: .omitted, time: .shortened))"
        }
        return "\(finishStartDate.formatted(date: .abbreviated, time: .shortened))–\(finishEndDate.formatted(date: .abbreviated, time: .shortened))"
    }

    private var finishSummarySection: some View {
        Section {
            finishMetricsGrid
                .padding(.vertical, 6)
            // Under the totals, so it's seen before Save without scrolling.
            if finishOpenSetCount > 0 {
                Label(finishOpenSetCount == 1 ? "1 set isn’t checked off, so it won’t be saved."
                        : "\(finishOpenSetCount) sets aren’t checked off, so they won’t be saved.",
                      systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(LiteweightTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Session Summary")
        } footer: {
            Text("Review the session, then tap Save to add it to your history.")
        }
    }

    private var finishMetricsGrid: some View {
        // Two generous columns on a phone; accessibility sizes stack the metrics.
        // Values stay on screen without a horizontal scroll or shrinking numerals.
        let work = workMetric
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: usesAccessibilityHeaderLayout ? 240 : 140), alignment: .leading)],
            alignment: .leading,
            spacing: 16
        ) {
            finishMetric("Duration", value: LiteweightDurationFormat.title(finishDuration), color: LiteweightTheme.metricTime, index: 0)
            finishMetric(work.label, value: work.number, unit: work.unit, color: work.tint, index: 1)
            finishMetric("Sets", value: "\(finishRecap.setCount)", color: LiteweightTheme.metricSets, index: 2)
            finishMetric("Exercises", value: "\(finishRecap.exerciseCount)", color: LiteweightTheme.accent, index: 3)
            finishMetric("Avg RPE", value: finishRecap.averageRPE, color: LiteweightTheme.metricEffort, index: 4)
            // Gold is for achievements: the count turns gold once there is a record (build 121).
            finishMetric("Records", value: "\(finishRecap.records.count)",
                         color: finishRecap.records.isEmpty ? LiteweightTheme.metricRecord : LiteweightTheme.achievementText, index: 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func finishMetric(_ title: String, value: String, unit: String? = nil, color: Color, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(LiteweightTheme.primaryText)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    finishMetricValue(value, color: color)
                    if let unit { Text(unit).font(.subheadline).foregroundStyle(LiteweightTheme.secondaryText) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    finishMetricValue(value, color: color)
                    if let unit { Text(unit).font(.subheadline).foregroundStyle(LiteweightTheme.secondaryText) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value == "–" ? "No rated sets" : "\(value)\(unit.map { " \($0)" } ?? "")")
        .liteweightStaggeredEntrance(index: index)
    }

    private func finishMetricValue(_ value: String, color: Color) -> some View {
        Text(value)
            .font(.liteweightMetric(.title2))
            .foregroundStyle(color)
            .contentTransition(reduceMotion ? .opacity : .numericText())
            .fixedSize(horizontal: false, vertical: true)
            .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: value)
    }

    private var finishOpenSetCount: Int {
        workoutExercises.reduce(0) { $0 + workoutSets(for: $1).filter { !$0.isCompleted }.count }
    }

    private var finishSessionSection: some View {
        Section {
            if finishRecap.setCount == 0 {
                Text("No completed sets yet")
                    .foregroundStyle(LiteweightTheme.secondaryText)
            } else {
                LiteweightSessionStrip(
                    groups: finishRecap.groups,
                    accessibilityLabel: finishRecap.accessibilitySummary,
                    sessionStart: finishStartDate,
                    volumeUnit: settingsStore.weightUnit.unit.symbol
                )
                    .padding(.vertical, 6)
            }
        } header: {
            Text("Session")
        } footer: {
            Text("Volume bars compare the sets within each exercise. The thin bar shows when the exercise ran. Rest is the time before a set, counting 40 seconds of work when a set has no recorded duration.")
        }
    }

    @ViewBuilder
    private var finishRecordsSection: some View {
        if !finishRecap.records.isEmpty {
            Section("Personal Records") {
                ForEach(finishRecap.records) { record in
                    FinishWorkoutRecordRow(record: record)
                }
            }
        }
    }

    private var finishTitleSection: some View {
        Section {
            TextField(suggestedWorkoutTitle, text: $finishTitle)
                .textInputAutocapitalization(.words)
        } header: {
            Text("Title")
        } footer: {
            Text("Leave blank to keep \(suggestedWorkoutTitle).")
        }
    }

    private var suggestedWorkoutTitle: String {
        workout.generatedTitle(in: exerciseStore.exercises) ?? "Workout"
    }

    private var finishEffortSection: some View {
        Section {
            FinishWorkoutEffortControl(rating: sessionEffortSelection)
        } footer: {
            Text("Rate your overall session from 1 (easy) to 10 (all out), or leave it unrated.")
        }
    }

    /// Zero represents an unrated session; saving maps it to the model's nil value.
    private var sessionEffortSelection: Binding<Int> {
        Binding(
            get: { min(max(Int(sessionEffort.rounded()), 0), 10) },
            set: { sessionEffort = Double(min(max($0, 0), 10)) }
        )
    }

    private var finishNotesSection: some View {
        Section {
            TextField(
                "What went well? Add context for your future self…",
                text: workoutComment,
                axis: .vertical
            )
            .lineLimit(4...10)
        } header: {
            Text("Notes")
        }
    }

    private var finishMediaSection: some View {
        Section {
            if finishMediaURL != nil {
                finishMediaPreview
            }

            PhotosPicker(
                selection: $finishMediaItem,
                matching: .any(of: [.images, .videos]),
                photoLibrary: .shared()
            ) {
                Label(
                    finishMediaURL == nil ? "Add Photo or Video" : "Replace Media",
                    systemImage: finishMediaURL == nil ? "plus" : "arrow.triangle.2.circlepath"
                )
            }
            .disabled(isLoadingFinishMedia)

            if isLoadingFinishMedia {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Saving media…")
                        .foregroundStyle(.secondary)
                }
            }

            if let finishMediaError = finishMediaError {
                Text(finishMediaError)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Media")
        } footer: {
            Text("One photo or video per workout. It stays on this device.")
        }
    }

    private var finishMediaPreview: some View {
        HStack(spacing: 12) {
            Group {
                if finishMediaKind == .image,
                   let url = finishMediaURL,
                   let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: finishMediaKind == .video ? "video.fill" : "photo.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(.tertiarySystemFill))
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            Text(finishMediaKind == .video ? "Video attached" : "Photo attached")

            Spacer()

            Button("Remove", role: .destructive, action: removeFinishMedia)
                .buttonStyle(.borderless)
        }
    }

    private var finishTimingSection: some View {
        Section {
            Button {
                showingFinishStartDateEditor = true
            } label: {
                LabeledContent("Started", value: finishStartDate.formatted(date: .abbreviated, time: .shortened))
            }
        } header: {
            Text("Timing")
        } footer: {
            Text("Duration stays \(workoutClockText(finishDuration)); the finish time becomes \(finishEndDate.formatted(date: .omitted, time: .shortened)).")
        }
    }

    private var finishSyncSection: some View {
        Section {
            Toggle(isOn: $syncWithHealth) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sync with Apple Health")
                    Text(syncWithHealth ? "Exports when you save" : "Export off for this session")
                        .font(.caption)
                        .foregroundStyle(LiteweightTheme.secondaryText)
                }
            }
            .tint(LiteweightTheme.accent)

            Toggle("Update Linked Workout", isOn: $updateLinkedRoutine)
                .disabled(workout.plan == nil)
                .tint(LiteweightTheme.accent)

            Button {
                showingVisibilityInfo = true
            } label: {
                LabeledContent("Visibility", value: "Private")
            }
            .accessibilityHint("liteweight workouts are private. Tap to learn why.")
        } header: {
            Text("Saving")
        } footer: {
            Text(workout.plan == nil
                 ? "This session was not started from a saved workout."
                 : (updateLinkedRoutine ? "Completed weights and reps are written back to " : "Update Linked Workout writes completed weights and reps back to ")
                    + "\(workout.plan?.displayTitle ?? "the linked workout").")
        }
    }

    private var finishExerciseSummarySection: some View {
        Section("Exercises") {
            ForEach(workoutExercises) { workoutExercise in
                let exercise = workoutExercise.exercise(in: exerciseStore.exercises)
                HStack(spacing: 12) {
                    if let exercise = exercise {
                        ExerciseDiagramThumbnail(exercise: exercise, size: 38)
                    } else {
                        Circle()
                            .fill(Color(.tertiarySystemFill))
                            .frame(width: 38, height: 38)
                            .overlay(Image(systemName: "dumbbell.fill").foregroundStyle(.secondary))
                    }

                    Text(exercise?.title ?? "Unknown exercise")
                        .font(.headline)
                        .lineLimit(usesAccessibilityHeaderLayout ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text("\(workoutExercise.numberOfCompletedSets)")
                        .font(.liteweightMetric(.body))
                        .foregroundStyle(LiteweightTheme.metricSets)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(exercise?.title ?? "Unknown exercise"), \(workoutExercise.numberOfCompletedSets) completed sets")
            }
        }
    }

    private var finishDiscardSection: some View {
        Section {
            Button("Discard Workout", role: .destructive) {
                showingFinishDiscardConfirmation = true
            }
            .accessibilityHint("Permanently deletes this workout and its logged sets.")
        }
    }

    private var finishEndDate: Date {
        finishStartDate.addingTimeInterval(max(finishDuration, 0))
    }

    private var finishVisibilityInfoSheet: some View {
        LiteweightUtilitySheet(
            title: "Private by design",
            subtitle: "Visibility for every finished workout",
            systemImage: "lock.fill",
            onClose: { showingVisibilityInfo = false }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text("liteweight has no social feed or public profiles. Finished workouts are always saved as Private · Only you, so your training history stays on this device and in your personal backups.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Only you can see it")
                            .font(.subheadline.weight(.semibold))
                        Text("There is nothing else to publish or configure.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .foregroundStyle(LiteweightTheme.success)
                }

                Spacer(minLength: 0)
            }
            .padding(LiteweightTheme.horizontalPadding)
        }
        .presentationDetents([.height(360), .medium])
        .presentationDragIndicator(.visible)    }

    private var workoutDurationTitle: String { workoutClockText(workout.safeDuration) }

    private var completedTrackingSets: [WorkoutSet] {
        workoutExercises.flatMap { workoutSets(for: $0) }.filter(\.isCompleted)
    }
    /// The summary's work figure: label, number, unit and tint from one pass over the completed sets.
    /// As separate properties each one recomputed the workout's volume, several times per redraw.
    private struct WorkMetric {
        let label: String
        let number: String
        let unit: String?
        let tint: Color
        let volume: Double
        var title: String { [number, unit].compactMap { $0 }.joined(separator: " ") }
    }

    private var workMetric: WorkMetric {
        let completed = completedTrackingSets
        let volume = workout.trackedCompletedVolume
        let weightUnit = settingsStore.weightUnit
        let label: String
        if volume > 0 || completed.isEmpty { label = "Volume" }
        else if completed.contains(where: { $0.trackingType.usesDistance }) { label = "Distance" }
        else if completed.contains(where: { $0.trackingType.usesDuration }) { label = "Set Time" }
        else { label = "Reps" }
        let number: String
        let unit: String?
        switch label {
        case "Distance":
            let meters = completed.compactMap(\.distanceValue).reduce(0, +)
            number = WorkoutSet.distanceTitle(meters, weightUnit: weightUnit).components(separatedBy: " ").dropLast().joined(separator: " ")
            unit = WorkoutSet.distanceUnit(weightUnit)
        case "Set Time":
            number = SetTrackingType.durationText(completed.compactMap(\.durationValue).reduce(0, +))
            unit = nil
        case "Reps":
            number = String(completed.reduce(0) { $0 + Int($1.repetitionsValue) })
            unit = "reps"
        default:
            let displayWeight = WeightUnit.convert(weight: volume, from: .metric, to: weightUnit)
            number = weightUnit.displayNumberFormatter.string(from: NSNumber(value: displayWeight)) ?? "0"
            unit = weightUnit.unit.symbol
        }
        let tint = label == "Volume" ? LiteweightTheme.metricVolume
            : (label == "Reps" ? LiteweightTheme.metricSets : LiteweightTheme.metricTime)
        return WorkMetric(label: label, number: number, unit: unit, tint: tint, volume: volume)
    }

    private func workoutSets(for workoutExercise: WorkoutExercise) -> [WorkoutSet] {
        workoutExercise.sets
    }

    private func exerciseCommentBinding(for workoutExercise: WorkoutExercise) -> Binding<String> {
        Binding(
            get: { workoutExercise.comment ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                workoutExercise.comment = trimmed.isEmpty ? nil : value
                save()
            }
        )
    }

    @discardableResult
    private func addExercises(_ selection: [Exercise]) -> Bool {
        var resolvedTypes: [(UUID, SetTrackingType)] = []
        let saved = persistMutation {
            for exercise in selection {
                let workoutExercise = WorkoutExercise.create(context: managedObjectContext)
                workout.addToWorkoutExercises(workoutExercise)
                workoutExercise.exerciseUuid = exercise.uuid
                let defaults = createDefaultWorkoutSets(for: workoutExercise, exercise: exercise)
                workoutExercise.addToWorkoutSets(defaults.sets)
                resolvedTypes.append((exercise.uuid, defaults.type))
            }
        }
        if saved {
            for (exerciseID, type) in resolvedTypes {
                SetTrackingPreferences.setOverride(type, for: exerciseID)
            }
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
        }
        return saved
    }

    @discardableResult
    private func applyExerciseSelection(_ selection: [Exercise]) -> Bool {
        let saved: Bool
        if let target = exercisePendingReplacement, let replacement = selection.first {
            // Sets not logged yet start over: the old exercise's numbers don't fit the new one.
            let openSets = workoutSets(for: target).filter { !$0.isCompleted }
            saved = persistMutation {
                target.exerciseUuid = replacement.uuid
                for set in openSets {
                    set.weight = nil
                    set.repetitions = nil
                    set.durationValue = nil
                    set.distanceValue = nil
                }
            }
            if saved {
                for set in openSets {
                    let plannedReps = workout.plan == nil ? nil
                        : (set.maxTargetRepetitionsValue ?? set.minTargetRepetitionsValue).map(Int.init)
                    SetTrackingPreferences.resetLoggerFields(for: set.uuid, targets: .init(repetitions: plannedReps))
                }
                refreshLoggerHistory()
                exercisePendingReplacement = nil
                WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
            }
        } else {
            saved = addExercises(selection)
        }
        if saved {
            showingExerciseSelector = false
        }
        return saved
    }

    @discardableResult
    private func configureSuperset(for source: WorkoutExercise, partnerIDs: Set<NSManagedObjectID>) -> Bool {
        let saved = persistMutation {
            try WorkoutOrganization.setSuperset(in: workout, source: source, partnerIDs: partnerIDs)
        }
        if saved {
            workout.objectWillChange.send()
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
            actionFeedback += 1
        }
        return saved
    }

    @discardableResult
    private func removeFromSuperset(_ source: WorkoutExercise) -> Bool {
        guard workout.isCurrentWorkout, !source.isDeleted,
              workoutExercises.contains(where: { $0.objectID == source.objectID }) else {
            persistenceError = WorkoutOrganization.Failure.changedWorkout.localizedDescription
            return false
        }
        let previousID = source.supersetUuid
        let saved = persistMutation {
            source.supersetUuid = nil

            if let previousID {
                let remaining = workoutExercises.filter { $0.supersetUuid == previousID }
                if remaining.count < 2 {
                    remaining.forEach { $0.supersetUuid = nil }
                }
            }
        }
        if saved {
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
            actionFeedback += 1
        }
        return saved
    }

    private func createDefaultWorkoutSets(for workoutExercise: WorkoutExercise, exercise: Exercise) -> (sets: NSOrderedSet, type: SetTrackingType) {
        let request = workoutExercise.historyFetchRequest
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            request.predicate ?? NSPredicate(value: true),
            NSPredicate(format: "%K != nil", #keyPath(WorkoutExercise.workout.end))
        ])
        request.fetchLimit = 1
        let history = (try? managedObjectContext.fetch(request)) ?? []
        let recentSets = history.first?.workoutSets?.array.compactMap { $0 as? WorkoutSet } ?? []
        let numberOfSets = max(recentSets.count, 3)
        let type = SetTrackingPreferences.override(for: exercise.uuid)
            ?? recentSets.first.map(\.trackingType)
            ?? SetTrackingType.defaultType(name: exercise.title, equipment: exercise.equipment, category: exercise.muscleGroup)

        let sets: [WorkoutSet] = (0..<numberOfSets).map { index in
            let set = WorkoutSet.create(context: managedObjectContext)
            set.tagValue = recentSets.indices.contains(index) ? recentSets[index].tagValue : nil
            // Measurements remain empty until entered or logged. The shared
            // resolver supplies the actual text shown by every unfinished row.
            SetTrackingPreferences.setLoggerFields([], for: set.uuid)
            set.isCompleted = false
            return set
        }
        return (NSOrderedSet(array: sets), type)
    }

    @discardableResult
    private func addSet(to workoutExercise: WorkoutExercise) -> Bool {
        persistSetAddition {
            let existingSets = workoutSets(for: workoutExercise)
            let set = WorkoutSet.create(context: managedObjectContext)
            set.workoutExercise = workoutExercise

            set.tagValue = existingSets.last?.tagValue
            SetTrackingPreferences.setLoggerFields([], for: set.uuid)
            set.isCompleted = false
        }
    }

    /// Animate the mutation; save outside its transaction before publishing effects.
    @discardableResult
    private func persistSetAddition(_ mutation: () -> Void) -> Bool {
        let saved = persistMutation {
            withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
                mutation()
                managedObjectContext.processPendingChanges()
            }
        }
        if saved {
            actionFeedback += 1
            workout.objectWillChange.send()
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
        }
        return saved
    }

    @discardableResult
    private func deleteSet(_ set: WorkoutSet, from workoutExercise: WorkoutExercise) -> Bool {
        let saved = persistMutation {
            withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
                workoutExercise.removeFromWorkoutSets(set)
                managedObjectContext.delete(set)
                managedObjectContext.processPendingChanges()
            }
        }
        if saved {
            deleteFeedback += 1
            workout.objectWillChange.send()
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
        }
        return saved
    }

    @discardableResult
    private func deleteWorkoutExercise(_ workoutExercise: WorkoutExercise) -> Bool {
        let saved = persistMutation {
            workout.removeFromWorkoutExercises(workoutExercise)
            managedObjectContext.delete(workoutExercise)
            workout.unlinkLoneSupersetExercises()
        }
        if saved {
            deleteFeedback += 1
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
        }
        return saved
    }

    @discardableResult
    private func saveExerciseOrder(_ orderedIDs: [NSManagedObjectID]) -> Bool {
        let saved = persistMutation {
            try WorkoutOrganization.reorder(orderedIDs, in: workout)
        }
        if saved {
            workout.objectWillChange.send()
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
        }
        return saved
    }

    private func toggleCompleted(_ set: WorkoutSet, in workoutExercise: WorkoutExercise) {
        if pendingCompletion != nil {
            guard isFocusTransitionActive else { return }
            // A new local log may interrupt travel. Keep its predecessor's
            // edits in the same batch; the old completion token cannot flush
            // storage or issue another scroll during this newer action.
            pendingCompletion = nil
            isFocusTransitionActive = false
        }
        let justCompleted = !set.isCompleted
        let suggestedValues = justCompleted ? suggestedSetValues(for: set, in: workoutExercise) : nil
        if justCompleted {
            // Hold focus on this set through the RPE presentation; its editor
            // closes now. The model accepts both edits, with one save after the
            // guided motion.
            pendingCompletion = PendingLoggerCompletion(
                set: set, focus: WorkoutSetFocus.next(in: workout),
                suggestion: loggerSuggestion(for: set, in: workoutExercise, historySets: latestHistorySets(for: workoutExercise))
            )
            hasDeferredLoggerChanges = true
            if let suggestedValues {
                set.weight = suggestedValues.weight.map { NSNumber(value: $0) }
                set.repetitions = suggestedValues.repetitions.map { NSNumber(value: $0) }
                set.durationValue = suggestedValues.duration
                set.distanceValue = suggestedValues.distance
            }
            set.isCompleted = true
            set.completedAt = Date()
            workout.start = workout.start ?? Date()
            deferredCompletionEffects.append(set)
            deferScheduledWatchWork()
            if settingsStore.autoStartRestTimer {
                restTimerStore.start(duration: restTimerDuration(for: workoutExercise), deferringWatchUpdate: true)
            } else {
                restTimerStore.endOvertime(deferringWatchUpdate: true)
            }
        } else {
            // The rest belongs to the last set logged. Unchecking an older one leaves it running.
            let isLatest = !workoutExercises.flatMap { workoutSets(for: $0) }.contains {
                $0 != set && $0.isCompleted && ($0.completedAt ?? .distantPast) > (set.completedAt ?? .distantPast)
            }
            guard persistMutation({
                set.isCompleted = false
                set.completedAt = nil
            }) else { return }
            if isLatest { restTimerStore.cancel() }
            flushDeferredLoggerChanges()
            WorkoutLiveActivityManager.shared.startOrUpdate(
                for: workout,
                preservingTransition: false
            )
        }
        workout.objectWillChange.send()
    }

    private func announcePersonalRecord(for set: WorkoutSet, in workoutExercise: WorkoutExercise) {
        let title = workoutExercise.exercise(in: exerciseStore.exercises)?.title ?? "Personal Record"
        let detail = set.resultTitle(weightUnit: settingsStore.weightUnit)
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
            personalRecordBanner = PersonalRecordBanner(exerciseTitle: title, detail: detail)
        }
        recordFeedback += 1
    }

    /// One exact anchor for ordinary sets, exercise changes and superset rounds.
    /// The RPE route reaches this only from the sheet's onDismiss callback.
    private func advanceToNextSet(after completed: WorkoutSet) {
        guard let pendingCompletion, pendingCompletion.set == completed,
              !isFocusTransitionActive else { return }
        scrollRequest = LoggerScrollRequest(
            target: WorkoutSetFocus.next(in: workout).map { .object($0.setID) },
            completionID: pendingCompletion.id
        )
    }

    private func finishRPEPresentation(for set: WorkoutSet) {
        waitsForRPEDismissal = false
        if pendingCompletion != nil {
            advanceToNextSet(after: set)
        } else if hasDeferredLoggerChanges {
            // Add RPE uses the same motion to the next unfinished set. If this
            // set has not been logged, it remains that target rather than being
            // silently completed or skipped.
            let suggestion = set.workoutExercise.flatMap {
                loggerSuggestion(for: set, in: $0, historySets: latestHistorySets(for: $0))
            }
            pendingCompletion = PendingLoggerCompletion(
                set: set, focus: WorkoutSetFocus.next(in: workout), suggestion: suggestion
            )
            advanceToNextSet(after: set)
        } else {
            flushDeferredLoggerChanges()
        }
    }

    private func performLoggerScroll(_ request: LoggerScrollRequest, using proxy: ScrollViewProxy) {
        guard !isFocusTransitionActive else { return }
        if let completionID = request.completionID {
            guard pendingCompletion?.id == completionID else { return }
            deferScheduledWatchWork()
        }

        let updates = {
            if request.completionID != nil {
                isFocusTransitionActive = true
                // Focused-card collapse/expansion, rest insertion and the exact
                // scroll anchor share this transaction and its one timing curve.
                presentRestPillForCompletion()
                workout.objectWillChange.send()
            }
            switch request.target {
            case .object(let id): proxy.scrollTo(id, anchor: .top)
            case .restStrip: proxy.scrollTo("active-rest-strip", anchor: .center)
            #if DEBUG
            case .tourTop: proxy.scrollTo("liteweight-tour-top", anchor: .top)
            #endif
            case nil: break
            }
        }
        let finished = {
            guard let completionID = request.completionID,
                  pendingCompletion?.id == completionID else { return }
            pendingCompletion = nil
            isFocusTransitionActive = false
            flushDeferredLoggerChanges()
            if loggerHistoryNeedsRefresh { refreshLoggerHistory() }
        }
        let animation = request.target == .restStrip ? LiteweightMotion.snappy : LiteweightMotion.focusScroll

        if reduceMotion || request.isImmediate {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction, updates)
            // Let the jump/layout commit before a save or snapshot can block it.
            DispatchQueue.main.async(execute: finished)
        } else if #available(iOS 17, *) {
            withAnimation(animation, completionCriteria: .removed, updates, completion: finished)
        } else {
            withAnimation(animation, updates)
            // iOS 15/16 have no animation-completion API. Match focusScroll's
            // 0.65s duration, then yield one frame before persistence.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: finished)
        }
    }

    private func presentRestPillForCompletion() {
        guard let remaining = restTimerStore.restTimerRemainingTime, remaining > 0,
              let exercise = activeRestTimerExercise else {
            isRestPillVisible = false
            showsRunningRestRuler = false
            return
        }
        restRingPulses = false
        restPillExerciseID = exercise.objectID
        restPillSetID = workoutSets(for: exercise)
            .filter(\.isCompleted)
            .max { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }?.objectID
        isRestPillVisible = true
    }

    private func saveLoggerEdit() -> Bool {
        if defersLoggerEffects {
            hasDeferredLoggerChanges = true
            return true
        }
        if hasDeferredLoggerChanges {
            flushDeferredLoggerChanges()
            return !hasDeferredLoggerChanges
        }
        guard save() else { return false }
        workout.objectWillChange.send()
        WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
        return true
    }

    private func deferScheduledWatchWork() {
        // Starts the 750 ms wait again. A snapshot queued by the last typed value must not land during dismissal
        // or the 650 ms focus motion; the final durable save sends one more.
        WatchConnectionManager.shared.syncCurrentWorkoutSnapshot()
    }

    private func flushDeferredLoggerChanges() {
        guard hasDeferredLoggerChanges else { return }
        // On failure the dirty graph and pending effects remain available for
        // retry; the existing persistence alert makes the failure visible.
        guard save() else { return }
        hasDeferredLoggerChanges = false
        restTimerStore.flushDeferredWatchUpdate()
        WatchConnectionManager.shared.syncCurrentWorkoutSnapshot()
        workout.objectWillChange.send()
        let completedSets = deferredCompletionEffects
        deferredCompletionEffects = []
        var publishedCompletion = false
        for set in completedSets where !set.isDeleted && set.isCompleted {
            guard let exercise = set.workoutExercise else { continue }
            if let exerciseID = exercise.exerciseUuid,
               SetTrackingPreferences.override(for: exerciseID) == nil {
                SetTrackingPreferences.setOverride(exercise.setTrackingType, for: exerciseID)
            }
            let isRecord = settingsStore.personalRecordAlerts && set.isPersonalRecord == true
            if isRecord {
                // The set's own sound played on the tap; this one arrives with the banner.
                LiteweightSoundPlayer.shared.play(.setRecord)
                announcePersonalRecord(for: set, in: exercise)
            }
            WorkoutLiveActivityManager.shared.setCompleted(set, in: exercise, workout: workout)
            publishedCompletion = true
        }
        if !publishedCompletion {
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
        }
    }

    @discardableResult
    private func setRestTimer(_ duration: TimeInterval?, for workoutExercise: WorkoutExercise) -> Bool {
        let saved = persistMutation {
            workoutExercise.restTimerDurationValue = duration
        }
        if saved { workout.objectWillChange.send() }
        return saved
    }

    @discardableResult
    private func setTrackingType(_ type: SetTrackingType, for workoutExercise: WorkoutExercise) -> Bool {
        guard type != workoutExercise.setTrackingType, let exerciseID = workoutExercise.exerciseUuid else { return false }
        let saved = persistMutation {
            for set in workoutSets(for: workoutExercise) where !set.isCompleted {
                set.prepare(for: type)
            }
        }
        if saved {
            SetTrackingPreferences.setOverride(type, for: exerciseID)
            actionFeedback += 1
            workout.objectWillChange.send()
            WatchConnectionManager.shared.syncCurrentWorkoutSnapshot()
            WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
        }
        return saved
    }

    private func restTimerDuration(for workoutExercise: WorkoutExercise) -> TimeInterval {
        if let duration = workoutExercise.restTimerDurationValue { return duration }
        return workoutDefaultRestTimerDuration(for: workoutExercise)
    }

    private func workoutDefaultRestTimerDuration(for workoutExercise: WorkoutExercise) -> TimeInterval {
        settingsStore.restTime(for: workoutExercise.exercise(in: exerciseStore.exercises)?.type)
    }

    private func latestHistorySets(for workoutExercise: WorkoutExercise) -> [WorkoutSet] {
        historySetsByExercise[workoutExercise.objectID] ?? []
    }

    private func cachedRoutineNoteSource(for exercise: WorkoutExercise) -> PlanExercise? {
        guard let source = routineNoteSourcesByExercise[exercise.objectID], !source.isDeleted else { return nil }
        return source
    }

    /// History and plan-note sources are stable during a live log. Fetch/fault
    /// them before interaction, never from a row's body during guided motion.
    private func refreshLoggerHistory() {
        guard !defersLoggerEffects else {
            loggerHistoryNeedsRefresh = true
            return
        }
        SetTrackingPreferences.beginLoggerSession(workoutID: workout.uuid, startedAt: workout.start)
        var history: [NSManagedObjectID: [WorkoutSet]] = [:]
        var prefillHistory: [NSManagedObjectID: [WorkoutSet]] = [:]
        var noteSources: [NSManagedObjectID: PlanExercise] = [:]
        for exercise in workoutExercises {
            noteSources[exercise.objectID] = exercise.routineNoteSource()
            let request = exercise.historyFetchRequest
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                request.predicate ?? NSPredicate(value: true),
                NSPredicate(format: "%K != nil", #keyPath(WorkoutExercise.workout.end))
            ])
            request.fetchLimit = 1
            request.returnsObjectsAsFaults = false
            request.relationshipKeyPathsForPrefetching = ["workoutSets"]
            if let previousExercise = (try? managedObjectContext.fetch(request))?.first {
                history[exercise.objectID] = workoutSets(for: previousExercise)
            }
            request.sortDescriptors = [NSSortDescriptor(keyPath: \WorkoutExercise.workout?.end, ascending: false)]
            if let previousExercise = (try? managedObjectContext.fetch(request))?.first {
                prefillHistory[exercise.objectID] = workoutSets(for: previousExercise)
            }
            registerExistingSetFields(in: exercise, previous: history[exercise.objectID] ?? [],
                                      plan: workout.plan == nil ? nil : noteSources[exercise.objectID])
        }
        historySetsByExercise = history
        prefillHistorySetsByExercise = prefillHistory
        routineNoteSourcesByExercise = noteSources
        loggerHistoryNeedsRefresh = false
    }

    /// Existing sessions predate field provenance. Preserve measurements that
    /// differ from their old automatic defaults, and freeze this launch's plan
    /// targets by set UUID before warm-up insertion can shift row positions.
    private func registerExistingSetFields(in exercise: WorkoutExercise, previous: [WorkoutSet], plan: PlanExercise?) {
        let plans = plan?.planSets?.array as? [PlanSet] ?? []
        let weights = plan.map { PlanWeightPrefill.weights(for: $0, type: $0.setTrackingType, excluding: workout) } ?? []
        let isBarbell = exercise.exercise(in: exerciseStore.exercises)?.type == .barbell
        let defaultWeight = isBarbell
            ? WeightUnit.convert(weight: settingsStore.weightUnit.barbellWeight, from: settingsStore.weightUnit, to: .metric) : 0
        for (index, set) in workoutSets(for: exercise).enumerated() {
            guard SetTrackingPreferences.loggerFields(for: set.uuid) == nil else { continue }
            let target = plans.indices.contains(index) ? plans[index] : nil
            var targets = SetValuePrefill.Values(weight: weights.indices.contains(index) ? weights[index] : nil,
                repetitions: target == nil ? nil : (set.maxTargetRepetitionsValue.map(Int.init) ?? set.minTargetRepetitionsValue.map(Int.init)),
                duration: target?.durationValue, distance: SetTrackingPreferences.routineDistance(for: target?.uuid))
            let old = previous.indices.contains(index) ? previous[index] : previous.last
            let baseline = SetValuePrefill.Values(weight: old?.weightValue ?? defaultWeight,
                repetitions: old.map { Int($0.repetitionsValue) } ?? 5,
                duration: old?.durationValue ?? 60, distance: old?.distanceValue)
            let values = set.prefillValues
            var fields = Set<SetTrackingType.Column>()
            // The legacy Repeat creator turns historical reps into target
            // attributes, even for timed sets. Those copied results were not
            // typed into a saved workout or this session.
            let copiedRepeat = workout.plan == nil &&
                (set.minTargetRepetitionsValue != nil || set.maxTargetRepetitionsValue != nil)
            if copiedRepeat, !settingsStore.prefillPreviousValues {
                // Repeating asks for these reps, so they stay when nothing carries over from last time.
                targets = .init(repetitions: (set.maxTargetRepetitionsValue ?? set.minTargetRepetitionsValue).map(Int.init),
                                duration: values.duration, distance: values.distance)
            }
            for column in exercise.setTrackingType.columns {
                guard let value = values[column] else { continue }
                if set.isCompleted || (!copiedRepeat && value != baseline[column] && value != targets[column]
                    && !(column == .weight && value == 0)
                    && !(column == .reps && value == 5)
                    && !(column == .duration && value == 60)) {
                    fields.insert(column)
                }
            }
            SetTrackingPreferences.setLoggerFields(fields, for: set.uuid, targets: targets)
        }
    }

    private func suggestedSetValues(
        for set: WorkoutSet, in workoutExercise: WorkoutExercise
    ) -> SetValuePrefill.Values? {
        workoutExercise.prefilledValues(
            for: set, previousSets: prefillHistorySetsByExercise[workoutExercise.objectID] ?? []
        )
    }

    private func loggerSuggestion(
        for set: WorkoutSet, in workoutExercise: WorkoutExercise, historySets: [WorkoutSet],
        trackingType: SetTrackingType? = nil
    ) -> LoggerAssist.Suggestion? {
        guard !set.isCompleted, set.tagValue != .warmUp,
              (trackingType ?? workoutExercise.setTrackingType).usesReps else { return nil }
        let workingSets = workoutSets(for: workoutExercise).filter { $0.tagValue != .warmUp }
        let previousWorkingSets = historySets.filter { $0.tagValue != .warmUp }
        guard let index = workingSets.firstIndex(of: set),
              previousWorkingSets.allSatisfy(\.isCompleted) else { return nil }
        let previous = previousWorkingSets.map {
            LoggerAssist.PreviousSet(
                weight: displayWeight(for: $0), repetitions: Int($0.repetitionsValue),
                minTarget: $0.minTargetRepetitionsValue.map(Int.init),
                maxTarget: $0.maxTargetRepetitionsValue.map(Int.init)
            )
        }
        guard let suggestion = LoggerAssist.suggestion(
            previousWorkingSets: previous, workingSetIndex: index, increment: settingsStore.weightUnit.barbellIncrement
        ), suggestion.repetitions <= Int(WorkoutSet.maximumRepetitions),
           WeightUnit.convert(weight: suggestion.weight, from: settingsStore.weightUnit, to: .metric) <= WorkoutSet.maximumWeight
        else { return nil }
        return suggestion
    }

    private func warmupWorkingWeight(for set: WorkoutSet, in workoutExercise: WorkoutExercise) -> Double {
        displayWeight(for: set)
    }

    private func addSuggestedWarmupSets(before workingSet: WorkoutSet, isBarbell: Bool) {
        guard let exercise = workingSet.workoutExercise,
              !workoutSets(for: exercise).contains(where: { $0.tagValue == .warmUp }) else { return }
        let unit = settingsStore.weightUnit
        var barbell: PlateLoadout?
        if isBarbell {
            var setup = PlateLoadout.load(exerciseKey: exercise.exerciseUuid?.uuidString, unit: unit.plateLoadUnit)
            if case .barbell = setup.mode {} else { setup = .standard(for: unit.plateLoadUnit) }
            setup.loadedSides = .both
            barbell = setup
        }
        let recommendations = LoggerAssist.warmupSets(
            workingWeight: warmupWorkingWeight(for: workingSet, in: exercise),
            increment: unit.barbellIncrement, barbell: barbell, inventory: .load()
        ).map { WarmupRecommendation(percentage: 0, weight: $0.weight, repetitions: $0.repetitions) }
        guard !recommendations.isEmpty else { return }
        _ = addWarmupSets(recommendations, before: workingSet)
    }

    private func displayWeight(for set: WorkoutSet) -> Double {
        let filled = set.workoutExercise.flatMap { suggestedSetValues(for: set, in: $0) }
        return WeightUnit.convert(weight: filled?.weight ?? set.weightValue, from: .metric, to: settingsStore.weightUnit)
    }

    @discardableResult
    private func addWarmupSets(_ recommendations: [WarmupRecommendation], before workingSet: WorkoutSet) -> Bool {
        guard let workoutExercise = workingSet.workoutExercise,
              let index = workoutExercise.workoutSets?.index(of: workingSet),
              index != NSNotFound else { return false }

        let saved = persistSetAddition {
            var insertionIndex = index
            for recommendation in recommendations {
                let set = WorkoutSet.create(context: managedObjectContext)
                set.tagValue = .warmUp
                set.weightValue = WeightUnit.convert(
                    weight: recommendation.weight,
                    from: settingsStore.weightUnit,
                    to: .metric
                )
                set.repetitionsValue = Int16(recommendation.repetitions)
                SetTrackingPreferences.setLoggerFields([.weight, .reps], for: set.uuid)
                set.isCompleted = false
                workoutExercise.insertIntoWorkoutSets(set, at: insertionIndex)
                insertionIndex += 1
            }
        }
        if saved {
            activeSheet = nil
        }
        return saved
    }

    private func prepareFinishEditor() {
        let title: String
        if let named = workout.title ?? workout.plan?.displayTitle,
           !named.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            title = named
        } else {
            title = workout.generatedTitle(in: exerciseStore.exercises) ?? ""
        }
        let start = workout.safeStart
        let effort = workout.sessionEffortValue ?? 0
        let earlier = finishDefaults.flatMap { $0.workoutID == workout.objectID ? $0 : nil }
        // A title or start changed in the logger since is newer than what was entered here.
        if earlier == nil || finishTitle == earlier?.title || workout.title != earlier?.named { finishTitle = title }
        if earlier == nil || finishStartDate == earlier?.start || start != earlier?.start { finishStartDate = start }
        if earlier == nil || sessionEffort == earlier?.effort || effort != earlier?.effort { sessionEffort = effort }
        finishDefaults = (workout.objectID, workout.title, title, start, effort)
        finishDuration = max(workout.safeDuration, 0)
        finishRecap = FinishWorkoutRecap(workout: workout, exercises: exerciseStore.exercises, weightUnit: settingsStore.weightUnit)
        syncWithHealth = UserDefaults.standard.syncFinishedWorkoutsWithHealth
        updateLinkedRoutine = false
        finishMediaError = nil
        isFinishingWorkout = false

        if let workoutUUID = workout.uuid,
           let mediaURL = WorkoutMediaStore.shared.url(for: workoutUUID) {
            finishMediaURL = mediaURL
            finishMediaKind = FinishWorkoutMediaKind(url: mediaURL)
        } else {
            finishMediaURL = nil
            finishMediaKind = .image
        }
    }

    private func importFinishMedia(_ item: PhotosPickerItem) async {
        let workoutUUID = workout.uuid
        let contentType = item.supportedContentTypes.first
        let mediaKind: FinishWorkoutMediaKind = contentType?.conforms(to: .movie) == true ? .video : .image
        let fileExtension = contentType?.preferredFilenameExtension ?? (mediaKind == .video ? "mov" : "jpg")

        await MainActor.run {
            isLoadingFinishMedia = true
            finishMediaError = nil
        }

        do {
            guard let workoutUUID = workoutUUID else {
                throw FinishWorkoutMediaError.missingWorkoutIdentifier
            }
            guard let file = try await item.loadTransferable(type: FinishWorkoutMediaFile.self) else {
                throw FinishWorkoutMediaError.unreadableMedia
            }
            defer { try? FileManager.default.removeItem(at: file.url) }
            let mediaURL = try WorkoutMediaStore.shared.save(
                fileAt: file.url,
                for: workoutUUID,
                fileExtension: fileExtension
            )

            await MainActor.run {
                finishMediaURL = mediaURL
                finishMediaKind = mediaKind
                finishMediaItem = nil
                isLoadingFinishMedia = false
            }
        } catch {
            await MainActor.run {
                finishMediaItem = nil
                isLoadingFinishMedia = false
                finishMediaError = "Could not save that media. Try another photo or video."
            }
        }
    }

    private func removeFinishMedia() {
        if let workoutUUID = workout.uuid {
            WorkoutMediaStore.shared.remove(for: workoutUUID)
        }
        finishMediaItem = nil
        finishMediaURL = nil
        finishMediaKind = .image
        finishMediaError = nil
    }

    private func updateLinkedRoutineFromCompletedSets() -> [(UUID, Double?)] {
        guard let routine = workout.plan else { return [] }
        var distanceChanges: [(UUID, Double?)] = []
        var routineExercises = routine.exercises

        for workoutExercise in workoutExercises {
            // An exercise can be in the plan twice, so each entry is used once, in order.
            guard let exerciseUUID = workoutExercise.exerciseUuid,
                  let match = routineExercises.firstIndex(where: { $0.exerciseUuid == exerciseUUID }) else {
                continue
            }
            let routineExercise = routineExercises.remove(at: match)

            let loggedSets = workoutSets(for: workoutExercise)
            guard loggedSets.contains(where: \.isCompleted) else { continue }

            var routineSets = routineExercise.sets
            // By position among the warm-ups or the working sets: a skipped set keeps its own plan values, and
            // warm-ups added in the logger don't shift the working sets.
            let planned = Dictionary(grouping: routineSets) { $0.tagValue == .warmUp }
            var positions: [Bool: Int] = [:]
            for completedSet in loggedSets {
                let isWarmUp = completedSet.tagValue == .warmUp
                let position = positions[isWarmUp, default: 0]
                positions[isWarmUp] = position + 1
                guard completedSet.isCompleted else { continue }
                let routineSet: PlanSet
                if let sets = planned[isWarmUp], sets.indices.contains(position) {
                    routineSet = sets[position]
                } else {
                    routineSet = PlanSet.create(context: managedObjectContext)
                    routineSet.planExercise = routineExercise
                    let firstWorkingSet = routineSets.firstIndex { $0.tagValue != .warmUp } ?? routineSets.endIndex
                    routineSets.insert(routineSet, at: isWarmUp ? firstWorkingSet : routineSets.endIndex)
                }

                let type = completedSet.trackingType
                routineSet.weightValue = type.usesWeight ? completedSet.weightValue : nil
                routineSet.minRepetitionsValue = type.usesReps ? completedSet.repetitionsValue : nil
                routineSet.maxRepetitionsValue = type.usesReps ? completedSet.repetitionsValue : nil
                routineSet.durationValue = type.usesDuration ? completedSet.durationValue : nil
                if let setID = routineSet.uuid {
                    distanceChanges.append((setID, type.usesDistance ? completedSet.distanceValue : nil))
                }
                routineSet.tagValue = completedSet.tagValue
            }
            routineExercise.planSets = NSOrderedSet(array: routineSets)
        }
        return distanceChanges
    }

    private func finishWorkout() {
        guard !isFinishingWorkout, !isLoadingFinishMedia else { return }
        isFinishingWorkout = true
        defer { isFinishingWorkout = false }

        let trimmedTitle = finishTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedComment = workout.comment?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var routineDistanceChanges: [(UUID, Double?)] = []
        do {
            try workout.finish(syncToHealth: syncWithHealth) {
                workout.title = trimmedTitle.isEmpty
                    ? workout.generatedTitle(in: exerciseStore.exercises)
                    : trimmedTitle
                workout.comment = trimmedComment.isEmpty ? nil : trimmedComment
                workout.start = finishStartDate
                workout.end = finishEndDate
                workout.sessionEffortValue = sessionEffort > 0 ? sessionEffort : nil
                if updateLinkedRoutine { routineDistanceChanges = updateLinkedRoutineFromCompletedSets() }
            }
        } catch {
            persistenceError = "Your workout is still active. liteweight could not save it: \(error.localizedDescription)"
            return
        }
        HealthManager.shared.syncWorkoutEffort(workout: workout)
        for (setID, distance) in routineDistanceChanges {
            SetTrackingPreferences.setRoutineDistance(distance, for: setID)
        }
        UserDefaults.standard.syncFinishedWorkoutsWithHealth = syncWithHealth
        showingFinishEditor = false

        if settingsStore.workoutHaptics {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        LiteweightSoundPlayer.shared.play(.workoutFinish)

        UserDefaults.standard.finishedWorkoutsCount += 1
        if UserDefaults.standard.finishedWorkoutsCount == 6,
           let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) {
            SKStoreReviewController.requestReview(in: windowScene)
        }
    }

    private func cancelWorkout() {
        let workoutUUID = workout.uuid
        do {
            try workout.cancel()
        } catch {
            persistenceError = "Your workout has not been discarded. \(error.localizedDescription)"
            return
        }
        activeSheet = nil
        showingFinishEditor = false
        if let workoutUUID {
            WorkoutMediaStore.shared.remove(for: workoutUUID)
        }
        if settingsStore.workoutHaptics {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    @discardableResult
    private func persistMutation(_ mutation: () throws -> Void) -> Bool {
        do {
            try CurrentWorkoutPersistence.perform(
                in: managedObjectContext,
                save: { try managedObjectContext.save() },
                mutation: mutation
            )
            return true
        } catch {
            persistenceError = "Your latest changes could not be saved. \(error.localizedDescription)"
            return false
        }
    }

    /// Inline controls update their managed values before invoking `onChanged`.
    /// Keep those edits available for retry, but suppress downstream effects
    /// until the context is durably saved.
    @discardableResult
    private func save() -> Bool {
        guard managedObjectContext.hasChanges else { return true }
        do {
            try managedObjectContext.save()
            return true
        } catch {
            persistenceError = "Your latest changes could not be saved. \(error.localizedDescription)"
            return false
        }
    }
}

private struct LoggerExerciseSnapshot {
    struct Row {
        let set: WorkoutSet
        let trackingType: SetTrackingType
        let previousTitle: String
        let previousWeight: Double?
        let previousRepetitions: Int?
        let suggestedValues: SetValuePrefill.Values?
    }

    let sets: [WorkoutSet]
    let historySets: [WorkoutSet]
    let trackingType: SetTrackingType
    let isBarbell: Bool
    let equipmentTitle: String
    let showsRest: Bool
    let workingWeight: Double
    let rows: [Row]

    init(workoutExercise: WorkoutExercise, input: LoggerExerciseInput) {
        let type = input.trackingOverride ?? workoutExercise.trackingType(catalogExercise: input.exercise)
        let filled = SetValuePrefill.resolve(
            currentSets: input.sets.map(\.prefillInput),
            previousSets: input.prefillHistory.map(\.prefillInput), trackingType: type
        )
        // Warm-up insertion must not shift the working sets' Previous values.
        let previousByKind = Dictionary(grouping: input.history) { $0.tag == .warmUp }
        let previousTitles = Dictionary(uniqueKeysWithValues: input.history.map {
            ($0.set.objectID, $0.set.resultTitle(weightUnit: input.weightUnit))
        })
        var ordinals: [Bool: Int] = [:]
        rows = input.sets.enumerated().map { index, current in
            let isWarmup = current.tag == .warmUp
            let matching = previousByKind[isWarmup] ?? []
            let ordinal = ordinals[isWarmup, default: 0]
            ordinals[isWarmup] = ordinal + 1
            let previous = matching.indices.contains(ordinal) ? matching[ordinal] : matching.last
            let rowType = current.isCompleted ? SetTrackingType.editing(type, from: .init(
                weight: current.values.weight ?? 0, reps: current.values.repetitions ?? 0,
                duration: current.values.duration, distance: current.values.distance
            )) : type
            return Row(
                set: current.set, trackingType: rowType,
                previousTitle: previous.flatMap { previousTitles[$0.set.objectID] } ?? "—",
                previousWeight: previous.map { $0.values.weight ?? 0 },
                previousRepetitions: previous.map { $0.values.repetitions ?? 0 },
                suggestedValues: current.isCompleted ? nil : filled[index]
            )
        }
        sets = input.sets.map(\.set)
        historySets = input.history.map(\.set)
        trackingType = type
        isBarbell = input.exercise?.type == .barbell
        equipmentTitle = input.exercise?.equipment.map(\.equipmentTitle).joined(separator: ", ") ?? ""
        showsRest = !input.sets.allSatisfy { $0.values.duration != nil } || input.sets.isEmpty || input.hasCustomRest
        if let index = input.sets.firstIndex(where: { $0.tag != .warmUp }) {
            workingWeight = WeightUnit.convert(
                weight: filled[index].weight ?? input.sets[index].values.weight ?? 0,
                from: .metric, to: input.weightUnit
            )
        } else {
            workingWeight = 0
        }
    }
}

/// The round buttons at the end of an exercise's header: its menu, and the chevron that opens or folds it.
private struct LoggerRoundIcon: View {
    let systemName: String
    var degrees: Double = 0

    static let size: CGFloat = 30

    var body: some View {
        Image(systemName: systemName)
            // The circle is a fixed size, so its symbol is too; the button's label is what scales for VoiceOver.
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(LiteweightTheme.secondaryText)
            .rotationEffect(.degrees(degrees))
            .frame(width: Self.size, height: Self.size)
            .background(LiteweightTheme.tertiaryFill, in: Circle())
            .accessibilityHidden(true)
    }
}

/// One set on a folded card: orange for a warm-up, blue for a working set, gray until it's logged.
/// Drop and failure sets keep the colors their open rows have.
private struct LoggerSetPill: View {
    let title: String
    let tag: WorkoutSetTag?
    let isLogged: Bool
    let isRecord: Bool

    var body: some View {
        HStack(spacing: 3) {
            if isRecord {
                Image(systemName: "sparkle")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(LiteweightTheme.achievementText)
            }
            Text(title)
                .lineLimit(1)
        }
        .font(.liteweightMetric(.footnote, weight: .semibold))
        .foregroundStyle(isLogged ? LiteweightTheme.primaryText : LiteweightTheme.secondaryText)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            isLogged ? LiteweightTheme.setFill(for: tag).tint.opacity(0.3) : LiteweightTheme.tertiaryFill,
            in: Capsule()
        )
    }
}

private struct LoggerExerciseCard: View, Equatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var workoutExercise: WorkoutExercise
    let input: LoggerExerciseInput
    let fold: LoggerCardFold
    let supersetLetter: String?
    let focusedSetID: NSManagedObjectID?
    let pendingCompletionSetID: NSManagedObjectID?
    let pendingSuggestion: LoggerAssist.Suggestion?
    let restReadySetID: NSManagedObjectID?
    let restReadyPulse: Int
    let loggerViewport: CGRect
    let openSwipeSetID: NSManagedObjectID?
    let showsRestRuler: Bool
    let timer: RestPillTimerSnapshot?
    let rest: LoggerRestPresentation?
    let actions: LoggerActions
    /// `isPersonalRecord` fetches, so a folded card looks its records up once per change of the logged
    /// values, after the fold's motion has settled.
    @State private var recordIDs: Set<NSManagedObjectID> = []

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.workoutExercise === rhs.workoutExercise && lhs.input == rhs.input && lhs.fold == rhs.fold
            && lhs.supersetLetter == rhs.supersetLetter && lhs.focusedSetID == rhs.focusedSetID
            && lhs.pendingCompletionSetID == rhs.pendingCompletionSetID && lhs.pendingSuggestion == rhs.pendingSuggestion
            && lhs.restReadySetID == rhs.restReadySetID && lhs.restReadyPulse == rhs.restReadyPulse
            && lhs.loggerViewport == rhs.loggerViewport && lhs.openSwipeSetID == rhs.openSwipeSetID
            && lhs.showsRestRuler == rhs.showsRestRuler && lhs.timer == rhs.timer && lhs.rest == rhs.rest
            && lhs.actions === rhs.actions
    }

    private var usesAccessibilityHeaderLayout: Bool { dynamicTypeSize.isAccessibilitySize }
    private var restPillTransition: AnyTransition {
        reduceMotion ? .opacity : .liteweightUnfold
    }
    private var restTimerRemainingTime: TimeInterval? {
        guard timer != nil else { return nil }
        return actions.restRemainingTime()
    }
    private var restTimerIsCounting: Bool {
        timer?.isPaused == false && (restTimerRemainingTime ?? 0) > 0
    }
    private var restTimerTint: Color {
        timer?.isPaused == true ? LiteweightTheme.warning : LiteweightTheme.metricTime
    }
    private var restTimerTitle: String {
        let title = restTimerText(input.restDuration)
        // "03:00" reads as a clock; rest lengths read better as "3:00".
        return title.count == 5 && title.hasPrefix("0") ? String(title.dropFirst()) : title
    }
    private func restTimerCountdownText(_ remaining: TimeInterval) -> String {
        restTimerText(max(0, remaining).rounded(.up))
    }

    var body: some View {
        #if DEBUG
        let _ = InlineWorkoutSetRow.printsChanges ? Self._printChanges() : ()
        #endif
        let snapshot = LoggerExerciseSnapshot(workoutExercise: workoutExercise, input: input)
        // One card and one header either way. The picture, name and chevron never move or fade; only
        // the lines around them change, and the card resizes in place.
        return VStack(spacing: 0) {
            cardHeader(snapshot)
            if !fold.isFolded {
                openDetails(snapshot)
                    .transition(detailsTransition)
            } else if rest != nil {
                // The rest that started on this exercise's last set stays with it.
                actions.restContent()
                    .padding(.top, 10)
                    .transition(restPillTransition)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        // One continuous grouped container per exercise. The previous layout
        // stacked five full-bleed rules per block, which is what made the
        // logger read as a flat spreadsheet instead of an Apple surface.
        .background(
            RoundedRectangle(cornerRadius: LiteweightTheme.heroCornerRadius, style: .continuous)
                .fill(LiteweightTheme.surface)
        )
        .clipShape(RoundedRectangle(cornerRadius: LiteweightTheme.heroCornerRadius, style: .continuous))
        .id(workoutExercise.objectID)
        .task(id: recordKey(snapshot)) {
            guard fold.isFolded else { return }
            let completed = snapshot.sets.filter(\.isCompleted)
            guard input.showsRecords, !completed.isEmpty else {
                if !recordIDs.isEmpty { recordIDs = [] }
                return
            }
            // Let the fold and the guided scroll finish before the record fetches run.
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            let records = Set(completed.filter { $0.isPersonalRecord == true }.map(\.objectID))
            if records != recordIDs {
                withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) { recordIDs = records }
            }
        }
    }

    private struct RecordKey: Equatable {
        let isFolded: Bool
        let showsRecords: Bool
        let values: [String]
    }

    private func recordKey(_ snapshot: LoggerExerciseSnapshot) -> RecordKey {
        RecordKey(
            isFolded: fold.isFolded, showsRecords: input.showsRecords,
            values: fold.isFolded ? snapshot.sets.filter(\.isCompleted).map {
                "\($0.objectID.uriRepresentation())|\($0.weightValue)|\($0.repetitionsValue)"
            } : []
        )
    }

    /// The old lines clear before the new ones settle in; fading through each other, both were unreadable.
    private var detailsTransition: AnyTransition {
        let scale = LiteweightMotion.debugScale
        let arrival: AnyTransition = reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6))
        return .asymmetric(
            insertion: arrival.animation(LiteweightMotion.reveal.delay(0.1 * scale)),
            removal: .opacity.animation(.easeOut(duration: 0.09).speed(1 / scale))
        )
    }

    private var exerciseTitle: String { input.exercise?.title ?? "Unknown Exercise" }

    private func isFinished(_ snapshot: LoggerExerciseSnapshot) -> Bool {
        !snapshot.sets.isEmpty && snapshot.sets.allSatisfy(\.isCompleted)
    }

    private func cardHeader(_ snapshot: LoggerExerciseSnapshot) -> some View {
        // Beside a badge, the largest text sizes would break the exercise's name in the middle.
        let nameLayout = usesAccessibilityHeaderLayout
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                LoggerExerciseThumbnail(
                    exercise: input.exercise, isFinished: isFinished(snapshot), supersetLetter: supersetLetter
                )
                .accessibilityAction(named: Text("Reorder Exercises")) { actions.arrangeExercises(workoutExercise) }

                VStack(alignment: .leading, spacing: 0) {
                    nameLayout {
                        exerciseName
                        if fold.isFolded, !recordIDs.isEmpty {
                            LiteweightPRBadge()
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    if fold.isFolded {
                        foldedMeta(snapshot)
                            .font(.footnote)
                            .foregroundStyle(LiteweightTheme.secondaryText)
                            .lineLimit(usesAccessibilityHeaderLayout ? 3 : 1)
                            .frame(minHeight: 24, alignment: .leading)
                            .transition(detailsTransition)
                    } else {
                        exerciseMetadata(snapshot)
                            .transition(detailsTransition)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Two round buttons of one kind, 8 pt apart. The chevron keeps its place whether the card is open or folded.
                HStack(spacing: LoggerRoundIcon.size + 8 - LiteweightTheme.iconButtonSize) {
                    if !fold.isFolded {
                        Menu {
                            exerciseMenuItems(
                                for: workoutExercise,
                                snapshot: snapshot,
                                isBarbell: snapshot.isBarbell && snapshot.trackingType.usesWeight
                            )
                        } label: {
                            LoggerRoundIcon(systemName: "ellipsis")
                                .frame(width: LiteweightTheme.iconButtonSize, height: LiteweightTheme.controlHeight)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Exercise Actions")
                        // At once, not after the old lines have cleared: it can be the reason the card was opened.
                        .transition(.opacity.animation(LiteweightMotion.fade))
                    }

                    if fold.isFolded || fold.isOpenedByHand {
                        Button {
                            actions.toggleFold(workoutExercise)
                        } label: {
                            LoggerRoundIcon(systemName: "chevron.down", degrees: fold.isFolded ? 0 : 180)
                                .frame(width: LiteweightTheme.iconButtonSize, height: LiteweightTheme.controlHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Fold \(exerciseTitle)")
                    }
                }
            }

            if fold.isFolded {
                setPills(snapshot)
                    .padding(.top, 4)
                    .padding(.leading, LiteweightTheme.iconButtonSize + 10)
                    .transition(detailsTransition)
            }
        }
        // Folded, the whole header is one button that opens the card.
        .allowsHitTesting(!fold.isFolded)
        .accessibilityHidden(fold.isFolded)
        .overlay {
            // Always there and only switched off: removed with the card's motion, it stayed on top until the motion
            // ended and took the taps meant for the buttons under it.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { actions.toggleFold(workoutExercise) }
                .accessibilityElement()
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(foldedAccessibilitySummary(snapshot))
                .accessibilityHint("Shows the sets")
                .accessibilityAction { actions.toggleFold(workoutExercise) }
                .accessibilityAction(named: Text("Reorder Exercises")) { actions.arrangeExercises(workoutExercise) }
                .allowsHitTesting(fold.isFolded)
                .accessibilityHidden(!fold.isFolded)
        }
        // Holding the header folds the exercises into rows to be put in order (`LoggerHoldGesture`).
        .background(LoggerCardAnchor(arrangement: actions.arrangement, id: workoutExercise.objectID, isFolded: fold.isFolded))
    }

    @ViewBuilder
    private var exerciseName: some View {
        if let exercise = input.exercise {
            exerciseNameButton(exercise)
        } else {
            exerciseNameText
        }
    }

    private var exerciseNameText: some View {
        Text(exerciseTitle)
            .font(.headline)
            .foregroundStyle(LiteweightTheme.primaryText)
            .lineLimit(usesAccessibilityHeaderLayout ? (fold.isFolded ? 3 : nil) : (fold.isFolded ? 1 : 2))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .contentShape(Rectangle())
            .background(LoggerCardAnchor(arrangement: actions.arrangement, id: workoutExercise.objectID, part: .name))
    }

    // MARK: Folded lines

    /// "Up next" leads the line under the name: at the end of the name it cut long names short.
    private func foldedMeta(_ snapshot: LoggerExerciseSnapshot) -> Text {
        let title = Text(foldedMetaTitle(snapshot))
        guard fold.isUpNext else { return title }
        return Text("Up next").fontWeight(.semibold).foregroundStyle(LiteweightTheme.accent) + Text(" · ") + title
    }

    private func foldedMetaTitle(_ snapshot: LoggerExerciseSnapshot) -> String {
        let completed = snapshot.sets.filter(\.isCompleted)
        let volume = completed.reduce(0) { $0 + $1.trackedVolume }
        return LoggerFold.metaTitle(
            setCount: snapshot.sets.count, completedCount: completed.count,
            volumeTitle: volume > 0 ? WeightUnit.format(weight: volume, from: .metric, to: input.weightUnit) : nil,
            restTitle: snapshot.showsRest ? restTimerTitle : nil
        )
    }

    /// Every set of the exercise in order, with what was logged or what the logger will fill in.
    /// Nothing shows while there is nothing to say about any of them.
    @ViewBuilder
    private func setPills(_ snapshot: LoggerExerciseSnapshot) -> some View {
        let titles = snapshot.rows.map(pillTitle)
        if titles.contains(where: { $0 != nil }) {
            LiteweightChipFlow(spacing: 5) {
                ForEach(Array(zip(snapshot.rows, titles)), id: \.0.set.objectID) { row, title in
                    LoggerSetPill(
                        title: title ?? "–", tag: row.set.tagValue, isLogged: row.set.isCompleted,
                        isRecord: row.set.isCompleted && recordIDs.contains(row.set.objectID)
                    )
                }
            }
        }
    }

    /// "145×5"; nil for a set nothing is known about yet.
    private func pillTitle(_ row: LoggerExerciseSnapshot.Row) -> String? {
        let set = row.set
        let values = set.isCompleted ? set.prefillValues : (row.suggestedValues ?? .init())
        let type = SetTrackingType.resolved(row.trackingType, from: .init(
            weight: values.weight ?? 0, reps: values.repetitions ?? 0, duration: values.duration, distance: values.distance
        ))
        if type.usesWeight, type.usesReps, let weight = values.weight, let repetitions = values.repetitions {
            let shown = WeightUnit.convert(weight: weight, from: .metric, to: input.weightUnit)
            let number = input.weightUnit.displayNumberFormatter.string(from: NSNumber(value: shown)) ?? "0"
            return "\(type.weightPrefix)\(number)×\(repetitions)"
        }
        let title = set.isCompleted ? set.resultTitle(weightUnit: input.weightUnit)
            : set.resultTitle(values: values, weightUnit: input.weightUnit)
        return title == "—" ? nil : title
    }

    private func foldedAccessibilitySummary(_ snapshot: LoggerExerciseSnapshot) -> String {
        let completed = snapshot.sets.filter(\.isCompleted)
        var parts = [exerciseTitle]
        if isFinished(snapshot) { parts.append("finished") } else if fold.isUpNext { parts.append("up next") }
        parts.append(foldedMetaTitle(snapshot))
        if !recordIDs.isEmpty { parts.append("personal record") }
        parts += completed.map {
            ($0.tagValue == .warmUp ? "warm-up " : "") + $0.resultTitle(weightUnit: input.weightUnit)
        }
        return parts.joined(separator: ", ")
    }

    private func openDetails(_ snapshot: LoggerExerciseSnapshot) -> some View {
        let exercise = input.exercise
        let sets = snapshot.sets
        let isBarbell = snapshot.isBarbell
        let trackingType = snapshot.trackingType

        return VStack(spacing: 0) {
            if showsRestRuler {
                RestLengthRuler(value: Binding(
                    get: { input.restDuration }, set: { _ in }
                ), onDone: { actions.toggleRestRuler(workoutExercise) }) { duration in
                    actions.setRest(duration, workoutExercise)
                }
                .padding(.top, 10)
                .transition(restPillTransition)
            }

            workoutExerciseNotes

            setTableHeader(trackingType: trackingType)
            .padding(.top, 12)

            ForEach(Array(snapshot.rows.enumerated()), id: \.element.set.id) { setIndex, row in
                let set = row.set
                InlineWorkoutSetRow(
                    set: set,
                    index: setIndex,
                    trackingType: row.trackingType,
                    isBarbell: isBarbell && trackingType.usesWeight,
                    equipment: exercise?.equipment ?? [],
                    previousTitle: row.previousTitle,
                    onOpenPlateCalculator: { actions.openPlates(set, $0) },
                    onToggleCompleted: { actions.toggleCompleted(set, workoutExercise) },
                    onDelete: { actions.deleteSet(set, workoutExercise) },
                    onChanged: { actions.changed() },
                    allowsSwipeToDelete: true,
                    isSwipeOpen: openSwipeSetID == set.objectID,
                    actions: actions,
                    isCurrent: focusedSetID == set.objectID,
                    previousWeight: row.previousWeight,
                    previousRepetitions: row.previousRepetitions,
                    suggestedValues: row.suggestedValues,
                    suggestion: pendingCompletionSetID == set.objectID ? pendingSuggestion
                        : (focusedSetID == set.objectID
                            ? actions.suggestion(set, workoutExercise, snapshot.historySets, trackingType) : nil),
                    restReadyPulse: restReadySetID == set.objectID ? restReadyPulse : 0,
                    loggerViewport: focusedSetID == set.objectID ? loggerViewport : .zero,
                    onEditorSheetChanged: { actions.editorSheetChanged($0) },
                    onCompletionFlow: { actions.completionFlow(set) },
                    onValueEdited: { actions.valueEdited(set, $0) },
                    onRPEChanged: { actions.rpeChanged() },
                    onRPEDismissed: { actions.rpeDismissed(set) }
                )
                .equatable()
                .id(set.objectID)
                .transition(
                    reduceMotion ? .opacity : .asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .opacity.combined(with: .scale(scale: 0.96))
                    )
                )

                if let rest, rest.setID == set.objectID {
                    actions.restContent()
                        .padding(.vertical, 6)
                        .transition(restPillTransition)
                }
            }
            .animation(
                LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion),
                value: sets.count
            )
            .animation(
                reduceMotion ? nil : LiteweightMotion.focusScroll,
                value: focusedSetID
            )

            if let rest, !sets.contains(where: { $0.objectID == rest.setID }) {
                actions.restContent()
                    .padding(.vertical, 6)
                    .transition(restPillTransition)
            }

            // Shaped and placed like Log Set, so it reads as a button and not as an empty set. Soft, so Log Set stays the
            // one filled blue button.
            Button {
                actions.addSet(workoutExercise)
            } label: {
                Label("Add Set", systemImage: "plus")
                    .font(.headline)
                    .foregroundStyle(LiteweightTheme.accent)
                    .frame(maxWidth: .infinity, minHeight: InlineWorkoutSetLayout.compactRowHeight)
                    .background(LiteweightTheme.accentSoft, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            // The set being logged reaches past the rows and has its own margin; this is where that leaves Log Set.
            .padding(.horizontal, InlineWorkoutSetLayout.focusedPadding - InlineWorkoutSetLayout.completedChromeExpansion)
            .padding(.top, 8)
        }
    }

    private var workoutExerciseNotes: some View {
        let exerciseNote = input.exerciseNote
        let planNote = input.planNote
        let hasPinnedNotes = exerciseNote != nil || planNote != nil
        // The header's 44 pt thumbnail and 10 pt gap establish the title column.
        let titleInset = LiteweightTheme.iconButtonSize + 10
        let noteIconWidth: CGFloat = 14
        let noteIconGap: CGFloat = 6

        let spokenNotes = [
            exerciseNote.map { "Exercise: \($0)" },
            planNote.map { "Workout Plan: \($0)" },
            input.workoutNote.map { "This Workout: \($0)" }
        ].compactMap { $0 }.joined(separator: ". ")

        return VStack(alignment: .leading, spacing: 6) {
            if hasPinnedNotes {
                Button {
                    actions.editNote(workoutExercise, false, true)
                } label: {
                    // One target owns the minimum height; previews retain their
                    // natural text heights rather than becoming separate rows.
                    VStack(alignment: .leading, spacing: 4) {
                        if let exerciseNote {
                            pinnedWorkoutExerciseNote(title: "Exercise", systemImage: "pin", text: exerciseNote,
                                                      iconWidth: noteIconWidth)
                        }
                        if let planNote {
                            pinnedWorkoutExerciseNote(title: "Workout plan", systemImage: "list.bullet", text: planNote,
                                                      iconWidth: noteIconWidth)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: LiteweightTheme.controlHeight, alignment: .bottomLeading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // One short note sits at the bottom of its full-size target; take back the blank above it.
                .padding(.top, -10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Notes")
                .accessibilityValue(spokenNotes)
                .accessibilityHint("Opens notes")
            }
            // The empty "Add a note…" line only on the exercise being worked; one on every
            // card was noise. A written note always shows (build 140).
            if fold.isCurrent || input.workoutNote?.isEmpty == false {
                LoggerTextField("Add a note…", text: Binding(
                    get: { workoutExercise.comment ?? "" },
                    set: { actions.setComment($0, workoutExercise) }
                ), axis: .vertical)
                    .equatable()
                    .lineLimit(1...2)
                    .accessibilityLabel("Notes for this workout only")
                    .font(.subheadline)
                    .foregroundStyle(LiteweightTheme.secondaryText)
                    .padding(.leading, hasPinnedNotes ? noteIconWidth + noteIconGap : 0)
                    .padding(.top, hasPinnedNotes ? 0 : 8)
            }
        }
        .padding(.leading, hasPinnedNotes ? titleInset - noteIconWidth - noteIconGap : 0)
    }

    private func pinnedWorkoutExerciseNote(
        title: String, systemImage: String, text: String, iconWidth: CGFloat
    ) -> some View {
        let preview = Text("\(title): ").fontWeight(.semibold) + Text(text)

        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: systemImage)
                .frame(width: iconWidth)
                .accessibilityHidden(true)

            // The hidden clamped copy supplies the actual two-line height at
            // this width and Dynamic Type size. Only overflow selects More.
            preview
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hidden()
                .overlay(alignment: .leading) {
                    ViewThatFits(in: .vertical) {
                        preview
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            preview
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("More")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LiteweightTheme.accent)
                                .fixedSize()
                        }
                    }
                }
        }
        .font(.footnote)
        .foregroundStyle(LiteweightTheme.secondaryText)
    }

    private func exerciseNameButton(_ exercise: Exercise) -> some View {
        Button {
            actions.showExercise(exercise)
        } label: {
            exerciseNameText
        }
        .buttonStyle(.plain)
        .accessibilityHint("Double tap to open. Touch and hold to arrange exercises.")
        .accessibilityAction(named: Text("Reorder Exercises")) {
            actions.arrangeExercises(workoutExercise)
        }
    }

    private func exerciseMetadata(_ snapshot: LoggerExerciseSnapshot) -> some View {
        let layout = usesAccessibilityHeaderLayout
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))
        let equipment = snapshot.equipmentTitle
        let showsRest = snapshot.showsRest
        // A quiet secondary line; the muscle color lives on the progress bar and the
        // folded set strip instead (build 140; it tinted this line from build 121).
        return layout {
            if !equipment.isEmpty {
                Text(equipment + (showsRest && !usesAccessibilityHeaderLayout ? " ·" : ""))
                    .font(.subheadline)
                    .foregroundStyle(LiteweightTheme.secondaryText)
                    .lineLimit(usesAccessibilityHeaderLayout ? 2 : 1)
            }
            if showsRest {
                exerciseRestButton(idleTint: LiteweightTheme.secondaryText)
            }
        }
    }

    /// What people reach for between sets comes first. Choices and pairs of rarely used entries are submenus, so the
    /// whole menu fits on the screen.
    @ViewBuilder
    private func exerciseMenuItems(
        for workoutExercise: WorkoutExercise,
        snapshot: LoggerExerciseSnapshot,
        isBarbell: Bool
    ) -> some View {
        let sets = snapshot.sets
        Section {
            Button("Replace", systemImage: "arrow.triangle.2.circlepath") {
                actions.replaceExercise(workoutExercise)
            }
            Button("Superset", systemImage: "link") {
                actions.configureSuperset(workoutExercise)
            }
            Button("Reorder Exercises", systemImage: "arrow.up.arrow.down") {
                actions.arrangeExercises(workoutExercise)
            }
        }

        Section {
            if let workingSet = sets.first(where: { $0.tagValue != .warmUp }),
               !sets.contains(where: { $0.tagValue == .warmUp }),
               snapshot.trackingType.usesWeight,
               snapshot.workingWeight > 0 {
                Button("Add Warm-Up Sets", systemImage: "flame") {
                    actions.addWarmups(workingSet, isBarbell)
                }
            }
            if isBarbell, let workingSet = sets.first(where: { $0.tagValue != .warmUp }) ?? sets.first {
                calculatorMenuItems(workingSet)
            }
            Picker(selection: Binding(
                get: { snapshot.trackingType },
                set: { actions.setTrackingType($0, workoutExercise) }
            )) {
                ForEach(SetTrackingType.allCases) { type in
                    Text(type.title).tag(type)
                }
            } label: {
                Label("Set Type", systemImage: "tablecells")
            }
            .pickerStyle(.menu)
            noteMenuItems(for: workoutExercise)
        }

        Section {
            Button("Remove Exercise", systemImage: "trash", role: .destructive) {
                actions.removeExercise(workoutExercise)
            }
        }
    }

    /// A submenu only when both calculators are on; one alone is its own entry.
    @ViewBuilder
    private func calculatorMenuItems(_ workingSet: WorkoutSet) -> some View {
        let plates = Button("Plate Calculator", systemImage: "plusminus") { actions.openPlates(workingSet, nil) }
        let warmUp = Button("Warm-up Calculator", systemImage: "flame") { actions.openWarmups(workingSet) }
        switch (input.showPlateCalculator, input.showWarmUpCalculator) {
        case (true, true):
            Menu("Calculators", systemImage: "plusminus") {
                plates
                warmUp
            }
        case (true, false): plates
        case (false, true): warmUp
        case (false, false): EmptyView()
        }
    }

    /// A submenu only when the exercise has both notes; one alone is its own entry.
    @ViewBuilder
    private func noteMenuItems(for workoutExercise: WorkoutExercise) -> some View {
        let exerciseNote = Button("Edit Exercise Note", systemImage: "pin") {
            actions.editNote(workoutExercise, false, false)
        }
        let planNote = Button("Edit Workout Plan Note", systemImage: "list.bullet") {
            actions.editNote(workoutExercise, true, false)
        }
        switch (workoutExercise.exerciseUuid != nil, input.canEditPlanNote) {
        case (true, true):
            Menu("Notes", systemImage: "note.text") {
                exerciseNote
                planNote
            }
        case (true, false): exerciseNote
        case (false, true): planNote
        case (false, false): EmptyView()
        }
    }

    @ViewBuilder
    private func setTableHeader(trackingType: SetTrackingType) -> some View {
        if !usesAccessibilityHeaderLayout {
            HStack(spacing: InlineWorkoutSetLayout.spacing) {
                Text("SET")
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: InlineWorkoutSetLayout.setWidth)
                Text("PREVIOUS")
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: InlineWorkoutSetLayout.previousWidth, alignment: .center)
                ForEach(trackingType.columns) { column in
                    Text(trackingType.header(for: column, weightUnit: input.weightUnit.unit.symbol,
                                             distanceUnit: WorkoutSet.distanceUnit(input.weightUnit)))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
                if input.logRPE {
                    Text("RPE")
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: InlineWorkoutSetLayout.rpeWidth)
                }
                Color.clear
                    .frame(width: InlineWorkoutSetLayout.completionWidth, height: 1)
                    .accessibilityHidden(true)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(LiteweightTheme.secondaryText)
            .multilineTextAlignment(.center)
            .padding(.bottom, InlineWorkoutSetLayout.spacing)
        }
    }

    /// Only the exercise whose rest is running refreshes each second; every other card's
    /// label is static, so idle exercises don't re-evaluate on the clock (build 130).
    @ViewBuilder
    private func exerciseRestButton(idleTint: Color) -> some View {
        if timer != nil && restTimerIsCounting {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                exerciseRestButtonContent(idleTint: idleTint)
            }
        } else {
            exerciseRestButtonContent(idleTint: idleTint)
        }
    }

    private func exerciseRestButtonContent(idleTint: Color) -> some View {
        let remaining = restTimerRemainingTime ?? 0
        let running = timer != nil && remaining > 0
        let time = running ? restTimerCountdownText(remaining) : restTimerTitle
        return Group {
            Button {
                if running {
                    actions.showRest(workoutExercise)
                } else {
                    actions.toggleRestRuler(workoutExercise)
                }
            } label: {
                // A cyan timer glyph and a gray length: the muscle-colored "Rest 3:00" read as
                // a warning on red muscles. A running countdown keeps its own tint (build 140).
                HStack(spacing: 3) {
                    Image(systemName: "timer")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(running ? restTimerTint : LiteweightTheme.metricTime)
                    Text(time)
                        .font(.liteweightMetric(.subheadline, weight: running ? .semibold : .regular))
                        .foregroundStyle(running ? restTimerTint : idleTint)
                        .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: true))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minHeight: 24)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: timer)
            .animation(LiteweightMotion.preferred(LiteweightMotion.fade, reduceMotion: reduceMotion), value: timer?.isPaused == true)
            .accessibilityLabel("Exercise rest length")
            .accessibilityValue(time)
            .accessibilityHint(running ? "Shows the running rest timer" : "Shows rest length")
            .contextMenu {
                Button("Use Workout Default") {
                    actions.useDefaultRest(workoutExercise)
                }
            }
        }
    }

}

/// Keeps all note scopes in one presentation, reusing the staged editors and
/// their existing Save/Cancel behavior without stacking another sheet.
private struct WorkoutExerciseNotesSheet: View {
    @Environment(\.dismiss) private var dismiss
    let exerciseNote: String?
    let planNote: String?
    let workoutNote: String?
    let canEditExercise: Bool
    let canEditPlan: Bool
    let exerciseEditor: () -> ExerciseNoteEditorSheet
    let planEditor: () -> ExerciseNoteEditorSheet
    let onSaveWorkout: (String) -> Bool

    private enum Field {
        case exercise, plan, workout
    }
    @State private var editing: Field?

    var body: some View {
        Group {
            if let editing {
                switch editing {
                case .exercise:
                    exerciseEditor()
                case .plan:
                    planEditor()
                case .workout:
                    ExerciseNoteEditorSheet(
                        title: "This Workout",
                        subtitle: "Saved only with this exercise in this workout.",
                        text: workoutNote ?? "",
                        onSave: onSaveWorkout
                    )
                }
            } else {
                NavigationStack {
                    Form {
                        Section {
                            if canEditExercise {
                                noteAction("Add Exercise Note", text: exerciseNote, field: .exercise)
                            } else {
                                Text(exerciseNote ?? "No exercise note.")
                                    .foregroundStyle(LiteweightTheme.secondaryText)
                            }
                        } header: {
                            Text("Exercise")
                        } footer: {
                            Text(canEditExercise
                                 ? "Shown in every workout that includes this exercise."
                                 : "An exercise note needs a linked exercise from the library.")
                        }

                        Section {
                            if canEditPlan {
                                noteAction("Add Workout Plan Note", text: planNote, field: .plan)
                            } else {
                                Text(planNote ?? "No workout plan note.")
                                    .foregroundStyle(LiteweightTheme.secondaryText)
                            }
                        } header: {
                            Text("Workout Plan")
                        } footer: {
                            Text(canEditPlan
                                 ? "Shown whenever you start from this saved workout."
                                 : "This exercise isn't linked to a saved workout plan. Plan notes can't be edited here.")
                        }

                        Section {
                            noteAction("Add Workout Note", text: workoutNote, field: .workout)
                        } header: {
                            Text("This Workout")
                        } footer: {
                            Text("Saved only with this exercise in this workout.")
                        }
                    }
                    .navigationTitle("Notes")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func noteAction(_ prompt: String, text: String?, field: Field) -> some View {
        Button {
            editing = field
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(text ?? prompt)
                    .foregroundStyle(LiteweightTheme.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "pencil")
                    .foregroundStyle(LiteweightTheme.accent)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: LiteweightTheme.controlHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the note for editing")
    }
}

/// Capture the recap once when the editor opens. Record classification queries
/// stay out of the body so scrubbing effort does no Core Data work.
private struct FinishWorkoutRecap {
    struct Record: Identifiable {
        let id: NSManagedObjectID
        let exerciseName: String
        let title: String
        let setSummary: String
    }

    var setCount = 0
    var exerciseCount = 0
    var averageRPE = "–"
    var groups: [LiteweightSessionStrip.ExerciseGroup] = []
    var records: [Record] = []
    var accessibilitySummary = "No completed sets."

    init() {}

    init(workout: Workout, exercises: [Exercise], weightUnit: WeightUnit) {
        let workoutExercises = workout.exercises
        var entries: [(set: WorkoutSet, exercise: WorkoutExercise, order: Int)] = []
        for exercise in workoutExercises {
            let sets = exercise.sets
            if sets.contains(where: \.isCompleted) { exerciseCount += 1 }
            for set in sets where set.isCompleted {
                entries.append((set, exercise, entries.count))
            }
        }
        // Legacy timestamps fall back to session start, then relationship order.
        let fallback = workout.start ?? .distantPast
        entries.sort {
            let lhs = $0.set.completedAt ?? fallback
            let rhs = $1.set.completedAt ?? fallback
            return lhs == rhs ? $0.order < $1.order : lhs < rhs
        }
        setCount = entries.count
        let rpes = entries.compactMap { $0.set.rpeValue }.filter { $0 > 0 }
        if !rpes.isEmpty {
            averageRPE = (rpes.reduce(0, +) / Double(rpes.count))
                .formatted(.number.precision(.fractionLength(0...1)))
        }

        var groupExercise: NSManagedObjectID?
        var groupLabel = ""
        var bars: [LiteweightSessionStrip.Set] = []
        var historyByExercise: [NSManagedObjectID: [WorkoutSet]] = [:]
        var warmUpCount = 0
        for entry in entries {
            let name = entry.exercise.exercise(in: exercises)?.title ?? "Unknown exercise"
            if groupExercise != entry.exercise.objectID {
                if !bars.isEmpty { groups.append(.init(label: groupLabel, sets: bars)) }
                groupExercise = entry.exercise.objectID
                groupLabel = name
                bars = []
            }

            let isRecord = entry.set.isPersonalRecord == true
            let isWarmUp = entry.set.tagValue == .warmUp
            if isWarmUp { warmUpCount += 1 }
            let volume = Self.volume(of: entry.set)
            bars.append(.init(
                kind: isWarmUp ? .warmUp : isRecord ? .record : .normal,
                completedAt: entry.set.completedAt,
                duration: entry.set.durationValue,
                volume: WeightUnit.convert(weight: volume, from: .metric, to: weightUnit),
                result: entry.set.resultTitle(weightUnit: weightUnit),
                rpe: entry.set.rpeValue
            ))

            if isRecord {
                let id = entry.exercise.objectID
                if historyByExercise[id] == nil, let context = workout.managedObjectContext,
                   let history = try? context.fetch(entry.exercise.historyFetchRequest) {
                    historyByExercise[id] = history.flatMap {
                        $0.sets.filter(\.isCompleted)
                    }
                }
                let precedingSets = entries.filter {
                    $0.order < entry.order && $0.exercise.exerciseUuid == entry.exercise.exerciseUuid
                }.map(\.set)
                let priorSets = historyByExercise[id].map { $0 + precedingSets }
                records.append(.init(
                    id: entry.set.objectID,
                    exerciseName: name,
                    title: Self.recordTitle(for: entry.set, priorSets: priorSets, weightUnit: weightUnit),
                    setSummary: entry.set.resultTitle(weightUnit: weightUnit)
                ))
            }
        }
        if !bars.isEmpty { groups.append(.init(label: groupLabel, sets: bars)) }
        let exerciseSummary = groups.map { "\($0.label), \($0.sets.count) \($0.sets.count == 1 ? "set" : "sets")" }.joined(separator: "; ")
        accessibilitySummary = "Session: \(setCount) completed sets, \(warmUpCount) warm-up sets, \(records.count) personal records. \(exerciseSummary)."
    }

    private static func volume(of set: WorkoutSet) -> Double {
        set.trackedVolume
    }

    private static func recordTitle(for set: WorkoutSet, priorSets: [WorkoutSet]?, weightUnit: WeightUnit) -> String {
        // isPersonalRecord means a weight/repetition improvement, not necessarily
        // an estimated 1RM record. Only name a more specific record with evidence.
        guard let priorSets, !priorSets.isEmpty else { return "New personal record" }
        if let maximum = priorSets.map(\.weightValue).max(), set.weightValue > maximum {
            return "Heaviest weight"
        }
        let atWeight = priorSets.filter { $0.weightValue == set.weightValue }
        if let maximum = atWeight.map(\.repetitionsValue).max(), set.repetitionsValue > maximum {
            let weight = WeightUnit.format(weight: set.weightValue, from: .metric, to: weightUnit)
            return "Most reps at \(weight)"
        }
        return "New personal record"
    }
}

/// One burst of the app icon's three plates over the top of Workout Complete (build 121).
/// The colors follow the TEMPORARY brand plates. One Canvas, no hit testing, hidden from
/// VoiceOver, and gone after the fall; callers skip it under Reduce Motion.
private struct FinishPlateConfetti: View {
    private static let duration: TimeInterval = 2.5

    @State private var isDone = false

    /// DEBUG `-liteweightHoldConfetti` freezes the burst mid-fall so a screenshot can show it.
    private static var heldElapsed: TimeInterval? {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-liteweightHoldConfetti") ? 1.1 : nil
        #else
        nil
        #endif
    }

    /// The pieces fall on Core Animation's render server, so a busy main thread can't stutter them (build 134).
    var body: some View {
        if !isDone {
            LiteweightConfettiView(heldElapsed: Self.heldElapsed)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .task {
                    guard Self.heldElapsed == nil else { return }
                    try? await Task.sleep(for: .seconds(Self.duration + 0.1))
                    isDone = true
                }
        }
    }
}

private struct FinishWorkoutRecordRow: View {
    let record: FinishWorkoutRecap.Record
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasAppeared = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Records wear the achievement gold and the same PR badge as the logger (build 121).
            Image(systemName: "trophy.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(LiteweightTheme.achievementText)
                .symbolEffect(.bounce, options: .nonRepeating, value: hasAppeared && !reduceMotion)
                .frame(width: 36, height: 36)
                .background(LiteweightTheme.achievementContainer, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(record.exerciseName)
                    .font(.body.weight(.semibold))
                Text(record.title)
                    .font(.subheadline)
                    .foregroundStyle(LiteweightTheme.secondaryText)
                Text(record.setSummary)
                    .font(.liteweightMetric(.caption, weight: .semibold))
                    .foregroundStyle(LiteweightTheme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            LiteweightPRBadge()
        }
        .padding(.vertical, 4)
        .opacity(hasAppeared ? 1 : 0)
        .animation(LiteweightMotion.preferred(LiteweightMotion.fade, reduceMotion: reduceMotion), value: hasAppeared)
        .accessibilityElement(children: .combine)
        .onAppear { hasAppeared = true }
    }
}

/// The same effort graph is used when finishing and when editing history.
private struct FinishWorkoutEffortControl: View {
    @Binding var rating: Int

    var body: some View {
        VStack(spacing: 16) {
            Text("Rate Your Effort")
                .font(.title.weight(.bold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)

            EffortRatingGraph(rating: $rating, allowsUnrated: true)
                .frame(maxWidth: .infinity)

            if rating > 0 {
                Button("Clear Rating") { rating = 0 }
                    .font(.body)
                    .frame(maxWidth: .infinity, minHeight: LiteweightTheme.controlHeight)
                    .buttonStyle(.borderless)
                    .accessibilityHint("Leaves session effort unrated")
            }
        }
        .padding(.vertical, 8)
    }
}

enum CurrentWorkoutPersistence {
    static func perform(
        in context: NSManagedObjectContext,
        save: () throws -> Void,
        mutation: () throws -> Void
    ) throws {
        try context.persistMutation(save: save, mutation: mutation)
    }
}

private enum FinishWorkoutMediaKind: Equatable {
    case image
    case video

    init(url: URL) {
        let videoExtensions = Set(["mov", "mp4", "m4v", "avi", "hevc"])
        self = videoExtensions.contains(url.pathExtension.lowercased()) ? .video : .image
    }
}

private enum FinishWorkoutMediaError: LocalizedError {
    case missingWorkoutIdentifier
    case unreadableMedia

    var errorDescription: String? {
        switch self {
        case .missingWorkoutIdentifier:
            return "This workout does not have an identifier yet."
        case .unreadableMedia:
            return "The selected media could not be read."
        }
    }
}

/// A picked photo or video as a file. Loading it as data would hold a long video in memory at once.
private struct FinishWorkoutMediaFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try Self.copy(of: $0) }
        FileRepresentation(importedContentType: .image) { try Self.copy(of: $0) }
    }

    /// The received file is only there until the import returns.
    private static func copy(of received: ReceivedTransferredFile) throws -> Self {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: false)
            .appendingPathExtension(received.file.pathExtension)
        try FileManager.default.copyItem(at: received.file, to: url)
        return Self(url: url)
    }
}

/// Sits above the scrolling/collapsing region, so the pill's 66 pt content
/// clearance stays relative to the same scroll-view origin in both states.
private struct WorkoutSessionProgressBar: View {
    private static let exerciseGap: CGFloat = 4
    private static let setGap: CGFloat = 1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var exerciseStore: ExerciseStore
    @ObservedObject var workout: Workout
    let focusedExerciseID: NSManagedObjectID?
    let onSelect: (NSManagedObjectID) -> Void
    private var exercises: [WorkoutExercise] {
        workout.exercises
    }
    @State private var selectedExerciseID: NSManagedObjectID?
    @State private var selectionFeedback = 0

    private func sets(for exercise: WorkoutExercise) -> [WorkoutSet] {
        exercise.sets
    }

    private var totalCount: Int { exercises.reduce(0) { $0 + sets(for: $1).count } }
    private var completedCount: Int { exercises.reduce(0) { $0 + sets(for: $1).filter(\.isCompleted).count } }
    private var currentExercise: WorkoutExercise? {
        exercises.first { $0.objectID == focusedExerciseID }
    }

    var body: some View {
        GeometryReader { proxy in
            let available = max(0, proxy.size.width - CGFloat(max(exercises.count - 1, 0)) * Self.exerciseGap)
            HStack(spacing: Self.exerciseGap) {
                ForEach(exercises, id: \.objectID) { exercise in
                    let count = sets(for: exercise).count
                    let fraction = totalCount > 0 ? Double(count) / Double(totalCount) : 1 / Double(max(exercises.count, 1))
                    let width = available * fraction
                    segment(exercise, width: width)
                        .frame(width: width, height: 6)
                }
            }
            // One 44 pt tall touch surface maps taps to their segment, including
            // narrow segments, without overlapping individual button targets.
            .frame(height: LiteweightTheme.controlHeight)
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { value in
                var edge: CGFloat = 0
                for exercise in exercises {
                    let fraction = totalCount > 0
                        ? Double(sets(for: exercise).count) / Double(totalCount)
                        : 1 / Double(max(exercises.count, 1))
                    edge += available * fraction + Self.exerciseGap
                    if value.location.x <= edge {
                        select(exercise)
                        return
                    }
                }
                if let last = exercises.last { select(last) }
            })
            .frame(height: 6)
        }
        .frame(height: 6)
        .sensoryFeedback(.selection, trigger: selectionFeedback) { _, _ in SettingsStore.shared.workoutHaptics }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Workout progress")
        .accessibilityValue(accessibilitySummary)
        .accessibilityAdjustableAction { direction in
            guard !exercises.isEmpty else { return }
            let id = selectedExerciseID ?? currentExercise?.objectID
            let index = exercises.firstIndex { $0.objectID == id } ?? 0
            switch direction {
            case .increment: select(exercises[min(index + 1, exercises.count - 1)])
            case .decrement: select(exercises[max(index - 1, 0)])
            default: break
            }
        }
    }

    private func segment(_ exercise: WorkoutExercise, width: CGFloat) -> some View {
        let allSets = sets(for: exercise)
        let completed = allSets.filter(\.isCompleted)
        let fillWidth = width * Double(completed.count) / Double(max(allSets.count, 1))
        // With very many sets the gaps would eat the bar, so it stays solid below 4 pt a set.
        let setGap = width / CGFloat(max(allSets.count, 1)) < 4 ? 0 : Self.setGap
        // Each exercise's run wears its muscle's color, its to-do sets the same color at 25%;
        // an exercise without a muscle group keeps accent on the neutral track (build 121).
        let group = exercise.exerciseUuid.flatMap { exerciseStore.exercisesByUUID[$0] }?.muscleGroup
        let hasMuscle = LiteweightPalette.hasMuscleColor(group)
        let tint = hasMuscle ? LiteweightTheme.muscle(group) : LiteweightTheme.accent
        return Capsule()
            .fill(hasMuscle ? tint.opacity(0.25) : LiteweightTheme.tertiaryFill)
            .overlay(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(completed, id: \.objectID) { set in
                        Rectangle()
                            .fill(set.tagValue == nil ? tint : LiteweightTheme.setFill(for: set.tagValue).tint.opacity(0.7))
                    }
                }
                .frame(width: fillWidth)
            }
            .clipShape(Capsule())
            // Each fill edge lands inside a gap, since both divide the width by the set count.
            .mask {
                HStack(spacing: setGap) {
                    ForEach(0..<max(allSets.count, 1), id: \.self) { _ in Rectangle() }
                }
            }
            .frame(height: 6)
            .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: completed.count)
            .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: allSets.count)
    }

    private var accessibilitySummary: String {
        let progress = "\(completedCount) of \(totalCount) sets complete"
        guard let currentExercise else { return progress }
        let title = currentExercise.exercise(in: exerciseStore.exercises)?.title ?? "Unknown Exercise"
        return "\(progress), current exercise \(title)"
    }

    private func select(_ exercise: WorkoutExercise) {
        selectedExerciseID = exercise.objectID
        selectionFeedback += 1
        onSelect(exercise.objectID)
    }
}

/// When each running set stopwatch started. Folding an exercise or minimizing the logger removes its row, and the
/// time has to keep running.
@MainActor
enum SetStopwatches {
    static var starts: [NSManagedObjectID: Date] = [:]
}

enum InlineWorkoutSetLayout {
    // On a 393 pt phone, the 353 pt card interior leaves 63.5 pt per value
    // with RPE on: 196 pt fixed columns + five 6 pt gaps. Previous stays visible.
    static let spacing: CGFloat = 6
    static let stackedSpacing: CGFloat = 12
    static let labelSpacing: CGFloat = 4
    static let visualHeight: CGFloat = 40
    static let compactRowHeight: CGFloat = 52
    static let completionSymbolSize: CGFloat = 24
    static let completedChromeExpansion: CGFloat = 6
    static let focusedPadding: CGFloat = 10
    static let setWidth: CGFloat = 44
    static let previousWidth: CGFloat = 64
    static let rpeWidth: CGFloat = 44
    static let completionWidth: CGFloat = 44
}

struct InlineWorkoutSetRow: View, Equatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var settingsStore: SettingsStore
    @ObservedObject var set: WorkoutSet
    // Keep the inline hint current after local setup edits and peer sync.
    @ObservedObject private var plateInventoryCache = PlateCalculatorStorageKeys.inventoryCache
    @ObservedObject private var plateLoadoutsCache = PlateCalculatorStorageKeys.loadoutsCache
    @ScaledMetric(relativeTo: .footnote) private var previousFontSize: CGFloat = 13
    @StoredSetting(LiteweightTips.generationKey) private var tipGeneration = 0

    let index: Int
    let trackingType: SetTrackingType
    private var usesDuration: Bool { trackingType.usesDuration }
    let isBarbell: Bool
    let equipment: [String]
    let previousTitle: String
    let onOpenPlateCalculator: (PlateLoadout.Mode?) -> Void
    let onToggleCompleted: () -> Void
    let onDelete: () -> Bool
    let onChanged: () -> Bool
    var allowsSwipeToDelete = false
    /// Whether this row is the logger's one open swipe. A value, not a binding: a fresh binding
    /// compares unequal on every update and re-evaluated every row (build 134). Writes go through `actions`.
    var isSwipeOpen = false
    fileprivate let actions: LoggerActions
    var isCurrent = false
    // Stored in kilograms, just like the set; history is only a suggestion.
    var previousWeight: Double? = nil
    var previousRepetitions: Int? = nil
    // Entry defaults use kilograms; the opt-in overload chip uses display units.
    var suggestedValues: SetValuePrefill.Values? = nil
    var suggestion: LoggerAssist.Suggestion? = nil
    var restReadyPulse = 0
    var loggerViewport = CGRect.zero
    var onEditorSheetChanged: ((Bool) -> Void)? = nil
    var onCompletionFlow: (() -> Void)? = nil
    var onValueEdited: ((SetTrackingType.Column) -> Void)? = nil
    var onRPEChanged: (() -> Bool)? = nil
    var onRPEDismissed: (() -> Void)? = nil

    static func == (lhs: Self, rhs: Self) -> Bool {
        // Callbacks and the swipe binding forward only through this stable relay.
        // Managed values, settings and local editor state keep their own observation.
        return lhs.actions === rhs.actions && lhs.set === rhs.set
            && lhs.index == rhs.index && lhs.trackingType == rhs.trackingType
            && lhs.isBarbell == rhs.isBarbell && lhs.equipment == rhs.equipment
            && lhs.previousTitle == rhs.previousTitle && lhs.previousWeight == rhs.previousWeight
            && lhs.previousRepetitions == rhs.previousRepetitions && lhs.suggestedValues == rhs.suggestedValues
            && lhs.suggestion == rhs.suggestion && lhs.restReadyPulse == rhs.restReadyPulse
            && lhs.loggerViewport == rhs.loggerViewport && lhs.isCurrent == rhs.isCurrent
            && lhs.allowsSwipeToDelete == rhs.allowsSwipeToDelete && lhs.isSwipeOpen == rhs.isSwipeOpen
            && (lhs.onCompletionFlow == nil) == (rhs.onCompletionFlow == nil)
            && (lhs.onEditorSheetChanged == nil) == (rhs.onEditorSheetChanged == nil)
            && (lhs.onValueEdited == nil) == (rhs.onValueEdited == nil)
            && (lhs.onRPEChanged == nil) == (rhs.onRPEChanged == nil)
            && (lhs.onRPEDismissed == nil) == (rhs.onRPEDismissed == nil)
    }

    private var displayedValues: SetValuePrefill.Values {
        if !set.isCompleted, let suggestedValues { return suggestedValues }
        return .init(weight: set.weight?.doubleValue, repetitions: set.repetitions?.intValue,
                     duration: set.durationValue, distance: set.distanceValue)
    }

    private var showsFocusedEditor: Bool {
        isCurrent && trackingType.usesReps && !set.isCompleted && !isClosingToLogged
    }

    /// Log Set closes the editor and turns the row blue before the save lands.
    private var showsCompleted: Bool {
        return (set.isCompleted || isClosingToLogged) && !holdsCompletionLook
    }

    private var focusedLayoutAnimation: Animation? {
        if fadesCompletion { return LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion) }
        if onCompletionFlow != nil { return reduceMotion ? nil : LiteweightMotion.focusScroll }
        return LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)
    }

    private var completionAnimation: Animation? {
        if fadesCompletion { return LiteweightMotion.preferred(LiteweightMotion.reveal, reduceMotion: reduceMotion) }
        if onCompletionFlow != nil { return focusedLayoutAnimation }
        return LiteweightMotion.preferred(
            isCurrent && !usesDuration ? LiteweightMotion.collapse : LiteweightMotion.snappy, reduceMotion: reduceMotion
        )
    }

    @State private var stepFeedback = 0
    @State private var suggestionFeedback = 0
    @State private var isFocusedEditorVisible = false
    @State private var restGlowOpacity = 0.0
    @State private var restGlowRequest = 0
    @State private var handledRestGlowRequest = 0
    @State private var completionFeedback = 0
    @State private var isRaisedCurrent = false
    @State private var completionBounce = 0
    @State private var checkReveal: CGFloat = 0
    @State private var holdsCompletionLook = false
    @State private var fadesCompletion = false
    @State private var completionRevealID = 0
    /// Log Set's close runs on this local state, ahead of the save, so nothing the
    /// save redraws can drop its animation (it did: the editor vanished in one frame).
    @State private var isClosingToLogged = false
    /// Log Set fades the editor's contents before its space closes, so the rows
    /// below never rise through it.
    @State private var hidesEditorContents = false
    /// `isPersonalRecord` runs Core Data fetches, so the row asks once per change of its
    /// values instead of on every redraw; a fresh record pops its badge in (build 121).
    @State private var isRecord = false
    @State private var hasCheckedRecord = false

    private struct RecordCheck: Equatable {
        let completed: Bool
        let weight: Double
        let repetitions: Int16
        let duration: Double?
        let distance: Double?
        let alerts: Bool
    }

    private var recordCheck: RecordCheck {
        RecordCheck(completed: set.isCompleted, weight: set.weightValue, repetitions: set.repetitionsValue,
                    duration: set.durationValue, distance: set.distanceValue,
                    alerts: settingsStore.personalRecordAlerts)
    }

    private var completionAccessibilityValue: String {
        guard set.isCompleted else { return "Not completed" }
        return isRecord ? "Completed, personal record" : "Completed"
    }

    private var valueColor: Color {
        return showsCompleted || isRaisedCurrent ? LiteweightTheme.primaryText : LiteweightTheme.secondaryText
    }

    private var weightIsChanged: Bool { displayedValues.weight != nil }
    private var repetitionsAreChanged: Bool { displayedValues.repetitions != nil }

    private var badgeColor: Color {
        if showsCompleted { return LiteweightTheme.setFill(for: set.tagValue).tint }
        if set.tagValue == .warmUp { return LiteweightTheme.metricSets }
        return isRaisedCurrent ? LiteweightTheme.accent : LiteweightTheme.secondaryText
    }

    private var badgeFill: Color {
        if showsCompleted {
            switch set.tagValue {
            case .warmUp: return LiteweightTheme.setWarmUpContainer
            case .dropSet: return LiteweightTheme.setDropContainer
            case .failure: return LiteweightTheme.setFailureContainer
            case nil: return .clear
            }
        }
        if set.tagValue == .warmUp { return LiteweightTheme.metricSetsContainer }
        return .clear
    }

    private var completionImage: some View {
        Image(systemName: showsCompleted ? "checkmark.circle.fill" : "circle")
            .symbolRenderingMode(.palette)
            .foregroundStyle(
                showsCompleted ? LiteweightTheme.onAccent : (isRaisedCurrent ? LiteweightTheme.accent : LiteweightTheme.tertiaryText),
                LiteweightTheme.accent
            )
            .font(.system(size: InlineWorkoutSetLayout.completionSymbolSize, weight: .regular))
    }

    @ViewBuilder
    private var completionSymbol: some View {
        if reduceMotion {
            completionImage.contentTransition(.opacity)
        } else {
            ZStack {
                // Keep the blue disc visible while the symbol's white check draws in.
                Circle()
                    .fill(LiteweightTheme.accent)
                    .opacity(showsCompleted ? 1 : 0)
                completionImage
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, options: .nonRepeating, value: completionBounce)
                    .mask {
                        Rectangle()
                            .scaleEffect(x: showsCompleted ? checkReveal : 1, anchor: .leading)
                    }
            }
            .frame(width: InlineWorkoutSetLayout.completionSymbolSize, height: InlineWorkoutSetLayout.completionSymbolSize)
        }
    }

    @State private var showingRPEPicker = false
    @State private var advancesAfterRPE = false
    @State private var showingDurationPicker = false
    @State private var showingDurationSaveError = false
    @State private var inlineTimerStart: Date?

    /// Timed sets can be run like a stopwatch instead of dialling in a target
    /// first: tap to start, tap to bank the elapsed time.
    @ViewBuilder
    private var durationControl: some View {
        if settingsStore.inlineSetTimer, !set.isCompleted {
            Group {
                if let start = inlineTimerStart {
                    TimelineView(.periodic(from: start, by: 1)) { context in
                        inlineTimerButton(now: context.date)
                    }
                } else {
                    inlineTimerButton(now: .now)
                }
            }
            .contextMenu {
                Button("Enter Duration", systemImage: "keyboard") { showingDurationPicker = true }
            }
        } else {
            Button(action: { showingDurationPicker = true }) {
                durationLabel(
                    text: displayedValues.duration.map(SetTrackingType.durationText) ?? "—",
                    isRunning: false
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Set duration")
            .accessibilityValue(displayedValues.duration.map(SetTrackingType.durationText) ?? "Not entered")
        }
    }

    private func inlineTimerButton(now: Date) -> some View {
        Button {
            stepFeedback += 1
            toggleInlineTimer()
        } label: {
            durationLabel(text: inlineTimerText(now: now), isRunning: inlineTimerStart != nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(inlineTimerStart == nil ? "Start set timer" : "Stop set timer")
        .accessibilityValue(inlineTimerText(now: now))
    }

    private func durationLabel(text: String, isRunning: Bool) -> some View {
        HStack(spacing: InlineWorkoutSetLayout.spacing) {
            if trackingType.columns.count == 1 || isRunning {
                Image(systemName: isRunning ? "stop.fill" : "stopwatch")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(
                        isRunning ? LiteweightTheme.danger : (showsCompleted || isRaisedCurrent ? LiteweightTheme.metricTime : LiteweightTheme.secondaryText)
                    )
            }
            Text(text)
                .font(.liteweightMetric(.title3))
                .foregroundColor(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(isRunning ? .identity : reduceMotion ? .opacity : .numericText())
                .animation(isRunning ? nil : LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: text)
        }
        .frame(maxWidth: .infinity, minHeight: InlineWorkoutSetLayout.visualHeight)
    }

    private func inlineTimerText(now: Date) -> String {
        guard let inlineTimerStart else {
            return displayedValues.duration.map(SetTrackingType.durationText) ?? "—"
        }
        let elapsed = max(0, now.timeIntervalSince(inlineTimerStart))
        return SetTrackingType.durationText(elapsed)
    }

    private func toggleInlineTimer() {
        if let inlineTimerStart {
            set.durationValue = max(1, (Date().timeIntervalSince(inlineTimerStart)).rounded())
            onValueEdited?(.duration)
            self.inlineTimerStart = nil
            _ = onChanged()
        } else {
            inlineTimerStart = Date()
        }
    }
    @State private var weightText = ""
    @State private var repetitionsText = ""
    @State private var distanceText = ""
    @State private var swipeOffset: CGFloat = 0
    @State private var swipeStartOffset: CGFloat = 0
    @State private var isSwipingSet = false
    @State private var isPerformingSwipeDelete = false
    @State private var measuredRowWidth: CGFloat = 0
    @State private var measuredRowHeight: CGFloat = 52
    @State private var editingField: EntryField?
    @State private var pendingFieldFocus: EntryField?
    @FocusState private var focusedField: EntryField?

    private let deleteActionWidth: CGFloat = 76
    private let deleteActionGap: CGFloat = 8

    private var openSwipeOffset: CGFloat {
        -(deleteActionWidth + deleteActionGap + InlineWorkoutSetLayout.completedChromeExpansion)
    }

    private var fullSwipeDeleteThreshold: CGFloat {
        effectiveRowWidth * 0.55
    }

    private var effectiveRowWidth: CGFloat {
        if measuredRowWidth > 0 {
            return measuredRowWidth
        }
        return max(
            deleteActionWidth,
            UIScreen.main.bounds.width - (LiteweightTheme.horizontalPadding * 2)
        )
    }

    private enum EntryField: Hashable {
        case weight
        case repetitions
        case distance
    }

    private var weightTextBinding: Binding<String> {
        Binding(get: { weightText }, set: { proposedValue in
            let sanitized = sanitizedDecimalInput(proposedValue)
            guard proposedValue.isEmpty || !sanitized.isEmpty else { return }
            weightText = sanitized
            let value = weightFormatter.number(from: sanitized).map {
                min(max(WeightUnit.convert(weight: $0.doubleValue, from: settingsStore.weightUnit, to: .metric), 0), WorkoutSet.maximumWeight)
            }
            set.weight = value.map { NSNumber(value: $0) }
            onValueEdited?(.weight)
            _ = onChanged()
        })
    }

    private var repetitionsTextBinding: Binding<String> {
        Binding(get: { repetitionsText }, set: { proposedValue in
            let sanitized = sanitizedIntegerInput(proposedValue)
            guard proposedValue.isEmpty || !sanitized.isEmpty else { return }
            repetitionsText = sanitized
            set.repetitions = Int(sanitized).map { NSNumber(value: min(max($0, 0), Int(WorkoutSet.maximumRepetitions))) }
            onValueEdited?(.reps)
            _ = onChanged()
        })
    }

    private var formattedDistance: String {
        guard let meters = displayedValues.distance else { return "" }
        return weightFormatter.string(from: NSNumber(value: WorkoutSet.distanceDisplayValue(meters, weightUnit: settingsStore.weightUnit))) ?? ""
    }
    private var distanceTextBinding: Binding<String> {
        Binding(get: { distanceText }, set: { input in
            let sanitized = sanitizedDecimalInput(input)
            guard input.isEmpty || !sanitized.isEmpty else { return }
            distanceText = sanitized
            set.distanceValue = weightFormatter.number(from: sanitized).map {
                WorkoutSet.distanceMeters($0.doubleValue, weightUnit: settingsStore.weightUnit)
            }
            onValueEdited?(.distance)
            _ = onChanged()
        })
    }

    private var weightFormatter: NumberFormatter {
        settingsStore.weightUnit.numberFormatter
    }

    #if DEBUG
    /// DEBUG `-liteweightPrintRowChanges` logs what made each set row and card re-evaluate.
    static let printsChanges = ProcessInfo.processInfo.arguments.contains("-liteweightPrintRowChanges")
    #endif

    var body: some View {
        #if DEBUG
        let _ = Self.printsChanges ? Self._printChanges() : ()
        #endif
        ZStack(alignment: .trailing) {
            if allowsSwipeToDelete, deleteRevealWidth > 0.5 {
                swipeDeleteAction
            }

            Group {
                if showsFocusedEditor {
                    focusedEditor
                        .opacity(hidesEditorContents ? 0 : 1)
                        .transition(.opacity)
                } else {
                    compactRow
                        .transition(.opacity)
                }
            }
            // Keep sweep state and success feedback alive across presentation changes.
            .liteweightSetCompletion(
                isComplete: showsCompleted, feedbackEnabled: false,
                tint: LiteweightTheme.setFill(for: set.tagValue).tint,
                settledOpacity: LiteweightTheme.setFill(for: set.tagValue).settled,
                peakOpacity: LiteweightTheme.setFill(for: set.tagValue).peak,
                sweeps: !fadesCompletion
            )
            // A record keeps its completed fill and gains a gold outline with a PR badge
            // on its top edge; the completion button's value says it for VoiceOver (build 121).
            .overlay(alignment: .topTrailing) {
                if isRecord && showsCompleted {
                    ZStack(alignment: .topTrailing) {
                        RoundedRectangle(cornerRadius: LiteweightTheme.compactCornerRadius, style: .continuous)
                            .strokeBorder(LiteweightTheme.achievement.opacity(0.7), lineWidth: 1.5)
                        LiteweightPRBadge()
                            .offset(x: -14, y: -10)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(reduceMotion
                                ? AnyTransition.opacity
                                : AnyTransition.scale(scale: 0.6, anchor: .topTrailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, -InlineWorkoutSetLayout.completedChromeExpansion)
            .animation(completionAnimation, value: showsCompleted)
            .animation(focusedLayoutAnimation, value: showsFocusedEditor)
            .onGeometryChange(for: CGFloat.self) { proxy in
                swipeOffset < 0 ? proxy.size.height.rounded() : 0
            } action: { height in
                if height > 0, measuredRowHeight != height { measuredRowHeight = height }
            }
            .allowsHitTesting(swipeOffset == 0)
            .accessibilityHidden(swipeOffset < 0)
            .overlay {
                if swipeOffset < 0 {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(perform: closeSwipe)
                        .padding(.horizontal, -InlineWorkoutSetLayout.completedChromeExpansion)
                        .accessibilityLabel("Close delete action")
                        .accessibilityAddTraits(.isButton)
                }
            }
            .padding(.vertical, 2)
            .offset(x: swipeOffset)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width.rounded()
        } action: { width in
            if measuredRowWidth != width { measuredRowWidth = width }
        }
        .contentShape(Rectangle())
        .setRowSwipe(
            enabled: allowsSwipeToDelete,
            legacy: swipeDeleteGesture,
            onChanged: handleSwipeChanged,
            onEnded: handleSwipeEnded
        )
        .onChange(of: isSwipeOpen) { _, isOpen in
            if !isOpen, !isPerformingSwipeDelete { closeSwipe() }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: loggerAnimationTourCommand)) { notification in
            prepareAnimationTourCommand(notification)
        }
        .onChange(of: showingRPEPicker) { _, presented in
            // "logSet" becomes "rpeSheetIn", "fold.logSet" becomes "fold.rpeSheetIn".
            if presented, let label = LiteweightFrameMeter.shared.activeLabel, label.hasSuffix("logSet"),
               ProcessInfo.processInfo.arguments.contains("-liteweightAnimationTour") {
                LiteweightFrameMeter.shared.end()
                LiteweightFrameMeter.shared.begin(String(label.dropLast("logSet".count)) + "rpeSheetIn")
            }
        }
        #endif
        .sensoryFeedback(.selection, trigger: stepFeedback) { _, _ in settingsStore.workoutHaptics }
        .sensoryFeedback(.impact(weight: .light), trigger: suggestionFeedback) { _, _ in settingsStore.workoutHaptics }
        .sensoryFeedback(.success, trigger: completionFeedback) { _, _ in settingsStore.workoutHaptics }
        .task(id: recordCheck) {
            let record = recordCheck.alerts && recordCheck.completed && set.isPersonalRecord == true
            guard record != isRecord else {
                hasCheckedRecord = true
                return
            }
            // Only a record that appears while the row is on screen pops in.
            if hasCheckedRecord && record {
                withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
                    isRecord = true
                }
            } else {
                isRecord = record
            }
            hasCheckedRecord = true
        }
        .onChange(of: restReadyPulse) { _, pulse in
            guard pulse > 0, showsFocusedEditor, isFocusedEditorVisible else { return }
            restGlowRequest += 1
        }
        .onChange(of: showingRPEPicker || showingDurationPicker) { _, presented in
            onEditorSheetChanged?(presented)
        }
        .onDisappear {
            setFocusedField(nil)
            if showingRPEPicker || showingDurationPicker { onEditorSheetChanged?(false) }
        }
        .onChange(of: showsFocusedEditor) { _, _ in
            if focusedField == nil { synchronizeEntryText() }
            if !showsFocusedEditor { restGlowOpacity = 0 }
        }
        .onAppear {
            synchronizeEntryText()
            isRaisedCurrent = isCurrent && !showsCompleted
            checkReveal = showsCompleted ? 1 : 0
            inlineTimerStart = set.isCompleted ? nil : SetStopwatches.starts[set.objectID]
        }
        .onChange(of: inlineTimerStart) { _, start in
            SetStopwatches.starts[set.objectID] = start
        }
        .onChange(of: isCurrent) { _, current in
            let animation = onCompletionFlow != nil ? focusedLayoutAnimation : LiteweightMotion.preferred(
                current ? LiteweightMotion.snappy.delay(0.18) : LiteweightMotion.snappy, reduceMotion: reduceMotion
            )
            withAnimation(animation) {
                isRaisedCurrent = current && !showsCompleted
            }
        }
        .onChange(of: set.isCompleted) { _, isCompleted in
            if focusedField != .weight { weightText = formattedWeight }
            // Banking the elapsed time on completion keeps a running stopwatch
            // from being silently discarded.
            guard isCompleted, inlineTimerStart != nil else { return }
            toggleInlineTimer()
        }
        .onChange(of: showsCompleted) { _, isCompleted in
            if isCompleted {
                completionBounce += 1
                withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy.delay(0.12), reduceMotion: reduceMotion)) {
                    checkReveal = 1
                }
            } else {
                checkReveal = 0
            }
            withAnimation(fadesCompletion ? completionAnimation : LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
                isRaisedCurrent = isCurrent && !isCompleted
            }
        }
        .onChange(of: set.weightValue) { _, _ in
            guard focusedField != .weight else { return }
            weightText = formattedWeight
        }
        .onChange(of: set.distanceValue) { _, _ in
            if focusedField != .distance { distanceText = formattedDistance }
        }
        .onChange(of: trackingType) { _, _ in
            inlineTimerStart = nil
            setFocusedField(nil)
            synchronizeEntryText()
        }
        .onChange(of: set.repetitionsValue) { _, _ in
            guard focusedField != .repetitions else { return }
            repetitionsText = formattedRepetitions
        }
        .onChange(of: suggestedValues) { _, _ in
            if focusedField != .weight { weightText = formattedWeight }
            if focusedField != .repetitions { repetitionsText = formattedRepetitions }
            if focusedField != .distance { distanceText = formattedDistance }
        }
        .onChange(of: settingsStore.weightUnit) { _, _ in
            setFocusedField(nil)
            synchronizeEntryText()
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if let newValue {
                editingField = newValue
            } else if focusedField == nil, pendingFieldFocus == nil, editingField == oldValue {
                editingField = nil
            }
            if newValue != .distance { distanceText = formattedDistance }
            weightText = formattedWeight
            if newValue != .repetitions {
                repetitionsText = formattedRepetitions
            }
        }
        .toolbar {
            if focusedField != nil {
                LiteweightKeypadToolbar(
                    openPlates: trackingType.usesWeight && focusedField == .weight && settingsStore.showPlateCalculator
                        ? { openPlateCalculator() } : nil,
                    done: { setFocusedField(nil) }
                )
            }
        }
        .sheet(isPresented: $showingRPEPicker, onDismiss: {
            if let onRPEDismissed {
                advancesAfterRPE = false
                onRPEDismissed()
                return
            }
            guard advancesAfterRPE else { return }
            advancesAfterRPE = false
            onCompletionFlow?()
        }) {
            RPEPickerSheet(set: set, onChanged: onRPEChanged ?? onChanged)
        }
        .sheet(isPresented: $showingDurationPicker) {
            LiteweightDurationPickerSheet(
                initialDuration: displayedValues.duration ?? 0,
                shouldDismiss: { !showingDurationSaveError }
            ) { duration in
                set.durationValue = duration
                onValueEdited?(.duration)
                showingDurationSaveError = !onChanged()
            }
            .alert("Duration Not Saved", isPresented: $showingDurationSaveError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("Your duration could not be saved. Keep this sheet open and try again.")
            }
        }
    }

    private var focusedEditor: some View {
        VStack(spacing: InlineWorkoutSetLayout.stackedSpacing) {
            focusedHeaderLayout {
                Menu {
                    setTypeMenuItems
                } label: {
                    HStack(spacing: 4) {
                        Text("Set \(index + 1)")
                        if let tag = set.tagValue {
                            Image(systemName: setTypeIcon(for: tag))
                                .foregroundStyle(badgeColor)
                        }
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LiteweightTheme.secondaryText)
                    }
                    .font(.liteweightMetric(.headline))
                    .foregroundStyle(LiteweightTheme.primaryText)
                    .frame(minWidth: LiteweightTheme.controlHeight, minHeight: LiteweightTheme.controlHeight)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Set \(index + 1) type")
                .accessibilityValue(set.tagValue?.title ?? "Normal set")
                .accessibilityHint("Change set type")

                Spacer(minLength: 0)
                if !previousTitle.isEmpty && previousTitle != "—" {
                    if let suggestion = visibleSuggestion {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                lastTimeText.fixedSize()
                                suggestionChip(suggestion).fixedSize()
                            }
                            VStack(alignment: .trailing, spacing: 4) {
                                lastTimeText
                                suggestionChip(suggestion)
                            }
                        }
                    } else {
                        lastTimeText
                    }
                }
            }

            focusedFieldsLayout {
                if trackingType.usesWeight { focusedTile(.weight) }
                focusedTile(.repetitions)
                if showsRPEBesideReps { focusedRPETile }
            }
            // Both tiles take the height of the taller one.
            .fixedSize(horizontal: false, vertical: true)

            if plateHintPresentation != .none || (settingsStore.logRPE && !showsRPEBesideReps) {
                HStack(spacing: 8) {
                    if plateHintPresentation == .hint, let hint = plateHint {
                        Button(action: openPlateCalculator) {
                            HStack(spacing: 6) {
                                if let load = plateHintLoad, !load.solution.platesPerSide.isEmpty {
                                    PlateBarView(platesPerSide: load.solution.platesPerSide,
                                                 unit: settingsStore.weightUnit, height: 22,
                                                 showsSleeve: load.loadout.mode != .noBar)
                                        .frame(height: 38)
                                        .accessibilityHidden(true)
                                } else {
                                    Image(systemName: "circle.circle")
                                }
                                // The closest-weight line sits above the plates, which can need two lines themselves.
                                Text(hint)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                            }
                            .font(.subheadline)
                            .foregroundStyle(LiteweightTheme.secondaryText)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: LiteweightTheme.controlHeight, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the plate calculator")
                    } else if plateHintPresentation == .setUpChip {
                        Button(action: openPlateCalculator) {
                            Label("Plate Calculator", systemImage: "circle.circle")
                                .font(.subheadline)
                                .foregroundStyle(LiteweightTheme.secondaryText)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10)
                                .frame(minHeight: LiteweightTheme.controlHeight)
                                .overlay {
                                    RoundedRectangle(cornerRadius: LiteweightTheme.compactCornerRadius, style: .continuous)
                                        .strokeBorder(LiteweightTheme.outline, lineWidth: 0.5)
                                }
                                .contentShape(RoundedRectangle(cornerRadius: LiteweightTheme.compactCornerRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the plate calculator")
                    }
                    Spacer(minLength: 0)
                    if settingsStore.logRPE && !showsRPEBesideReps {
                        Button { showingRPEPicker = true } label: {
                            Text(set.rpeValue.map { "RPE \(String(format: "%g", $0))" } ?? "Add RPE")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(LiteweightTheme.metricEffort)
                                .padding(.horizontal, 12)
                                .frame(minHeight: LiteweightTheme.controlHeight)
                                .background(LiteweightTheme.metricEffortContainer, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(rpeAccessibilityLabel)
                        .accessibilityHint("Opens the effort selector")
                    }
                }
            }

            // Its own stack, so the hidden tip adds no gap. Only the live logger;
            // editing a past workout has no tip.
            VStack(spacing: 0) {
                if onCompletionFlow != nil {
                    LiteweightInlineTip(tip: LogSetTip(generation: tipGeneration), arrowEdge: .bottom, bottomSpacing: 8)
                }
                Button {
                    LogSetTip(generation: tipGeneration).invalidate(reason: .actionPerformed)
                    toggleCompletion()
                } label: {
                    Label("Log Set", systemImage: "checkmark")
                        .font(.headline)
                        .foregroundStyle(LiteweightTheme.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 52)
                        .background(LiteweightTheme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Log set \(index + 1)")
            }
        }
        .padding(InlineWorkoutSetLayout.focusedPadding)
        .background(LiteweightTheme.raisedSurface, in: RoundedRectangle(cornerRadius: LiteweightTheme.heroCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: LiteweightTheme.heroCornerRadius, style: .continuous)
                .strokeBorder(LiteweightTheme.accent, lineWidth: 2)
                .opacity(restGlowOpacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onGeometryChange(for: Bool.self) { proxy in
            !loggerViewport.isEmpty && proxy.frame(in: .global).intersects(loggerViewport)
        } action: { visible in
            isFocusedEditorVisible = visible
            if !visible { restGlowOpacity = 0 }
        }
        .task(id: restGlowRequest) {
            await showRestReadyGlow()
        }
        .padding(.vertical, 6)
    }

    private var lastTimeText: some View {
        Text("Last time \(previousTitle)")
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(LiteweightTheme.secondaryText)
            .multilineTextAlignment(.trailing)
    }

    private var visibleSuggestion: LoggerAssist.Suggestion? {
        guard let suggestion, !set.isCompleted, set.tagValue != .warmUp else { return nil }
        let enteredWeight = weightFormatter.number(from: suggestionWeightTitle(suggestion))?.doubleValue ?? suggestion.weight
        let metricWeight = WeightUnit.convert(weight: enteredWeight, from: settingsStore.weightUnit, to: .metric)
        if abs(set.weightValue - metricWeight) < 0.000_001,
           Int(set.repetitionsValue) == suggestion.repetitions { return nil }
        // With reps alone, a tip at or below the number already in the box is no goal.
        if !trackingType.usesWeight, let repetitions = displayedValues.repetitions,
           repetitions >= suggestion.repetitions { return nil }
        return suggestion
    }

    private func suggestionWeightTitle(_ suggestion: LoggerAssist.Suggestion) -> String {
        weightFormatter.string(from: NSNumber(value: suggestion.weight)) ?? "0"
    }

    private func suggestionChip(_ suggestion: LoggerAssist.Suggestion) -> some View {
        let weight = suggestionWeightTitle(suggestion)
        let title = suggestion.weight == 0 ? "Try \(suggestion.repetitions) reps" : "Try \(weight) × \(suggestion.repetitions)"
        let unit = settingsStore.weightUnit == .imperial ? "pounds" : "kilograms"
        return Button {
            // Use the same bindings as typing, including validation, save and sync.
            weightTextBinding.wrappedValue = weight
            repetitionsTextBinding.wrappedValue = String(suggestion.repetitions)
            suggestionFeedback += 1
        } label: {
            Label(title, systemImage: "arrow.up.right")
                .font(.liteweightMetric(.subheadline, weight: .semibold))
                .foregroundStyle(LiteweightTheme.accent)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(LiteweightTheme.accentSoft, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(suggestion.weight == 0
            ? "Suggested: \(suggestion.repetitions) reps"
            : "Suggested: \(weight) \(unit) for \(suggestion.repetitions) reps")
        .accessibilityHint("Fills this set")
    }

    @MainActor
    private func showRestReadyGlow() async {
        guard restGlowRequest > handledRestGlowRequest,
              showsFocusedEditor, isFocusedEditorVisible else { return }
        handledRestGlowRequest = restGlowRequest
        defer { restGlowOpacity = 0 }
        let animation = LiteweightMotion.preferred(LiteweightMotion.fade.speed(0.45), reduceMotion: reduceMotion)
        let fadeDuration: Duration = .milliseconds(reduceMotion ? 180 : 400)
        for _ in 0..<(reduceMotion ? 1 : 2) {
            guard !Task.isCancelled, showsFocusedEditor, isFocusedEditorVisible else { return }
            withAnimation(animation) { restGlowOpacity = 1 }
            do { try await Task.sleep(for: fadeDuration) } catch { return }
            withAnimation(animation) { restGlowOpacity = 0 }
            do { try await Task.sleep(for: fadeDuration) } catch { return }
        }
    }

    private var focusedHeaderLayout: AnyLayout {
        dynamicTypeSize >= .xxxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: InlineWorkoutSetLayout.spacing))
            : AnyLayout(HStackLayout(alignment: .center, spacing: InlineWorkoutSetLayout.spacing))
    }

    private var focusedFieldsLayout: AnyLayout {
        dynamicTypeSize >= .xxxLarge
            ? AnyLayout(VStackLayout(spacing: InlineWorkoutSetLayout.spacing))
            : AnyLayout(HStackLayout(alignment: .center, spacing: InlineWorkoutSetLayout.spacing))
    }

    /// With reps as the only value there is room for the effort beside them, instead of a line of its own.
    private var showsRPEBesideReps: Bool {
        !trackingType.usesWeight && settingsStore.logRPE && dynamicTypeSize < .xxxLarge
    }

    private var focusedRPETile: some View {
        Button { showingRPEPicker = true } label: {
            Group {
                if let rpe = set.rpeValue {
                    VStack(spacing: 0) {
                        Text(String(format: "%g", rpe)).font(.liteweightMetric(.title2))
                        Text("RPE").font(.subheadline)
                    }
                } else {
                    Text("Add\nRPE").font(.subheadline.weight(.semibold))
                }
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(LiteweightTheme.metricEffort)
            .frame(width: 72)
            .frame(maxHeight: .infinity)
            .background(LiteweightTheme.metricEffortContainer,
                        in: RoundedRectangle(cornerRadius: LiteweightTheme.cornerRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(rpeAccessibilityLabel)
        .accessibilityHint("Opens the effort selector")
    }

    /// Reps as the only value: a counter over the whole width, with a button at each end. The tile made for two values
    /// side by side left most of the box empty.
    private var repsCounter: some View {
        HStack(spacing: InlineWorkoutSetLayout.spacing) {
            stepButton(.repetitions, direction: -1, diameter: LiteweightTheme.controlHeight)
            VStack(spacing: 0) {
                numberField(.repetitions, text: repetitionsTextBinding, label: "Repetitions", minHeight: 44)
                    .font(.liteweightMetric(.largeTitle))
                    .foregroundStyle(LiteweightTheme.primaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text("Reps")
                    .font(.subheadline)
                    .foregroundStyle(LiteweightTheme.secondaryText)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .onTapGesture { setFocusedField(.repetitions) }
            stepButton(.repetitions, direction: 1, diameter: LiteweightTheme.controlHeight)
        }
    }

    private func focusedTile(_ field: EntryField) -> some View {
        let isWeight = field == .weight
        return Group {
            if trackingType.usesWeight { valueWithSteppers(field) } else { repsCounter }
        }
        .padding(12)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .background(LiteweightTheme.surface, in: RoundedRectangle(cornerRadius: LiteweightTheme.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: LiteweightTheme.cornerRadius, style: .continuous)
                .stroke(focusedField == field ? LiteweightTheme.accent : LiteweightTheme.outline, lineWidth: focusedField == field ? 2 : 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isWeight ? weightAccessibilityTitle : "Reps")
        .accessibilityValue(isWeight
            ? displayedValues.weight.map { WeightUnit.format(weight: $0, from: .metric, to: settingsStore.weightUnit) } ?? "Not entered"
            : displayedValues.repetitions.map(String.init) ?? "Not entered")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(field, direction: 1)
            case .decrement: step(field, direction: -1)
            @unknown default: break
            }
        }
    }

    private func valueWithSteppers(_ field: EntryField) -> some View {
        let isWeight = field == .weight
        return VStack(alignment: .leading, spacing: InlineWorkoutSetLayout.spacing) {
            Text(isWeight ? weightAccessibilityTitle : "Reps")
                .font(.subheadline)
                .foregroundStyle(LiteweightTheme.secondaryText)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                numberField(
                    field, text: isWeight ? weightTextBinding : repetitionsTextBinding,
                    label: isWeight ? "\(weightAccessibilityTitle) in \(settingsStore.weightUnit.unit.symbol)" : "Repetitions",
                    alignment: .leading, minHeight: 48
                )
                    .font(.liteweightMetric(.largeTitle))
                    .foregroundStyle(LiteweightTheme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if isWeight {
                    Text(trackingType.weightPrefix + settingsStore.weightUnit.unit.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LiteweightTheme.secondaryText)
                }
            }
            HStack(spacing: 8) {
                stepButton(field, direction: -1)
                stepButton(field, direction: 1)
            }
        }
    }

    private func stepButton(_ field: EntryField, direction: Int,
                            diameter: CGFloat = InlineWorkoutSetLayout.visualHeight) -> some View {
        let action = direction > 0 ? "Increase" : "Decrease"
        let unitName = settingsStore.weightUnit == .imperial ? "pounds" : "kilograms"
        let increment = weightFormatter.string(from: NSNumber(value: settingsStore.weightUnit.adjustmentStep)) ?? "0"
        return Button { step(field, direction: direction) } label: {
            Image(systemName: direction > 0 ? "plus" : "minus")
                .font(.body.weight(.bold))
                .foregroundStyle(LiteweightTheme.primaryText)
                // The circle keeps its size, so the sign has to stay inside it.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: diameter, height: diameter)
                .background(LiteweightTheme.field, in: Circle())
                .frame(width: LiteweightTheme.controlHeight, height: LiteweightTheme.controlHeight)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(field == .weight ? "\(action) \(weightAccessibilityTitle.lowercased()) by \(increment) \(unitName)" : "\(action) reps by 1")
    }

    private func step(_ field: EntryField, direction: Int) {
        let oldWeight = set.weightValue
        let oldRepetitions = set.repetitionsValue
        if field == .weight {
            let base = WeightUnit.convert(
                weight: displayedValues.weight ?? 0, from: .metric, to: settingsStore.weightUnit
            )
            let maximum = WeightUnit.convert(weight: WorkoutSet.maximumWeight, from: .metric, to: settingsStore.weightUnit)
            let next = ValueStep.next(from: base, direction: Double(direction), step: settingsStore.weightUnit.adjustmentStep)
            let value = min(max(next, 0), maximum)
            weightTextBinding.wrappedValue = weightFormatter.string(from: NSNumber(value: value)) ?? "0"
        } else {
            let base = displayedValues.repetitions ?? 0
            let value = min(max(base + direction, 0), Int(WorkoutSet.maximumRepetitions))
            repetitionsTextBinding.wrappedValue = String(value)
        }
        if set.weightValue != oldWeight || set.repetitionsValue != oldRepetitions {
            stepFeedback += 1
            LiteweightSoundPlayer.shared.play(.tick)
        }
    }

    private var plateHintDisplayWeight: Double {
        WeightUnit.convert(weight: displayedValues.weight ?? 0, from: .metric, to: settingsStore.weightUnit)
    }

    private var savedPlateSetup: PlateLoadout? {
        guard let exerciseKey = set.workoutExercise?.exerciseUuid?.uuidString else { return nil }
        return PlateCalculatorPreferences.load().loadouts[exerciseKey]
    }

    private var plateHintPresentation: LoggerAssist.PlateHintPresentation {
        LoggerAssist.plateHintPresentation(
            isBarbell: isBarbell, equipment: equipment, hasSavedSetup: savedPlateSetup != nil,
            showPlateCalculator: settingsStore.showPlateCalculator
        )
    }

    private var plateHintLoad: (loadout: PlateLoadout, inventory: PlateInventory, solution: PlateLoadSolution)? {
        let unit = settingsStore.weightUnit
        let preferences = PlateCalculatorPreferences.load()
        let exerciseKey = set.workoutExercise?.exerciseUuid?.uuidString
        let loadout = exerciseKey.flatMap { preferences.loadouts[$0] }?.converted(to: unit.plateLoadUnit)
            ?? PlateLoadout.standard(for: unit.plateLoadUnit)
        let target = plateHintDisplayWeight
        guard target > 0 else { return nil }
        let inventory = preferences.inventory ?? PlateInventory()
        return (loadout, inventory, PlateLoadSolver.closest(to: target, loadout: loadout, inventory: inventory))
    }

    private var plateHint: String? {
        guard let load = plateHintLoad else { return nil }
        let (loadout, _, solution) = load
        // The enabled plates can't make every weight. Say which load this is instead of passing it off
        // as the one entered, or leaving the calculator out.
        let closest = abs(solution.loadedTotal - plateHintDisplayWeight) < 0.001 ? "" :
            "Closest \(weightFormatter.string(from: NSNumber(value: solution.loadedTotal)) ?? "0") \(settingsStore.weightUnit.unit.symbol)\n"
        guard !solution.platesPerSide.isEmpty else {
            switch loadout.mode {
            case .barbell: return closest + "Empty bar"
            case .noBar: return closest + "No plates"
            case .machine: return closest + "Starting weight only"
            }
        }
        let weights = solution.platesPerSide.map { plate in
            let title = weightFormatter.string(from: NSNumber(value: plate.weight)) ?? "0"
            return plate.count > 1 ? "\(plate.count) × \(title)" : title
        }
        return closest + weights.joined(separator: " + ") + (loadout.loadedSides == .both ? " per side" : " on one side")
    }

    #if DEBUG
    @MainActor
    private func prepareAnimationTourCommand(_ notification: Notification) {
        guard notification.userInfo?["setID"] as? String == set.objectID.uriRepresentation().absoluteString,
              let command = notification.userInfo?["command"] as? String,
              let reply = notification.userInfo?["reply"] as? LoggerAnimationTourReply else { return }
        guard !set.isDeleted else {
            reply.skipReason = "set was deleted"
            return
        }
        switch command {
        case "openSet":
            reply.skipReason = "the current set's focused editor opens automatically; there is no tap-to-open action"
        case "closeSet":
            reply.skipReason = "the focused editor has no close/tap-away action; Log Set closes it"
        case "logSet":
            guard showsFocusedEditor, !isClosingToLogged, !hidesEditorContents else {
                reply.skipReason = "this row has no available focused Log Set button"
                return
            }
            reply.action = {
                LogSetTip(generation: tipGeneration).invalidate(reason: .actionPerformed)
                toggleCompletion()
            }
        case "rpeSheetOut":
            guard showingRPEPicker else {
                reply.skipReason = "RPE sheet is not presented"
                return
            }
            // The same binding dismissal as a sheet swipe; onDismiss advances
            // completion without assigning an RPE or bypassing the guided scroll.
            reply.action = { showingRPEPicker = false }
        case "unlog":
            guard set.isCompleted, !isClosingToLogged, !hidesEditorContents else {
                reply.skipReason = "set is not completed or its editor is still closing"
                return
            }
            reply.action = toggleCompletion
        default:
            reply.skipReason = "unknown row command \(command)"
        }
    }
    #endif

    private func toggleCompletion() {
        // A second tap while the row closes would log the set twice.
        guard !isClosingToLogged, !hidesEditorContents else { return }
        let wasCompleted = set.isCompleted
        let animation = showsFocusedEditor ? LiteweightMotion.collapse : LiteweightMotion.snappy
        // Log Set: the editor closes, turning blue as it lands, then RPE.
        let closesEditorFirst = onCompletionFlow != nil && showsFocusedEditor && !reduceMotion
        if showsFocusedEditor { setFocusedField(nil) }
        if closesEditorFirst {
            closeEditorThenLog()
            return
        }
        if onCompletionFlow != nil {
            // The logger owns the scroll to the next set, after RPE's dismissal.
            // Historical rows retain their existing local animation.
            onToggleCompleted()
        } else {
            withAnimation(LiteweightMotion.preferred(animation, reduceMotion: reduceMotion)) {
                onToggleCompleted()
            }
        }
        if !wasCompleted, set.isCompleted {
            confirmCompletion()
            setFocusedField(nil)
            // This callback is supplied only by the active logger. Historical
            // editing keeps its existing presentation and completion behavior.
            if let onCompletionFlow {
                if settingsStore.logRPE, set.rpeValue == nil, set.tagValue != .warmUp {
                    advancesAfterRPE = true
                    if !showingRPEPicker { showingRPEPicker = true }
                } else {
                    onCompletionFlow()
                }
            }
        }
        if wasCompleted, !set.isCompleted {
            completionRevealID += 1
            holdsCompletionLook = false
            fadesCompletion = false
            stepFeedback += 1
        }
    }

    /// The haptic and the sound answer the tap together. The save waits for RPE and the scroll to
    /// the next set, far too late for either.
    private func confirmCompletion() {
        completionFeedback += 1
        // Editing a saved workout stays silent.
        if onCompletionFlow != nil {
            LiteweightSoundPlayer.shared.play(.setComplete)
            BugRecorder.note(.action, "set logged")
        }
    }

    /// Log Set from the focused editor: the card folds into its row, the row fades to
    /// blue as it lands, the set is saved, then RPE (or the next set). The close and the
    /// fade run on this row's own state; the save follows once the row has closed.
    private func closeEditorThenLog() {
        completionRevealID += 1
        let id = completionRevealID
        confirmCompletion()
        fadesCompletion = true
        holdsCompletionLook = true
        // 1. The editor's contents fade where they are.
        withAnimation(.easeOut(duration: 0.09).speed(1 / LiteweightMotion.debugScale)) { hidesEditorContents = true }
        Task { @MainActor in
            try? await Task.sleep(for: LiteweightMotion.duration(milliseconds: 80))
            guard id == completionRevealID else { return }
            // 2. Its space closes; the rows below rise with it in this one transaction.
            withAnimation(LiteweightMotion.collapse) { isClosingToLogged = true }
            // 3. Blue starts a third of the way into the close and ends as it settles.
            try? await Task.sleep(for: LiteweightMotion.duration(milliseconds: 130))
            guard id == completionRevealID else { return }
            withAnimation(LiteweightMotion.reveal) { holdsCompletionLook = false }
            try? await Task.sleep(for: LiteweightMotion.duration(milliseconds: 170))
            guard id == completionRevealID else { return }
            // 4. Save once the row has closed, so nothing the save redraws can jump it.
            onToggleCompleted()
            isClosingToLogged = false
            hidesEditorContents = false
            guard set.isCompleted else {
                // The logger refused the change: reopen the editor as it was.
                withAnimation(LiteweightMotion.collapse) {
                    holdsCompletionLook = false
                    fadesCompletion = false
                }
                return
            }
            setFocusedField(nil)
            // A sheet takes a moment to start moving, so it rises as the fade ends.
            try? await Task.sleep(for: LiteweightMotion.duration(milliseconds: 150))
            guard id == completionRevealID, set.isCompleted else { return }
            fadesCompletion = false
            guard let onCompletionFlow else { return }
            if settingsStore.logRPE, set.rpeValue == nil, set.tagValue != .warmUp {
                advancesAfterRPE = true
                if !showingRPEPicker { showingRPEPicker = true }
            } else {
                onCompletionFlow()
            }
        }
    }

    @ViewBuilder
    private var compactRow: some View {
        if needsExpandedCompactLayout {
            accessibleCompactRow
        } else {
            regularCompactRow
        }
    }

    private var compactPreviousTitle: String {
        let title = previousTitle.isEmpty ? "—" : previousTitle
        let font = UIFont.monospacedDigitSystemFont(ofSize: previousFontSize, weight: .semibold)
        guard (title as NSString).size(withAttributes: [.font: font]).width > InlineWorkoutSetLayout.previousWidth,
              !usesDuration, title.contains(" × "),
              let previousWeight, let previousRepetitions else { return title }
        // resultTitle includes the weight unit. The column header already supplies it;
        // format from the history values so localized units never need string stripping.
        let weight = WeightUnit.convert(weight: previousWeight, from: .metric, to: settingsStore.weightUnit)
        let value = settingsStore.weightUnit.displayNumberFormatter.string(from: NSNumber(value: weight)) ?? "0"
        let sign = title.hasPrefix("+") ? "+" : (title.hasPrefix("−") ? "−" : "")
        return "\(sign)\(value) × \(previousRepetitions)"
    }

    private var needsExpandedCompactLayout: Bool { dynamicTypeSize.isAccessibilitySize }

    private var weightAccessibilityTitle: String {
        trackingType == .assistedBodyweight ? "Assistance" : (trackingType == .weightedBodyweight ? "Added weight" : "Weight")
    }

    private func setFocusedField(_ field: EntryField?) {
        pendingFieldFocus = field
        editingField = field
        if field == nil { focusedField = nil }
    }

    /// Idle numbers keep the field's font and full-width box without a live UITextField.
    private func numberField(
        _ field: EntryField, text: Binding<String>, label: String,
        alignment: Alignment = .center, minHeight: CGFloat = InlineWorkoutSetLayout.visualHeight
    ) -> some View {
        Group {
            if editingField == field {
                TextField("—", text: text)
                    .keyboardType(field == .repetitions ? .numberPad : .decimalPad)
                    .focused($focusedField, equals: field)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: minHeight, alignment: alignment)
                    .onAppear {
                        guard editingField == field else { return }
                        pendingFieldFocus = field
                        DispatchQueue.main.async {
                            guard editingField == field, pendingFieldFocus == field else { return }
                            focusedField = field
                            pendingFieldFocus = nil
                        }
                    }
                    .accessibilityHint("Double tap to type")
            } else {
                Text(text.wrappedValue.isEmpty ? "—" : text.wrappedValue)
                    .foregroundStyle(text.wrappedValue.isEmpty ? AnyShapeStyle(Color(uiColor: .placeholderText)) : AnyShapeStyle(.foreground))
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: minHeight, alignment: alignment)
                    .contentShape(Rectangle())
                    .onTapGesture { setFocusedField(field) }
                    .accessibilityValue(text.wrappedValue.isEmpty ? "empty" : text.wrappedValue)
                    .accessibilityHint("Double tap to edit")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { setFocusedField(field) }
            }
        }
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func measurementField(_ column: SetTrackingType.Column) -> some View {
        switch column {
        case .weight:
            setField(isFocused: focusedField == .weight, isChanged: weightIsChanged) {
                numberField(.weight, text: weightTextBinding,
                            label: "\(weightAccessibilityTitle) in \(settingsStore.weightUnit.unit.symbol)")
            }
        case .reps:
            setField(isFocused: focusedField == .repetitions, isChanged: repetitionsAreChanged) {
                numberField(.repetitions, text: repetitionsTextBinding, label: "Repetitions")
            }
        case .duration:
            setField { durationControl }
        case .distance:
            setField(isFocused: focusedField == .distance) {
                numberField(.distance, text: distanceTextBinding,
                            label: "Distance in \(WorkoutSet.distanceUnit(settingsStore.weightUnit))")
            }
        }
    }

    private var accessibleCompactRow: some View {
        VStack(alignment: .leading, spacing: InlineWorkoutSetLayout.stackedSpacing) {
            accessibleSetActionsLayout {
                Menu { setTypeMenuItems } label: {
                    Text(set.tagValue == nil ? "Set \(index + 1)" : "\(setLabel) · Set \(index + 1)")
                        .font(.liteweightMetric(.headline))
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 8)
                        .frame(minHeight: LiteweightTheme.controlHeight)
                        .background(badgeFill, in: Capsule())
                }
                .accessibilityLabel("Set type")
                .accessibilityValue(set.tagValue?.title ?? "Normal set")
                .accessibilityHint("Change set type")
                if settingsStore.logRPE {
                    Button { showingRPEPicker = true } label: {
                        Text(set.rpeValue.map { "RPE " + String(format: "%g", $0) } ?? "RPE")
                            .font(.liteweightMetric(.title3))
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(LiteweightTheme.metricEffort)
                            .frame(minWidth: LiteweightTheme.controlHeight, minHeight: LiteweightTheme.controlHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(rpeAccessibilityLabel)
                    .accessibilityHint("Opens the effort selector")
                }
                Button(action: toggleCompletion) {
                    completionSymbol
                        .frame(width: LiteweightTheme.controlHeight, height: LiteweightTheme.controlHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(set.isCompleted ? "Set \(index + 1) completed" : "Mark set \(index + 1) complete")
                .accessibilityValue(completionAccessibilityValue)
                .accessibilityAddTraits(set.isCompleted ? .isSelected : [])
            }
            Text("Previous: \(previousTitle.isEmpty ? "—" : previousTitle)")
                .font(.liteweightMetric(.footnote, weight: .semibold))
                .foregroundStyle(LiteweightTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, InlineWorkoutSetLayout.labelSpacing)
                .frame(minHeight: InlineWorkoutSetLayout.visualHeight, alignment: .center)
            ForEach(trackingType.columns) { column in
                VStack(alignment: .leading, spacing: InlineWorkoutSetLayout.labelSpacing) {
                    Text(trackingType.header(for: column, weightUnit: settingsStore.weightUnit.unit.symbol,
                                             distanceUnit: WorkoutSet.distanceUnit(settingsStore.weightUnit)))
                        .font(.caption).foregroundStyle(LiteweightTheme.secondaryText)
                    measurementField(column)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, InlineWorkoutSetLayout.completedChromeExpansion)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var accessibleSetActionsLayout: AnyLayout {
        dynamicTypeSize >= .accessibility3
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: InlineWorkoutSetLayout.spacing))
            : AnyLayout(HStackLayout(alignment: .center, spacing: InlineWorkoutSetLayout.spacing))
    }

    private var regularCompactRow: some View {
        HStack(alignment: .center, spacing: InlineWorkoutSetLayout.spacing) {
            Menu {
                setTypeMenuItems
            } label: {
                // A plain number; warm-up, drop and failure letters keep their soft disc.
                // The gray disc and chevron on every set were noise (build 140).
                Text(setLabel)
                    .font(.liteweightMetric(.body, weight: .semibold))
                    .foregroundStyle(badgeColor)
                    .frame(width: InlineWorkoutSetLayout.visualHeight, height: InlineWorkoutSetLayout.visualHeight)
                    .background(badgeFill, in: Circle())
                    .overlay {
                        Circle()
                            .stroke(LiteweightTheme.accent, lineWidth: 1.5)
                            .opacity(isRaisedCurrent && !showsCompleted && set.tagValue != .warmUp ? 1 : 0)
                    }
                    .frame(width: LiteweightTheme.iconButtonSize, height: LiteweightTheme.controlHeight)
                    .contentShape(Rectangle())
                    .frame(width: InlineWorkoutSetLayout.setWidth)
            }
            .accessibilityLabel("Set type")
            .accessibilityValue(set.tagValue?.title ?? "Normal set")
            .accessibilityHint("Change set type")

            Text(compactPreviousTitle)
                .font(.liteweightMetric(.footnote, weight: .semibold))
                .foregroundColor(LiteweightTheme.secondaryText)
                .lineLimit(3)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center)
                .frame(width: InlineWorkoutSetLayout.previousWidth, alignment: .center)
                .frame(minHeight: InlineWorkoutSetLayout.visualHeight)
                // A label, not a box: drawn as a field it looked like something to type in.
                .accessibilityLabel("Previous: \(previousTitle.isEmpty ? "—" : previousTitle)")

            ForEach(trackingType.columns) { column in
                measurementField(column)
            }

            if settingsStore.logRPE {
                Button(action: { showingRPEPicker = true }) {
                    Group {
                        if let rpe = set.rpeValue {
                            Text(String(format: "%g", rpe))
                        } else if isRaisedCurrent && !showsCompleted {
                            Image(systemName: "gauge.with.dots.needle.50percent")
                                .font(.title3.weight(.semibold))
                        } else if set.isCompleted {
                            // Skipped, not missing. Still the button that adds one.
                            Text("–")
                        } else {
                            // A set still to do stays blank; the open one has its own Add RPE.
                            Color.clear
                        }
                    }
                    .font(.liteweightMetric(.title3))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(set.rpeValue != nil || (!showsCompleted && isRaisedCurrent) ? LiteweightTheme.metricEffort : LiteweightTheme.secondaryText)
                    .frame(width: InlineWorkoutSetLayout.visualHeight, height: InlineWorkoutSetLayout.visualHeight)
                    .background(
                        Capsule(style: .continuous)
                            .fill(LiteweightTheme.metricEffortContainer)
                            .opacity(isRaisedCurrent && !showsCompleted ? 1 : 0)
                    )
                    .frame(width: LiteweightTheme.iconButtonSize, height: LiteweightTheme.controlHeight)
                    .contentShape(Rectangle())
                    .frame(width: InlineWorkoutSetLayout.rpeWidth)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rpeAccessibilityLabel)
                .accessibilityHint("Opens the effort selector")
            }

            Button(action: toggleCompletion) {
                completionSymbol
                    .frame(width: LiteweightTheme.iconButtonSize, height: LiteweightTheme.controlHeight)
                    .contentShape(Rectangle())
                    .frame(width: InlineWorkoutSetLayout.completionWidth)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                set.isCompleted
                    ? "Set \(index + 1) completed"
                    : "Mark set \(index + 1) complete"
            )
            .accessibilityValue(completionAccessibilityValue)
            .accessibilityRemoveTraits(.isSelected)
            .accessibilityAddTraits(set.isCompleted ? .isSelected : [])
        }
        // Keep a 52 pt compact row while preserving its columns and 44 pt targets.
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, minHeight: InlineWorkoutSetLayout.compactRowHeight)
        .padding(.horizontal, InlineWorkoutSetLayout.completedChromeExpansion)
        .background {
            RoundedRectangle(cornerRadius: LiteweightTheme.compactCornerRadius, style: .continuous)
                .fill(LiteweightTheme.field)
                .opacity(isRaisedCurrent && !showsCompleted ? 1 : 0)
        }
    }

    private var rpeAccessibilityLabel: String {
        guard let rpe = set.rpeValue else { return set.isCompleted ? "No RPE. Set RPE" : "Set RPE" }
        return "RPE \(String(format: "%g", rpe))"
    }

    @ViewBuilder
    private var setTypeMenuItems: some View {
        Picker("Set Type", selection: setTagBinding) {
            Label("Normal Set", systemImage: "number").tag(WorkoutSetTag?.none)
            ForEach(WorkoutSetTag.allCases, id: \.self) { tag in
                Label(tag.title.capitalized, systemImage: setTypeIcon(for: tag))
                    .tag(WorkoutSetTag?.some(tag))
            }
        }

        Section {
            Button("Delete Set", systemImage: "trash", role: .destructive) {
                _ = onDelete()
            }
        }
    }

    private var setTagBinding: Binding<WorkoutSetTag?> {
        Binding(
            get: { set.tagValue },
            set: {
                guard set.tagValue != $0 else { return }
                set.tagValue = $0
                if onChanged() { stepFeedback += 1 }
            }
        )
    }

    private func setTypeIcon(for tag: WorkoutSetTag) -> String {
        switch tag {
        case .warmUp: return "flame"
        case .dropSet: return "arrow.down.right"
        case .failure: return "bolt.fill"
        }
    }

    private var setLabel: String {
        switch set.tagValue {
        case .warmUp: return "W"
        case .dropSet: return "D"
        case .failure: return "F"
        case nil: return "\(index + 1)"
        }
    }

    private var formattedWeight: String {
        guard let weight = displayedValues.weight else { return "" }
        let displayValue = WeightUnit.convert(weight: weight, from: .metric, to: settingsStore.weightUnit)
        return weightFormatter.string(from: NSNumber(value: displayValue)) ?? ""
    }

    private var formattedRepetitions: String {
        displayedValues.repetitions.map(String.init) ?? ""
    }

    private func synchronizeEntryText() {
        weightText = formattedWeight
        repetitionsText = formattedRepetitions
        distanceText = formattedDistance
    }

    private func sanitizedDecimalInput(_ proposedValue: String) -> String {
        let result = WeightUnit.sanitizedDecimalInput(
            proposedValue,
            maximumFractionDigits: WeightUnit.maximumFractionDigits,
            decimalSeparator: weightFormatter.decimalSeparator ?? Locale.current.decimalSeparator ?? ".",
            groupingSeparator: weightFormatter.groupingSeparator ?? Locale.current.groupingSeparator ?? ","
        )

        if let value = weightFormatter.number(from: result)?.doubleValue {
            let maximumDisplayWeight = WeightUnit.convert(
                weight: WorkoutSet.maximumWeight,
                from: .metric,
                to: settingsStore.weightUnit
            )
            if value > maximumDisplayWeight {
                return weightFormatter.string(from: NSNumber(value: maximumDisplayWeight)) ?? result
            }
        }
        return result
    }

    private func sanitizedIntegerInput(_ proposedValue: String) -> String {
        let digits = proposedValue.compactMap(\.wholeNumberValue).map(String.init).joined()
        guard let value = Int(digits) else { return "" }
        return String(min(value, Int(WorkoutSet.maximumRepetitions)))
    }

    private func openPlateCalculator() {
        setFocusedField(nil)
        let initialMode: PlateLoadout.Mode? = plateHintPresentation == .setUpChip ? .machine(0) : nil
        DispatchQueue.main.async { onOpenPlateCalculator(initialMode) }
    }

    private func setField<Content: View>(
        width: CGFloat? = nil,
        isFocused: Bool = false,
        isChanged: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .font(.liteweightMetric(.title3))
            .foregroundColor(isFocused || isChanged ? LiteweightTheme.primaryText : valueColor)
            .multilineTextAlignment(.center)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(minWidth: 0, maxWidth: width == nil ? .infinity : nil, minHeight: InlineWorkoutSetLayout.visualHeight)
            .frame(width: width)
            .background(
                RoundedRectangle(cornerRadius: LiteweightTheme.compactCornerRadius, style: .continuous)
                    .fill(isFocused ? LiteweightTheme.accentSoft : LiteweightTheme.tertiaryFill)
                    .overlay {
                        RoundedRectangle(cornerRadius: LiteweightTheme.compactCornerRadius, style: .continuous)
                            .strokeBorder(isFocused ? LiteweightTheme.accent : LiteweightTheme.outline, lineWidth: isFocused ? 2 : 0.5)
                    }
                    // Logged numbers sit on the blue row as plain ink; only sets still to do
                    // (and a value being typed) keep a box. Tapping a logged number still edits it.
                    .opacity(showsCompleted && !isFocused ? 0 : 1)
            )
            .frame(minHeight: LiteweightTheme.controlHeight)
            .contentShape(Rectangle())
            .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: isFocused)
    }

    private var swipeDeleteAction: some View {
        Button(action: performSwipeDelete) {
            HStack(spacing: 6) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 14, weight: .bold))
                if revealedActionWidth >= 52 {
                    Text("Delete")
                        .font(.system(size: 12, weight: .bold))
                }
            }
            .fixedSize()
            .foregroundStyle(LiteweightTheme.onMedia)
            .opacity(min(revealedActionWidth / 52, 1))
            .scaleEffect(reduceMotion ? 1 : 0.82 + 0.18 * min(revealedActionWidth / 52, 1))
            .frame(width: revealedActionWidth, height: measuredRowHeight)
            .background(LiteweightTheme.danger, in: RoundedRectangle(
                cornerRadius: LiteweightTheme.compactCornerRadius, style: .continuous
            ))
            .clipped()
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .allowsHitTesting(revealedActionWidth >= deleteActionWidth * 0.8)
        .accessibilityLabel("Delete set \(index + 1)")
        .accessibilityHidden(revealedActionWidth < deleteActionWidth * 0.8)
    }

    private var revealedActionWidth: CGFloat {
        // With row width W, reveal R and chrome expansion E, the row ends at
        // W - R + E. The action begins at W - (R - 8 - E), exactly 8 pt later.
        // This holds for every offset and for compact, timed and focused rows.
        max(0, deleteRevealWidth - deleteActionGap - InlineWorkoutSetLayout.completedChromeExpansion)
    }

    private func closeSwipe() {
        withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
            swipeOffset = 0
            isSwipingSet = false
            if actions.getOpenSwipeID() == set.objectID { actions.setOpenSwipeID(nil) }
        }
    }

    private var deleteRevealWidth: CGFloat {
        max(0, -swipeOffset)
    }

    /// iOS 17 fallback only. On iOS 18+ a SwiftUI drag inside the logger's
    /// ScrollView competes with scrolling, so `setRowSwipe` uses a UIKit pan
    /// that begins only for horizontal movement instead.
    private var swipeDeleteGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                handleSwipeChanged(value.translation.width)
            }
            .onEnded { value in
                handleSwipeEnded(value.translation.width, value.predictedEndTranslation.width)
            }
    }

    private func handleSwipeChanged(_ horizontal: CGFloat) {
        guard allowsSwipeToDelete else { return }
        guard horizontal < 0 || swipeOffset < 0 || isSwipingSet else { return }

        if !isSwipingSet {
            isSwipingSet = true
            swipeStartOffset = swipeOffset
            actions.setOpenSwipeID(set.objectID)
            setFocusedField(nil)
        }

        swipeOffset = min(
            0,
            max(-effectiveRowWidth, swipeStartOffset + horizontal)
        )
    }

    private func handleSwipeEnded(_ horizontal: CGFloat, _ predictedHorizontal: CGFloat) {
        guard allowsSwipeToDelete else { return }
        guard isSwipingSet else { return }
        let projectedOffset = swipeStartOffset + predictedHorizontal
        isSwipingSet = false

        if swipeOffset <= -fullSwipeDeleteThreshold {
            performSwipeDelete()
        } else {
            withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
                swipeOffset = projectedOffset < -deleteActionWidth * 0.42
                    ? openSwipeOffset
                    : 0
            }
        }
    }

    private func performSwipeDelete() {
        guard !isPerformingSwipeDelete else { return }
        isPerformingSwipeDelete = true
        setFocusedField(nil)

        withAnimation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion)) {
            swipeOffset = -effectiveRowWidth
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if onDelete() {
                withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
                    if actions.getOpenSwipeID() == set.objectID { actions.setOpenSwipeID(nil) }
                }
            } else {
                withAnimation(LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)) {
                    swipeOffset = 0
                    isPerformingSwipeDelete = false
                }
            }
        }
    }
}

private struct RPEPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var exerciseStore: ExerciseStore
    @ObservedObject var set: WorkoutSet
    let onChanged: () -> Bool

    @State private var selection: Double?
    @State private var isScrubbing = false
    @State private var showingSaveError = false
    /// One tick per step, but never faster than the Taptic Engine can keep crisp:
    /// a fast scrub otherwise ran the ticks together into a buzz.
    @State private var stepFeedback = 0
    @State private var lastStepFeedback = Date.distantPast
    /// Nil until this sheet measures itself; until then it presents at the height it had last
    /// time at this text size, so it doesn't grow from a guess in the middle of sliding up.
    @State private var contentHeight: CGFloat?
    @MainActor private static var measuredHeights: [DynamicTypeSize: CGFloat] = [:]
    @ScaledMetric(relativeTo: .footnote) private var graphLabelHeight: CGFloat = 20
    private let graphHeight: CGFloat = 108
    private let setNumber: Int

    init(set: WorkoutSet, onChanged: @escaping () -> Bool) {
        self.set = set
        self.onChanged = onChanged
        let sets = set.workoutExercise?.workoutSets?.array as? [WorkoutSet] ?? []
        let index = sets.firstIndex(of: set) ?? 0
        setNumber = index + 1
        _selection = State(initialValue: set.rpeValue)
    }

    private var valueTitle: String { selection.map { String(format: "%g", $0) } ?? "–" }

    private var title: String {
        let exercise = set.workoutExercise?.exercise(in: exerciseStore.exercises)
        return "Set \(setNumber) · \(exercise?.title ?? "Exercise")"
    }

    private var effortDescription: String {
        guard let selection else { return "Not rated · tap a bar" }
        if selection >= 10 { return "RPE · max effort" }
        let remaining = String(format: "%g", 10 - selection)
        return "RPE · about \(remaining) \(selection == 9 ? "rep" : "reps") left"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                sheetHeader
                effortReadout
                effortGraph
                Text("Tap a bar to save. Drag to scrub.")
                    .font(.footnote)
                    .foregroundStyle(LiteweightTheme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22) // A two-line title must clear the drag indicator.
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { height in
                if contentHeight != height { contentHeight = height }
                Self.measuredHeights[dynamicTypeSize] = height
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents(
            dynamicTypeSize.isAccessibilitySize
                // 308 pt is its height at the default text size with a one-line title.
                ? [.large] : [.height(contentHeight ?? Self.measuredHeights[dynamicTypeSize] ?? 308)]
        )
        .presentationDragIndicator(.visible)
        .presentationBackground(LiteweightTheme.surface)
        .sensoryFeedback(.selection, trigger: stepFeedback) { _, _ in SettingsStore.shared.workoutHaptics }
        .onChange(of: selection) { _, _ in
            let now = Date()
            guard now.timeIntervalSince(lastStepFeedback) >= 0.06 else { return }
            lastStepFeedback = now
            stepFeedback += 1
        }
        .alert("Effort Not Saved", isPresented: $showingSaveError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Your effort change has not been saved. Try applying it again before closing.")
        }
    }

    private var sheetHeader: some View {
        HStack(spacing: 10) {
            if set.rpeValue != nil {
                Button("Clear") { save(nil) }
                    .font(.body)
                    .foregroundStyle(LiteweightTheme.accent)
                    .frame(minWidth: LiteweightTheme.controlHeight, minHeight: LiteweightTheme.controlHeight)
                    .accessibilityLabel("Clear RPE")
            }
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: LiteweightTheme.controlHeight)
                .accessibilityAddTraits(.isHeader)
            if set.rpeValue != nil {
                Color.clear
                    .frame(width: LiteweightTheme.controlHeight, height: 1)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
    }

    private var effortReadout: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            // A slot as wide as the widest value, so "7" ↔ "7.5" never shifts the line.
            Text("10.5")
                .font(.liteweightMetric(.largeTitle))
                .hidden()
                .overlay(alignment: .leading) {
                    Text(valueTitle)
                        .font(.liteweightMetric(.largeTitle))
                        .foregroundStyle(selection == nil ? LiteweightTheme.secondaryText : LiteweightTheme.metricEffort)
                        .contentTransition(reduceMotion ? .opacity : .numericText(value: selection ?? 0))
                }
                .fixedSize()
            Text(effortDescription)
                .font(.body)
                .foregroundStyle(LiteweightTheme.secondaryText)
                .contentTransition(.opacity)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 56, alignment: .leading)
        // An ease, not a spring: scrubbing retargets every step, and springs that
        // restart mid-flight made the number wobble.
        .animation(LiteweightMotion.fade, value: selection)
        .accessibilityElement(children: .combine)
    }

    private var effortGraph: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(0..<11) { index in
                        effortBar(index: index)
                    }
                }
                .frame(height: graphHeight, alignment: .bottom)
                .contentShape(Rectangle())
                .liteweightHorizontalScrub { location in
                    guard proxy.size.width > 0 else { return }
                    let index = min(max(Int(location.x / proxy.size.width * 11), 0), 10)
                    isScrubbing = true
                    selection = 5 + Double(index) * 0.5
                } onEnded: {
                    guard isScrubbing else { return }
                    isScrubbing = false
                    save(selection)
                }
            }
            .frame(height: graphHeight)

            GeometryReader { proxy in
                let barWidth = max(0, (proxy.size.width - 50) / 11)
                ForEach(0..<6) { index in
                    Text("\(5 + index)")
                        .font(.liteweightMetric(.footnote, weight: .regular))
                        .foregroundStyle(LiteweightTheme.secondaryText)
                        .position(
                            x: CGFloat(index * 2) * (barWidth + 5) + barWidth / 2,
                            y: graphLabelHeight / 2
                        )
                }
            }
            .frame(height: graphLabelHeight)
            .accessibilityHidden(true)
        }
        .animation(LiteweightMotion.fade, value: selection)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Set RPE")
        .accessibilityValue(selection == nil ? "Not rated" : "RPE \(valueTitle), \(effortDescription)")
        .accessibilityHint("Swipe up or down to adjust by half a point. Double tap to save, or use the Save action.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: selection = min((selection ?? 4.5) + 0.5, 10)
            case .decrement: selection = max((selection ?? 5.5) - 0.5, 5)
            @unknown default: break
            }
        }
        .accessibilityAction { save(selection) }
        .accessibilityAction(named: Text("Save")) { save(selection) }
    }

    private func effortBar(index: Int) -> some View {
        let value = 5 + Double(index) * 0.5
        let tint = selection.map { value <= $0 } == true
            ? (value == selection ? LiteweightTheme.metricEffort : LiteweightTheme.metricEffort.opacity(0.45))
            : LiteweightTheme.solidTrack
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(tint)
            .frame(maxWidth: .infinity)
            .frame(height: CGFloat(34 + index * 7))
            .frame(height: graphHeight, alignment: .bottom)
    }

    private func save(_ value: Double?) {
        set.rpeValue = value
        if onChanged() {
            dismiss()
        } else {
            showingSaveError = true
        }
    }
}

// MARK: - Set row swipe

/// A pan that begins only when the drag is mostly horizontal, so vertical drags
/// that start on a set row scroll the logger instead of being swallowed.
@available(iOS 18.0, *)
private struct HorizontalSwipeRecognizer: UIGestureRecognizerRepresentable {
    let onChanged: (CGFloat) -> Void
    /// Translation and a velocity-projected end translation, both horizontal.
    let onEnded: (CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let translation = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .changed:
            onChanged(translation)
        case .ended, .cancelled, .failed:
            // Roughly where a flick would carry the row, like predictedEndTranslation.
            let velocity = recognizer.velocity(in: recognizer.view).x
            onEnded(translation, translation + velocity * 0.18)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}

private extension View {
    @ViewBuilder
    func setRowSwipe<Legacy: Gesture>(
        enabled: Bool,
        legacy: Legacy,
        onChanged: @escaping (CGFloat) -> Void,
        onEnded: @escaping (CGFloat, CGFloat) -> Void
    ) -> some View {
        if !enabled {
            self
        } else if #available(iOS 18.0, *) {
            gesture(HorizontalSwipeRecognizer(onChanged: onChanged, onEnded: onEnded))
        } else {
            simultaneousGesture(legacy)
        }
    }
}

private extension View {
    /// Moves a summary number between the big header and the pill. Position only, so
    /// neither side is resized mid-flight and the pill's measured height stays put.
    @ViewBuilder
    func summaryMorph(_ id: String?, in namespace: Namespace.ID?) -> some View {
        if let id, let namespace {
            matchedGeometryEffect(id: id, in: namespace, properties: .position, anchor: .leading)
        } else {
            self
        }
    }
}

/// Reports how far the logger is scrolled as a band: 0 at the top, 2 once well
/// past the summary, 1 between. Only band changes reach the view (iOS 18+).
private struct LoggerScrollBand: ViewModifier {
    let onChange: (Int) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Int.self) { geometry in
                let scrolled = geometry.contentOffset.y + geometry.contentInsets.top
                return scrolled > 56 ? 2 : scrolled > 6 ? 1 : 0
            } action: { _, band in
                onChange(band)
            }
        } else {
            content
        }
    }
}
