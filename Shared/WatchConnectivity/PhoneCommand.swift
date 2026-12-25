// What the phone tells the Watch about recording a workout, and the Watch's answer, as message dictionaries.

import Foundation
import os.log

private let commandLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "phone-command")

/// How a workout that the Watch saved to Apple Health should look after it was edited on the iPhone.
struct HealthWorkoutEdit: Codable, Equatable {
    let workoutID: UUID
    let start: Date
    let end: Date
    let title: String?
}

enum PhoneCommand: Equatable {
    case start(workoutID: UUID, start: Date, healthTestMode: Bool, isHealthTestWorkout: Bool)
    case finish(workoutID: UUID, start: Date, end: Date, title: String?, savesToHealth: Bool, healthTestMode: Bool?)
    case discard(workoutID: UUID)
    case editHealthWorkout(HealthWorkoutEdit)
    case forgetPrepared

    /// Nil for a message without a command, and for a command that is incomplete or holds a value of the wrong type.
    init?(message: [String: Any]) {
        guard let kind = Kind.allCases.first(where: { message[$0.rawValue] != nil }),
              let content = message[kind.rawValue] else { return nil }
        do {
            self = try kind.read(content)
        } catch {
            os_log("Can't read the command %{public}@: %{public}@", log: commandLog, type: .error,
                   kind.rawValue, String(describing: error))
            return nil
        }
    }

    var message: [String: Any] {
        switch self {
        case let .start(workoutID, start, healthTestMode, isHealthTestWorkout):
            let flags: [String: Any] = [Field.healthTestMode: healthTestMode, Field.isHealthTestWorkout: isHealthTestWorkout]
            return Kind.start.message([Field.uuid: workoutID.uuidString, Field.start: start], debugOnly: flags)

        case let .finish(workoutID, start, end, title, savesToHealth, healthTestMode):
            var content: [String: Any] = [Field.uuid: workoutID.uuidString, Field.start: start, Field.end: end]
            content[Field.title] = title
            if !savesToHealth {
                content[Field.savesToHealth] = false
            }
            return Kind.finish.message(content, debugOnly: healthTestMode.map { [Field.healthTestMode: $0] } ?? [:])

        case let .discard(workoutID):
            return Kind.discard.message([Field.uuid: workoutID.uuidString])

        case let .editHealthWorkout(edit):
            var content: [String: Any] = [Field.uuid: edit.workoutID.uuidString, Field.start: edit.start, Field.end: edit.end]
            content[Field.title] = edit.title
            return Kind.editHealthWorkout.message(content)

        case .forgetPrepared:
            return [Kind.forgetPrepared.rawValue: true]
        }
    }
}

// Both apps rely on these names, and one of them can be a version older than the other.
private enum Field {
    static let uuid = "uuid"
    static let start = "start"
    static let end = "end"
    static let title = "title"
    static let savesToHealth = "savesToHealth"
    static let healthTestMode = "healthTestMode"
    static let isHealthTestWorkout = "isHealthTestWorkout"
}

private enum Kind: String, CaseIterable {
    case start = "startWorkoutSession"
    case finish = "endWorkoutSession"
    case discard = "discardWorkoutSession"
    case editHealthWorkout = "editHealthWorkout"
    case forgetPrepared = "ignoredPreparedWorkoutSession"

    func message(_ content: [String: Any], debugOnly: [String: Any] = [:]) -> [String: Any] {
        #if DEBUG
        return [rawValue: content.merging(debugOnly) { _, flag in flag }]
        #else
        return [rawValue: content]
        #endif
    }

    func read(_ content: Any) throws -> PhoneCommand {
        switch self {
        case .start:
            let fields = try Fields(content)
            return .start(workoutID: try fields.workoutID(),
                          start: try fields.required(Field.start),
                          healthTestMode: try fields.optional(Field.healthTestMode) ?? false,
                          isHealthTestWorkout: try fields.optional(Field.isHealthTestWorkout) ?? false)
        case .finish:
            let fields = try Fields(content)
            return .finish(workoutID: try fields.workoutID(),
                           start: try fields.required(Field.start),
                           end: try fields.required(Field.end),
                           title: try fields.optional(Field.title),
                           savesToHealth: try fields.optional(Field.savesToHealth) ?? true,
                           healthTestMode: try fields.optional(Field.healthTestMode))
        case .discard:
            return .discard(workoutID: try Fields(content).workoutID())
        case .editHealthWorkout:
            let fields = try Fields(content)
            return .editHealthWorkout(HealthWorkoutEdit(
                workoutID: try fields.workoutID(),
                start: try fields.required(Field.start),
                end: try fields.required(Field.end),
                title: try fields.optional(Field.title)
            ))
        case .forgetPrepared:
            guard content as? Bool == true else { throw Unreadable.wrongType("value") }
            return .forgetPrepared
        }
    }
}

private enum Unreadable: Error {
    case missing(String)
    case wrongType(String)
}

private struct Fields {
    private let values: [String: Any]

    init(_ content: Any) throws {
        guard let values = content as? [String: Any] else { throw Unreadable.wrongType("content") }
        self.values = values
    }

    func optional<Value>(_ name: String) throws -> Value? {
        guard let value = values[name] else { return nil }
        guard let typed = value as? Value else { throw Unreadable.wrongType(name) }
        return typed
    }

    func required<Value>(_ name: String) throws -> Value {
        guard let value: Value = try optional(name) else { throw Unreadable.missing(name) }
        return value
    }

    func workoutID() throws -> UUID {
        guard let id = UUID(uuidString: try required(Field.uuid)) else { throw Unreadable.wrongType(Field.uuid) }
        return id
    }
}

/// What the Watch answers after the phone opened its app.
enum WatchReply {
    private static let preparedKey = "preparedWorkoutSession"

    static let prepared: [String: Any] = [preparedKey: true]

    static func isPrepared(_ message: [String: Any]) -> Bool {
        message[preparedKey] as? Bool == true
    }
}
