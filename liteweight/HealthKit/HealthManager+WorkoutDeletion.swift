// Deletes a workout from Apple Health after it was deleted in the app.

import Foundation
import HealthKit
import os.log

extension HealthManager {
    /// Calls `completion` exactly once, as soon as the phone's own copies are deleted or can't be.
    func removeWorkoutFromHealth(uuid: UUID, completion: @escaping () -> Void) {
        let identifier = uuid.uuidString
        let query = HKSampleQuery(
            sampleType: .workoutType(),
            predicate: HKQuery.predicateForObjects(
                withMetadataKey: HKMetadataKeyExternalUUID, operatorType: .equalTo, value: identifier
            ),
            limit: HKObjectQueryNoLimit,
            sortDescriptors: nil
        ) { _, samples, error in
            guard let samples else {
                os_log(
                    .error, log: .health, "Looking up workout %{public}@ to delete it failed: %{public}@",
                    identifier, error.map(String.init(describing:)) ?? "no reason given"
                )
                completion()
                return
            }

            let copies = HealthWorkoutCopies(
                samples,
                appIdentifier: HKSource.default().bundleIdentifier,
                sourceIdentifier: { $0.sourceRevision.source.bundleIdentifier },
                isFromWatch: { $0.sourceRevision.isWatch }
            )
            if copies.isEmpty {
                os_log(.info, log: .health, "No copy of workout %{public}@ to delete", identifier)
            }
            copies.delete(
                using: { samples, origin, done in
                    self.healthStore.delete(samples) { success, error in
                        if !success {
                            os_log(
                                .error, log: .health, "Deleting the %{public}@ copy of workout %{public}@ failed: %{public}@",
                                origin.rawValue, identifier, error.map(String.init(describing:)) ?? "no reason given"
                            )
                        }
                        done()
                    }
                },
                completion: completion
            )
        }
        healthStore.execute(query)
    }
}

extension HKSourceRevision {
    var isWatch: Bool { productType?.hasPrefix("Watch") == true }
}

/// The copies of one workout that the app may delete, by the app that saved them. Copies from any other source are left
/// out.
struct HealthWorkoutCopies<Sample> {
    enum Origin: String {
        case phone
        case watch
    }

    let phone: [Sample]
    let watch: [Sample]

    var isEmpty: Bool { phone.isEmpty && watch.isEmpty }

    init(_ samples: [Sample], appIdentifier: String, sourceIdentifier: (Sample) -> String, isFromWatch: (Sample) -> Bool) {
        // With the dot, which every Watch app has there: without it an unrelated app with a longer name would match.
        let own = samples.filter {
            sourceIdentifier($0) == appIdentifier || sourceIdentifier($0).hasPrefix(appIdentifier + ".")
        }
        // Health usually files what the Watch app saves under the iPhone app, so the identifier alone doesn't tell.
        phone = own.filter { sourceIdentifier($0) == appIdentifier && !isFromWatch($0) }
        watch = own.filter { sourceIdentifier($0) != appIdentifier || isFromWatch($0) }
    }

    /// Health deletes all samples of a call or none, and it may refuse the Watch's. So these go in a call of their own that
    /// `completion` doesn't wait for.
    func delete(
        using deleteSamples: (_ samples: [Sample], _ origin: Origin, _ done: @escaping () -> Void) -> Void,
        completion: @escaping () -> Void
    ) {
        if phone.isEmpty {
            completion()
        } else {
            deleteSamples(phone, .phone, completion)
        }
        if !watch.isEmpty {
            deleteSamples(watch, .watch, {})
        }
    }
}
