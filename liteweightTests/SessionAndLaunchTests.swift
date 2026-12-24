// Tests of the parts of starting the app and finishing a workout that work without a database.

import HealthKit
import UniformTypeIdentifiers
import WorkoutDataKit
import XCTest
@testable import liteweight

final class IncomingFilesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testFilesAreSortedByNameWithoutRegardToCase() {
        let files = ["/z/beta.csv", "/a/Gamma.csv", "/m/Alpha.csv"].map(file(atPath:))
        let names = IncomingFiles.sortedByName(files).map(\.url.lastPathComponent)
        XCTAssertEqual(names, ["Alpha.csv", "beta.csv", "Gamma.csv"])
    }

    func testCSVIsRecognizedByExtensionOrContentType() {
        let csv = URL(fileURLWithPath: "/workouts.csv")
        let shoutedCSV = URL(fileURLWithPath: "/WORKOUTS.CSV")
        let noExtension = URL(fileURLWithPath: "/workouts")
        XCTAssertTrue(IncomingFiles.isWorkoutExport(csv, contentType: nil))
        XCTAssertTrue(IncomingFiles.isWorkoutExport(shoutedCSV, contentType: nil))
        XCTAssertTrue(IncomingFiles.isWorkoutExport(noExtension, contentType: .commaSeparatedText))
    }

    func testOtherFilesAreBackups() {
        let backup = URL(fileURLWithPath: "/backup.json")
        XCTAssertFalse(IncomingFiles.isWorkoutExport(backup, contentType: .json))
        XCTAssertFalse(IncomingFiles.isWorkoutExport(backup, contentType: nil))
    }

    func testContentsAreReadInTheOrderOfTheNames() async throws {
        let files = [
            try makeFile("c.CSV", "third"),
            try makeFile("b.json", "second backup"),
            try makeFile("A.json", "first backup"),
            try makeFile("B.csv", "second"),
            try makeFile("a.csv", "first"),
        ]
        let contents = try await IncomingFiles.read(files) { _ in }
        XCTAssertEqual(contents.workoutExports, ["first", "second", "third"].map { Data($0.utf8) })
        XCTAssertEqual(contents.backup, Data("first backup".utf8))
    }

    func testNoFilesHaveNoContents() async throws {
        let contents = try await IncomingFiles.read([]) { _ in }
        XCTAssertEqual(contents, IncomingFiles.Contents())
    }

    func testOneMissingFileFailsAll() async throws {
        let files = [
            try makeFile("a.csv", "first"),
            file(atPath: folder.appendingPathComponent("b.csv").path),
            try makeFile("c.json", "backup"),
        ]
        do {
            _ = try await IncomingFiles.read(files) { _ in }
            XCTFail("Reading should have failed")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadNoSuchFile)
        }
    }

    func testAFailedDownloadFailsAll() async throws {
        let files = [try makeFile("a.csv", "first"), try makeFile("b.csv", "second")]
        do {
            _ = try await IncomingFiles.read(files) { url in
                if url.lastPathComponent == "b.csv" { throw URLError(.notConnectedToInternet) }
            }
            XCTFail("Reading should have failed")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
    }

    func testRefusedAccessNamesTheFile() {
        XCTAssertEqual(
            IncomingFiles.AccessRefusedError(fileName: "workouts.csv").localizedDescription,
            "liteweight could not access workouts.csv. Try sharing the file again from Files."
        )
    }

    private func makeFile(_ name: String, _ text: String) throws -> IncomingFiles.File {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return IncomingFiles.File(url: url, opensInPlace: false)
    }

    private func file(atPath path: String) -> IncomingFiles.File {
        IncomingFiles.File(url: URL(fileURLWithPath: path), opensInPlace: false)
    }
}

final class RestTimerTextTests: XCTestCase {
    func testMinutesAndSecondsHaveTwoDigits() {
        XCTAssertEqual(restTimerText(0), "00:00")
        XCTAssertEqual(restTimerText(45), "00:45")
        XCTAssertEqual(restTimerText(90), "01:30")
    }

    func testMinutesAreNotWrappedIntoHours() {
        XCTAssertEqual(restTimerText(4500), "75:00")
    }

    func testFractionsAreCutOff() {
        XCTAssertEqual(restTimerText(0.9), "00:00")
        XCTAssertEqual(restTimerText(59.999), "00:59")
    }

    func testNegativeAndNotFiniteTimesAreZero() {
        for seconds in [-0.5, -90, -.infinity, .infinity, .nan] as [TimeInterval] {
            XCTAssertEqual(restTimerText(seconds), "00:00", "\(seconds)")
        }
    }

    func testOvertimeHasAPlus() {
        XCTAssertEqual(restTimerOvertimeText(0), "+00:00")
        XCTAssertEqual(restTimerOvertimeText(75.5), "+01:15")
    }
}

final class HealthStateWhenFinishingTests: XCTestCase {
    func testATestStaysATest() {
        for isEligible in [true, false] {
            for isOnWatch in [true, false] {
                for syncToHealth in [true, false] {
                    XCTAssertEqual(
                        state(isTest: true, isEligible: isEligible, isOnWatch: isOnWatch, syncToHealth: syncToHealth),
                        "test"
                    )
                }
            }
        }
    }

    func testAnIneligibleWorkoutHasNoState() {
        XCTAssertNil(state(isEligible: false, isOnWatch: false, syncToHealth: true))
        XCTAssertNil(state(isEligible: false, isOnWatch: true, syncToHealth: true))
        XCTAssertNil(state(isEligible: false, isOnWatch: true, syncToHealth: false))
    }

    func testTheWatchOwnsItsWorkout() {
        XCTAssertEqual(state(isEligible: true, isOnWatch: true, syncToHealth: true), "watch")
        XCTAssertEqual(state(isEligible: true, isOnWatch: true, syncToHealth: false), "watch-off")
    }

    func testThePhoneExportsWhenAskedTo() {
        XCTAssertEqual(state(isEligible: true, isOnWatch: false, syncToHealth: true), "pending")
        XCTAssertNil(state(isEligible: true, isOnWatch: false, syncToHealth: false))
    }

    private func state(isTest: Bool = false, isEligible: Bool, isOnWatch: Bool, syncToHealth: Bool) -> String? {
        Workout.healthStateWhenFinishing(
            isTest: isTest, isEligible: isEligible, isOnWatch: isOnWatch, syncToHealth: syncToHealth
        )
    }
}
