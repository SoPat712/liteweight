// Reads a routine that someone shared from Hevy with a link.
//
// "Hevy" only names the service a link comes from. liteweight is not affiliated with or endorsed by
// Hevy Studios S.L.

import Foundation
import WorkoutDataKit

/// A link such as https://hevy.com/routine/AbC123dEf45.
struct HevyRoutineLink: Equatable {
    let routineID: String

    /// Finds the link in what was pasted, which can be a whole message around it.
    init(_ text: String) throws {
        // Something has to come before the host that can't be part of it, so "nothevy.com" doesn't count.
        let link = #/(?:^|[^a-z0-9.\-])(?:https?:\/\/)?(?:www\.|link\.)?hevy\.com\/([a-z]+)\/([a-z0-9_\-]{6,32})(?![a-z0-9_\-])/#
            .ignoresCase()
        var problem = HevyRoutineError.notALink
        for match in text.matches(of: link) {
            switch match.1.lowercased() {
            case "routine":
                routineID = String(match.2)
                return
            case "folder": problem = .folder
            case "workout": problem = .finishedWorkout
            default: continue
            }
        }
        throw problem
    }
}

enum HevyRoutineError: LocalizedError, Equatable {
    case notALink
    case folder
    case finishedWorkout
    case notFound
    case noExercises
    case offline
    case noAnswer
    case unreadable

    var errorDescription: String? {
        switch self {
        case .notALink: return "This isn't a link to a Hevy routine. It should look like hevy.com/routine/…"
        case .folder: return "This link is for a whole folder. In Hevy, share one of its routines instead."
        case .finishedWorkout: return "This link is for a finished workout. In Hevy, share a routine instead."
        case .notFound: return "Hevy doesn't know this routine. It may have been deleted, or the link isn't complete."
        case .noExercises: return "This routine has no exercises."
        case .offline: return "You're offline. Connect to the internet and try again."
        case .noAnswer: return "Hevy didn't answer. Try again in a moment."
        case .unreadable: return "liteweight can't read this routine. Hevy may have changed how it shares them."
        }
    }
}

/// What a shared routine plans.
///
/// The answer also holds the weights of the person who shared it, with their name and picture. Hevy tells
/// people that their weights aren't shared, so none of that is read.
struct HevySharedRoutine: Equatable {
    struct Exercise: Equatable {
        var title: String
        /// Nil for a kind that liteweight has no counterpart for.
        var trackingType: SetTrackingType?
        var primaryMuscles: [String] = []
        var secondaryMuscles: [String] = []
        var note: String?
        /// In seconds, nil for the default.
        var rest: TimeInterval?
        /// Exercises with the same value are one superset.
        var superset: String?
        var sets: [PlannedSet] = []
    }

    struct PlannedSet: Equatable {
        var tag: WorkoutSetTag?
        var minRepetitions: Int16?
        var maxRepetitions: Int16?
        /// In seconds.
        var duration: TimeInterval?
        /// In meters.
        var distance: Double?
    }

    var title: String
    var note: String?
    var exercises: [Exercise]
}

// MARK: - Reading the answer

extension HevySharedRoutine {
    init(answer data: Data) throws {
        guard let routine = try? JSONDecoder().decode(Answer.self, from: data).routine else {
            throw HevyRoutineError.unreadable
        }
        title = routine.title?.trimmedOrNil ?? "Hevy Routine"
        note = routine.notes?.trimmedOrNil
        exercises = routine.exercises.compactMap(Exercise.init)
        guard !exercises.isEmpty else { throw HevyRoutineError.noExercises }

        // A superset needs two exercises.
        let members = Dictionary(grouping: exercises.compactMap(\.superset), by: { $0 }).mapValues(\.count)
        for index in exercises.indices {
            if let superset = exercises[index].superset, members[superset, default: 0] < 2 {
                exercises[index].superset = nil
            }
        }
    }

    fileprivate struct Answer: Decodable {
        struct Routine: Decodable {
            let title: String?
            let notes: String?
            let exercises: [Exercise]
        }

        struct Exercise: Decodable {
            let title: String?
            let exercise_type: String?
            let muscle_group: String?
            let other_muscles: [String]?
            let notes: String?
            let rest_seconds: Double?
            let superset_id: Int?
            let sets: [PlannedSet]
        }

        struct PlannedSet: Decodable {
            struct Range: Decodable {
                let start: Double?
                let end: Double?
            }

            let index: Int?
            let indicator: String?
            let reps: Double?
            let rep_range: Range?
            let duration_seconds: Double?
            let distance_meters: Double?
        }

        let routine: Routine
    }
}

extension HevySharedRoutine.Exercise {
    fileprivate init?(_ exercise: HevySharedRoutine.Answer.Exercise) {
        guard let title = exercise.title?.trimmedOrNil else { return nil }
        self.title = title
        trackingType = exercise.exercise_type.flatMap { Self.trackingTypes[$0] }
        primaryMuscles = [exercise.muscle_group].compactMap { $0.flatMap { Self.muscles[$0] } }
        secondaryMuscles = (exercise.other_muscles ?? []).compactMap { Self.muscles[$0] }
            .filter { !primaryMuscles.contains($0) }
        note = exercise.notes?.trimmedOrNil
        rest = exercise.rest_seconds.positive
        superset = exercise.superset_id.map(String.init)
        sets = exercise.sets.enumerated()
            .sorted { ($0.element.index ?? $0.offset, $0.offset) < ($1.element.index ?? $1.offset, $1.offset) }
            .map { .init($0.element) }
    }

    private static let trackingTypes: [String: SetTrackingType] = [
        "weight_reps": .weightReps,
        "reps_only": .bodyweightReps,
        "bodyweight_reps": .weightedBodyweight,
        "bodyweight_assisted_reps": .assistedBodyweight,
        "duration": .duration,
        "weight_duration": .weightDuration,
        "distance_duration": .distanceDuration,
        "short_distance_weight": .weightDistance,
    ]

    /// Hevy's muscles by the names the exercise lists use.
    private static let muscles: [String: String] = [
        "abdominals": "abs",
        "abductors": "abductors",
        "adductors": "adductors",
        "biceps": "biceps",
        "calves": "calves",
        "cardio": "cardiovascular system",
        "chest": "pectorals",
        "forearms": "forearms",
        "glutes": "glutes",
        "hamstrings": "hamstrings",
        "lats": "lats",
        "lower_back": "spine",
        "quadriceps": "quads",
        "shoulders": "delts",
        "traps": "traps",
        "triceps": "triceps",
        "upper_back": "upper back",
    ]
}

extension HevySharedRoutine.PlannedSet {
    fileprivate init(_ set: HevySharedRoutine.Answer.PlannedSet) {
        switch set.indicator {
        case "warmup": tag = .warmUp
        case "dropset": tag = .dropSet
        // How a set went can't be planned.
        default: tag = nil
        }
        let range = [set.rep_range?.start, set.rep_range?.end].compactMap { $0.positive }
        let repetitions = range.isEmpty ? [set.reps.positive].compactMap { $0 } : range
        minRepetitions = repetitions.min().map(Int16.init(clamping:))
        maxRepetitions = repetitions.max().map(Int16.init(clamping:))
        duration = set.duration_seconds.positive
        distance = set.distance_meters.positive
    }
}

extension Optional where Wrapped == Double {
    fileprivate var positive: Double? {
        flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
}

extension Int16 {
    fileprivate init(clamping value: Double) {
        self = Int16(Swift.min(value.rounded(), Double(Int16.max)))
    }
}

extension String {
    fileprivate var trimmedOrNil: String? {
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

// MARK: - Loading

/// Asks Hevy for a shared routine, the way its own website does when someone opens the link.
struct HevyRoutineLoader {
    typealias Fetch = (URLRequest) async throws -> (Data, URLResponse)

    /// The key that Hevy's website sends. It is set when the app is built and isn't in the source code.
    let key: String
    var fetch: Fetch = { try await HevyRoutineLoader.session.data(for: $0) }

    /// Nil in a build without the key. The import isn't offered then.
    static let configured: HevyRoutineLoader? = {
        let key = Bundle.main.object(forInfoDictionaryKey: "LiteweightHevyWebKey") as? String
        return key?.trimmedOrNil.map { HevyRoutineLoader(key: $0) }
    }()

    /// Keeps nothing: no cookies and no copy of the answer.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    func routine(for link: HevyRoutineLink) async throws -> HevySharedRoutine {
        var request = URLRequest(url: Self.address.appendingPathComponent(link.routineID))
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await fetch(request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: throw HevyRoutineError.offline
            default: throw HevyRoutineError.noAnswer
            }
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return try HevySharedRoutine(answer: data)
        case 404: throw HevyRoutineError.notFound
        case 429, 500...599: throw HevyRoutineError.noAnswer
        default: throw HevyRoutineError.unreadable
        }
    }

    private static let address = URL(string: "https://api.hevyapp.com/routine_with_short_id")!
}
