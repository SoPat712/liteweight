// Databases in memory and example workouts for the tests.

import CoreData
import WorkoutDataKit
@testable import liteweight

/// An empty database that is gone after the test.
func makeTestContainer() -> NSPersistentContainer {
    let container = NSPersistentContainer(name: "TrainingLog", managedObjectModel: WorkoutStore.model)
    // SQLite keeps this one in memory, so it behaves like the real database.
    container.persistentStoreDescriptions = [NSPersistentStoreDescription(url: URL(fileURLWithPath: "/dev/null"))]
    container.loadPersistentStores { _, error in
        if let error { fatalError("The test database can't be opened: \(error)") }
    }
    return container
}

/// A finished workout of 110 minutes: 9 exercises with 5 completed sets each.
@discardableResult
func addFinishedWorkout(to context: NSManagedObjectContext) -> Workout {
    let start = Date(timeIntervalSinceReferenceDate: 760_000_000)
    let workout = Workout.create(context: context)
    workout.start = start
    workout.end = start + 110 * 60
    for (position, exercise) in ExerciseStore.shared.exercises.prefix(9).enumerated() {
        let workoutExercise = addExercise(exercise, to: workout, context: context)
        for number in 0..<5 {
            let set = addSet(to: workoutExercise, context: context)
            set.isCompleted = true
            set.completedAt = start + Double(position * 5 + number + 1) * 2 * 60
        }
    }
    return workout
}

/// The workout in progress: 2 exercises are completely done, 2 partly and 2 not at all, with 4 sets each.
@discardableResult
func addCurrentWorkout(to context: NSManagedObjectContext) -> Workout {
    let start = Date(timeIntervalSinceReferenceDate: 780_000_000)
    let workout = Workout.create(context: context)
    workout.isCurrentWorkout = true
    workout.start = start
    for (position, exercise) in ExerciseStore.shared.exercises.prefix(6).enumerated() {
        let workoutExercise = addExercise(exercise, to: workout, context: context)
        let numberOfCompletedSets = [4, 4, 2, 2, 0, 0][position]
        for number in 0..<4 {
            let set = addSet(to: workoutExercise, context: context)
            set.minTargetRepetitionsValue = 6
            set.maxTargetRepetitionsValue = 10
            if number < numberOfCompletedSets {
                set.isCompleted = true
                set.completedAt = start + Double(position * 4 + number + 1) * 2 * 60
            }
        }
    }
    return workout
}

@discardableResult
func addExercise(
    _ exercise: Exercise,
    to workout: Workout,
    context: NSManagedObjectContext
) -> WorkoutExercise {
    let workoutExercise = WorkoutExercise.create(context: context)
    workoutExercise.exerciseUuid = exercise.uuid
    workoutExercise.workout = workout
    return workoutExercise
}

/// An uncompleted set of 60 kg × 8.
@discardableResult
func addSet(to exercise: WorkoutExercise, context: NSManagedObjectContext) -> WorkoutSet {
    let set = WorkoutSet.create(context: context)
    set.weightValue = 60
    set.repetitionsValue = 8
    set.workoutExercise = exercise
    return set
}
