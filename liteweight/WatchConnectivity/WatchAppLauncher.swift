// Opens the Watch app for a workout and tells when the Watch is ready to record it.

import Foundation
import os.log

/// Used on the main queue only.
final class WatchAppLauncher {
    struct Request {
        let workoutID: UUID
        let onReady: () -> Void
        let onFailure: ((Error) -> Void)?
    }

    enum LaunchError: LocalizedError {
        case notConnected
        case notOpened

        var errorDescription: String? {
            switch self {
            case .notConnected: return "Your Apple Watch can't be reached right now."
            case .notOpened: return "The app on your Apple Watch couldn't be opened."
            }
        }
    }

    /// One launch of a request. Two of them can be for the same workout, so they are told apart by identity.
    private final class Attempt {
        let request: Request
        var isAnswered = false

        init(_ request: Request) {
            self.request = request
        }
    }

    private let isConnected: () -> Bool
    private let connect: () -> Void
    private let isStillWanted: (UUID, @escaping (Bool) -> Void) -> Void
    private let openWatchApp: (@escaping (Error?) -> Void) -> Void

    private var waitingForConnection: Attempt?
    private var waitingForWatch: Attempt?

    /// The completion closures given to `isStillWanted` and `openWatchApp` may be called on any queue.
    init(isConnected: @escaping () -> Bool,
         connect: @escaping () -> Void,
         isStillWanted: @escaping (UUID, @escaping (Bool) -> Void) -> Void,
         openWatchApp: @escaping (@escaping (Error?) -> Void) -> Void) {
        self.isConnected = isConnected
        self.connect = connect
        self.isStillWanted = isStillWanted
        self.openWatchApp = openWatchApp
    }

    func launch(_ request: Request) {
        dispatchPrecondition(condition: .onQueue(.main))
        let attempt = Attempt(request)
        if isConnected() {
            waitingForConnection = nil
            open(attempt)
        } else {
            waitingForConnection = attempt
            connect()
        }
    }

    func connectionChanged(isConnected: Bool, error: Error?) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let attempt = waitingForConnection else { return }
        guard isConnected else {
            waitingForConnection = nil
            attempt.request.onFailure?(error ?? LaunchError.notConnected)
            return
        }
        isStillWanted(attempt.request.workoutID) { isWanted in
            DispatchQueue.main.async {
                // A newer request or a lost connection may have settled it in the meantime.
                guard self.waitingForConnection === attempt else { return }
                self.waitingForConnection = nil
                if isWanted {
                    self.open(attempt)
                } else {
                    os_log("Not opening the Watch app: the workout is no longer the current one", log: .watch, type: .info)
                }
            }
        }
    }

    /// The Watch answered that it is prepared. False when nobody was waiting for that.
    func watchIsReady() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let attempt = waitingForWatch else { return false }
        waitingForWatch = nil
        attempt.isAnswered = true
        attempt.request.onReady()
        return true
    }

    private func open(_ attempt: Attempt) {
        // Before opening, because the Watch can answer before the system reports that its app was opened.
        waitingForWatch = attempt
        openWatchApp { error in
            guard let error else { return }
            DispatchQueue.main.async {
                self.openingFailed(attempt, error: error)
            }
        }
    }

    private func openingFailed(_ attempt: Attempt, error: Error) {
        os_log("Couldn't open the Watch app: %{public}@", log: .watch, type: .error, String(describing: error))
        // An answer proves that the app is open, whatever the system says afterwards.
        guard !attempt.isAnswered else { return }
        if waitingForWatch === attempt {
            waitingForWatch = nil
        }
        attempt.request.onFailure?(error)
    }
}
