// Sends small messages to the other device so that they also arrive when its app is asleep.

import Foundation
import os.log
import WatchConnectivity

private let senderLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "message-sender")

/// The part of `WCSession` that sending needs.
protocol MessageSession: AnyObject {
    var canSend: Bool { get }
    var isReachable: Bool { get }
    /// Reaches only an app that is running. `onError` may be called on any queue.
    func sendNow(_ message: [String: Any], onError: @escaping (Error) -> Void)
    /// Leaves the delivery to the system, which also manages it after this app has ended.
    func sendInBackground(_ message: [String: Any])
}

extension WCSession: MessageSession {
    var canSend: Bool { activationState == .activated }

    func sendNow(_ message: [String: Any], onError: @escaping (Error) -> Void) {
        sendMessage(message, replyHandler: nil, errorHandler: onError)
    }

    func sendInBackground(_ message: [String: Any]) {
        transferUserInfo(message)
    }
}

final class MessageSender {
    private struct Entry {
        let number: Int
        let message: [String: Any]
    }

    private static let waitingLimit = 32

    private let queue: DispatchQueue
    private let session: MessageSession
    private var lastNumber = 0
    private var waiting: [Entry] = []

    init(queue: DispatchQueue, session: MessageSession) {
        self.queue = queue
        self.session = session
    }

    /// From any thread.
    func send(_ message: [String: Any]) {
        queue.async {
            self.lastNumber += 1
            self.waiting.append(Entry(number: self.lastNumber, message: message))
            self.deliverWaiting()
        }
    }

    /// From any thread, when the session became active.
    func sendWaiting() {
        queue.async {
            self.deliverWaiting()
        }
    }

    // Everything goes through the waiting list, so that a new message can't overtake one that still waits.
    private func deliverWaiting() {
        dispatchPrecondition(condition: .onQueue(queue))
        while session.canSend, !waiting.isEmpty {
            deliver(waiting.removeFirst())
        }
        while waiting.count > Self.waitingLimit {
            let dropped = waiting.removeFirst()
            os_log("Too many messages wait for a connection, dropping the oldest: %{public}@", log: senderLog, type: .error,
                   dropped.message.keys.sorted().joined(separator: ", "))
        }
    }

    private func deliver(_ entry: Entry) {
        guard session.isReachable else {
            session.sendInBackground(entry.message)
            return
        }
        session.sendNow(entry.message) { error in
            os_log("Couldn't send a message directly: %{public}@", log: senderLog, type: .error, String(describing: error))
            self.queue.async {
                self.deliverAfterError(entry)
            }
        }
    }

    private func deliverAfterError(_ entry: Entry) {
        if session.canSend {
            session.sendInBackground(entry.message)
        } else {
            // Messages sent since then are newer, so this one goes in front of them.
            let position = waiting.firstIndex { $0.number > entry.number } ?? waiting.endIndex
            waiting.insert(entry, at: position)
            deliverWaiting()
        }
    }
}
