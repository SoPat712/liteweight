import SwiftUI
import CoreData
import WorkoutDataKit

struct ContentView : View {
    @Environment(\.managedObjectContext) private var managedObjectContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var sceneState: SceneState
    @EnvironmentObject private var settingsStore: SettingsStore
    @EnvironmentObject private var exerciseStore: ExerciseStore
    @ObservedObject private var importController = HevyImportController.shared
    @ObservedObject private var watchConnection = WatchConnectionManager.shared
    @ObservedObject private var welcomeGuide = WelcomeGuideController.shared
    @FetchRequest(fetchRequest: Workout.currentWorkoutFetchRequest) private var currentWorkouts

    #if DEBUG
    @FetchRequest(fetchRequest: ContentView.inspectionWorkoutExerciseFetchRequest)
    private var inspectionWorkoutExercises: FetchedResults<WorkoutExercise>

    @FetchRequest(fetchRequest: ContentView.inspectionCompletedWorkoutFetchRequest)
    private var inspectionCompletedWorkouts: FetchedResults<Workout>
    #endif

    @State private var restoreResult: SheetItem<RestoreActionSheet.RestoreResult>?
    @State private var restoreBackupData: Data?
    @State private var hevyImportOutcome: HevyCSVImportOutcome?
    @State private var watchOpenError: String?
    @State private var openedWatchWorkoutID: UUID?
    @State private var workoutActionFeedback = 0
    @Namespace private var activeWorkoutNamespace

    var body: some View {
        rootView
            .overlay {
                if let phase = importController.phase {
                    HevyImportProgressOverlay(phase: phase)
                        .transition(.opacity)
                }
            }
            .animation(LiteweightMotion.preferred(LiteweightMotion.fade, reduceMotion: reduceMotion), value: importController.phase)
            .liteweightScreen()
            .sensoryFeedback(.selection, trigger: workoutActionFeedback) { _, _ in settingsStore.workoutHaptics }
            .sensoryFeedback(.error, trigger: watchOpenError) { _, error in error != nil && settingsStore.workoutHaptics }
            .preferredColorScheme(settingsStore.appearance.colorScheme)
            .onChange(of: currentWorkouts.first?.objectID) { _, newWorkoutID in
                guard newWorkoutID != nil else { return }
                if let workout = currentWorkouts.first {
                    WorkoutLiveActivityManager.shared.startOrUpdate(for: workout)
                }
                withAnimation(activeWorkoutTransition) {
                    let workout = currentWorkouts.first
                    if workout?.wasStartedOnWatch != true || workout?.uuid == openedWatchWorkoutID {
                        sceneState.showCurrentWorkout()
                    } else {
                        sceneState.selectedTab = .workout
                        sceneState.isCurrentWorkoutExpanded = false
                    }
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard newPhase == .active else { return }
                TrainingHistoryStore.shared.refresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name.RestoreFromBackup)) { output in
                guard let backupData = output.userInfo?[restoreFromBackupDataUserInfoKey] as? Data else { return }
                restoreBackupData = backupData
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name.ImportHevyCSV)) { output in
                if let error = output.userInfo?[importHevyCSVErrorUserInfoKey] as? Error {
                    hevyImportOutcome = HevyCSVImportOutcome(result: .failure(error))
                    return
                }
                let incoming = output.userInfo?[importHevyCSVDataUserInfoKey]
                let csvDocuments: [Data]
                if let documents = incoming as? [Data] {
                    csvDocuments = documents
                } else if let document = incoming as? Data {
                    csvDocuments = [document]
                } else {
                    return
                }
                Task {
                    hevyImportOutcome = await HevyImportController.shared.run(
                        csvDocuments,
                        into: WorkoutStore.shared.viewContext,
                        exerciseStore: ExerciseStore.shared
                    )
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { restoreBackupData != nil && !usesNativeLoggerPresentation },
                    set: { if !$0 { restoreBackupData = nil } }
                )
            ) {
                restoreBackupConfirmation
            }
            .sheet(item: rootPresentationBinding($restoreResult)) { restoreResultHolder in
                restoreResultSheet(restoreResultHolder.value)
            }
            .sheet(item: rootPresentationBinding($hevyImportOutcome)) { outcome in
                HevyCSVImportResultSheet(outcome: outcome)
            }
            .alert("Workout Not Opened", isPresented: Binding(
                get: { watchOpenError != nil },
                set: { if !$0 { watchOpenError = nil } }
            )) {
                Button("OK", role: .cancel) { watchOpenError = nil }
            } message: { Text(watchOpenError ?? "Please try again.") }
            .fullScreenCover(item: welcomeBinding, onDismiss: welcomeGuide.didDismiss) { mode in
                WelcomeGuideView(mode: mode) {
                    welcomeGuide.finish()
                    sceneState.selectedTab = .workout
                }
                .appEnvironment()
                .preferredColorScheme(settingsStore.appearance.colorScheme)
            }
            .task { welcomeGuide.presentIfNeeded(context: managedObjectContext) }
            .task { await prepareExerciseIndex() }
    }

    /// Starts after the launch has settled, so it doesn't compete with the first screen.
    private func prepareExerciseIndex() async {
        try? await Task.sleep(for: .seconds(1))
        await AddExerciseCatalogCache.shared.warm(store: exerciseStore)
    }

    /// The welcome waits while a workout is open, so it never covers the logger.
    private var welcomeBinding: Binding<WelcomeGuideController.Mode?> {
        Binding(get: { currentWorkouts.isEmpty ? welcomeGuide.mode : nil }, set: { _ in })
    }

    private var restoreBackupConfirmation: some View {
        LiteweightConfirmationSheet(
            title: RestoreActionSheet.confirmationTitle,
            message: RestoreActionSheet.confirmationMessage,
            confirmTitle: "Restore Backup",
            systemImage: "arrow.counterclockwise.icloud.fill",
            secondaryTitle: "Keep Current Data",
            onCancel: { restoreBackupData = nil },
            onConfirm: restoreIncomingBackup
        )
        .presentationDetents([.height(410), .medium])
        .presentationDragIndicator(.visible)
    }

    private var usesNativeLoggerPresentation: Bool {
        if #available(iOS 18.0, *) {
            return !reduceMotion && sceneState.isCurrentWorkoutExpanded && currentWorkouts.first != nil
        }
        return false
    }

    private func rootPresentationBinding<Value>(_ state: Binding<Value?>) -> Binding<Value?> {
        Binding(get: { usesNativeLoggerPresentation ? nil : state.wrappedValue }, set: { state.wrappedValue = $0 })
    }

    private func restoreIncomingBackup() {
        guard let data = restoreBackupData else { return }
        restoreBackupData = nil
        Task { @MainActor in
            restoreResult = SheetItem(value: await RestoreActionSheet.restore(
                data, context: WorkoutStore.shared.viewContext, exerciseStore: ExerciseStore.shared
            ))
        }
    }

    private func restoreResultSheet(_ result: RestoreActionSheet.RestoreResult) -> some View {
        let details = RestoreActionSheet.restoreResultDetails(result)
        return LiteweightStatusSheet(
            headerTitle: "Restore",
            title: details.title,
            message: details.message,
            systemImage: details.isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
            tint: details.isSuccess ? LiteweightTheme.success : LiteweightTheme.danger
        )
    }

    @ViewBuilder
    private var rootView: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-liteweightInspectHome") {
            FeedView()
                .appEnvironment()
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectCustomizeHome") {
            CustomizeHomeSheet()
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectCalendar") {
            NavigationStack { WorkoutCalendarView() }
                .appEnvironment()
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectHistory") {
            HistoryView()
                .appEnvironment()
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectSettings") {
            SettingsView()
                .appEnvironment()
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectEmptyWorkoutTab") {
            StartWorkoutView()
                .environment(\.managedObjectContext, Self.inspectionEmptyContext)
                .appEnvironment()
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectImportedData")
                    || ProcessInfo.processInfo.arguments.contains("-liteweightInspectHevyImport") {
            NavigationStack {
                HevyImportView()
                    .environment(\.managedObjectContext, Self.inspectionImportedContext)
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectWorkoutTab") {
            StartWorkoutView()
                .appEnvironment()
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectExerciseLibrary") {
            NavigationStack {
                ExerciseMuscleGroupsView()
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectExerciseDetail"),
                  let inspectionExercise = inspectionWorkoutExercise?.exercise(in: exerciseStore.exercises)
                    ?? exerciseStore.exercises.first {
            NavigationStack {
                ExerciseDetailView(exercise: inspectionExercise)
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectEmptyExercise"),
                  let inspectionExercise = inspectionEmptyExercise {
            NavigationStack {
                ExerciseDetailView(exercise: inspectionExercise)
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectHealthSettings") {
            NavigationStack {
                HealthSettingsView()
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectBackupSettings") {
            NavigationStack {
                BackupAndExportView()
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectWorkoutPreferences") {
            NavigationStack {
                GeneralSettingsView()
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectUnits") {
            // Units moved onto the Settings list.
            SettingsView()
                .appEnvironment()
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectSounds") {
            NavigationStack {
                SoundsSettingsView()
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectPlateCalculator") {
            NavigationStack {
                PlateCalculatorView(
                    unit: SettingsStore.shared.weightUnit,
                    initialTarget: SettingsStore.shared.weightUnit == .metric ? 102.5 : 225
                ) { _ in }
                .navigationTitle("Plate Calculator")
                .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectAbout") {
            NavigationStack {
                AboutView()
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectLicenses") {
            NavigationStack {
                LicensesAttributionsView()
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectWatchSettings") {
            NavigationStack {
                WatchSettingsView()
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectCreateExercise") {
            CreateCustomExerciseSheet()
                .appEnvironment()
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectCustomExercises") {
            NavigationStack {
                CustomExercisesView()
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectCompletedWorkout"),
                  let completedWorkout = inspectionCompletedWorkout {
            NavigationStack {
                WorkoutDetailView(workout: completedWorkout)
                    .appEnvironment()
            }
        } else if ProcessInfo.processInfo.arguments.contains("-liteweightInspectWorkoutExercise"),
           let workoutExercise = inspectionWorkoutExercise {
            NavigationStack {
                WorkoutExerciseDetailView(workoutExercise: workoutExercise)
                    .appEnvironment()
            }
        } else {
            standardRootView
        }
        #else
        standardRootView
        #endif
    }

    @ViewBuilder
    private var standardRootView: some View {
        if #available(iOS 18.0, *), !reduceMotion {
            workoutRootSurface(useNativeWorkoutPresentation: true)
                .fullScreenCover(
                    isPresented: nativeWorkoutPresentationBinding
                ) {
                    if let workout = currentWorkouts.first {
                        nativeCurrentWorkoutPresentation(workout)
                    }
                }
        } else {
            workoutRootSurface(useNativeWorkoutPresentation: false)
        }
    }

    @ViewBuilder
    private func workoutRootSurface(useNativeWorkoutPresentation: Bool) -> some View {
        ZStack {
            tabSurface

            if let workout = currentWorkouts.first {
                if useNativeWorkoutPresentation {
                    // Keep the source mounted behind the native cover so the
                    // reverse zoom has a live origin after an interactive dismiss.
                    if #available(iOS 18.0, *) {
                        if #unavailable(iOS 26.1) {
                            nativeCollapsedWorkoutSource(workout)
                                .zIndex(9)
                        }
                    }
                } else {
                    if sceneState.isCurrentWorkoutExpanded {
                        legacyCurrentWorkoutOverlay(workout)
                    } else if #unavailable(iOS 26.1) {
                        collapsedActiveWorkoutPill(workout)
                            .matchedGeometryEffect(
                                id: "active-workout-surface",
                                in: activeWorkoutNamespace,
                                properties: reduceMotion ? [] : .frame,
                                anchor: .bottom
                            )
                            .transition(.opacity)
                            .zIndex(9)
                    }
                }
            }
        }
        .animation(activeWorkoutTransition, value: sceneState.isCurrentWorkoutExpanded)
        .animation(activeWorkoutTransition, value: currentWorkouts.first?.objectID)
    }

    private func legacyCurrentWorkoutOverlay(_ workout: Workout) -> some View {
        currentWorkoutLogger(workout)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LiteweightTheme.background.ignoresSafeArea())
            .matchedGeometryEffect(
                id: "active-workout-surface",
                in: activeWorkoutNamespace,
                properties: reduceMotion ? [] : .frame,
                anchor: .bottom
            )
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .zIndex(10)
    }

    @available(iOS 18.0, *)
    private func nativeCollapsedWorkoutSource(_ workout: Workout) -> some View {
        activeWorkoutPillChrome(workout)
            .matchedTransitionSource(
                id: "active-workout-zoom",
                in: activeWorkoutNamespace
            )
            .padding(.horizontal, LiteweightTheme.activeWorkoutPillHorizontalPadding)
            .padding(.bottom, LiteweightTheme.activeWorkoutPillBottomOffset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func currentWorkoutLogger(_ workout: Workout) -> some View {
        KeptView(id: ObjectIdentifier(workout)) {
            CurrentWorkoutView(workout: workout, onMinimize: minimizeCurrentWorkout)
        }
        .equatable()
        .appEnvironment()
    }

    @available(iOS 18.0, *)
    private func nativeCurrentWorkoutPresentation(_ workout: Workout) -> some View {
        currentWorkoutLogger(workout)
            // Global import/restore UI must be presented above the native cover,
            // just as it was above the former in-place logger overlay.
            .overlay {
                if let phase = importController.phase {
                    HevyImportProgressOverlay(phase: phase)
                }
            }
            .sheet(isPresented: Binding(
                get: { restoreBackupData != nil },
                set: { if !$0 { restoreBackupData = nil } }
            )) {
                restoreBackupConfirmation
            }
            .sheet(item: $restoreResult) { result in
                restoreResultSheet(result.value)
            }
            .sheet(item: $hevyImportOutcome) { outcome in
                HevyCSVImportResultSheet(outcome: outcome)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LiteweightTheme.background.ignoresSafeArea())
            .navigationTransition(
                .zoom(sourceID: "active-workout-zoom", in: activeWorkoutNamespace)
            )
    }

    @available(iOS 18.0, *)
    private var nativeWorkoutPresentationBinding: Binding<Bool> {
        Binding(
            get: {
                sceneState.isCurrentWorkoutExpanded && currentWorkouts.first != nil
            },
            set: { isPresented in
                if isPresented {
                    guard currentWorkouts.first != nil else { return }
                    sceneState.isCurrentWorkoutExpanded = true
                } else {
                    sceneState.isCurrentWorkoutExpanded = false
                }
            }
        )
    }

    @ViewBuilder
    private var tabSurface: some View {
        if #available(iOS 26.1, *) {
            tabView
                .tabBarMinimizeBehavior(hasActiveWorkout ? .onScrollDown : .never)
                .tabViewBottomAccessory(
                    isEnabled: hasActiveWorkout && (!sceneState.isCurrentWorkoutExpanded || !reduceMotion)
                ) {
                    if let workout = currentWorkouts.first {
                        activeWorkoutAccessory(workout)
                    }
                }
        } else {
            tabView
        }
    }

    @available(iOS 26.1, *)
    private func activeWorkoutAccessory(_ workout: Workout) -> some View {
        AdaptiveWorkoutTabAccessory {
            collapsedActiveWorkoutAccessory(workout)
                .padding(.horizontal, 4)
        } inline: {
            inlineActiveWorkoutAccessory(workout)
        }
        .matchedTransitionSource(
            id: "active-workout-zoom",
            in: activeWorkoutNamespace
        )
    }

    private var hasActiveWorkout: Bool {
        currentWorkouts.first != nil
    }

    private var activeWorkoutTransition: Animation {
        LiteweightMotion.preferred(LiteweightMotion.collapse, reduceMotion: reduceMotion)
    }

    private func collapsedActiveWorkoutPill(_ workout: Workout) -> some View {
        activeWorkoutPillChrome(workout)
            .padding(.horizontal, LiteweightTheme.activeWorkoutPillHorizontalPadding)
            .padding(.bottom, LiteweightTheme.activeWorkoutPillBottomOffset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func activeWorkoutPillChrome(_ workout: Workout) -> some View {
        collapsedActiveWorkoutAccessory(workout)
            // Before iOS 26.1 this pill is ours: the same 48 pt bar and 6 pt badge inset.
            .padding(.vertical, 2)
            .padding(.leading, 4)
            .liteweightLiquidGlassPill(tint: .clear)
            .shadow(color: LiteweightTheme.mediaBackdrop.opacity(0.14), radius: 18, x: 0, y: 8)
    }

    private func activeWorkoutVolumeTitle(_ workout: Workout) -> String {
        let value: Double
        if let snapshot = preferredDeferredWatchWorkout {
            let volume = snapshot.exercises.reduce(0.0) { total, exercise in
                let preferred = exercise.trackingType.flatMap(SetTrackingType.init(rawValue:))
                    ?? SetTrackingPreferences.override(for: exercise.exerciseUuid)
                    ?? SetTrackingType.defaultType(name: exercise.name, equipment: [])
                return total + exercise.sets.filter(\.completed).reduce(0.0) { sum, set in
                    let type = SetTrackingType.resolved(preferred, from: .init(weight: set.weight ?? 0,
                        reps: set.reps ?? 0, duration: set.duration, distance: set.distance))
                    return sum + type.volume(weight: set.weight ?? 0, reps: set.reps ?? 0)
                }
            }
            value = WeightUnit.convert(weight: volume, from: snapshot.weightUnit == .pound ? .imperial : .metric,
                                       to: settingsStore.weightUnit)
        } else {
            value = WeightUnit.convert(weight: workout.trackedCompletedVolume, from: .metric, to: settingsStore.weightUnit)
        }
        return settingsStore.weightUnit.displayNumberFormatter.string(from: value as NSNumber) ?? "0"
    }

    private func activeWorkoutCompletedSets(_ workout: Workout) -> Int {
        preferredDeferredWatchWorkout.map { $0.exercises.flatMap(\.sets).filter(\.completed).count }
            ?? workout.numberOfCompletedSets
    }

    /// "12 sets · 7,960 lb" logged so far; nil before the first set.
    private func activeWorkoutTotals(_ workout: Workout) -> String? {
        let sets = activeWorkoutCompletedSets(workout)
        guard sets > 0 else { return nil }
        return "\(sets) \(sets == 1 ? "set" : "sets") · \(activeWorkoutVolumeTitle(workout)) \(settingsStore.weightUnit.unit.symbol)"
    }

    /// The set that's up next and the workout's totals, for the bar's two lines (builds 136–137).
    private func activeWorkoutBarStatus(_ workout: Workout) -> ActiveWorkoutBarStatus {
        let title = activeWorkoutTitle(workout)
        if let snapshot = preferredDeferredWatchWorkout {
            for exercise in snapshot.exercises {
                if let index = exercise.sets.firstIndex(where: { !$0.completed }) {
                    return ActiveWorkoutBarStatus(
                        headline: exercise.name, position: "Set \(index + 1) of \(exercise.sets.count)",
                        next: nil, totals: activeWorkoutTotals(workout), detail: "On Apple Watch")
                }
            }
            return ActiveWorkoutBarStatus(headline: title, next: nil, totals: activeWorkoutTotals(workout),
                                          detail: "On Apple Watch")
        }

        guard let focus = WorkoutSetFocus.next(in: workout),
              let exercise = managedObjectContext.object(with: focus.exerciseID) as? WorkoutExercise,
              let set = managedObjectContext.object(with: focus.setID) as? WorkoutSet else {
            let isEmpty = (workout.workoutExercises?.count ?? 0) == 0
            return ActiveWorkoutBarStatus(headline: title, next: nil, totals: activeWorkoutTotals(workout),
                                          detail: isEmpty ? "No exercises yet" : "All sets logged")
        }
        let sets = exercise.sets.filter { !$0.isDeleted }
        let number = (sets.firstIndex { $0.objectID == set.objectID } ?? 0) + 1
        let name = exercise.exercise(in: exerciseStore.exercises)?.title ?? "Exercise"
        // The values the logger will fill in; the set itself stays empty until it is logged.
        // Without the last workout, which would mean a fetch on every edit.
        let target = exercise.prefilledValues(for: set, previousSets: [], trustsStoredValues: true)
            .map { set.resultTitle(values: $0, weightUnit: settingsStore.weightUnit) }
        return ActiveWorkoutBarStatus(
            headline: name, position: "Set \(number) of \(max(sets.count, number))",
            next: target == "—" ? nil : target,
            totals: activeWorkoutTotals(workout),
            detail: activeWorkoutIsOnWatch(workout) ? "Also on Apple Watch" : title)
    }

    private func collapsedActiveWorkoutAccessory(_ workout: Workout) -> some View {
        ActiveWorkoutAccessoryContent(workout: workout) {
            Button(action: expandCurrentWorkout) {
                ActiveWorkoutBarLabel(
                    restTimer: RestTimerStore.shared,
                    status: activeWorkoutBarStatus(workout),
                    isOnWatch: activeWorkoutIsOnWatch(workout),
                    elapsed: activeWorkoutElapsedText(workout),
                    vitals: ActiveWorkoutPillVitals(
                        store: WatchConnectionManager.shared.liveMetrics,
                        workoutID: preferredDeferredWatchWorkout?.workoutID ?? workout.uuid,
                        compact: true
                    )
                )
            }
            .buttonStyle(.plain)
            // With the accessory's own 4 pt this puts the 36 pt badge 6 pt from the bar's end,
            // matching its 6 pt from the top and bottom of the 48 pt bar.
            .padding(.leading, 2)
            .padding(.trailing, 14)
            .frame(maxWidth: .infinity)
            .accessibilityRepresentation { activeWorkoutAccessibility(workout) }
        }
    }

    private func inlineActiveWorkoutAccessory(_ workout: Workout) -> some View {
        ActiveWorkoutAccessoryContent(workout: workout) {
            Button(action: expandCurrentWorkout) {
                ActiveWorkoutBarLabel(
                    restTimer: RestTimerStore.shared,
                    status: activeWorkoutBarStatus(workout),
                    isOnWatch: activeWorkoutIsOnWatch(workout),
                    elapsed: activeWorkoutElapsedText(workout),
                    vitals: ActiveWorkoutPillVitals(
                        store: WatchConnectionManager.shared.liveMetrics,
                        workoutID: preferredDeferredWatchWorkout?.workoutID ?? workout.uuid,
                        compact: true
                    ),
                    compact: true
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 5)
            .accessibilityRepresentation { activeWorkoutAccessibility(workout) }
        }
    }

    private func activeWorkoutElapsedText(_ workout: Workout) -> some View {
        let watchStart = preferredDeferredWatchWorkout?.startDate
        return TimelineView(.periodic(from: .now, by: 1)) { context in
            let duration = watchStart.map { max(0, context.date.timeIntervalSince($0)) } ?? workout.safeDuration
            // "1:03" under an hour, then "1:11:20" as the logger shows it.
            let seconds = Int(duration)
            Text(seconds >= 3600
                 ? "\(seconds / 3600):" + String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
                 : "\(seconds / 60):" + String(format: "%02d", seconds % 60))
                .contentTransition(.identity)
        }
    }

    private func activeWorkoutAccessibility(_ workout: Workout) -> some View {
        let label = activeWorkoutOpenLabel(workout)
        let workoutID = preferredDeferredWatchWorkout?.workoutID ?? workout.uuid
        let status = activeWorkoutBarStatus(workout)
        let upNext = [status.headline, status.position, status.next, status.totals].compactMap { $0 }.joined(separator: ", ")
        return TimelineView(.periodic(from: .now, by: 1)) { context in
            let vitals = activeWorkoutVitalsAccessibilityValue(workoutID: workoutID, at: context.date)
            Button(label, action: expandCurrentWorkout)
                .accessibilityValue([upNext, vitals].filter { !$0.isEmpty }.joined(separator: ", "))
        }
    }

    private func activeWorkoutOpenLabel(_ workout: Workout) -> String {
        let title = activeWorkoutTitle(workout)
        return activeWorkoutIsOnWatch(workout)
            ? "Open \(title) on iPhone. Also on Apple Watch."
            : "Resume \(title)"
    }

    private func minimizeCurrentWorkout() {
        workoutActionFeedback += 1
        withAnimation(activeWorkoutTransition) {
            sceneState.selectedTab = .workout
            sceneState.isCurrentWorkoutExpanded = false
        }
    }

    private func expandCurrentWorkout() {
        if preferredDeferredWatchWorkout != nil {
            do {
                let workout = try watchConnection.openWatchWorkout(in: managedObjectContext)
                openedWatchWorkoutID = workout.uuid
            } catch {
                watchOpenError = error.localizedDescription
                return
            }
        } else {
            openedWatchWorkoutID = watchConnection.currentWatchWorkoutUuid
        }
        workoutActionFeedback += 1
        withAnimation(activeWorkoutTransition) {
            sceneState.showCurrentWorkout()
        }
    }

    /// The pill's visual vitals sit inside a button with its own label, so
    /// VoiceOver hears them as the button's value. The 1 s timeline keeps it fresh.
    private func activeWorkoutVitalsAccessibilityValue(workoutID: UUID?, at now: Date) -> String {
        guard let metrics = WatchConnectionManager.shared.liveMetrics.latest,
              metrics.workoutID == workoutID else { return "" }
        return [
            metrics.currentHeartRate(at: now).map { "\(Int($0.rounded())) beats per minute" },
            metrics.currentActiveEnergy(at: now).map { "\(Int($0.rounded())) active kilocalories" }
        ].compactMap { $0 }.joined(separator: ", ")
    }

    private var preferredDeferredWatchWorkout: WatchWorkoutSnapshot? {
        guard let snapshot = watchConnection.watchWorkoutAwaitingOpen,
              snapshot.workoutID != currentWorkouts.first?.uuid,
              watchConnection.canReplaceEmptyPhoneWorkout(currentWorkouts.first) else { return nil }
        return snapshot
    }

    private func activeWorkoutIsOnWatch(_ workout: Workout) -> Bool {
        preferredDeferredWatchWorkout != nil || watchConnection.wasStartedOnWatch(workout)
    }

    private func activeWorkoutTitle(_ workout: Workout) -> String {
        preferredDeferredWatchWorkout?.title ?? workout.displayTitle(in: exerciseStore.exercises)
    }


    #if DEBUG
    private static var inspectionWorkoutExerciseFetchRequest: NSFetchRequest<WorkoutExercise> {
        let request: NSFetchRequest<WorkoutExercise> = WorkoutExercise.fetchRequest()
        request.predicate = NSPredicate(
            format: "\(#keyPath(WorkoutExercise.workout.isCurrentWorkout)) != %@",
            NSNumber(booleanLiteral: true)
        )
        request.sortDescriptors = [
            NSSortDescriptor(keyPath: \WorkoutExercise.workout?.start, ascending: false)
        ]
        return request
    }

    private static var inspectionCompletedWorkoutFetchRequest: NSFetchRequest<Workout> {
        let request: NSFetchRequest<Workout> = Workout.fetchRequest()
        request.predicate = NSPredicate(
            format: "\(#keyPath(Workout.isCurrentWorkout)) != %@",
            NSNumber(booleanLiteral: true)
        )
        request.sortDescriptors = [
            NSSortDescriptor(keyPath: \Workout.start, ascending: false)
        ]
        return request
    }

    private var inspectionCompletedWorkout: Workout? {
        inspectionCompletedWorkouts.first(where: { $0.hasCompletedSets })
    }

    private var inspectionWorkoutExercise: WorkoutExercise? {
        // `-liteweightInspectExerciseTitle "Bench Press: Barbell"` picks one; otherwise the order within a workout varies.
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-liteweightInspectExerciseTitle"), arguments.indices.contains(flag + 1),
           let named = inspectionWorkoutExercises.first(where: {
               $0.exercise(in: exerciseStore.exercises)?.title == arguments[flag + 1]
           }) {
            return named
        }
        return inspectionWorkoutExercises.first(where: { $0.numberOfCompletedSets > 1 })
            ?? inspectionWorkoutExercises.first
    }

    private var inspectionEmptyExercise: Exercise? {
        let workoutExerciseIDs = Set(
            inspectionWorkoutExercises.compactMap { $0.exercise(in: exerciseStore.exercises)?.uuid }
        )
        return exerciseStore.exercises.first { !workoutExerciseIDs.contains($0.uuid) }
    }

    private static let inspectionEmptyContext = makeInspectionContext(imported: false)
    private static let inspectionImportedContext = makeInspectionContext(imported: true)

    /// Screen fixtures are disposable: QA never removes or replaces the user's store.
    private static func makeInspectionContext(imported: Bool) -> NSManagedObjectContext {
        let container = NSPersistentContainer(name: "LiteweightInspection", managedObjectModel: WorkoutStore.model)
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]
        container.loadPersistentStores { _, error in precondition(error == nil) }
        let context = container.viewContext
        if imported {
            for (index, time) in [1_570_000_000.0, 1_650_000_000.0, 1_792_800_000.0].enumerated() {
                let workout = Workout.create(context: context)
                workout.title = "Imported Workout \(index + 1)"
                workout.importSource = "hevy"
                workout.start = Date(timeIntervalSince1970: time)
                workout.end = workout.start?.addingTimeInterval(3_600)
            }
            let native = Workout.create(context: context)
            native.title = "Logged in liteweight"
            native.start = Date(timeIntervalSince1970: 1_792_850_000)
            native.end = native.start?.addingTimeInterval(3_600)
            context.saveOrCrash()
        }
        return context
    }
    #endif

    @ViewBuilder
    private var tabView: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $sceneState.selectedTab) {
                Tab("Home", systemImage: "house.fill", value: SceneState.Tab.home) {
                    FeedView().equatable()
                }
                Tab("History", systemImage: "clock.arrow.circlepath", value: SceneState.Tab.history) {
                    HistoryView().equatable()
                }
                Tab("Workout", systemImage: "dumbbell.fill", value: SceneState.Tab.workout) {
                    KeptView(id: reduceMotion) {
                        WorkoutTab {
                            withAnimation(activeWorkoutTransition) {
                                sceneState.showCurrentWorkout()
                            }
                        }
                    }
                    .equatable()
                }
                Tab("Exercises", systemImage: "figure.strengthtraining.traditional", value: SceneState.Tab.exercises) {
                    NavigationStack {
                        ExerciseMuscleGroupsView().equatable()
                    }
                }
                Tab("Settings", systemImage: "gearshape.fill", value: SceneState.Tab.settings) {
                    SettingsView().equatable()
                }
                .tabPlacement(hasActiveWorkout ? .pinned : .automatic)
            }
            .appEnvironment()
        } else {
            TabView(selection: $sceneState.selectedTab) {
                FeedView()
                    .tag(SceneState.Tab.home)
                    .tabItem {
                        Label("Home", systemImage: "house.fill")
                    }

                HistoryView()
                    .tag(SceneState.Tab.history)
                    .tabItem {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    }

                WorkoutTab {
                    withAnimation(activeWorkoutTransition) {
                        sceneState.showCurrentWorkout()
                    }
                }
                    .tag(SceneState.Tab.workout)
                    .tabItem {
                        Label("Workout", systemImage: "dumbbell.fill")
                    }

                NavigationStack {
                    ExerciseMuscleGroupsView()
                }
                    .tag(SceneState.Tab.exercises)
                    .tabItem {
                        Label("Exercises", systemImage: "figure.strengthtraining.traditional")
                    }

                SettingsView()
                    .tag(SceneState.Tab.settings)
                    .tabItem {
                        Label("Settings", systemImage: "gearshape.fill")
                    }
            }
            .appEnvironment()
        }
    }
}

private struct ActiveWorkoutAccessoryContent<Content: View>: View {
    @Environment(\.managedObjectContext) private var managedObjectContext
    @ObservedObject var workout: Workout
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .onReceive(managedObjectContext.changesPublisher) { changes in
                let changed = changes.inserted.union(changes.updated).union(changes.deleted)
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
    }
}

struct ActiveWorkoutBarStatus: Equatable {
    /// The waiting set's exercise, or the workout's title when no set is waiting.
    var headline: String
    /// "Set 3 of 5" for the waiting set.
    var position: String?
    /// The waiting set's target, such as "125 lb × 6".
    var next: String?
    /// "12 sets · 7,960 lb" logged so far in the whole workout.
    var totals: String?
    /// The second line when there's no rest running and no target.
    var detail: String
}

/// The live workout bar's content (build 136): what's up next and the rest
/// countdown, so the workout can be followed from any tab. It observes the rest
/// timer itself so a tick doesn't re-render the whole tab surface.
private struct ActiveWorkoutBarLabel<Elapsed: View, Vitals: View>: View {
    @ObservedObject var restTimer: RestTimerStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let status: ActiveWorkoutBarStatus
    let isOnWatch: Bool
    let elapsed: Elapsed
    let vitals: Vitals
    var compact = false

    private var badgeSize: CGFloat { compact ? 32 : 36 }

    var body: some View {
        // Only a running or paused rest needs the clock; otherwise nothing ticks here.
        if rest != nil {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                content(rest: rest)
            }
        } else {
            content(rest: nil)
        }
    }

    private var rest: (remaining: TimeInterval, duration: TimeInterval)? {
        guard let duration = restTimer.restTimerDuration, duration > 0,
              // "Count Past Zero" keeps reporting 0 after a rest ends; the bar moves on, as the logger does.
              let remaining = restTimer.restTimerRemainingTime, remaining > 0 else { return nil }
        return (remaining, duration)
    }

    /// Two columns, each two lines (build 138). Leading: what's up now, the exercise over its
    /// set. Trailing: the session, time over totals. The badge is inset from the bar's end by
    /// the same amount as from its top and bottom, so the circle sits concentric in the capsule.
    private func content(rest: (remaining: TimeInterval, duration: TimeInterval)?) -> some View {
        HStack(spacing: compact ? 8 : 10) {
            badge(rest: rest)

            VStack(alignment: .leading, spacing: compact ? 0 : 2) {
                Text(status.headline)
                    .font((compact ? Font.caption : .subheadline).weight(.semibold))
                    .foregroundStyle(LiteweightTheme.primaryText)
                    .lineLimit(1)
                Text(upNext(resting: rest != nil))
                    .font(compact ? .caption2 : .footnote)
                    .foregroundStyle(LiteweightTheme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: compact ? 0 : 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if !compact { vitals }
                    elapsed
                        .font(.liteweightMetric(compact ? .caption : .subheadline, weight: .semibold))
                        .foregroundStyle(LiteweightTheme.primaryText)
                        .lineLimit(1)
                }
                if compact {
                    vitals
                } else if let totals = status.totals {
                    Text(totals)
                        .font(.footnote)
                        .foregroundStyle(LiteweightTheme.secondaryText)
                        .lineLimit(1)
                }
            }
            .fixedSize()
        }
        .frame(maxWidth: .infinity, minHeight: LiteweightTheme.controlHeight, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// "Set 2 of 6 · 55 lb × 5" for the waiting set.
    private func upNext(resting: Bool) -> String {
        // The ring already says a rest is running; the line only names a pause.
        let parts = [status.position, resting && restTimer.isPaused ? "Rest paused" : status.next].compactMap { $0 }
        return parts.isEmpty ? status.detail : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func badge(rest: (remaining: TimeInterval, duration: TimeInterval)?) -> some View {
        if let rest {
            let seconds = Int(rest.remaining.rounded(.up))
            ZStack {
                LiteweightRestRing(progress: rest.remaining / rest.duration,
                                   duration: restTimer.isPaused ? nil : rest.duration,
                                   size: badgeSize, tint: LiteweightTheme.accent)
                Text("\(seconds / 60):" + String(format: "%02d", seconds % 60))
                    .font(.liteweightMetric(.caption2, weight: .semibold))
                    .foregroundStyle(LiteweightTheme.primaryText)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .contentTransition(.identity)
                    .padding(.horizontal, compact ? 5 : 7)
            }
            .frame(width: badgeSize, height: badgeSize)
            .accessibilityHidden(true)
        } else {
            Image(systemName: isOnWatch ? "applewatch" : "dumbbell.fill")
                .font(.system(size: compact ? 13 : 15, weight: .bold))
                .foregroundStyle(LiteweightTheme.onAccent)
                .frame(width: badgeSize, height: badgeSize)
                .background(Circle().fill(LiteweightTheme.accent))
                .accessibilityHidden(true)
        }
    }
}

/// Live Watch heart rate and active energy for the workout pill. It observes the
/// metrics store itself so sensor ticks don't re-render the whole tab surface.
private struct ActiveWorkoutPillVitals: View {
    @ObservedObject var store: WatchWorkoutMetricsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let workoutID: UUID?
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let metrics = store.latest.flatMap { $0.workoutID == workoutID ? $0 : nil }
            let heartRate = metrics?.currentHeartRate(at: context.date)
            let energy = compact ? nil : metrics?.currentActiveEnergy(at: context.date)
            if heartRate != nil || energy != nil {
                HStack(spacing: 7) {
                    if let heartRate {
                        reading(heartRate, symbol: "heart.fill", unit: nil, tint: LiteweightTheme.metricHeartRate)
                    }
                    if let energy {
                        reading(energy, symbol: "flame.fill", unit: "kcal", tint: LiteweightTheme.metricEnergy)
                    }
                }
                .fixedSize()
                .transition(.opacity)
            }
        }
    }

    private func reading(_ value: Double, symbol: String, unit: String?, tint: Color) -> some View {
        let number = value.formatted(.number.precision(.fractionLength(0)))
        return HStack(alignment: .firstTextBaseline, spacing: 2) {
            Image(systemName: symbol)
                .font(.caption2.weight(.bold))
            Text(number)
                .font(.liteweightMetric(compact ? .caption2 : .caption, weight: .semibold))
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .animation(LiteweightMotion.preferred(LiteweightMotion.snappy, reduceMotion: reduceMotion), value: number)
            if let unit {
                Text(unit)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(LiteweightTheme.secondaryText)
            }
        }
        .foregroundStyle(tint)
    }
}

@available(iOS 26.1, *)
private struct AdaptiveWorkoutTabAccessory<Expanded: View, Inline: View>: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    @ViewBuilder let expanded: () -> Expanded
    @ViewBuilder let inline: () -> Inline

    var body: some View {
        if placement == .inline {
            inline()
        } else {
            expanded()
        }
    }
}

private extension View {
    /// Everything a screen may ask its surroundings for. Sheets and covers don't take it over by themselves.
    func appEnvironment() -> some View {
        environment(\.managedObjectContext, WorkoutStore.shared.viewContext)
            .environmentObject(ExerciseStore.shared)
            .environmentObject(PinnedChartsStore.shared)
            .environmentObject(RestTimerStore.shared)
            .environmentObject(SettingsStore.shared)
    }
}

/// Draws its content again only when `id` changes. For screens that get an action from `ContentView` and follow
/// everything else themselves: a new closure alone looks like a change to SwiftUI.
private struct KeptView<ID: Equatable & Sendable, Content: View>: View, Equatable {
    nonisolated let id: ID
    @ViewBuilder let content: () -> Content

    var body: some View { content() }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

/// The tabs' own screens take nothing from `ContentView`; they follow their stores and settings. Without this, switching
/// tabs, starting a workout or opening one redrew every tab that had been visited.
extension FeedView: Equatable { nonisolated static func == (lhs: Self, rhs: Self) -> Bool { true } }
extension HistoryView: Equatable { nonisolated static func == (lhs: Self, rhs: Self) -> Bool { true } }
extension ExerciseMuscleGroupsView: Equatable { nonisolated static func == (lhs: Self, rhs: Self) -> Bool { true } }
extension SettingsView: Equatable { nonisolated static func == (lhs: Self, rhs: Self) -> Bool { true } }
