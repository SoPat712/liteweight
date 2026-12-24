// Reads the database of the app versions that kept workouts in another Core Data model, directly with SQLite.

import Foundation
import SQLite3

public enum OldWorkoutDatabase {
    public struct Contents {
        /// In the order of the list.
        public var plans: [PlanRecord]
        /// Oldest first.
        public var workouts: [WorkoutRecord]
        /// What was repaired or left out, for the log. Nothing in here was typed by a person.
        public var repairs: [String]

        public init(plans: [PlanRecord] = [], workouts: [WorkoutRecord] = [], repairs: [String] = []) {
            self.plans = plans
            self.workouts = workouts
            self.repairs = repairs
        }
    }

    public enum Failure: LocalizedError {
        case unsupportedVersion
        case damaged(String)

        public var errorDescription: String? {
            switch self {
            case .unsupportedVersion:
                "The workout database is from a version of the app that can't be read any more."
            case .damaged(let detail):
                "The workout database is damaged and can't be read (\(detail))."
            }
        }
    }

    /// Reads everything, or throws. The file itself is only copied, never opened.
    public static func read(_ url: URL) throws -> Contents {
        let name = "OldWorkoutDatabase-\(UUID().uuidString)"
        return try read(url, copyingTo: FileManager.default.temporaryDirectory.appendingPathComponent(name))
    }

    /// `folder` is created, and removed at the end.
    static func read(_ url: URL, copyingTo folder: URL) throws -> Contents {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: folder) }

        // Copying a symbolic link would lead SQLite back to the original.
        let original = url.resolvingSymlinksInPath()
        let copy = folder.appendingPathComponent("workouts.sqlite")
        try fileManager.copyItem(at: original, to: copy)
        for suffix in ["-wal", "-shm", "-journal"] where fileManager.fileExists(atPath: original.path + suffix) {
            try fileManager.copyItem(atPath: original.path + suffix, toPath: copy.path + suffix)
        }

        let file = try SQLiteFile(copy)
        defer { file.close() }
        try file.check()
        var reader = OldWorkoutReader(file)
        return try reader.contents()
    }
}

// MARK: - From rows to records

private struct OldWorkoutReader {
    private let file: SQLiteFile
    private var repairs = Repairs()

    init(_ file: SQLiteFile) {
        self.file = file
    }

    mutating func contents() throws -> OldWorkoutDatabase.Contents {
        try checkVersion()
        let (plans, planUuids) = try plans()
        let workouts = try workouts(planUuids: planUuids)
        repairs.add("Values that couldn't be read left out", file.unreadableValues)
        return OldWorkoutDatabase.Contents(plans: plans, workouts: workouts, repairs: repairs.descriptions)
    }

    /// Columns came with time, so most may be missing. Without these, the data would be lost and not just incomplete.
    private func checkVersion() throws {
        let neededColumns = [
            "ZWORKOUT": ["Z_PK", "ZUUID", "ZSTART"],
            "ZWORKOUTEXERCISE": ["Z_PK", "ZEXERCISEUUID", "ZWORKOUT"],
            "ZWORKOUTSET": ["Z_PK", "ZWORKOUTEXERCISE"],
            "ZWORKOUTPLAN": ["Z_PK"],
            "ZWORKOUTROUTINE": ["Z_PK"],
            "ZWORKOUTROUTINEEXERCISE": ["Z_PK", "ZWORKOUTROUTINE"],
            "ZWORKOUTROUTINESET": ["Z_PK", "ZWORKOUTROUTINEEXERCISE"],
        ]
        for (table, columns) in neededColumns {
            guard try file.columns(of: table).isSuperset(of: columns) else {
                throw OldWorkoutDatabase.Failure.unsupportedVersion
            }
        }
    }

    // MARK: Plans

    private mutating func plans() throws -> (plans: [PlanRecord], uuids: [Int64: UUID]) {
        var folderPlaces: [Int64: Int] = [:]
        let order = try file.columns(of: "ZWORKOUTPLAN").contains("ZTITLE") ? "ZTITLE, Z_PK" : "Z_PK"
        try file.readRows(of: "ZWORKOUTPLAN", orderedBy: order) { row in
            folderPlaces[row.key] = folderPlaces.count
        }

        var plansByFolder = Children<PlanRecord>()
        var uuids: [Int64: UUID] = [:]
        var identifiers = Identifiers()
        try file.readRows(of: "ZWORKOUTROUTINE") { row in
            let plan = PlanRecord(
                uuid: identifiers.next(row.uuid("ZUUID"), &repairs),
                title: row.text("ZTITLE"),
                comment: row.text("ZCOMMENT")
            )
            uuids[row.key] = plan.uuid
            // Plans without a folder come last, like in a folder of their own.
            let folder = row.integer("ZWORKOUTPLAN").flatMap { folderPlaces[$0] } ?? folderPlaces.count
            plansByFolder.add(plan, key: row.key, order: row.integer("Z_FOK_WORKOUTPLAN"), to: Int64(folder))
        }

        var exercisesByPlan = Children<PlanExerciseRecord>()
        var exerciseKeys: Set<Int64> = []
        identifiers = Identifiers()
        try file.readRows(of: "ZWORKOUTROUTINEEXERCISE") { row in
            guard let plan = row.integer("ZWORKOUTROUTINE"), uuids[plan] != nil else {
                repairs.add("Planned exercises without a plan left out")
                return
            }
            exerciseKeys.insert(row.key)
            let exercise = PlanExerciseRecord(
                uuid: identifiers.next(row.uuid("ZUUID"), &repairs),
                exerciseUuid: row.uuid("ZEXERCISEUUID"),
                comment: row.text("ZCOMMENT"),
                restTimerDuration: RecordRules.positive(row.double("ZRESTTIMERDURATION")),
                supersetUuid: row.uuid("ZSUPERSETUUID")
            )
            exercisesByPlan.add(exercise, key: row.key, order: row.integer("Z_FOK_WORKOUTROUTINE"), to: plan)
        }

        var setsByExercise = Children<PlanSetRecord>()
        identifiers = Identifiers()
        try file.readRows(of: "ZWORKOUTROUTINESET") { row in
            guard let exercise = row.integer("ZWORKOUTROUTINEEXERCISE"), exerciseKeys.contains(exercise) else {
                repairs.add("Planned sets without an exercise left out")
                return
            }
            let set = PlanSetRecord(
                uuid: identifiers.next(row.uuid("ZUUID"), &repairs),
                minRepetitions: row.repetitions("ZMINREPETITIONS"),
                maxRepetitions: row.repetitions("ZMAXREPETITIONS"),
                weight: RecordRules.positive(row.double("ZWEIGHT")),
                tag: RecordRules.planTag(row.text("ZTAG")),
                comment: row.text("ZCOMMENT"),
                duration: RecordRules.positive(row.double("ZDURATION"))
            )
            setsByExercise.add(set, key: row.key, order: row.integer("Z_FOK_WORKOUTROUTINEEXERCISE"), to: exercise)
        }

        let plans = (0...folderPlaces.count).flatMap { folder in
            plansByFolder.ordered(of: Int64(folder)).enumerated().map { place, child in
                var plan = child.record
                plan.title = plan.title ?? "Workout \(Self.letters(place))"
                plan.exercises = exercisesByPlan.ordered(of: child.key).map { child in
                    var exercise = child.record
                    exercise.sets = setsByExercise.ordered(of: child.key).map(\.record)
                    return exercise
                }
                return plan
            }
        }
        return (plans, uuids)
    }

    /// A, B … Z, AA, AB: how the old app told plans without a title apart.
    private static func letters(_ place: Int) -> String {
        let last = String(UnicodeScalar(UInt8(ascii: "A") + UInt8(place % 26)))
        return place < 26 ? last : letters(place / 26 - 1) + last
    }

    // MARK: Workouts

    private mutating func workouts(planUuids: [Int64: UUID]) throws -> [WorkoutRecord] {
        var workouts = try workoutsWithoutExercises(planUuids: planUuids)
        finishAllButNewestCurrentWorkout(&workouts)

        var exercisesByWorkout = Children<WorkoutExerciseRecord>()
        var workoutKeys: [Int64: Int64] = [:]
        var identifiers = Identifiers()
        try file.readRows(of: "ZWORKOUTEXERCISE") { row in
            guard let workout = row.integer("ZWORKOUT"), workouts[workout] != nil else {
                repairs.add("Exercises without a workout left out")
                return
            }
            workoutKeys[row.key] = workout
            let exercise = WorkoutExerciseRecord(
                uuid: identifiers.next(row.uuid("ZUUID"), &repairs),
                exerciseUuid: row.uuid("ZEXERCISEUUID"),
                comment: row.text("ZCOMMENT"),
                restTimerDuration: RecordRules.positive(row.double("ZRESTTIMERDURATION")),
                supersetUuid: row.uuid("ZSUPERSETUUID")
            )
            exercisesByWorkout.add(exercise, key: row.key, order: row.integer("Z_FOK_WORKOUT"), to: workout)
        }

        // Without the column there is nothing to tell completed sets apart, and leaving all of them out would lose
        // the whole history.
        let knowsCompletedSets = try file.columns(of: "ZWORKOUTSET").contains("ZISCOMPLETED")
        var setsByExercise = Children<WorkoutSetRecord>()
        var lastCompletions: [Int64: Date] = [:]
        identifiers = Identifiers()
        try file.readRows(of: "ZWORKOUTSET") { row in
            guard let exercise = row.integer("ZWORKOUTEXERCISE"), let workout = workoutKeys[exercise] else {
                repairs.add("Sets without an exercise left out")
                return
            }
            let isCompleted = knowsCompletedSets ? row.bool("ZISCOMPLETED") : true
            guard isCompleted || workouts[workout]?.isCurrentWorkout == true else {
                repairs.add("Uncompleted sets of finished workouts left out")
                return
            }
            let set = WorkoutSetRecord(
                uuid: identifiers.next(row.uuid("ZUUID"), &repairs),
                repetitions: row.repetitions("ZREPETITIONS"),
                minTargetRepetitions: row.repetitions("ZMINTARGETREPETITIONS"),
                maxTargetRepetitions: row.repetitions("ZMAXTARGETREPETITIONS"),
                weight: row.double("ZWEIGHT"),
                rpe: RecordRules.rpe(row.double("ZRPE")),
                tag: RecordRules.tag(row.text("ZTAG")),
                comment: row.text("ZCOMMENT"),
                duration: RecordRules.positive(row.double("ZDURATION")),
                distance: RecordRules.positive(row.double("ZDISTANCE")),
                completedAt: row.date("ZCOMPLETEDAT"),
                isCompleted: isCompleted
            )
            if isCompleted, let completedAt = set.completedAt {
                lastCompletions[workout] = max(completedAt, lastCompletions[workout] ?? completedAt)
            }
            setsByExercise.add(set, key: row.key, order: row.integer("Z_FOK_WORKOUTEXERCISE"), to: exercise)
        }
        if !knowsCompletedSets {
            repairs.add("Databases without completion marks, all sets taken as completed")
        }

        return workouts
            .map { key, workout in
                var workout = workout
                repairEnd(of: &workout, lastCompletion: lastCompletions[key])
                workout.exercises = exercisesByWorkout.ordered(of: key).map { child in
                    var exercise = child.record
                    exercise.sets = setsByExercise.ordered(of: child.key).map(\.record)
                    return exercise
                }
                return (key: key, start: workout.start ?? .distantPast, workout: workout)
            }
            .sorted { ($0.start, $0.key) < ($1.start, $1.key) }
            .map(\.workout)
    }

    private mutating func workoutsWithoutExercises(planUuids: [Int64: UUID]) throws -> [Int64: WorkoutRecord] {
        var workouts: [Int64: WorkoutRecord] = [:]
        var identifiers = Identifiers()
        try file.readRows(of: "ZWORKOUT") { row in
            let end = row.date("ZEND")
            var start = row.date("ZSTART")
            if start == nil {
                guard end != nil else {
                    repairs.add("Workouts without a start and an end left out")
                    return
                }
                repairs.add("Workouts without a start, set to their end")
                start = end
            }
            let plan = row.integer("ZWORKOUTROUTINE")
            let planUuid = plan.flatMap { planUuids[$0] }
            if plan != nil, planUuid == nil {
                repairs.add("Links from a workout to a missing plan removed")
            }
            workouts[row.key] = WorkoutRecord(
                uuid: identifiers.next(row.uuid("ZUUID"), &repairs),
                title: row.text("ZTITLE"),
                comment: row.text("ZCOMMENT"),
                start: start,
                end: end,
                planUuid: planUuid,
                sessionEffort: RecordRules.sessionEffort(row.double("ZSESSIONEFFORT")),
                importSource: row.text("ZIMPORTSOURCE"),
                healthExportState: row.text("ZHEALTHEXPORTSTATE"),
                isCurrentWorkout: row.bool("ZISCURRENTWORKOUT")
            )
        }
        return workouts
    }

    private mutating func finishAllButNewestCurrentWorkout(_ workouts: inout [Int64: WorkoutRecord]) {
        let currentKeys = workouts
            .filter(\.value.isCurrentWorkout)
            .map { (start: $0.value.start ?? .distantPast, key: $0.key) }
            .sorted(by: >)
            .map(\.key)
        for key in currentKeys.dropFirst() {
            workouts[key]?.isCurrentWorkout = false
            repairs.add("Further current workouts finished")
        }
    }

    private mutating func repairEnd(of workout: inout WorkoutRecord, lastCompletion: Date?) {
        guard let start = workout.start else { return }
        let endsBeforeStart = workout.end.map { $0 < start } ?? false
        if workout.isCurrentWorkout {
            guard endsBeforeStart else { return }
            repairs.add("Ends before the start removed from a current workout")
            workout.end = nil
        } else if workout.end == nil || endsBeforeStart {
            repairs.add(
                endsBeforeStart
                    ? "Finished workouts that ended before their start, end set again"
                    : "Finished workouts without an end, end set"
            )
            workout.end = max(start, lastCompletion ?? start)
        }
    }
}

/// Counts repairs of the same kind.
private struct Repairs {
    private var kinds: [String] = []
    private var counts: [String: Int] = [:]

    var descriptions: [String] { kinds.map { "\($0): \(counts[$0] ?? 0)" } }

    mutating func add(_ kind: String, _ count: Int = 1) {
        guard count > 0 else { return }
        if counts[kind] == nil { kinds.append(kind) }
        counts[kind, default: 0] += count
    }
}

/// Gives each object of a table an identifier of its own.
private struct Identifiers {
    private var used: Set<UUID> = []

    mutating func next(_ stored: UUID?, _ repairs: inout Repairs) -> UUID {
        if let stored, used.insert(stored).inserted { return stored }
        repairs.add(stored == nil ? "Missing identifiers replaced" : "Identifiers used twice replaced")
        let new = UUID()
        used.insert(new)
        return new
    }
}

/// Records by the key of their parent.
private struct Children<Record> {
    typealias Child = (order: Int64, key: Int64, record: Record)

    private var children: [Int64: [Child]] = [:]

    mutating func add(_ record: Record, key: Int64, order: Int64?, to parent: Int64) {
        // Like SQLite, which puts NULL first.
        children[parent, default: []].append((order ?? .min, key, record))
    }

    func ordered(of parent: Int64) -> [Child] {
        (children[parent] ?? []).sorted { ($0.order, $0.key) < ($1.order, $1.key) }
    }
}

// MARK: - SQLite

private final class SQLiteFile {
    private var handle: OpaquePointer?
    /// Values of another type than their column should have, or outside its range.
    fileprivate(set) var unreadableValues = 0

    init(_ url: URL) throws {
        // Writable, because SQLite has to bring the -wal file of the copy into order first.
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            defer { close() }
            throw failure()
        }
    }

    deinit {
        close()
    }

    func close() {
        sqlite3_close_v2(handle)
        handle = nil
    }

    func check() throws {
        var results: [String] = []
        try run("PRAGMA quick_check(1)") { statement in
            results.append(sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? "")
        }
        guard results == ["ok"] else {
            throw OldWorkoutDatabase.Failure.damaged("quick_check failed")
        }
    }

    /// Empty when there is no such table.
    func columns(of table: String) throws -> Set<String> {
        var columns: Set<String> = []
        try run("PRAGMA table_info(\(table))") { statement in
            if let name = sqlite3_column_text(statement, 1) {
                columns.insert(String(cString: name))
            }
        }
        return columns
    }

    func readRows(of table: String, orderedBy order: String = "Z_PK", _ body: (Row) throws -> Void) throws {
        // An index that lost rows passes quick_check, and rows found through it would silently be missing.
        var columns: [String: Int32] = [:]
        try run("SELECT * FROM \(table) NOT INDEXED ORDER BY \(order)") { statement in
            if columns.isEmpty {
                for index in 0..<sqlite3_column_count(statement) {
                    columns[String(cString: sqlite3_column_name(statement, index))] = index
                }
            }
            try body(Row(statement: statement, columns: columns, file: self))
        }
    }

    private func run(_ sql: String, _ body: (OpaquePointer) throws -> Void) throws {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else {
            throw failure()
        }
        defer { sqlite3_finalize(statement) }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try body(statement)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    private func failure() -> OldWorkoutDatabase.Failure {
        .damaged("SQLite error \(sqlite3_extended_errcode(handle)), \(String(cString: sqlite3_errmsg(handle)))")
    }

    /// The current row. Columns that don't exist read as nil, like NULL.
    struct Row {
        let statement: OpaquePointer
        let columns: [String: Int32]
        let file: SQLiteFile

        var key: Int64 { integer("Z_PK") ?? 0 }

        func integer(_ column: String) -> Int64? {
            value(column) { index, type in
                type == SQLITE_INTEGER ? sqlite3_column_int64(statement, index) : nil
            }
        }

        func bool(_ column: String) -> Bool {
            integer(column).map { $0 != 0 } ?? false
        }

        func double(_ column: String) -> Double? {
            value(column) { index, type in
                guard type == SQLITE_FLOAT || type == SQLITE_INTEGER else { return nil }
                return RecordRules.finite(sqlite3_column_double(statement, index))
            }
        }

        func date(_ column: String) -> Date? {
            double(column).map(Date.init(timeIntervalSinceReferenceDate:))
        }

        func repetitions(_ column: String) -> Int16? {
            value(column) { index, type in
                guard type == SQLITE_INTEGER else { return nil }
                return RecordRules.repetitions(Int16(exactly: sqlite3_column_int64(statement, index)))
            }
        }

        func text(_ column: String) -> String? {
            value(column) { index, type in
                guard type == SQLITE_TEXT, let start = sqlite3_column_text(statement, index) else { return nil }
                let bytes = UnsafeBufferPointer(start: start, count: Int(sqlite3_column_bytes(statement, index)))
                // Core Data cuts a text at a NUL character, and then it would differ from what was read.
                return String(decoding: bytes.filter { $0 != 0 }, as: UTF8.self)
            }
        }

        func uuid(_ column: String) -> UUID? {
            value(column) { index, type in
                guard type == SQLITE_BLOB, sqlite3_column_bytes(statement, index) == 16,
                      let blob = sqlite3_column_blob(statement, index)
                else { return nil }
                return UUID(uuid: blob.loadUnaligned(as: uuid_t.self))
            }
        }

        /// Counts what is there but can't be read.
        private func value<Value>(_ column: String, _ read: (Int32, Int32) -> Value?) -> Value? {
            guard let index = columns[column] else { return nil }
            let type = sqlite3_column_type(statement, index)
            guard type != SQLITE_NULL else { return nil }
            let value = read(index, type)
            if value == nil { file.unreadableValues += 1 }
            return value
        }
    }
}
