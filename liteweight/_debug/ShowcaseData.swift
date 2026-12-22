#if DEBUG
import CoreData
import WorkoutDataKit

/// Twelve weeks of believable push, pull and legs training for screenshots. The sample data the previews
/// and tests use lifts the same weight on every exercise.
/// Launch with `-liteweightSeedSampleData -liteweightShowcase`, and `-liteweightSeedActiveWorkout` for a
/// workout in progress.
enum LiteweightShowcaseData {
    /// Weights are in pounds and rounded to a loadable weight in the unit shown.
    private struct Lift {
        let title: String
        let weight: Double
        let perWeek: Double
        let reps: [Int]
        var warmUps: [(share: Double, reps: Int)] = []
    }

    private enum Day: String {
        case push = "Push", pull = "Pull", legs = "Legs"

        var lifts: [Lift] {
            switch self {
            case .push:
                return [
                    Lift(title: "Bench Press: Barbell", weight: 150, perWeek: 3.4, reps: [8, 8, 7],
                         warmUps: [(0.45, 10), (0.7, 5)]),
                    Lift(title: "Overhead Press: Barbell", weight: 85, perWeek: 1.7, reps: [8, 7, 6]),
                    Lift(title: "Bench Press: Dumbbell (Incline)", weight: 50, perWeek: 1.2, reps: [10, 9, 8]),
                    Lift(title: "Lateral Raise: Dumbbell", weight: 15, perWeek: 0.6, reps: [15, 13, 12]),
                    Lift(title: "Triceps Pushdown: Cable (Rope)", weight: 45, perWeek: 1.2, reps: [12, 11, 10]),
                ]
            case .pull:
                return [
                    Lift(title: "Deadlift: Barbell", weight: 225, perWeek: 6.5, reps: [5, 5, 5],
                         warmUps: [(0.45, 8), (0.7, 4)]),
                    Lift(title: "Pulldown (Wide Grip)", weight: 110, perWeek: 2.2, reps: [10, 9, 8]),
                    Lift(title: "Row: Cable (Seated)", weight: 105, perWeek: 2.4, reps: [10, 10, 9]),
                    Lift(title: "Face Pulls", weight: 35, perWeek: 0.9, reps: [15, 15]),
                    Lift(title: "Biceps Curl: Dumbbell (Hammer)", weight: 25, perWeek: 0.9, reps: [12, 10, 9]),
                ]
            case .legs:
                return [
                    Lift(title: "Squat: Barbell", weight: 185, perWeek: 4.6, reps: [6, 6, 5],
                         warmUps: [(0.45, 8), (0.7, 5)]),
                    Lift(title: "Romanian Deadlift", weight: 155, perWeek: 3.6, reps: [8, 8, 8]),
                    Lift(title: "Leg Press", weight: 270, perWeek: 8, reps: [12, 10, 10]),
                    Lift(title: "Leg Curl (Seated)", weight: 80, perWeek: 1.8, reps: [12, 11, 10]),
                    Lift(title: "Calf Raise: Machine (Standing)", weight: 120, perWeek: 3.5, reps: [15, 13, 12]),
                ]
            }
        }
    }

    private static let weeks = 12

    /// Three or four days a week, with legs yesterday and push due today.
    private static func day(daysAgo: Int) -> Day? {
        switch daysAgo % 7 {
        case 1: return .legs
        case 2: return .pull
        case 4: return .push
        case 6: return (daysAgo / 7) % 2 == 0 ? .legs : .push
        default: return nil
        }
    }

    static func seed(into context: NSManagedObjectContext, unit: WeightUnit, includeActiveWorkout: Bool) {
        let catalog = StarterPlan.catalogByTitle(ExerciseStore.shared)
        let calendar = Calendar.current
        for daysAgo in (1..<weeks * 7).reversed() {
            guard let day = day(daysAgo: daysAgo),
                  let date = calendar.date(byAdding: .day, value: -daysAgo, to: Date()),
                  let start = calendar.date(bySettingHour: 17, minute: 20 + (daysAgo * 7) % 35, second: 0, of: date)
            else { continue }
            let week = weeks - 1 - daysAgo / 7
            add(day, to: context, catalog: catalog, unit: unit, week: week, start: start)
        }
        try? StarterPlan.all.first { $0.id == "pushPullLegs" }?.install(into: context, exerciseStore: .shared)
        if includeActiveWorkout {
            addActiveWorkout(to: context, catalog: catalog, unit: unit)
        }
    }

    private static func add(_ day: Day, to context: NSManagedObjectContext, catalog: [String: Exercise],
                            unit: WeightUnit, week: Int, start: Date) {
        let workout = Workout.create(context: context)
        workout.importSource = "sample"
        workout.title = day.rawValue
        workout.start = start
        var clock = start.addingTimeInterval(150)
        for lift in day.lifts {
            let sets = makeSets(for: lift, week: week, unit: unit, catalog: catalog, workout: workout)
            for (index, set) in sets.enumerated() {
                clock += set.tagValue == .warmUp ? 80 : TimeInterval(135 + (index * 23 + week * 11) % 50)
                set.isCompleted = true
                set.completedAt = clock
            }
            clock += 60
        }
        workout.end = clock.addingTimeInterval(90)
    }

    /// Bench press done, overhead press one set in.
    private static func addActiveWorkout(to context: NSManagedObjectContext, catalog: [String: Exercise], unit: WeightUnit) {
        let workout = Workout.create(context: context)
        workout.importSource = "sample"
        workout.title = Day.push.rawValue
        workout.isCurrentWorkout = true
        let start = Date().addingTimeInterval(-23 * 60)
        workout.start = start
        var clock = start.addingTimeInterval(150)
        for (liftIndex, lift) in Day.push.lifts.enumerated() {
            let sets = makeSets(for: lift, week: weeks, unit: unit, catalog: catalog, workout: workout)
            for (index, set) in sets.enumerated() {
                if liftIndex == 0 || (liftIndex == 1 && index == 0) {
                    clock += set.tagValue == .warmUp ? 80 : 170
                    set.isCompleted = true
                    set.completedAt = min(clock, Date().addingTimeInterval(-5))
                } else {
                    // Left empty, as in a real workout: the logger fills them in.
                    set.setValue(nil, forKey: #keyPath(WorkoutSet.weight))
                    set.setValue(nil, forKey: #keyPath(WorkoutSet.repetitions))
                    set.setValue(nil, forKey: #keyPath(WorkoutSet.rpe))
                }
            }
        }
    }

    private static func makeSets(for lift: Lift, week: Int, unit: WeightUnit, catalog: [String: Exercise],
                                 workout: Workout) -> [WorkoutSet] {
        guard let context = workout.managedObjectContext, let exercise = catalog[lift.title] else { return [] }
        let workoutExercise = WorkoutExercise.create(context: context)
        workoutExercise.exerciseUuid = exercise.uuid
        workoutExercise.workout = workout

        // An easier week every fourth one.
        let isLightWeek = week % 4 == 3 && week < weeks - 1
        let working = (lift.weight + lift.perWeek * Double(week)) * (isLightWeek ? 0.9 : 1)
        func makeSet(pounds: Double, reps: Int) -> WorkoutSet {
            let set = WorkoutSet.create(context: context)
            set.weightValue = loadable(pounds, unit: unit)
            set.repetitionsValue = Int16(reps)
            set.workoutExercise = workoutExercise
            return set
        }
        let warmUps = lift.warmUps.map { warmUp -> WorkoutSet in
            let set = makeSet(pounds: working * warmUp.share, reps: warmUp.reps)
            set.tagValue = .warmUp
            return set
        }
        let sets = lift.reps.enumerated().map { index, reps -> WorkoutSet in
            let set = makeSet(pounds: working, reps: reps + (week % 3 == 2 ? 1 : 0))
            set.rpeValue = isLightWeek ? 7 : min(7.5 + Double(index) * 0.5 + (week % 3 == 2 ? 0.5 : 0), 9.5)
            return set
        }
        return warmUps + sets
    }

    private static func loadable(_ pounds: Double, unit: WeightUnit) -> Double {
        let step = unit == .metric ? 2.5 : 5
        let shown = WeightUnit.convert(weight: pounds, from: .imperial, to: unit)
        return WeightUnit.convert(weight: (shown / step).rounded() * step, from: unit, to: .metric)
    }
}
#endif
