// Siri and Shortcuts actions that tell an exercise's last personal record and highest one-rep max.

import AppIntents
import CoreData
import os.log
import SwiftUI
import WorkoutDataKit

// MARK: - Actions

struct ViewPersonalRecordAction: CustomIntentMigratedAppIntent {
    static let intentClassName = "ViewPersonalRecordsIntent"
    static let title: LocalizedStringResource = "View PR"
    static let description: IntentDescription? = "Tells you your last personal record for an exercise."

    static var parameterSummary: some ParameterSummary {
        Summary("View PR for \(\.$exercise)")
    }

    @Parameter(title: "Exercise", requestValueDialog: "Which exercise?")
    var exercise: ExerciseEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let name = try RecordLookup.currentTitle(of: exercise)

        guard
            let record = try RecordLookup.lastPersonalRecord(of: exercise.id),
            let date = record.workoutExercise?.workout?.start
        else {
            return .result(dialog: IntentDialog(RecordWording.noPersonalRecord(exercise: name)), view: EmptyView())
        }

        let weightUnit = SettingsStore.shared.weightUnit
        let set = record.displayTitle(unit: weightUnit.unit, formatter: weightUnit.formatter)
        return .result(
            dialog: IntentDialog(
                full: RecordWording.personalRecord(exercise: name, set: RecordWording.spoken(set)),
                supporting: RecordWording.personalRecord(exercise: name, set: set)
            ),
            view: PersonalRecordCard(exercise: name, set: set, date: date)
        )
    }
}

struct ViewOneRepMaxAction: CustomIntentMigratedAppIntent {
    static let intentClassName = "ViewOneRepMaxIntent"
    static let title: LocalizedStringResource = "View 1RM"
    static let description: IntentDescription? = "Tells you your highest estimated one-rep max for an exercise."

    static var parameterSummary: some ParameterSummary {
        Summary("View 1RM for \(\.$exercise)")
    }

    @Parameter(title: "Exercise", requestValueDialog: "Which exercise?")
    var exercise: ExerciseEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let name = try RecordLookup.currentTitle(of: exercise)
        let estimates = try RecordLookup.oneRepMaxEstimates(of: exercise.id)

        guard let best = RecordLookup.highest(of: estimates) else {
            return .result(dialog: IntentDialog(RecordWording.noOneRepMax(exercise: name)), view: EmptyView())
        }

        let weightUnit = SettingsStore.shared.weightUnit
        let estimate = RecordWording.weight(kilograms: best.kilograms, in: weightUnit)
        let set = best.set.displayTitle(unit: weightUnit.unit, formatter: weightUnit.formatter)

        return .result(
            dialog: IntentDialog(
                full: RecordWording.oneRepMax(
                    exercise: name,
                    estimate: RecordWording.spoken(estimate),
                    set: RecordWording.spoken(set)
                ),
                supporting: RecordWording.oneRepMax(exercise: name, estimate: estimate, set: set)
            ),
            view: OneRepMaxCard(
                exercise: name,
                estimate: estimate,
                history: OneRepMaxHistory(
                    record: .init(date: best.date, estimate: best.kilograms),
                    workouts: RecordLookup.bestOfEachWorkout(in: estimates)
                )
            )
        )
    }
}

// MARK: - Wording

/// The sentences of both actions, built from plain values.
enum RecordWording {
    static func personalRecord(exercise: String, set: String) -> LocalizedStringResource {
        "Your last PR for \(exercise) was \(set)."
    }

    static func noPersonalRecord(exercise: String) -> LocalizedStringResource {
        "You don't have a PR for \(exercise)."
    }

    static func oneRepMax(exercise: String, estimate: String, set: String) -> LocalizedStringResource {
        "Your highest 1RM for \(exercise) was \(estimate) (\(set))."
    }

    static func noOneRepMax(exercise: String) -> LocalizedStringResource {
        "You don't have a 1RM for \(exercise)."
    }

    static func weight(kilograms: Double, in weightUnit: WeightUnit, locale: Locale = .current) -> String {
        let weight = Measurement(
            value: WeightUnit.convert(weight: kilograms, from: .metric, to: weightUnit),
            unit: weightUnit.unit
        )
        return weight.formatted(
            .measurement(
                width: .abbreviated,
                usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(0...1))
            )
            .locale(locale)
        )
    }

    /// Writes out the units and signs of a set such as "100 kg × 5", which would otherwise be read as letters.
    static func spoken(_ text: String) -> String {
        let replacements = [
            (pattern: #"(?<=\d)\s*kg\b"#, words: " kilograms"),
            (pattern: #"(?<=\d)\s*lbs?\b"#, words: " pounds"),
            (pattern: #"\s*×\s*"#, words: " times "),
        ]
        return replacements.reduce(text) { text, replacement in
            text.replacingOccurrences(of: replacement.pattern, with: replacement.words, options: .regularExpression)
        }
    }
}

// MARK: - Lookup

@MainActor
private enum RecordLookup {
    struct Estimate {
        let set: WorkoutSet
        let date: Date
        let kilograms: Double
    }

    /// The title from the catalog rather than from the entity, which a shortcut may have saved long ago.
    static func currentTitle(of exercise: ExerciseEntity) throws -> String {
        guard let exercise = ExerciseStore.shared.find(with: exercise.id) else {
            throw SiriActionError.exerciseNotFound
        }
        return exercise.title
    }

    static func lastPersonalRecord(of exercise: UUID) throws -> WorkoutSet? {
        // Every `isPersonalRecord` is a query of its own, so the search has to stop at the first hit.
        try workoutExercises(of: exercise)
            .lazy
            .flatMap { $0.completedSets.reversed() }
            .first { $0.isPersonalRecord == true }
    }

    /// Newest first.
    static func oneRepMaxEstimates(of exercise: UUID) throws -> [Estimate] {
        try workoutExercises(of: exercise)
            .flatMap { $0.completedSets.reversed() }
            .compactMap { set in
                guard
                    set.trackingType.volumeRule == .externalLoadTimesReps,
                    set.weightValue > 0,
                    let kilograms = set.estimatedOneRepMax(), kilograms > 0,
                    let date = set.workoutExercise?.workout?.start
                else { return nil }
                return Estimate(set: set, date: date, kilograms: kilograms)
            }
    }

    static func highest(of estimates: [Estimate]) -> Estimate? {
        guard var best = estimates.first else { return nil }
        // The estimates are sorted newest first, so an older one has to be higher; a tie isn't enough.
        for estimate in estimates where estimate.kilograms > best.kilograms {
            best = estimate
        }
        return best
    }

    static func bestOfEachWorkout(in estimates: [Estimate]) -> [OneRepMaxHistory.Point] {
        Dictionary(estimates.map { ($0.date, $0.kilograms) }, uniquingKeysWith: max)
            .map { OneRepMaxHistory.Point(date: $0.key, estimate: $0.value) }
    }

    /// The exercise's entries in all workouts, the running one included, newest first.
    private static func workoutExercises(of exercise: UUID) throws -> [WorkoutExercise] {
        let context = try WorkoutDataStorage.shared.contextForSiri()

        let exerciseKey = #keyPath(WorkoutSet.workoutExercise.exerciseUuid)
        let startKey = #keyPath(WorkoutSet.workoutExercise.workout.start)
        let request: NSFetchRequest<WorkoutSet> = WorkoutSet.fetchRequest()
        request.predicate = NSPredicate(format: "%K == %@ AND %K != nil", exerciseKey, exercise as CVarArg, startKey)
        request.sortDescriptors = [NSSortDescriptor(key: startKey, ascending: false)]
        request.relationshipKeyPathsForPrefetching = [
            #keyPath(WorkoutSet.workoutExercise.workout),
            #keyPath(WorkoutSet.workoutExercise.workoutSets),
        ]

        // The database can't sort by a set's place in its workout. The entries know that order, so continue with those.
        var seen = Set<WorkoutExercise>()
        return try context.fetchForSiri(request)
            .compactMap(\.workoutExercise)
            .filter { seen.insert($0).inserted }
    }
}

private extension WorkoutExercise {
    var completedSets: [WorkoutSet] {
        (workoutSets?.array as? [WorkoutSet] ?? []).filter(\.isCompleted)
    }
}

// MARK: - Errors and database access for all Siri actions

enum SiriActionError: Error, CustomLocalizedStringResourceConvertible {
    case databaseUnavailable
    case exerciseNotFound
    case startFailed
    case finishFailed
    case cancelFailed

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .databaseUnavailable: "liteweight couldn't open your workouts. Open the app to see why."
        case .exerciseNotFound: "This exercise is no longer in liteweight."
        case .startFailed: "liteweight couldn't start a workout."
        case .finishFailed: "liteweight couldn't finish your workout."
        case .cancelFailed: "liteweight couldn't cancel your workout."
        }
    }
}

extension WorkoutDataStorage {
    /// The main context, or an error when the database couldn't be opened and nothing may touch it.
    @MainActor
    func contextForSiri() throws -> NSManagedObjectContext {
        guard isLoaded else {
            os_log("Siri action ran without a database", log: .siri, type: .error)
            throw SiriActionError.databaseUnavailable
        }
        return persistentContainer.viewContext
    }
}

extension NSManagedObjectContext {
    /// Fetches, and turns a failure into an error that Siri can say.
    @MainActor
    func fetchForSiri<Object: NSManagedObject>(_ request: NSFetchRequest<Object>) throws -> [Object] {
        do {
            return try fetch(request)
        } catch {
            let details = NSManagedObjectContext.descriptionWithDetailedErrors(error: error as NSError)
            os_log("Siri action could not read workouts: %@", log: .workoutData, type: .error, details)
            throw SiriActionError.databaseUnavailable
        }
    }
}
