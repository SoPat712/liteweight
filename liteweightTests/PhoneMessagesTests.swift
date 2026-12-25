// Tests the messages between phone and Watch: their format, how they are sent, and opening the Watch app.

import XCTest
@testable import liteweight

final class PhoneCommandTests: XCTestCase {
    private let workoutID = UUID(uuidString: "8C2B4E0A-51D7-4B7E-9A55-3D1F0C6E7A10")!
    private let start = Date(timeIntervalSinceReferenceDate: 700_000_000)
    private let end = Date(timeIntervalSinceReferenceDate: 700_003_600)

    func testStartFormat() {
        var content: [String: Any] = ["start": start, "uuid": workoutID.uuidString]
        #if DEBUG
        content["healthTestMode"] = true
        content["isHealthTestWorkout"] = false
        #endif
        let command = PhoneCommand.start(workoutID: workoutID, start: start, healthTestMode: true, isHealthTestWorkout: false)
        assertEqual(command.message, ["startWorkoutSession": content])
    }

    func testFinishFormat() {
        var content: [String: Any] = ["start": start, "end": end, "uuid": workoutID.uuidString, "title": "Leg day",
                                      "savesToHealth": false]
        #if DEBUG
        content["healthTestMode"] = false
        #endif
        let command = finish(title: "Leg day", savesToHealth: false, healthTestMode: false)
        assertEqual(command.message, ["endWorkoutSession": content])
    }

    func testFinishLeavesOutWhatIsNotNeeded() {
        let command = finish(title: nil, savesToHealth: true, healthTestMode: nil)
        assertEqual(command.message, ["endWorkoutSession": ["start": start, "end": end, "uuid": workoutID.uuidString]])
    }

    func testDiscardAndForgetFormat() {
        assertEqual(PhoneCommand.discard(workoutID: workoutID).message, ["discardWorkoutSession": ["uuid": workoutID.uuidString]])
        assertEqual(PhoneCommand.forgetPrepared.message, ["ignoredPreparedWorkoutSession": true])
    }

    func testCommandsSurviveTheWayThroughAPropertyList() throws {
        var commands: [PhoneCommand] = [
            .start(workoutID: workoutID, start: start, healthTestMode: false, isHealthTestWorkout: false),
            finish(title: nil, savesToHealth: true, healthTestMode: nil),
            finish(title: "Leg day", savesToHealth: false, healthTestMode: nil),
            .discard(workoutID: workoutID),
            .editHealthWorkout(HealthWorkoutEdit(workoutID: workoutID, start: start, end: end, title: "Leg day")),
            .editHealthWorkout(HealthWorkoutEdit(workoutID: workoutID, start: start, end: end, title: nil)),
            .forgetPrepared
        ]
        #if DEBUG
        commands += [
            .start(workoutID: workoutID, start: start, healthTestMode: true, isHealthTestWorkout: true),
            finish(title: "", savesToHealth: true, healthTestMode: true),
            finish(title: nil, savesToHealth: true, healthTestMode: false)
        ]
        #endif
        for command in commands {
            let data = try PropertyListSerialization.data(fromPropertyList: command.message, format: .binary, options: 0)
            let received = try PropertyListSerialization.propertyList(from: data, format: nil)
            XCTAssertEqual(PhoneCommand(message: try XCTUnwrap(received as? [String: Any])), command)
        }
    }

    func testMissingOptionalValues() {
        XCTAssertEqual(PhoneCommand(message: ["startWorkoutSession": ["start": start, "uuid": workoutID.uuidString]]),
                       .start(workoutID: workoutID, start: start, healthTestMode: false, isHealthTestWorkout: false))
        XCTAssertEqual(PhoneCommand(message: ["endWorkoutSession": ["start": start, "end": end, "uuid": workoutID.uuidString]]),
                       finish(title: nil, savesToHealth: true, healthTestMode: nil))
    }

    func testMissingRequiredValues() {
        let complete: [String: [String: Any]] = [
            "startWorkoutSession": ["start": start, "uuid": workoutID.uuidString],
            "endWorkoutSession": ["start": start, "end": end, "uuid": workoutID.uuidString],
            "discardWorkoutSession": ["uuid": workoutID.uuidString],
            "editHealthWorkout": ["start": start, "end": end, "uuid": workoutID.uuidString]
        ]
        for (key, content) in complete {
            XCTAssertNotNil(PhoneCommand(message: [key: content]))
            for name in content.keys {
                var incomplete = content
                incomplete[name] = nil
                XCTAssertNil(PhoneCommand(message: [key: incomplete]), "\(key) without \(name)")
            }
        }
    }

    func testValuesOfTheWrongType() {
        let complete: [String: [String: Any]] = [
            "startWorkoutSession": ["start": start, "uuid": workoutID.uuidString, "healthTestMode": true,
                                    "isHealthTestWorkout": true],
            "endWorkoutSession": ["start": start, "end": end, "uuid": workoutID.uuidString, "title": "Leg day",
                                  "savesToHealth": false, "healthTestMode": true],
            "discardWorkoutSession": ["uuid": workoutID.uuidString]
        ]
        for (key, content) in complete {
            XCTAssertNotNil(PhoneCommand(message: [key: content]))
            XCTAssertNil(PhoneCommand(message: [key: "text"]))
            XCTAssertNil(PhoneCommand(message: [key: true]))
            for name in content.keys {
                var wrong = content
                wrong[name] = ["neither text, a date nor a flag"]
                XCTAssertNil(PhoneCommand(message: [key: wrong]), "\(key) with a wrong \(name)")
            }
        }
        XCTAssertNil(PhoneCommand(message: ["discardWorkoutSession": ["uuid": "not an ID"]]))
    }

    func testForgetPreparedCountsOnlyWhenTrue() {
        XCTAssertEqual(PhoneCommand(message: ["ignoredPreparedWorkoutSession": true]), .forgetPrepared)
        XCTAssertNil(PhoneCommand(message: ["ignoredPreparedWorkoutSession": false]))
        XCTAssertNil(PhoneCommand(message: ["ignoredPreparedWorkoutSession": "true"]))
    }

    func testUnknownAndMixedMessages() {
        XCTAssertNil(PhoneCommand(message: [:]))
        XCTAssertNil(PhoneCommand(message: ["somethingNew": ["uuid": workoutID.uuidString]]))
        XCTAssertNil(PhoneCommand(message: WatchReply.prepared))

        var mixed = PhoneCommand.discard(workoutID: workoutID).message
        mixed["somethingNew"] = 7
        XCTAssertEqual(PhoneCommand(message: mixed), .discard(workoutID: workoutID))
    }

    func testWatchReply() {
        assertEqual(WatchReply.prepared, ["preparedWorkoutSession": true])
        XCTAssertTrue(WatchReply.isPrepared(WatchReply.prepared))
        XCTAssertTrue(WatchReply.isPrepared(["preparedWorkoutSession": true, "somethingNew": 7]))
        XCTAssertFalse(WatchReply.isPrepared(["preparedWorkoutSession": false]))
        XCTAssertFalse(WatchReply.isPrepared(["preparedWorkoutSession": "yes"]))
        XCTAssertFalse(WatchReply.isPrepared([:]))
    }

    private func finish(title: String?, savesToHealth: Bool, healthTestMode: Bool?) -> PhoneCommand {
        .finish(workoutID: workoutID, start: start, end: end, title: title, savesToHealth: savesToHealth,
                healthTestMode: healthTestMode)
    }

    private func assertEqual(_ message: [String: Any], _ expected: [String: Any], file: StaticString = #filePath,
                             line: UInt = #line) {
        XCTAssertEqual(message as NSDictionary, expected as NSDictionary, file: file, line: line)
    }
}

final class MessageSenderTests: XCTestCase {
    private let queue = DispatchQueue(label: "message-sender-tests")
    private let session = FakeSession()
    private lazy var sender = MessageSender(queue: queue, session: session)

    func testMessagesWaitUntilTheSessionIsActive() {
        send(1...3)
        XCTAssertEqual(session.direct, [])
        XCTAssertEqual(session.background, [])

        change { $0.canSend = true; $0.isReachable = true }
        sendWaiting()
        XCTAssertEqual(session.direct, [1, 2, 3])
        XCTAssertEqual(session.background, [])

        sendWaiting()
        XCTAssertEqual(session.direct, [1, 2, 3])
    }

    func testNewMessageDoesNotOvertakeWaitingOnes() {
        send(1...2)
        change { $0.canSend = true; $0.isReachable = true }
        send(3...3)
        XCTAssertEqual(session.direct, [1, 2, 3])
    }

    func testOldestMessagesAreDroppedBeyondTheLimit() {
        send(1...35)
        change { $0.canSend = true }
        sendWaiting()
        XCTAssertEqual(session.background, Array(4...35))
    }

    func testAllWaitingMessagesAreSentWhenOneMoreComesAfterActivation() {
        send(1...32)
        change { $0.canSend = true }
        send(33...33)
        XCTAssertEqual(session.background, Array(1...33))
    }

    func testReachableAppGetsMessagesDirectly() {
        change { $0.canSend = true; $0.isReachable = true }
        send(1...2)
        XCTAssertEqual(session.direct, [1, 2])
        XCTAssertEqual(session.background, [])
    }

    func testUnreachableAppGetsMessagesInTheBackground() {
        change { $0.canSend = true }
        send(1...2)
        XCTAssertEqual(session.direct, [])
        XCTAssertEqual(session.background, [1, 2])
    }

    func testErrorFallsBackToTheBackground() {
        change { $0.canSend = true; $0.isReachable = true }
        send(1...2)
        failDirectMessage(2)
        XCTAssertEqual(session.direct, [1, 2])
        XCTAssertEqual(session.background, [2])
    }

    func testMessagesWaitAgainWhenTheErrorComesAfterTheSessionWentInactive() {
        change { $0.canSend = true; $0.isReachable = true }
        send(1...2)
        change { $0.canSend = false; $0.isReachable = false }
        send(3...3)
        failDirectMessage(2)
        failDirectMessage(1)
        XCTAssertEqual(session.background, [])

        change { $0.canSend = true }
        sendWaiting()
        XCTAssertEqual(session.background, [1, 2, 3])
    }

    private func send(_ numbers: ClosedRange<Int>) {
        numbers.forEach { sender.send(["number": $0]) }
        queue.sync {}
    }

    private func sendWaiting() {
        sender.sendWaiting()
        queue.sync {}
    }

    private func change(_ body: (FakeSession) -> Void) {
        queue.sync { body(session) }
    }

    /// Reports the error from another queue, as the system does.
    private func failDirectMessage(_ number: Int) {
        DispatchQueue.global().sync {
            session.errorHandlers[number]?(TestError())
        }
        queue.sync {}
    }
}

private final class FakeSession: MessageSession {
    var canSend = false
    var isReachable = false
    var direct: [Int] = []
    var background: [Int] = []
    var errorHandlers: [Int: (Error) -> Void] = [:]

    func sendNow(_ message: [String: Any], onError: @escaping (Error) -> Void) {
        let number = message["number"] as? Int ?? 0
        direct.append(number)
        errorHandlers[number] = onError
    }

    func sendInBackground(_ message: [String: Any]) {
        background.append(message["number"] as? Int ?? 0)
    }
}

private struct TestError: Error {}

final class WatchAppLauncherTests: XCTestCase {
    private var isConnected = true
    private var connectCount = 0
    private var questions: [(workoutID: UUID, answer: (Bool) -> Void)] = []
    private var openings: [(Error?) -> Void] = []
    private var events: [String] = []

    private lazy var launcher = WatchAppLauncher(
        isConnected: { self.isConnected },
        connect: { self.connectCount += 1 },
        isStillWanted: { self.questions.append((workoutID: $0, answer: $1)) },
        openWatchApp: { self.openings.append($0) }
    )

    func testNormalStart() {
        launch("first")
        XCTAssertEqual(openings.count, 1)
        XCTAssertEqual(connectCount, 0)
        reportOpening(0, error: nil)
        XCTAssertEqual(events, [])

        XCTAssertTrue(launcher.watchIsReady())
        XCTAssertEqual(events, ["first ready"])
    }

    func testAnswerBeforeTheSystemReportsSuccess() {
        launch("first")
        XCTAssertTrue(launcher.watchIsReady())
        reportOpening(0, error: nil)
        XCTAssertEqual(events, ["first ready"])
    }

    func testAnswerCountsOnlyOnce() {
        launch("first")
        XCTAssertTrue(launcher.watchIsReady())
        XCTAssertFalse(launcher.watchIsReady())
        XCTAssertEqual(events, ["first ready"])
    }

    func testAnswerWithNobodyWaiting() {
        XCTAssertFalse(launcher.watchIsReady())
        XCTAssertEqual(events, [])
    }

    func testFailure() {
        launch("first")
        reportOpening(0, error: TestError())
        XCTAssertEqual(events, ["first failed"])
        XCTAssertFalse(launcher.watchIsReady())
        XCTAssertEqual(events, ["first failed"])
    }

    func testFailureAfterTheAnswerIsNotReported() {
        launch("first")
        XCTAssertTrue(launcher.watchIsReady())
        reportOpening(0, error: TestError())
        XCTAssertEqual(events, ["first ready"])
    }

    func testOldFailureKeepsTheNewerRequest() {
        launch("first")
        launch("second")
        reportOpening(0, error: TestError())
        XCTAssertEqual(events, ["first failed"])
        XCTAssertTrue(launcher.watchIsReady())
        XCTAssertEqual(events, ["first failed", "second ready"])
    }

    func testOpensAfterConnecting() {
        let workoutID = UUID()
        isConnected = false
        launch("first", workoutID: workoutID)
        XCTAssertEqual(connectCount, 1)
        XCTAssertEqual(openings.count, 0)

        connect()
        XCTAssertEqual(questions.map(\.workoutID), [workoutID])
        XCTAssertEqual(openings.count, 0)

        answerQuestion(0, isWanted: true)
        XCTAssertEqual(openings.count, 1)
        XCTAssertTrue(launcher.watchIsReady())
        XCTAssertEqual(events, ["first ready"])
    }

    func testConnectionFails() {
        isConnected = false
        launch("first")
        launcher.connectionChanged(isConnected: false, error: TestError())
        XCTAssertEqual(events, ["first failed"])

        connect()
        XCTAssertEqual(questions.count, 0)
        XCTAssertEqual(openings.count, 0)
    }

    func testConnectionFailsWithoutAnError() {
        isConnected = false
        var message: String?
        launcher.launch(.init(workoutID: UUID(), onReady: {}, onFailure: { message = $0.localizedDescription }))
        launcher.connectionChanged(isConnected: false, error: nil)
        XCTAssertEqual(message, WatchAppLauncher.LaunchError.notConnected.errorDescription)
    }

    func testNoLongerWantedAfterConnecting() {
        isConnected = false
        launch("first")
        connect()
        answerQuestion(0, isWanted: false)
        XCTAssertEqual(openings.count, 0)
        XCTAssertFalse(launcher.watchIsReady())

        connect()
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(events, [])
    }

    func testNewerRequestReplacesTheOneThatWaitsForTheConnection() {
        isConnected = false
        launch("first")
        launch("second")
        connect()
        XCTAssertEqual(questions.count, 1)
        answerQuestion(0, isWanted: true)
        XCTAssertEqual(openings.count, 1)
        XCTAssertTrue(launcher.watchIsReady())
        XCTAssertEqual(events, ["second ready"])
    }

    func testNewerRequestDuringTheQuestionWins() {
        isConnected = false
        launch("first")
        connect()
        launch("second")
        XCTAssertEqual(openings.count, 1)
        answerQuestion(0, isWanted: true)
        XCTAssertEqual(openings.count, 1)
        XCTAssertTrue(launcher.watchIsReady())
        XCTAssertEqual(events, ["second ready"])
    }

    private func launch(_ name: String, workoutID: UUID = UUID()) {
        launcher.launch(WatchAppLauncher.Request(
            workoutID: workoutID,
            onReady: { self.events.append("\(name) ready") },
            onFailure: { _ in
                XCTAssertTrue(Thread.isMainThread)
                self.events.append("\(name) failed")
            }
        ))
    }

    private func connect() {
        isConnected = true
        launcher.connectionChanged(isConnected: true, error: nil)
    }

    private func answerQuestion(_ index: Int, isWanted: Bool) {
        onAnotherQueue { self.questions[index].answer(isWanted) }
    }

    private func reportOpening(_ index: Int, error: Error?) {
        onAnotherQueue { self.openings[index](error) }
    }

    /// Calls back like HealthKit and Core Data do, and waits until what that put on the main queue has run.
    private func onAnotherQueue(_ work: @escaping () -> Void) {
        let isDone = expectation(description: "main queue")
        DispatchQueue.global().async {
            work()
            DispatchQueue.main.async { isDone.fulfill() }
        }
        wait(for: [isDone], timeout: 5)
    }
}
