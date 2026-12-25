// Tests that photos and videos of workouts get into backups and out again.

import WorkoutDataKit
import XCTest
@testable import liteweight

final class WorkoutMediaTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var suite: String!
    private var phone: WorkoutMediaStore!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("WorkoutMediaTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suite = folder.lastPathComponent
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        phone = WorkoutMediaStore(folder: folder.appendingPathComponent("phone"), defaults: defaults)
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: On the phone

    func testAWorkoutHasOneFile() throws {
        let workout = UUID()
        try add(bytes(10), to: phone, workout, "jpg")
        try add(bytes(20), to: phone, workout, "MOV")
        XCTAssertEqual(phone.files().keys.sorted { $0.uuidString < $1.uuidString }, [workout])
        XCTAssertEqual(try data(of: workout, in: phone), bytes(20))
        XCTAssertEqual(phone.url(for: workout)?.pathExtension, "MOV")

        phone.remove(for: workout)
        phone.remove(for: UUID())
        XCTAssertNil(phone.url(for: workout))
        XCTAssertEqual(phone.removedWorkouts, [workout])
        try add(bytes(5), to: phone, workout, "jpg")
        XCTAssertEqual(phone.removedWorkouts, [])
    }

    func testAnExtensionCantLeadOutOfTheFolder() throws {
        let workout = UUID()
        let file = try add(bytes(3), to: phone, workout, "/../../evil.jpg")
        XCTAssertEqual(file.deletingLastPathComponent().standardizedFileURL, phone.folder.standardizedFileURL)
        XCTAssertEqual(file.lastPathComponent, "\(workout.uuidString).eviljpg")
    }

    // MARK: In a backup file

    func testBackupFileWithMediaIsStillJSONAndComesBackComplete() throws {
        // Lengths around a full group of three bytes, nothing at all, and more than one piece.
        let sizes = [0, 1, 2, 3, 4, 800_000, 1_600_001]
        let workouts = sizes.map { _ in UUID() }
        for (workout, size) in zip(workouts, sizes) { try add(bytes(size), to: phone, workout, size > 4 ? "mov" : "heic") }
        let archive = try archive(workouts: workouts)
        let url = folder.appendingPathComponent("all.liteweightbackup")
        try BackupFileMedia.write(archive, media: phone.files(), to: url)

        let file = try Data(contentsOf: url, options: .mappedIfSafe)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: file) as? [String: Any])
        XCTAssertEqual((object["workoutMedia"] as? [[String: Any]])?.count, sizes.count)
        // What earlier versions of the app do with it.
        XCTAssertEqual(try BackupArchive.read(file).workouts.count, sizes.count)

        let contents = BackupFileMedia.read(file)
        XCTAssertEqual(contents.archive, archive)
        XCTAssertFalse(contents.isListDamaged)
        XCTAssertEqual(contents.items.count, sizes.count)

        let other = WorkoutMediaStore(folder: folder.appendingPathComponent("other"), defaults: defaults)
        try add(bytes(7), to: other, workouts[3], "jpg")
        XCTAssertEqual(BackupFileMedia.install(contents, of: file, into: other, workouts: Set(workouts.dropFirst())), 0)
        XCTAssertNil(other.url(for: workouts[0]))
        for (workout, size) in zip(workouts, sizes).dropFirst() {
            XCTAssertEqual(try data(of: workout, in: other), bytes(size), "\(size) bytes")
            XCTAssertEqual(other.url(for: workout)?.pathExtension, size > 4 ? "mov" : "heic")
        }
    }

    func testBackupFileWithoutMediaIsThePlainArchive() throws {
        let archive = try archive(workouts: [UUID()])
        let url = folder.appendingPathComponent("plain.liteweightbackup")
        try BackupFileMedia.write(archive, media: [:], to: url)
        XCTAssertEqual(try Data(contentsOf: url), archive)
        let contents = BackupFileMedia.read(archive)
        XCTAssertEqual(contents.archive, archive)
        XCTAssertEqual(contents.items, [])
        XCTAssertFalse(contents.isListDamaged)
    }

    func testDamagedMediaLeaveTheWorkoutsReadable() throws {
        let workouts = [UUID(), UUID()]
        for workout in workouts { try add(bytes(3_000), to: phone, workout, "jpg") }
        let url = folder.appendingPathComponent("damaged.liteweightbackup")
        try BackupFileMedia.write(archive(workouts: workouts), media: phone.files(), to: url)
        let file = try Data(contentsOf: url)
        let second = BackupFileMedia.read(file).items[1]

        var wrongText = file
        wrongText[second.encoded.lowerBound + 8] = UInt8(ascii: "!")
        let contents = BackupFileMedia.read(wrongText)
        let other = WorkoutMediaStore(folder: folder.appendingPathComponent("other"), defaults: defaults)
        XCTAssertEqual(BackupFileMedia.install(contents, of: wrongText, into: other, workouts: Set(workouts)), 1)
        XCTAssertEqual(other.files().count, 1)
        XCTAssertNil(other.url(for: second.workoutID))

        var wrongHead = file
        wrongHead[second.encoded.lowerBound - 4] = UInt8(ascii: "?")
        let broken = BackupFileMedia.read(wrongHead)
        XCTAssertTrue(broken.isListDamaged)
        XCTAssertEqual(broken.items.count, 1)
        XCTAssertEqual(try BackupArchive.read(broken.archive).workouts.count, 2)
    }

    func testAFileThatDisappearedFailsTheExport() throws {
        let url = folder.appendingPathComponent("gone.liteweightbackup")
        let missing = [UUID(): folder.appendingPathComponent("missing.mov")]
        XCTAssertThrowsError(try BackupFileMedia.write(archive(workouts: []), media: missing, to: url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: In iCloud

    func testFoldersOfBackups() {
        let device = URL(fileURLWithPath: "/iCloud/Documents/Backups/iPhone 3F2A", isDirectory: true)
        let media = "/iCloud/Documents/Workout Media/iPhone 3F2A"
        XCTAssertEqual(ICloudWorkoutMedia.folder(ofDevice: "iPhone 3F2A", backups: device.deletingLastPathComponent()).path, media)
        XCTAssertEqual(ICloudWorkoutMedia.folder(forBackup: device.appendingPathComponent("2026-12-25.liteweightbackup"))?.path, media)
        XCTAssertNil(ICloudWorkoutMedia.folder(forBackup: folder.appendingPathComponent("shared.liteweightbackup")))
    }

    func testICloudKeepsEveryFileOnce() throws {
        let cloud = folder.appendingPathComponent("Workout Media/iPhone", isDirectory: true)
        try ICloudWorkoutMedia.update(cloud, from: phone)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cloud.path))

        let (one, two) = (UUID(), UUID())
        try add(bytes(100), to: phone, one, "jpg")
        try add(bytes(200), to: phone, two, "mov")
        try ICloudWorkoutMedia.update(cloud, from: phone)
        XCTAssertEqual(try names(in: cloud), ["\(one.uuidString).jpg", "\(two.uuidString).mov"].sorted())

        // Not copied again: a change made in the copy stays.
        let copy = cloud.appendingPathComponent("\(one.uuidString).jpg")
        try bytes(1).write(to: copy)
        try ICloudWorkoutMedia.update(cloud, from: phone)
        XCTAssertEqual(try Data(contentsOf: copy), bytes(1))

        // Replaced by a video, and removed.
        try add(bytes(300), to: phone, one, "mov")
        phone.remove(for: two)
        try ICloudWorkoutMedia.update(cloud, from: phone)
        XCTAssertEqual(try names(in: cloud), ["\(one.uuidString).mov"])
        XCTAssertEqual(try Data(contentsOf: cloud.appendingPathComponent("\(one.uuidString).mov")), bytes(300))
        XCTAssertEqual(phone.removedWorkouts, [])

        // Deleted by hand in iCloud Drive.
        try FileManager.default.removeItem(at: cloud)
        try ICloudWorkoutMedia.update(cloud, from: phone)
        XCTAssertEqual(try names(in: cloud), ["\(one.uuidString).mov"])
    }

    func testMissingFilesOnANewPhoneDeleteNothingInICloud() throws {
        let cloud = folder.appendingPathComponent("Workout Media/iPhone", isDirectory: true)
        let (one, two) = (UUID(), UUID())
        try add(bytes(100), to: phone, one, "jpg")
        try ICloudWorkoutMedia.update(cloud, from: phone)
        let new = WorkoutMediaStore(folder: folder.appendingPathComponent("new"), defaults: defaults)
        try add(bytes(50), to: new, two, "jpg")
        try ICloudWorkoutMedia.update(cloud, from: new)
        XCTAssertEqual(try names(in: cloud), ["\(one.uuidString).jpg", "\(two.uuidString).jpg"].sorted())
    }

    func testRestoringFromICloudFetchesWhatIsMissing() async throws {
        let cloud = folder.appendingPathComponent("Workout Media/iPhone", isDirectory: true)
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        let (here, evicted, slow, unknown, removed) = (UUID(), UUID(), UUID(), UUID(), UUID())
        for workout in [here, slow, unknown, removed] { try bytes(9).write(to: cloud.appendingPathComponent("\(workout.uuidString).jpg")) }
        try Data().write(to: cloud.appendingPathComponent(".\(evicted.uuidString).mov.icloud"))
        try add(bytes(4), to: phone, here, "jpg")
        try add(bytes(4), to: phone, removed, "jpg")
        phone.remove(for: removed)
        let workouts: Set = [here, evicted, slow, removed]
        struct Offline: Error {}

        let first = await ICloudWorkoutMedia.restore(from: cloud, to: phone, workouts: workouts) { file in
            if file.lastPathComponent.hasPrefix(slow.uuidString) { throw Offline() }
            if file.lastPathComponent.hasPrefix(evicted.uuidString) { try self.bytes(12).write(to: file) }
        }
        XCTAssertFalse(first)
        XCTAssertEqual(Set(phone.files().keys), [here, evicted])
        XCTAssertEqual(try data(of: here, in: phone), bytes(4))
        XCTAssertEqual(try data(of: evicted, in: phone), bytes(12))

        let second = await ICloudWorkoutMedia.restore(from: cloud, to: phone, workouts: workouts) { _ in }
        XCTAssertTrue(second)
        XCTAssertEqual(Set(phone.files().keys), [here, evicted, slow])
    }

    // MARK: Helpers

    @discardableResult
    private func add(_ data: Data, to store: WorkoutMediaStore, _ workout: UUID, _ fileExtension: String) throws -> URL {
        let source = folder.appendingPathComponent(UUID().uuidString)
        try data.write(to: source)
        return try store.save(fileAt: source, for: workout, fileExtension: fileExtension)
    }

    private func data(of workout: UUID, in store: WorkoutMediaStore) throws -> Data {
        try Data(contentsOf: XCTUnwrap(store.url(for: workout)))
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func bytes(_ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8 &+ count) })
    }

    private func archive(workouts: [UUID]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "version": LiteweightBackup.currentVersion, "date": "2026-12-25T10:00:00Z", "customExercises": [String](),
            "workouts": workouts.map {
                ["uuid": $0.uuidString, "start": "2026-12-24T10:00:00Z", "end": "2026-12-24T11:00:00Z", "exercises": [String]()]
            },
        ] as [String: Any], options: .sortedKeys)
    }
}
