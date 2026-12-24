// Asks for access to Apple Health and sends the workouts that waited for it.

import Foundation
import HealthKit
import os.log

extension HealthManager {
    enum AuthorizationError: LocalizedError {
        case unavailable
        case denied

        var errorDescription: String? {
            switch self {
            case .unavailable:
                "Apple Health is not available on this device."
            case .denied:
                "liteweight could not access Apple Health. You can review access in the Health app or iPhone Settings."
            }
        }
    }

    /// Calls `completion` once, on a background thread. Success means that the question was answered, not that the answer
    /// was yes.
    func requestPermissions(
        toShare: Set<HKSampleType>?,
        read: Set<HKObjectType>?,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-liteweightSkipHealthAuthorization") {
            answer(.failure(AuthorizationError.denied), to: completion)
            return
        }
        #endif

        guard HKHealthStore.isHealthDataAvailable() else {
            os_log(.error, log: .health, "Apple Health is not available on this device")
            answer(.failure(AuthorizationError.unavailable), to: completion)
            return
        }

        let shareTypes = toShare ?? []
        let readTypes = read ?? []
        // Health treats a request without any type as a mistake. Here it only means that there is nothing to ask.
        guard !shareTypes.isEmpty || !readTypes.isEmpty else {
            answer(.success(()), to: completion)
            return
        }

        healthStore.requestAuthorization(toShare: shareTypes, read: readTypes) { success, error in
            guard success else {
                let error = error ?? AuthorizationError.denied
                os_log(
                    .error, log: .health, "Requesting access failed: %{public}@ (write: %{public}@; read: %{public}@)",
                    String(describing: error), Self.names(of: shareTypes), Self.names(of: readTypes)
                )
                completion(.failure(error))
                return
            }

            completion(.success(()))

            let workoutType = HKObjectType.workoutType()
            if shareTypes.contains(workoutType),
               self.healthStore.authorizationStatus(for: workoutType) == .sharingAuthorized {
                DispatchQueue.main.async {
                    self.retryPendingWorkouts()
                }
            }
        }
    }

    /// Health answers in the background, so an answer that doesn't need Health comes from there too.
    private func answer(_ result: Result<Void, Error>, to completion: @escaping (Result<Void, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            completion(result)
        }
    }

    private static func names(of types: some Collection<HKObjectType>) -> String {
        types.map(\.identifier).sorted().joined(separator: ", ")
    }
}
