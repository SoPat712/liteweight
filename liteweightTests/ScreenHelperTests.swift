// Tests for the small helpers behind the screens: exercise drafts, times, version, rest defaults, JSON and diagrams.

import UIKit
import WorkoutDataKit
import XCTest
@testable import liteweight

private func makeExercise(
    uuid: UUID = UUID(),
    title: String = "Bench Press",
    description: String? = nil,
    primaryMuscle: [String] = [],
    secondaryMuscle: [String] = [],
    equipment: [String] = [],
    steps: [String] = [],
    tips: [String] = []
) -> Exercise {
    Exercise(
        uuid: uuid,
        everkineticId: 0,
        title: title,
        alias: [],
        description: description,
        primaryMuscle: primaryMuscle,
        secondaryMuscle: secondaryMuscle,
        equipment: equipment,
        steps: steps,
        tips: tips,
        references: [],
        pdfPaths: []
    )
}

final class CustomExerciseDraftTests: XCTestCase {
    private typealias Muscle = CustomExerciseDraft.Muscle

    private let takenMessage = "An exercise with this name already exists."

    /// A muscle name from the exercise data whose plain name is `plainName`.
    private func dataName(_ plainName: String, from candidates: [String]) throws -> String {
        try XCTUnwrap(
            candidates.first { Exercise.commonMuscleName(for: $0) == plainName },
            "None of \(candidates) is called \(plainName)"
        )
    }

    private func chest() throws -> String {
        try dataName("chest", from: ["pectoralis major", "chest", "pectorals"])
    }

    private func triceps() throws -> String {
        try dataName("triceps", from: ["triceps brachii", "triceps"])
    }

    // MARK: Starting

    func testNewDraftIsEmpty() {
        let draft = CustomExerciseDraft()
        XCTAssertEqual(draft.title, "")
        XCTAssertEqual(draft.description, "")
        XCTAssertEqual(draft.type, .other)
        XCTAssertEqual(draft.stepsText, "")
        XCTAssertEqual(draft.tipsText, "")
        XCTAssertTrue(draft.muscles.isEmpty)
        XCTAssertFalse(draft.canSave(among: []))
    }

    func testDraftOfAnExerciseHoldsItsValues() {
        let exercise = makeExercise(
            title: "Floor Press",
            description: "On the floor.",
            primaryMuscle: ["unknown a"],
            secondaryMuscle: ["unknown b", "unknown c"],
            equipment: ["barbell"],
            steps: ["Lie down", "Press"],
            tips: ["Breathe"]
        )
        let draft = CustomExerciseDraft(exercise: exercise)
        XCTAssertEqual(draft.title, "Floor Press")
        XCTAssertEqual(draft.description, "On the floor.")
        XCTAssertEqual(draft.type, .barbell)
        XCTAssertEqual(draft.stepsText, "Lie down\nPress")
        XCTAssertEqual(draft.tipsText, "Breathe")
        XCTAssertEqual(draft.muscles, [
            Muscle(role: .primary, name: "unknown a"),
            Muscle(role: .secondary, name: "unknown b"),
            Muscle(role: .secondary, name: "unknown c")
        ])
        XCTAssertEqual(CustomExerciseDraft(exercise: makeExercise(description: nil)).description, "")
    }

    func testDraftSurvivesBecomingAnExerciseAndBack() {
        var draft = CustomExerciseDraft()
        draft.title = "  Floor Press "
        draft.description = "\n"
        draft.type = .dumbbell
        draft.stepsText = "Lie down\n\n  Press  "
        draft.tipsText = "Breathe"
        draft.muscles = [
            Muscle(role: .primary, name: "unknown a"),
            Muscle(role: .secondary, name: "unknown a"),
            Muscle(role: .secondary, name: "unknown b")
        ]

        let copy = CustomExerciseDraft(exercise: makeExercise(
            title: draft.cleanTitle,
            description: draft.cleanDescription,
            primaryMuscle: draft.muscleNames(.primary),
            secondaryMuscle: draft.muscleNames(.secondary),
            equipment: ["dumbbell"],
            steps: draft.steps,
            tips: draft.tips
        ))
        XCTAssertEqual(copy.title, "Floor Press")
        XCTAssertEqual(copy.description, "")
        XCTAssertEqual(copy.type, draft.type)
        XCTAssertEqual(copy.steps, draft.steps)
        XCTAssertEqual(copy.tips, draft.tips)
        XCTAssertEqual(copy.muscles, draft.muscles)
    }

    // MARK: Text

    func testTextIsCleaned() {
        var draft = CustomExerciseDraft()
        draft.title = " \n Floor Press\t"
        draft.description = "  On the floor.\nSlowly. \n"
        draft.stepsText = "  Lie down \r\n\n \t \nPress\n"
        draft.tipsText = " \n "
        XCTAssertEqual(draft.cleanTitle, "Floor Press")
        XCTAssertEqual(draft.cleanDescription, "On the floor.\nSlowly.")
        XCTAssertEqual(draft.steps, ["Lie down", "Press"])
        XCTAssertEqual(draft.tips, [])

        draft.description = " \n "
        XCTAssertNil(draft.cleanDescription)
    }

    // MARK: Muscles

    func testRoleTitles() {
        XCTAssertEqual(CustomExerciseDraft.Role.allCases.map(\.title), ["Primary", "Secondary"])
    }

    func testShortTitleIsThePlainNameCapitalised() throws {
        XCTAssertEqual(Muscle(role: .primary, name: try chest()).shortTitle, "Chest")
        XCTAssertEqual(Muscle(role: .primary, name: "no such muscle").shortTitle, "Other")
    }

    func testMusclesOfARoleAreSortedByShortTitleThenName() throws {
        let (chest, triceps) = (try chest(), try triceps())
        var draft = CustomExerciseDraft()
        for name in [triceps, "unknown b", chest, "unknown a"] {
            draft.muscles.insert(Muscle(role: .primary, name: name))
        }
        draft.muscles.insert(Muscle(role: .secondary, name: "unknown c"))

        XCTAssertEqual(draft.muscleNames(.primary), [chest, "unknown a", "unknown b", triceps])
        XCTAssertEqual(draft.muscles(.primary).map(\.shortTitle), ["Chest", "Other", "Other", "Triceps"])
        XCTAssertTrue(draft.muscles(.primary).allSatisfy { $0.role == .primary })
        XCTAssertEqual(draft.muscleNames(.secondary), ["unknown c"])
    }

    func testMuscleSummary() throws {
        let (chest, triceps) = (try chest(), try triceps())
        var draft = CustomExerciseDraft()
        XCTAssertEqual(draft.muscleSummary, "None")

        draft.muscles = [Muscle(role: .secondary, name: triceps)]
        XCTAssertEqual(draft.muscleSummary, "+1 secondary")

        draft.muscles = [Muscle(role: .primary, name: triceps), Muscle(role: .primary, name: chest)]
        XCTAssertEqual(draft.muscleSummary, "Chest, Triceps")

        draft.muscles = [
            Muscle(role: .primary, name: chest),
            Muscle(role: .secondary, name: triceps),
            Muscle(role: .secondary, name: "unknown a")
        ]
        XCTAssertEqual(draft.muscleSummary, "Chest · +2 secondary")
    }

    func testMuscleSummaryListsASharedPlainNameOnce() {
        var draft = CustomExerciseDraft()
        draft.muscles = [
            Muscle(role: .primary, name: "unknown a"),
            Muscle(role: .primary, name: "unknown b"),
            Muscle(role: .secondary, name: "unknown c"),
            Muscle(role: .secondary, name: "unknown d")
        ]
        XCTAssertEqual(draft.muscleSummary, "Other · +1 secondary")
    }

    func testHasPrimaryMuscle() {
        var draft = CustomExerciseDraft()
        XCTAssertFalse(draft.hasPrimaryMuscle)
        draft.muscles.insert(Muscle(role: .secondary, name: "unknown a"))
        XCTAssertFalse(draft.hasPrimaryMuscle)
        draft.muscles.insert(Muscle(role: .primary, name: "unknown a"))
        XCTAssertTrue(draft.hasPrimaryMuscle)
    }

    // MARK: Checks

    func testTitleProblem() {
        let bench = makeExercise(title: " Bench Press ")
        let row = makeExercise(title: "Row")
        var draft = CustomExerciseDraft()

        draft.title = "\tbench PRESS "
        XCTAssertEqual(draft.titleProblem(among: [row, bench]), takenMessage)
        XCTAssertNil(draft.titleProblem(among: [row]))
        XCTAssertNil(draft.titleProblem(among: [row, bench], editing: bench.uuid))
        XCTAssertEqual(draft.titleProblem(among: [row, bench], editing: row.uuid), takenMessage)

        draft.title = "Bench"
        XCTAssertNil(draft.titleProblem(among: [row, bench]))

        draft.title = "  "
        XCTAssertNil(draft.titleProblem(among: [makeExercise(title: "")]))
    }

    func testCanSaveNeedsAFreeTitleAndAPrimaryMuscle() {
        let bench = makeExercise(title: "Bench Press")
        var draft = CustomExerciseDraft()
        draft.title = "Bench Press"
        XCTAssertFalse(draft.canSave(among: []), "No primary muscle")

        draft.muscles = [Muscle(role: .secondary, name: "unknown a")]
        XCTAssertFalse(draft.canSave(among: []), "Only a secondary muscle")

        draft.muscles.insert(Muscle(role: .primary, name: "unknown a"))
        XCTAssertTrue(draft.canSave(among: []))
        XCTAssertFalse(draft.canSave(among: [bench]), "The title is taken")
        XCTAssertTrue(draft.canSave(among: [bench], editing: bench.uuid))

        draft.title = " "
        XCTAssertFalse(draft.canSave(among: []), "No title")
    }
}

final class WorkoutTimeTextTests: XCTestCase {
    /// The functions write in the person's language, so exact words can only be expected in English. Canadian English
    /// shortens minutes to "min".
    private func skipUnlessEnglish() throws {
        let locale = Locale.current
        try XCTSkipUnless(locale.language.languageCode == .english && locale.region != .canada, "Expects English text")
        try skipUnlessWesternDigits()
    }

    private func skipUnlessWesternDigits() throws {
        try XCTSkipUnless(1234567890.formatted(.number.grouping(.never)) == "1234567890", "Expects digits 0 to 9")
    }

    func testDurationText() throws {
        try skipUnlessEnglish()
        XCTAssertEqual(workoutDurationText(0), "0m")
        XCTAssertEqual(workoutDurationText(45 * 60), "45m")
        XCTAssertEqual(workoutDurationText(2 * 3600), "2h")
        XCTAssertEqual(workoutDurationText(3600 + 12 * 60), "1h 12m")
        XCTAssertEqual(workoutDurationText(26 * 3600), "26h")
    }

    func testClockText() throws {
        try skipUnlessWesternDigits()
        XCTAssertEqual(workoutClockText(0), "0:00")
        XCTAssertEqual(workoutClockText(42), "0:42")
        XCTAssertEqual(workoutClockText(38 * 60 + 12), "38:12")
        XCTAssertEqual(workoutClockText(3600), "1:00:00")
        XCTAssertEqual(workoutClockText(3600 + 11 * 60 + 2), "1:11:02")
        XCTAssertEqual(workoutClockText(1000 * 3600), "1000:00:00")
    }

    func testSpokenDuration() throws {
        try skipUnlessEnglish()
        XCTAssertEqual(spokenWorkoutDuration(3600 + 12 * 60), "1 hour, 12 minutes")
        XCTAssertEqual(spokenWorkoutDuration(2 * 3600), "2 hours")
        XCTAssertEqual(spokenWorkoutDuration(60), "1 minute")
        XCTAssertEqual(spokenWorkoutDuration(0), "1 minute")
    }

    func testPartsOfAUnitAreCutOff() {
        XCTAssertEqual(workoutDurationText(59.9), workoutDurationText(0))
        XCTAssertEqual(workoutDurationText(3599.9), workoutDurationText(59 * 60))
        XCTAssertEqual(workoutClockText(41.999), workoutClockText(41))
        XCTAssertEqual(workoutClockText(3599.999), workoutClockText(3599))
        XCTAssertEqual(spokenWorkoutDuration(119.9), spokenWorkoutDuration(60))
        XCTAssertNotEqual(workoutClockText(42), workoutClockText(41))
    }

    func testNegativeAndNonFiniteValuesCountAsZero() {
        for text in [workoutDurationText, workoutClockText, spokenWorkoutDuration] {
            for duration in [-1, -7200, .infinity, -.infinity, .nan] as [TimeInterval] {
                XCTAssertEqual(text(duration), text(0))
            }
        }
    }

    func testAbsurdlyLongDurationsDoNotCrash() {
        for text in [workoutDurationText, workoutClockText, spokenWorkoutDuration] {
            XCTAssertFalse(text(.greatestFiniteMagnitude).isEmpty)
        }
    }
}

final class AppVersionTests: XCTestCase {
    func testTextIsTheNumberFollowedByTheBuildInParentheses() {
        XCTAssertFalse(AppVersion.number.isEmpty)
        XCTAssertFalse(AppVersion.build.isEmpty)
        XCTAssertEqual(AppVersion.text, "\(AppVersion.number) (\(AppVersion.build))")
        XCTAssertNotNil(AppVersion.text.range(of: #"^\S+ \(\S+\)$"#, options: .regularExpression), AppVersion.text)
    }
}

final class DefaultRestTests: XCTestCase {
    func testBarbellAndDumbbellExercisesHaveTheirOwnDefault() {
        let settings = SettingsStore.shared
        let before = (
            settings.defaultRestTime,
            settings.defaultRestTimeBarbellBased,
            settings.defaultRestTimeDumbbellBased
        )
        defer {
            settings.defaultRestTime = before.0
            settings.defaultRestTimeBarbellBased = before.1
            settings.defaultRestTimeDumbbellBased = before.2
        }

        settings.defaultRestTime = 60
        settings.defaultRestTimeBarbellBased = 180
        settings.defaultRestTimeDumbbellBased = 120
        XCTAssertEqual(settings.restTime(for: .barbell), 180)
        XCTAssertEqual(settings.restTime(for: .dumbbell), 120)
        XCTAssertEqual(settings.restTime(for: .other), 60)
        XCTAssertEqual(settings.restTime(for: nil), 60)
    }
}

final class ReadableJSONTests: XCTestCase {
    private struct Sample: Encodable {
        let date = Date(timeIntervalSince1970: 0)
        let path = "a/b"
    }

    func testFormat() throws {
        let data = try JSONEncoder.readable(exercises: []).encode(Sample())
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\n  \""), "Not indented: \(text)")
        XCTAssertTrue(text.contains("\"a/b\""), text)
        XCTAssertTrue(text.contains("\"1970-01-01T00:00:00Z\""), text)
    }

    func testCarriesTheExercises() throws {
        let exercise = makeExercise()
        let key = try XCTUnwrap(CodingUserInfoKey.exercisesKey)
        let exercises = JSONEncoder.readable(exercises: [exercise]).userInfo[key] as? [Exercise]
        XCTAssertEqual(exercises?.map(\.uuid), [exercise.uuid])
    }
}

final class DiagramImageTests: XCTestCase {
    private struct Pixel: Equatable {
        var red: Int
        var green: Int
        var blue: Int
        var alpha: Int

        static let clear = Pixel(red: 0, green: 0, blue: 0, alpha: 0)
        static let black = Pixel(red: 0, green: 0, blue: 0, alpha: 255)
        static let white = Pixel(red: 255, green: 255, blue: 255, alpha: 255)
        static let red = Pixel(red: 255, green: 0, blue: 0, alpha: 255)
    }

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    /// 200 by 100 points: a black square in the upper left quarter, a half transparent one below it, nothing on the
    /// right.
    private func diagram() throws -> URL {
        let url = folder.appendingPathComponent("diagram.pdf")
        let page = CGRect(x: 0, y: 0, width: 200, height: 100)
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: url) { context in
            context.beginPage()
            UIColor.black.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: 100, height: 50))
            context.cgContext.setFillColor(UIColor.black.withAlphaComponent(0.5).cgColor)
            context.cgContext.fill([CGRect(x: 0, y: 50, width: 100, height: 50)])
        }
        return url
    }

    /// A page with a black strip along its lower edge, written out by hand to choose its box and rotation.
    private func handWrittenPDF(box: String, rotation: Int = 0) throws -> URL {
        let drawing = "0 0 200 20 re f"
        let text = """
        %PDF-1.4
        1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
        2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
        3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [\(box)] /Rotate \(rotation) /Contents 4 0 R >> endobj
        4 0 obj << /Length \(drawing.utf8.count) >> stream
        \(drawing)
        endstream endobj
        trailer << /Root 1 0 R >>
        %%EOF
        """
        let url = folder.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data(text.utf8).write(to: url)
        return url
    }

    /// The colour at a place given as fractions of the width and height, from the upper left corner.
    private func pixel(_ image: UIImage, _ x: CGFloat, _ y: CGFloat) throws -> Pixel {
        let source = try XCTUnwrap(image.cgImage)
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            let width = CGFloat(source.width)
            let height = CGFloat(source.height)
            let left = (width * x).rounded(.down)
            let above = (height * y).rounded(.down)
            context.interpolationQuality = .none
            context.draw(source, in: CGRect(x: -left, y: above + 1 - height, width: width, height: height))
        }
        return Pixel(red: Int(bytes[0]), green: Int(bytes[1]), blue: Int(bytes[2]), alpha: Int(bytes[3]))
    }

    func testImageIsAsLargeAsFitsInThePagesProportions() throws {
        let url = try diagram()
        let wide = try XCTUnwrap(DiagramImage.render(url, fitting: CGSize(width: 100, height: 100), scale: 2))
        XCTAssertEqual(wide.size, CGSize(width: 100, height: 50))
        XCTAssertEqual(wide.scale, 2)
        XCTAssertEqual(wide.cgImage?.width, 200)
        XCTAssertEqual(wide.cgImage?.height, 100)

        let enlarged = try XCTUnwrap(DiagramImage.render(url, fitting: CGSize(width: 900, height: 300), scale: 1))
        XCTAssertEqual(enlarged.size, CGSize(width: 600, height: 300))
        XCTAssertEqual(try pixel(enlarged, 0.49, 0.02), .black)
        XCTAssertEqual(try pixel(enlarged, 0.51, 0.02), .clear)
    }

    func testImageNeverExceedsTheSizeItHasToFit() throws {
        let fitting = CGSize(width: 33.3, height: 90)
        let image = try XCTUnwrap(DiagramImage.render(try diagram(), fitting: fitting, scale: 3))
        XCTAssertLessThanOrEqual(image.size.width, fitting.width)
        XCTAssertEqual(image.size.width, fitting.width, accuracy: 1 / 3)
        XCTAssertEqual(image.size.height, fitting.width / 2, accuracy: 1 / 3)
    }

    func testScaleIsTheScreensWhenLeftOut() throws {
        let image = try XCTUnwrap(DiagramImage.render(try diagram(), fitting: CGSize(width: 100, height: 100)))
        XCTAssertEqual(image.scale, UIGraphicsImageRendererFormat.preferred().scale)
        XCTAssertEqual(image.size.width, 100, accuracy: 1)
    }

    func testWithoutColoursTheDrawingStaysAsItIsOnNothing() throws {
        let size = CGSize(width: 200, height: 200)
        let image = try XCTUnwrap(DiagramImage.render(try diagram(), fitting: size, scale: 1))
        XCTAssertEqual(try pixel(image, 0.25, 0.25), .black)
        XCTAssertEqual(Double(try pixel(image, 0.25, 0.75).alpha), 127.5, accuracy: 3)
        XCTAssertEqual(try pixel(image, 0.75, 0.25), .clear)
        XCTAssertEqual(try pixel(image, 0.75, 0.75), .clear)
    }

    func testTintColoursTheDrawingAndKeepsItsOpacity() throws {
        let image = try XCTUnwrap(DiagramImage.render(
            try diagram(),
            fitting: CGSize(width: 200, height: 200),
            tint: UIColor(red: 1, green: 0, blue: 0, alpha: 1),
            scale: 1
        ))
        XCTAssertEqual(try pixel(image, 0.25, 0.25), .red)
        let half = try pixel(image, 0.25, 0.75)
        XCTAssertEqual(Double(half.alpha), 127.5, accuracy: 3)
        XCTAssertEqual(Double(half.red), Double(half.alpha), accuracy: 1, "Full red, weakened only by its opacity")
        XCTAssertEqual(half.green, 0)
        XCTAssertEqual(try pixel(image, 0.75, 0.25), .clear)
    }

    func testBackgroundLiesUnderTheDrawing() throws {
        let image = try XCTUnwrap(DiagramImage.render(
            try diagram(),
            fitting: CGSize(width: 200, height: 200),
            tint: UIColor(red: 1, green: 0, blue: 0, alpha: 1),
            background: UIColor(red: 1, green: 1, blue: 1, alpha: 1),
            scale: 1
        ))
        XCTAssertEqual(try pixel(image, 0.25, 0.25), .red)
        XCTAssertEqual(try pixel(image, 0.75, 0.25), .white)
        let half = try pixel(image, 0.25, 0.75)
        XCTAssertEqual(half.red, 255)
        XCTAssertEqual(Double(half.green), 127.5, accuracy: 3)
        XCTAssertEqual(half.alpha, 255)
    }

    func testRotatedPageIsShownTheWayItAsks() throws {
        let upright = try handWrittenPDF(box: "0 0 200 100")
        let image = try XCTUnwrap(DiagramImage.render(upright, fitting: CGSize(width: 100, height: 100), scale: 1))
        XCTAssertEqual(image.size, CGSize(width: 100, height: 50))
        XCTAssertEqual(try pixel(image, 0.5, 0.95), .black)
        XCTAssertEqual(try pixel(image, 0.5, 0.05), .clear)

        // A quarter turn clockwise takes the lower edge to the left.
        let turned = try handWrittenPDF(box: "0 0 200 100", rotation: 90)
        let turnedImage = try XCTUnwrap(DiagramImage.render(turned, fitting: CGSize(width: 100, height: 100), scale: 1))
        XCTAssertEqual(turnedImage.size, CGSize(width: 50, height: 100))
        XCTAssertEqual(try pixel(turnedImage, 0.05, 0.5), .black)
        XCTAssertEqual(try pixel(turnedImage, 0.95, 0.5), .clear)
    }

    func testNothingForAnUnreadableFile() throws {
        let size = CGSize(width: 100, height: 100)
        XCTAssertNil(DiagramImage.render(folder.appendingPathComponent("missing.pdf"), fitting: size))

        let text = folder.appendingPathComponent("text.pdf")
        try Data("not a drawing".utf8).write(to: text)
        XCTAssertNil(DiagramImage.render(text, fitting: size))
    }

    func testNothingForAnEmptyPage() throws {
        let empty = try handWrittenPDF(box: "0 0 0 0")
        XCTAssertNil(DiagramImage.render(empty, fitting: CGSize(width: 100, height: 100)))
    }

    func testNothingForASizeThatIsNotFiniteAndPositive() throws {
        let url = try diagram()
        for length in [0, -10, .infinity, .nan] as [CGFloat] {
            XCTAssertNil(DiagramImage.render(url, fitting: CGSize(width: length, height: 100)), "Width \(length)")
            XCTAssertNil(DiagramImage.render(url, fitting: CGSize(width: 100, height: length)), "Height \(length)")
        }
    }

    func testWorksAwayFromTheMainThread() async throws {
        let url = try diagram()
        let image = await Task.detached {
            DiagramImage.render(url, fitting: CGSize(width: 100, height: 100), tint: .red, scale: 1)
        }.value
        XCTAssertEqual(image?.size, CGSize(width: 100, height: 50))
    }
}
