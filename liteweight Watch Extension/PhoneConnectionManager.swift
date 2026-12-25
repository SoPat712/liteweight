// The Watch's connection to the phone: it receives what the phone sends and carries out its commands.

import Combine
import Foundation
import HealthKit
import os.log
import WatchConnectivity

private let connectionLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "phone-connection")

final class PhoneConnectionManager: NSObject, ObservableObject {
    static let shared = PhoneConnectionManager()

    let session = WCSession.default
    let connectivityQueue = DispatchQueue(label: "liteweight.phone-connection", qos: .utility)
    let sender: MessageSender

    lazy var preferenceSync = makePreferenceSync()
    var eventSendInFlight = Set<UUID>()
    var eventTransferSent = Set<UUID>()
    var eventFiles: [URL: UUID] = [:]
    var eventRetries: [UUID: DispatchWorkItem] = [:]
    var eventRetryAttempts: [UUID: Int] = [:]
    var pendingOutboxFlush: DispatchWorkItem?
    var outboxFlushID: UUID?
    var outboxPersistenceInFlight = false
    var outboxFlushRequested = false
    #if DEBUG
    var bugLogSentAt: TimeInterval?
    #endif

    private override init() {
        sender = MessageSender(queue: connectivityQueue, session: session)
        super.init()
        // It starts observing when it is created, so it can't wait for its first use.
        _ = preferenceSync
    }

    var isActivated: Bool { session.activationState == .activated }

    var isReachable: Bool { session.isReachable }

    /// From any thread.
    func activateSession() {
        DispatchQueue.main.async {
            guard !self.isActivated else { return }
            self.session.delegate = self
            self.session.activate()
        }
    }

    /// Carries out what the phone asked for. On the main queue.
    func execute(_ command: PhoneCommand) {
        dispatchPrecondition(condition: .onQueue(.main))
        let training = WatchTraining.shared
        switch command {
        case let .start(workoutID, start, healthTestMode, isHealthTestWorkout):
            training.startWorkoutSession(start: start, uuid: workoutID, healthTestMode: healthTestMode,
                                         isHealthTestWorkout: isHealthTestWorkout)
        case let .finish(workoutID, start, end, title, savesToHealth, healthTestMode):
            training.endWorkoutSession(start: start, end: end, title: title, uuid: workoutID, notifyPhone: false,
                                       savesToHealth: savesToHealth, healthTestMode: healthTestMode)
        case let .discard(workoutID):
            training.discardWorkoutSession(uuid: workoutID, notifyPhone: false)
        case let .editHealthWorkout(edit):
            Task { await HealthWorkoutEditor.shared.add(edit) }
        case .forgetPrepared:
            training.discardUnusedRecording()
        }
    }

    /// The phone opened this app for a workout that it is about to start.
    func handlePrepareWorkoutSession(_ configuration: HKWorkoutConfiguration) {
        WatchTraining.shared.ensurePreparedWorkoutSession(configuration: configuration) { result in
            switch result {
            case .success:
                self.sender.send(WatchReply.prepared)
                WatchTraining.shared.discardUnusedRecordingLater()
            case .failure(let error):
                os_log("Couldn't prepare a recording for the phone: %{public}@", log: connectionLog, type: .error,
                       String(describing: error))
            }
        }
    }

    /// On the main queue.
    private func connectionChanged() {
        preferenceSync.requestSync()
        objectWillChange.send()
        flushEventOutbox()
        sendCurrentWorkoutMetrics()
        requestLibrary()
        requestCurrentSnapshotIfReady()
        Task { await HealthWorkoutEditor.shared.runPending() }
    }
}

extension PhoneConnectionManager: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error {
            os_log("Couldn't activate the connection to the phone: %{public}@", log: connectionLog, type: .error,
                   String(describing: error))
        }
        DispatchQueue.main.async {
            guard activationState == .activated else {
                self.objectWillChange.send()
                return
            }
            let context = session.receivedApplicationContext
            if !context.isEmpty {
                self.receive(message: context)
            }
            self.connectionChanged()
            self.sender.sendWaiting()
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.connectionChanged()
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message: message)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        receive(message: message)
        replyHandler([:])
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        receive(message: userInfo)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receive(message: applicationContext)
    }
}
