// Tells the views about changes in the training log, also those that show a relative of what changed.

import Combine
import CoreData

extension NSManagedObjectContext {
    public struct ObjectChanges {
        public let inserted: Set<NSManagedObject>
        public let updated: Set<NSManagedObject>
        public let deleted: Set<NSManagedObject>

        public init(
            inserted: Set<NSManagedObject> = [],
            updated: Set<NSManagedObject> = [],
            deleted: Set<NSManagedObject> = []
        ) {
            self.inserted = inserted
            self.updated = updated
            self.deleted = deleted
        }

        init(_ notification: Notification) {
            func objects(_ key: String) -> Set<NSManagedObject> {
                notification.userInfo?[key] as? Set<NSManagedObject> ?? []
            }
            self.init(
                inserted: objects(NSInsertedObjectsKey),
                // Changes merged from another context arrive as refreshed objects.
                updated: objects(NSUpdatedObjectsKey).union(objects(NSRefreshedObjectsKey)),
                deleted: objects(NSDeletedObjectsKey)
            )
        }
    }

    /// The changes in this context, delivered at once on the thread they happen on.
    public var changesPublisher: AnyPublisher<ObjectChanges, Never> {
        NotificationCenter.default
            .publisher(for: .NSManagedObjectContextObjectsDidChange, object: self)
            .map { ObjectChanges($0) }
            .eraseToAnyPublisher()
    }
}

extension WorkoutStore {
    /// Sends `objectWillChange` for the changed objects and their relatives, at most once each.
    ///
    /// Views observe single objects but show their relatives too. This runs while someone types, so it only looks at
    /// what is loaded already: nobody shows the rest.
    public static func announce(_ changes: NSManagedObjectContext.ObjectChanges) {
        var announced: Set<NSManagedObject> = []
        func announce(_ object: NSManagedObject) {
            guard !object.isFault, announced.insert(object).inserted else { return }
            object.objectWillChange.send()
        }

        for objects in [changes.inserted, changes.updated, changes.deleted] {
            for object in objects where !object.isFault {
                announce(object)
                relatives(of: object).forEach(announce)
            }
        }
    }

    private static func relatives(of object: NSManagedObject) -> [NSManagedObject] {
        func loaded(_ relationship: String, of object: NSManagedObject) -> [NSManagedObject] {
            guard !object.isFault, !object.hasFault(forRelationshipNamed: relationship) else { return [] }
            return switch object.value(forKey: relationship) {
            case let objects as NSOrderedSet: objects.array as? [NSManagedObject] ?? []
            case let relative as NSManagedObject: [relative]
            default: []
            }
        }
        func loaded(_ path: [String]) -> [NSManagedObject] {
            var relatives: [NSManagedObject] = []
            var level = [object]
            for relationship in path {
                level = level.flatMap { loaded(relationship, of: $0) }
                relatives += level
            }
            return relatives
        }

        return switch object {
        case is Workout:
            loaded([#keyPath(Workout.workoutExercises), #keyPath(WorkoutExercise.workoutSets)])
        case is WorkoutExercise:
            loaded([#keyPath(WorkoutExercise.workout)]) + loaded([#keyPath(WorkoutExercise.workoutSets)])
        case is WorkoutSet:
            loaded([#keyPath(WorkoutSet.workoutExercise), #keyPath(WorkoutExercise.workout)])
        case is TrainingPlan:
            loaded([#keyPath(TrainingPlan.planExercises), #keyPath(PlanExercise.planSets)])
        case is PlanExercise:
            loaded([#keyPath(PlanExercise.plan)]) + loaded([#keyPath(PlanExercise.planSets)])
        case is PlanSet:
            loaded([#keyPath(PlanSet.planExercise), #keyPath(PlanExercise.plan)])
        default:
            []
        }
    }
}
