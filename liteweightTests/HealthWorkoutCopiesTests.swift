// Checks which copies of a workout in Apple Health are the app's to delete, and what deleting them waits for.

import XCTest
@testable import liteweight

final class HealthWorkoutCopiesTests: XCTestCase {
    private typealias Copies = HealthWorkoutCopies<Sample>

    private struct Sample: Equatable {
        let name: String
        let source: String
        var isFromWatch = false
    }

    /// Stands in for Health and answers when the test says so.
    private final class Deletion {
        private(set) var calls: [(samples: [Sample], origin: Copies.Origin, done: () -> Void)] = []
        private(set) var completions = 0

        init(_ copies: Copies) {
            copies.delete(
                using: { samples, origin, done in self.calls.append((samples, origin, done)) },
                completion: { self.completions += 1 }
            )
        }

        func answer(_ origin: Copies.Origin) {
            for call in calls where call.origin == origin {
                call.done()
            }
        }
    }

    private let phone = Sample(name: "phone", source: "com.example.app")
    private let secondPhone = Sample(name: "second phone", source: "com.example.app")
    private let watch = Sample(name: "watch", source: "com.example.app.watchkitapp")
    /// Health usually files the Watch app's workouts under the iPhone app.
    private let watchUnderPhone = Sample(name: "watch under phone", source: "com.example.app", isFromWatch: true)
    private let longerName = Sample(name: "longer name", source: "com.example.application")
    private let shorterName = Sample(name: "shorter name", source: "com.example")
    private let other = Sample(name: "other", source: "org.example.other")

    private func copies(_ samples: Sample...) -> Copies {
        Copies(samples, appIdentifier: "com.example.app", sourceIdentifier: \.source, isFromWatch: \.isFromWatch)
    }

    // MARK: - Which copies

    func testSortsCopiesBySource() {
        let found = copies(phone, watch, other, secondPhone)
        XCTAssertEqual(found.phone, [phone, secondPhone])
        XCTAssertEqual(found.watch, [watch])
        XCTAssertFalse(found.isEmpty)
    }

    func testTellsTheWatchApartUnderThePhonesIdentifier() {
        let found = copies(phone, watchUnderPhone, watch)
        XCTAssertEqual(found.phone, [phone])
        XCTAssertEqual(found.watch, [watchUnderPhone, watch])
    }

    func testLeavesOutSimilarIdentifiers() {
        let found = copies(longerName, shorterName)
        XCTAssertEqual(found.phone, [])
        XCTAssertEqual(found.watch, [])
        XCTAssertTrue(found.isEmpty)
    }

    // MARK: - What the completion waits for

    func testDeletesPhoneAndWatchCopiesInSeparateCalls() {
        let deletion = Deletion(copies(phone, watch, other, longerName, secondPhone))
        XCTAssertEqual(deletion.calls.map(\.samples), [[phone, secondPhone], [watch]])
        XCTAssertEqual(deletion.calls.map(\.origin), [.phone, .watch])
    }

    func testCompletesOnceWithThePhonesAnswer() {
        let deletion = Deletion(copies(phone, watch))
        XCTAssertEqual(deletion.completions, 0)
        deletion.answer(.phone)
        XCTAssertEqual(deletion.completions, 1)
        deletion.answer(.watch)
        XCTAssertEqual(deletion.completions, 1)
    }

    /// Health refuses a whole call, so the phone's copies must not share one with the Watch's.
    func testRefusedWatchCopyChangesNothing() {
        let deletion = Deletion(copies(phone, watch))
        deletion.answer(.watch)
        XCTAssertEqual(deletion.completions, 0)
        XCTAssertEqual(deletion.calls.first { $0.origin == .phone }?.samples, [phone])
        deletion.answer(.phone)
        XCTAssertEqual(deletion.completions, 1)
    }

    func testDoesNotWaitForTheWatchAlone() {
        let deletion = Deletion(copies(watch))
        XCTAssertEqual(deletion.calls.map(\.origin), [.watch])
        XCTAssertEqual(deletion.completions, 1)
        deletion.answer(.watch)
        XCTAssertEqual(deletion.completions, 1)
    }

    func testCompletesWhenThereIsNothingToDelete() {
        for found in [copies(), copies(other, longerName)] {
            let deletion = Deletion(found)
            XCTAssertTrue(deletion.calls.isEmpty)
            XCTAssertEqual(deletion.completions, 1)
        }
    }
}
