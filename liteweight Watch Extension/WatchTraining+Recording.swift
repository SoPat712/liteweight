// Connects the Watch's current workout with its HealthKit recording: preparing, saving and dropping it.

import Foundation
import HealthKit
import os.log

private let recordingLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "liteweight", category: "watch-recording")

extension WatchTraining {
    private static let unusedRecordingLifetime: TimeInterval = 60

    /// Makes sure there is a prepared recording, which keeps the app awake until the workout starts. On the recorder's
    /// queue; the completion runs on the main queue.
    func prepareRecording(configuration: HKWorkoutConfiguration, completion: @escaping (Result<Void, Error>) -> Void) {
        dispatchPrecondition(condition: .onQueue(WorkoutRecorder.queue))
        let result = Result { try prepareRecorder(configuration: configuration) }
        DispatchQueue.main.async {
            completion(result)
        }
    }

    private func prepareRecorder(configuration: HKWorkoutConfiguration) throws {
        if let recorder {
            guard Self.canReplace(recorder) else { return }
            self.recorder = nil
            recorder.discard()
        }
        let session = try HKWorkoutSession(healthStore: WorkoutRecorder.healthStore, configuration: configuration)
        let newRecorder = WorkoutRecorder(session: session)
        recorder = newRecorder
        newRecorder.prepare()
    }

    private static func canReplace(_ recorder: WorkoutRecorder) -> Bool {
        guard !recorder.isFinalizingWorkout else { return false }
        switch recorder.state {
        case .ended, .stopped:
            return true
        case .notStarted:
            // With an ID it is about to start and may only be waiting for the answer to the permission question.
            return recorder.uuid == nil
        default:
            return false
        }
    }

    /// Gives up on a prepared recording when no start follows within a minute of the last call.
    func discardUnusedRecordingLater() {
        WorkoutRecorder.perform {
            self.unusedRecordingCheck?.cancel()
            let check = DispatchWorkItem {
                self.unusedRecordingCheck = nil
                self.discardUnusedRecording()
            }
            self.unusedRecordingCheck = check
            WorkoutRecorder.queue.asyncAfter(deadline: .now() + Self.unusedRecordingLifetime, execute: check)
        }
    }

    /// From any thread. A recording with a workout ID counts as started and stays.
    func discardUnusedRecording() {
        WorkoutRecorder.perform {
            guard let recorder = self.recorder, recorder.uuid == nil,
                  recorder.state == .prepared || recorder.state == .notStarted else { return }
            os_log("Discarding a recording that no workout used", log: recordingLog, type: .info)
            self.recorder = nil
            recorder.discard()
        }
    }

    /// The recorder, when it records this workout. On the recorder's queue.
    func recorder(for workoutID: UUID, to action: String) -> WorkoutRecorder? {
        dispatchPrecondition(condition: .onQueue(WorkoutRecorder.queue))
        let reason: String
        if let recorder {
            #if DEBUG
            if recorder.healthTestMode, recorder.uuid == nil {
                recorder.assign(workoutID)
            }
            #endif
            let recordedID = recorder.uuid
            if recordedID == workoutID {
                return recorder
            }
            reason = recordedID.map { "the recording belongs to \($0.uuidString)" } ?? "the recording has no workout ID"
        } else {
            reason = "there is no recording"
        }
        os_log("Can't %{public}@ the recording of %{public}@: %{public}@", log: recordingLog, type: .error,
               action, workoutID.uuidString, reason)
        return nil
    }

    /// Saves the recording to Health, after the finished workout was stored. On the recorder's queue.
    func saveRecording(of workoutID: UUID, end: Date, title: String?) {
        guard let recorder = recorder(for: workoutID, to: "save") else { return }
        guard !recorder.isFinalizingWorkout else {
            // A second call would fail, and that failure would throw away the recording that is just being saved.
            os_log("The recording is already being saved", log: recordingLog, type: .info)
            return
        }
        recorder.end(at: end, title: title) { result in
            guard self.recorder === recorder else { return }
            self.recorder = nil
            switch result {
            case .success:
                self.archiveFinishedWorkout(workoutID)
                DispatchQueue.main.async {
                    PhoneConnectionManager.shared.requestCurrentSnapshotIfReady()
                }
            case .failure(let error):
                os_log("Couldn't save the recording: %{public}@", log: recordingLog, type: .error, String(describing: error))
                DispatchQueue.main.async {
                    WatchFeedback.play(.failure)
                }
                recorder.discard()
                // Without a stored failure the phone would never hear about it, so the workout has to stay.
                if self.recordHealthKitFailureOnQueue(uuid: workoutID, message: error.localizedDescription) {
                    self.archiveFinishedWorkout(workoutID)
                }
            }
        }
    }

    private func archiveFinishedWorkout(_ workoutID: UUID) {
        if !archiveSnapshot(workoutID: workoutID) {
            os_log("Couldn't move the finished workout %{public}@ to the history", log: recordingLog, type: .error,
                   workoutID.uuidString)
        }
    }

    /// Ends the recording without saving it. On the recorder's queue.
    func dropRecording(of workoutID: UUID) {
        guard let recorder = recorder(for: workoutID, to: "discard") else { return }
        self.recorder = nil
        recorder.discard()
    }
}
