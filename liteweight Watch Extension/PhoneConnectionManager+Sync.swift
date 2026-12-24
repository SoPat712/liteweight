// What the Watch and the phone keep in step: the current workout, edits, preferences, the library and live readings.

import Foundation
import os.log
import WatchConnectivity

extension PhoneConnectionManager {
    func makePreferenceSync() -> WatchPreferenceSyncManager {
        WatchPreferenceSyncManager(queue: connectivityQueue, transmit: { [weak self] payload in
            guard let self, self.isActivated else { return false }
            var context = self.session.applicationContext
            context.merge(payload) { _, new in new }
            do {
                if !WatchSyncContent.contextsEqual(context, self.session.applicationContext) {
                    try self.session.updateApplicationContext(context)
                }
            } catch {
                os_log("Could not sync phone preferences: %@", type: .error, error.localizedDescription)
                return false
            }
            if self.isReachable {
                self.session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
            }
            return true
        })
    }

    func syncPreferences() {
        preferenceSync.requestSync()
    }
}

// MARK: - Receiving

extension PhoneConnectionManager {
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let isLibrary = file.metadata?["liteweightWorkoutLibrary"] as? Bool == true
        let isSnapshot = file.metadata?["liteweightWorkoutSnapshot"] as? Bool == true
        let healthTestMode = file.metadata?[PayloadKey.healthTestMode] as? Bool
        guard isLibrary || isSnapshot else { return }
        do {
            // WCSession owns the temporary URL only for this callback.
            let data = try Data(contentsOf: file.fileURL)
            connectivityQueue.async {
                if isLibrary, let library = WatchWorkoutWire.decode(WatchWorkoutLibrary.self, from: data) {
                    DispatchQueue.main.async { WatchTraining.shared.applyLibrary(library) }
                } else if isSnapshot, let snapshot = WatchWorkoutWire.decode(WatchWorkoutSnapshot.self, from: data) {
                    DispatchQueue.main.async {
                        WatchTraining.shared.applyWorkoutSnapshot(snapshot, healthTestModePreference: healthTestMode)
                    }
                } else {
                    DispatchQueue.main.async {
                        WatchTraining.shared.reportPersistenceFailure(WatchWorkoutPersistenceError.encodingFailed)
                    }
                }
            }
        } catch {
            DispatchQueue.main.async { WatchTraining.shared.reportPersistenceFailure(error) }
        }
    }
}

extension PhoneConnectionManager {
    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let file = fileTransfer.file
        #if DEBUG
        if file.metadata?[BugLog.transferMarker] as? Bool == true {
            try? FileManager.default.removeItem(at: file.fileURL)
            return
        }
        #endif
        guard file.metadata?["liteweightWorkoutEvent"] as? Bool == true else { return }
        connectivityQueue.async {
            guard let eventID = self.eventFiles.removeValue(forKey: file.fileURL) else { return }
            try? FileManager.default.removeItem(at: file.fileURL)
            self.scheduleEventRetry(eventID)
        }
    }

    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard let data = userInfoTransfer.userInfo[PayloadKey.workoutEvent] as? Data else { return }
        connectivityQueue.async {
            guard let event = WatchWorkoutWire.decode(WatchWorkoutEvent.self, from: data) else { return }
            // Transport completion is not a durable phone ACK. Retry if the
            // phone could not save, or if its acknowledgement was lost.
            self.scheduleEventRetry(event.id)
        }
    }
}

extension PhoneConnectionManager {
    func receive(message: [String: Any]) {
        // An empty reply is a valid transport receipt, not a workout command.
        guard !message.isEmpty else { return }
        connectivityQueue.async {
            self.preferenceSync.applyReceived(message)
            // Apply the phone-owned setting independently of workout commands.
            // Equal contexts do not write defaults, and receipt never resends.
            if let enabled = message["logRPE"] as? Bool {
                DispatchQueue.main.async {
                    if enabled != WatchPreferences.logRPE { WatchPreferences.logRPE = enabled }
                }
            }
            if let data = message[PayloadKey.workoutSnapshot] as? Data,
               let snapshot = WatchWorkoutWire.decode(WatchWorkoutSnapshot.self, from: data) {
                DispatchQueue.main.async {
                    WatchTraining.shared.applyWorkoutSnapshot(snapshot,
                        healthTestModePreference: message[PayloadKey.healthTestMode] as? Bool)
                }
            } else if let data = message[PayloadKey.workoutEventAck] as? Data,
                      let ack = WatchWorkoutWire.decode(WatchWorkoutEventAck.self, from: data) {
                self.receiveAcknowledgement(ack)
            } else {
                DispatchQueue.main.async { self.receiveCommand(message) }
            }
        }
    }

    private func receiveAcknowledgement(_ ack: WatchWorkoutEventAck) {
        let pending = Set(WatchWorkoutStore.shared.pendingEvents().map(\.id))
        let acknowledged = ack.eventIDs.filter { pending.contains($0) }
        // Reply, message and user-info can all carry the same ACK. Only the
        // delivery that actually drains the outbox may request a fresh snapshot.
        guard !acknowledged.isEmpty else { return }
        do {
            try WatchWorkoutStore.shared.acknowledge(eventIDs: acknowledged)
        } catch {
            acknowledged.forEach {
                eventSendInFlight.remove($0)
                eventTransferSent.remove($0)
            }
            DispatchQueue.main.async { WatchTraining.shared.reportPersistenceFailure(error) }
            return
        }
        acknowledged.forEach {
            eventSendInFlight.remove($0)
            eventTransferSent.remove($0)
            eventRetries.removeValue(forKey: $0)?.cancel()
            eventRetryAttempts.removeValue(forKey: $0)
        }
        DispatchQueue.main.async { WatchTraining.shared.notifySyncStateChanged() }
        flushEventOutbox()
        requestCurrentSnapshotIfReady()
    }

    private func receiveCommand(_ message: [String: Any]) {
        let command = PhoneCommand(message: message)
        #if DEBUG
        // Starting and finishing carry the preference themselves, checked against their workout first.
        if command == nil, let enabled = message[PayloadKey.healthTestMode] as? Bool {
            WatchTraining.shared.setHealthTestMode(enabled)
        }
        #endif
        if let command {
            execute(command)
        } else if Self.preferenceKeys.isDisjoint(with: message.keys) {
            os_log("Ignoring an unknown message from the phone", type: .debug)
        }
    }

    /// Messages with only these were already dealt with when they came in.
    private static let preferenceKeys: Set<String> = [
        "logRPE", PayloadKey.healthTestMode, PayloadKey.plateInventory, PayloadKey.plateLoadouts,
        SetTrackingPreferences.payloadKey, ExerciseNotes.payloadKey
    ]
}

// MARK: - Asking the phone

extension PhoneConnectionManager {
    /// Asked every time the app wakes up. With the version it has, the iPhone reads its whole history again only
    /// for a newer one.
    func requestLibrary() {
        guard isActivated, isReachable else { return }
        WatchWorkoutStore.shared.readLibraryRevision { [session] revision in
            var message: [String: Any] = [PayloadKey.requestWorkoutLibrary: true]
            if let revision { message[PayloadKey.libraryRevision] = NSNumber(value: revision) }
            session.sendMessage(message, replyHandler: nil, errorHandler: nil)
        }
    }

    /// Asks the iPhone for a fresh library and snapshot and flushes queued edits.
    /// `completion(true)` runs on main when the iPhone acknowledges the request.
    func syncNow(completion: @escaping (Bool) -> Void) {
        guard isActivated, isReachable else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        session.sendMessage([PayloadKey.requestWorkoutLibrary: true], replyHandler: { _ in
            DispatchQueue.main.async { completion(true) }
        }, errorHandler: { _ in
            DispatchQueue.main.async { completion(false) }
        })
        requestCurrentSnapshot()
        flushEventOutbox()
    }

    private func scheduleEventRetry(_ eventID: UUID) {
        dispatchPrecondition(condition: .onQueue(connectivityQueue))
        guard WatchWorkoutStore.shared.pendingEvents().contains(where: { $0.id == eventID }) else { return }
        eventRetries.removeValue(forKey: eventID)?.cancel()
        let attempt = eventRetryAttempts[eventID, default: 0]
        eventRetryAttempts[eventID] = attempt + 1
        let delay = [15.0, 30, 60, 120, 300][min(attempt, 4)]
        let work = DispatchWorkItem { [weak self] in
            guard let self, WatchWorkoutStore.shared.pendingEvents().contains(where: { $0.id == eventID }) else { return }
            self.eventRetries.removeValue(forKey: eventID)
            self.eventTransferSent.remove(eventID)
            self.eventSendInFlight.remove(eventID)
            self.flushEventOutbox()
        }
        eventRetries[eventID] = work
        connectivityQueue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func requestCurrentSnapshotIfReady() {
        if let active = WatchWorkoutStore.shared.snapshot(),
           WatchWorkoutStore.shared.pendingEvents().contains(where: { $0.workoutID == active.workoutID }) { return }
        requestCurrentSnapshot()
    }

    func requestCurrentSnapshot() {
        guard isActivated, isReachable else { return }
        session.sendMessage([PayloadKey.requestWorkoutSnapshot: true], replyHandler: nil, errorHandler: nil)
    }
}

// MARK: - Sending

extension PhoneConnectionManager {
    /// Live readings deliberately have no transferUserInfo fallback: replaying
    /// old heart rates after reconnecting would misrepresent them as current.
    func sendWorkoutMetrics(_ metrics: WatchWorkoutMetrics) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard isActivated, isReachable,
              let data = WatchWorkoutWire.encode(metrics) else { return }
        session.sendMessage([PayloadKey.workoutMetrics: data], replyHandler: nil) { _ in }
    }

    func sendCurrentWorkoutMetrics() {
        guard isActivated, isReachable else { return }
        WorkoutRecorder.perform {
            WatchTraining.shared.recorder?.publishLiveMetrics()
        }
    }

    /// Sends every local edit through transferUserInfo for durability and also
    /// sends an immediate message when reachable. The phone acknowledges by
    /// event ID; duplicate deliveries are therefore safe for the phone adapter.
    func flushEventOutbox() {
        connectivityQueue.async {
            self.pendingOutboxFlush?.cancel()
            let id = UUID()
            self.outboxFlushID = id
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.outboxFlushID == id else { return }
                self.pendingOutboxFlush = nil
                self.outboxFlushID = nil
                self.flushEventOutboxOnConnectivityQueue()
            }
            self.pendingOutboxFlush = work
            // A Crown burst shares one disk checkpoint and one drain request.
            self.connectivityQueue.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
    }

    /// Holds a background wake-up while queued edits go out. Edits are sent one at a time, each after the phone
    /// confirmed the one before, and a confirmation wakes this app only briefly. Ending that wake-up at once left
    /// the rest of a workout on the Watch until someone opened the app. Now several go out each time, and the last
    /// one sent brings the next wake-up. Must be called on the main queue, and calls back there.
    func drainInBackground(completion: @escaping () -> Void) {
        flushEventOutbox()
        let start = Date()
        func check() {
            connectivityQueue.asyncAfter(deadline: .now() + 0.5) { [self] in
                let elapsed = Date().timeIntervalSince(start)
                let next = WatchWorkoutStore.shared.pendingEvents().min { $0.sequence < $1.sequence }
                let isHandedOver = next.map { eventTransferSent.contains($0.id) } ?? true
                let isQuiet = isActivated && !session.hasContentPending && !outboxPersistenceInFlight
                // watchOS ends apps that hold a wake-up for too long.
                guard (next == nil && isQuiet) || (isHandedOver && elapsed >= 6) || elapsed >= 9 else { return check() }
                DispatchQueue.main.async(execute: completion)
            }
        }
        check()
    }

    private func flushEventOutboxOnConnectivityQueue() {
        dispatchPrecondition(condition: .onQueue(connectivityQueue))
        guard isActivated else { return }
        guard !outboxPersistenceInFlight else { outboxFlushRequested = true; return }
        outboxPersistenceInFlight = true
        WatchWorkoutStore.shared.flushPersistence { result in
            self.connectivityQueue.async {
                self.outboxPersistenceInFlight = false
                if case .success(let events) = result { self.sendDurableEvents(events) }
                // The store reports failed persistence on the main queue and
                // retains the checkpoint for a later edit/reconnect/retry.
                if self.outboxFlushRequested {
                    self.outboxFlushRequested = false
                    self.flushEventOutbox()
                }
            }
        }
    }

    private func sendDurableEvents(_ events: [WatchWorkoutEvent]) {
        dispatchPrecondition(condition: .onQueue(connectivityQueue))
        guard isActivated else { return }
        // Drain in sequence, waiting for each durable ACK. A later structural
        // edit must never overtake creation (or undo a newer set completion).
        // Duplicate deliveries from the fallback transport remain idempotent.
        for event in events.sorted(by: { $0.sequence < $1.sequence }).prefix(1) {
            guard WatchWorkoutStore.shared.pendingEvents().contains(where: { $0.id == event.id }) else { continue }
            if eventRetries[event.id] == nil { scheduleEventRetry(event.id) }
            guard !eventSendInFlight.contains(event.id),
                  let data = WatchWorkoutWire.encode(event) else { continue }

            if data.count > 48 * 1_024 {
                if !eventTransferSent.contains(event.id) {
                    do {
                        let url = FileManager.default.temporaryDirectory
                            .appendingPathComponent("liteweight-watch-event-" + UUID().uuidString + ".json")
                        try data.write(to: url, options: .atomic)
                        eventFiles[url] = event.id
                        session.transferFile(url, metadata: ["liteweightWorkoutEvent": true])
                        eventTransferSent.insert(event.id)
                    } catch {
                        DispatchQueue.main.async { WatchTraining.shared.reportPersistenceFailure(error) }
                    }
                }
                continue
            }
            let payload: [String: Any] = [PayloadKey.workoutEvent: data]
            if !eventTransferSent.contains(event.id) {
                session.transferUserInfo(payload)
                eventTransferSent.insert(event.id)
            }
            guard isReachable else { continue }

            eventSendInFlight.insert(event.id)
            session.sendMessage(payload, replyHandler: { [weak self] reply in
                self?.receive(message: reply)
            }, errorHandler: { [weak self] _ in
                // transferUserInfo above remains queued; allow a later
                // reachability/activation transition to try the fast path.
                self?.connectivityQueue.async {
                    self?.eventSendInFlight.remove(event.id)
                    self?.eventTransferSent.remove(event.id)
                }
            })
        }
    }
}

#if DEBUG
extension PhoneConnectionManager {
    /// Hands the bug log to this Watch's own iPhone, where it can be read and shared by hand.
    /// Wrist drops come often in a workout, so it goes at most every two minutes.
    func sendBugLog() {
        connectivityQueue.async {
            let now = ProcessInfo.processInfo.systemUptime
            guard self.isActivated, self.bugLogSentAt.map({ now - $0 > 120 }) ?? true else { return }
            self.bugLogSentAt = now
            BugLog.shared.copyForTransfer { copy in
                self.connectivityQueue.async {
                    // A newer copy contains everything an unsent one does.
                    for transfer in self.session.outstandingFileTransfers
                    where transfer.file.metadata?[BugLog.transferMarker] as? Bool == true { transfer.cancel() }
                    self.session.transferFile(copy, metadata: [BugLog.transferMarker: true])
                }
            }
        }
    }
}
#endif
