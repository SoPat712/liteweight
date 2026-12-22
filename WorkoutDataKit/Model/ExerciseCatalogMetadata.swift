import Foundation

/// Curated name equivalences, never a fuzzy merge of workout history.
public struct ExerciseCatalogMetadata {
    private let uniqueNames: [String: Exercise]

    public init(exercises: [Exercise], preferredAliases: [String: UUID] = [:]) {
        var candidates: [String: [Exercise]] = [:]
        for exercise in exercises {
            for name in [exercise.title, exercise.originalTitle] + exercise.alias {
                let key = Self.nameKey(name)
                guard !key.isEmpty else { continue }
                if !(candidates[key] ?? []).contains(where: { $0.uuid == exercise.uuid }) {
                    candidates[key, default: []].append(exercise)
                }
            }
        }
        var names = candidates.compactMapValues { $0.count == 1 ? $0.first : nil }
        // Reviewed import mappings take precedence over coincidental duplicate
        // catalog names. Templates may improve text while retaining the same UUID.
        let byID = exercises.reduce(into: [UUID: Exercise]()) { $0[$1.uuid] = $1 }
        for (name, id) in preferredAliases {
            if let exercise = byID[id] { names[Self.nameKey(name)] = exercise }
        }
        uniqueNames = names
    }

    public static func addingAliases(_ aliases: [String: UUID], to exercises: [Exercise]) -> [Exercise] {
        let byID = Dictionary(grouping: aliases.keys, by: { aliases[$0]! })
        return exercises.map { exercise in
            guard let names = byID[exercise.uuid] else { return exercise }
            return copy(exercise, aliases: Array(Set(exercise.alias + names)).sorted())
        }
    }

    /// Format only the complete, merged built-in catalog, in memory. Collision
    /// checks include unchanged titles; every member of a collision keeps its name.
    public static func usingDisplayTitles(_ exercises: [Exercise]) -> [Exercise] {
        let proposed = exercises.map { exercise in
            exercise.isCustom ? exercise.title : displayTitle(for: exercise)
        }
        let builtInIndices = exercises.indices.filter { !exercises[$0].isCustom }
        let groups = Dictionary(grouping: builtInIndices) { titleKey(proposed[$0]) }
        let collisions = Set(groups.filter { $0.value.count > 1 }.map(\.key))

        return exercises.enumerated().map { index, exercise in
            let title = proposed[index]
            guard !exercise.isCustom, title != exercise.title,
                  !collisions.contains(titleKey(title)) else { return exercise }
            let aliases = exercise.alias.contains(exercise.originalTitle)
                ? exercise.alias : exercise.alias + [exercise.originalTitle]
            return copy(exercise, title: title, aliases: aliases)
        }
    }

    private static func displayTitle(for exercise: Exercise) -> String {
        var title = exercise.title
        for suffix in [" (male)", " (female)"] where title.lowercased().hasSuffix(suffix) {
            title = String(title.dropLast(suffix.count))
            break
        }
        guard !title.contains(":") else { return title }
        title = tidied(title)

        let equipment = Set(exercise.equipment.map { $0.lowercased() })
        for rule in displayEquipmentPrefixes where !equipment.isDisjoint(with: rule.equipment) {
            guard let range = title.range(of: rule.prefix + " ", options: [.anchored, .caseInsensitive],
                                          locale: posixLocale) else { continue }
            let movement = String(title[range.upperBound...])
            guard !movement.isEmpty else { continue }
            return movement + ": " + rule.suffix
        }
        return title
    }

    /// Source titles carry upload notes ("V. 2", "side Pov"), small letters in parentheses, a few misspellings and
    /// abbreviations written as words ("Rdl").
    /// Runs for every built-in at launch, so the common title without any of these leaves early.
    private static func tidied(_ source: String) -> String {
        var title = correctedTitles[source] ?? source
        guard title.utf8.contains(where: { $0 == UInt8(ascii: "(") || $0 == UInt8(ascii: ".") }) else { return title }
        if let version = title.range(of: " V. "), version.upperBound < title.endIndex, title[version.upperBound].isNumber {
            let number = title[version.upperBound]
            title.replaceSubrange(version.lowerBound...version.upperBound, with: " (Version \(number))")
        }
        title = title.replacingOccurrences(of: " Pov)", with: " View)")
        var result = ""
        var startsParentheses = false
        for character in title {
            result += startsParentheses ? character.uppercased() : String(character)
            startsParentheses = character == "("
        }
        return result
    }

    // Keep in sync with scripts/generate_watch_catalogue.py.
    private static let correctedTitles = [
        "Barbell Jm Bench Press": "Barbell JM Bench Press",
        "Barbell Revers Wrist Curl V. 2": "Barbell Reverse Wrist Curl V. 2",
        "Barbell Split Stance Rdl": "Barbell Split Stance RDL",
        "Bodyweight Single Leg Rdl": "Bodyweight Single Leg RDL",
        "Cable Cross-over Revers Fly": "Cable Cross-over Reverse Fly",
        "Dumbbell Flat Flye Hold": "Dumbbell Flat Fly Hold",
        "Dumbbell Incline 30 Degrees Flye Hold": "Dumbbell Incline 30 Degrees Fly Hold",
        "Dumbbell Over Bench Revers Wrist Curl": "Dumbbell Over Bench Reverse Wrist Curl",
        "Dumbbell Peacher Hammer Curl": "Dumbbell Preacher Hammer Curl",
        "Dumbbell Rdl Death March": "Dumbbell RDL Death March",
        "Dumbbell Rdl Stretch": "Dumbbell RDL Stretch",
        "Dumbbell Rdl and Bent Over Row": "Dumbbell RDL and Bent Over Row",
        "Dumbbell Rdl to Jump Shrug": "Dumbbell RDL to Jump Shrug",
        "Dumbbell Revers Grip Biceps Curl": "Dumbbell Reverse Grip Biceps Curl",
        "Dumbbell Seated Revers Grip Concentration Curl": "Dumbbell Seated Reverse Grip Concentration Curl",
        "EZ Barbell Jm Bench Press": "EZ Barbell JM Bench Press",
        "Ez-bar Biceps Curl (with Arm Blaster)": "EZ-bar Biceps Curl (with Arm Blaster)",
        "Ez-bar Close-grip Bench Press": "EZ-bar Close-grip Bench Press",
        "Ez-barbell Standing Wide Grip Biceps Curl": "EZ-barbell Standing Wide Grip Biceps Curl",
        "Half Kneeling Pvc Pec Mobilization Stretch": "Half Kneeling PVC Pec Mobilization Stretch",
        "Landmine Single Leg Landmine Rdl": "Landmine Single Leg Landmine RDL",
        "Lever Multy Mode Rope Lat Pulldown": "Lever Multi Mode Rope Lat Pulldown",
        "Pvc External Rotation": "PVC External Rotation",
        "Pvc Front Rack Stretch": "PVC Front Rack Stretch",
        "Pvc Good Morning": "PVC Good Morning",
        "Pvc Hip Hinge": "PVC Hip Hinge",
        "Pvc Overhead Squat": "PVC Overhead Squat",
        "Pvc Pass Through": "PVC Pass Through",
        "Roll Ball Iliospsoas": "Roll Ball Iliopsoas",
        "Roller Seated Shoulder Flexor Depresor Retractor": "Roller Seated Shoulder Flexor Depressor Retractor",
        "Roller Seated Single Leg Shoulder Flexor Depresor Retractor": "Roller Seated Single Leg Shoulder Flexor Depressor Retractor",
        "Smith Jm Bench Press": "Smith JM Bench Press",
        "Standing Hip Out Aductor Stretch": "Standing Hip Out Adductor Stretch",
        "Trap Bar Split Stance Rdl": "Trap Bar Split Stance RDL",
        "Warrior Ii Yoga Pose": "Warrior II Yoga Pose",
        "Warrior Iii Pose": "Warrior III Pose",
        "Warrior Pose Ii": "Warrior Pose II",
        "Weighted Ball Reverse Hyperextension on Ghd": "Weighted Ball Reverse Hyperextension on GHD",
    ]

    // Deliberate allowlist: equipment such as "weighted", "assisted", "roller"
    // and machine/cardio names must never become display-name suffixes.
    // Keep these rules in sync with scripts/generate_watch_catalogue.py.
    private static let displayEquipmentPrefixes: [(prefix: String, suffix: String, equipment: Set<String>)] = {
        let families: [(prefixes: [String], suffix: String, equipment: Set<String>)] = [
            (["Barbell", "Olympic Barbell"], "Barbell", ["barbell", "olympic barbell"]),
            (["EZ Barbell", "EZ Bar", "EZ Curl Bar"], "EZ Bar", ["ez barbell", "ez-curl-bar", "ez bar", "ez curl bar"]),
            (["Dumbbell"], "Dumbbell", ["dumbbell"]),
            (["Cable"], "Cable", ["cable"]),
            (["Kettlebell"], "Kettlebell", ["kettlebell"]),
            (["Resistance Band", "Band"], "Band", ["band", "resistance band", "exercise band"]),
            (["Smith Machine", "Smith"], "Smith Machine", ["smith machine"]),
            (["Trap Bar"], "Trap Bar", ["trap bar"]),
            (["Landmine"], "Landmine", ["landmine"])
        ]
        return families.flatMap { family in
            family.prefixes.map { (prefix: $0, suffix: family.suffix, equipment: family.equipment) }
        }.sorted { $0.prefix.count > $1.prefix.count }
    }()

    private static func titleKey(_ title: String) -> String {
        title.folding(options: [.caseInsensitive], locale: posixLocale)
    }

    /// Update known records in place and append new canonical definitions. Legacy
    /// exercises absent upstream stay available to every existing workout UUID.
    public static func updatingCatalog(_ exercises: [Exercise], with templates: [Exercise]) -> [Exercise] {
        let updates = Dictionary(uniqueKeysWithValues: templates.map { ($0.uuid, $0) })
        let existingIDs = Set(exercises.map(\.uuid))
        return exercises.map { updates[$0.uuid] ?? $0 }
            + templates.filter { !existingIDs.contains($0.uuid) }
    }

    /// The reviewed picture of the same movement, from `legacy-art.json`.
    public struct LegacyArt: Decodable {
        public let uuid: UUID
        public let image: String
        public let animation: String
    }

    /// A reviewed duplicate from `catalog-duplicates.json`, and the entry to list instead.
    public struct CatalogDuplicate: Decodable {
        public let uuid: UUID
        public let keep: UUID
    }

    /// Built-ins the default lists leave out: no picture at all, or a reviewed duplicate
    /// of an entry that still exists. Search and "show more" always reach them.
    public static func secondaryIDs(in catalog: [Exercise], duplicates: [CatalogDuplicate]) -> Set<UUID> {
        let known = Set(catalog.map(\.uuid))
        let withoutPicture = catalog.filter {
            $0.imageFilename == nil && $0.animationFilename == nil && $0.pdfPaths.isEmpty
        }
        return Set(withoutPicture.map(\.uuid))
            .union(duplicates.filter { known.contains($0.uuid) && known.contains($0.keep) }.map(\.uuid))
    }

    /// Legacy exercises keep their identity and history but show the same
    /// illustrated set as the rest of the library. Existing art always wins.
    public static func addingLegacyArt(_ art: [LegacyArt], to exercises: [Exercise]) -> [Exercise] {
        let byID = Dictionary(art.map { ($0.uuid, $0) }) { first, _ in first }
        return exercises.map { exercise in
            guard let art = byID[exercise.uuid],
                  exercise.imageFilename == nil, exercise.animationFilename == nil else { return exercise }
            return Exercise(
                uuid: exercise.uuid, everkineticId: exercise.everkineticId,
                title: exercise.title, alias: exercise.alias, description: exercise.description,
                primaryMuscle: exercise.primaryMuscle, secondaryMuscle: exercise.secondaryMuscle,
                equipment: exercise.equipment, steps: exercise.steps, tips: exercise.tips,
                references: exercise.references, pdfPaths: exercise.pdfPaths,
                imageFilename: art.image, animationFilename: art.animation,
                originalTitle: exercise.originalTitle
            )
        }
    }

    /// Enrich old empty import definitions in memory. Keep the user's UUID/name and
    /// all workout relationships; do not rewrite the custom file or merge histories.
    public func enriching(_ exercise: Exercise) -> Exercise {
        guard exercise.isCustom,
              exercise.primaryMuscle.isEmpty, exercise.secondaryMuscle.isEmpty else { return exercise }
        guard exercise.pdfPaths.isEmpty,
              exercise.imageFilename == nil, exercise.animationFilename == nil,
              let template = uniqueNames[Self.nameKey(exercise.title)],
              // Respect a custom equipment choice that contradicts the catalog template.
              exercise.equipment.allSatisfy({ Set(template.equipment.map(Self.nameKey)).contains(Self.nameKey($0)) })
        else { return Self.namingMuscle(exercise) }
        return Exercise(
            uuid: exercise.uuid, everkineticId: exercise.everkineticId,
            title: exercise.title, alias: exercise.alias,
            description: exercise.description ?? template.description,
            primaryMuscle: template.primaryMuscle, secondaryMuscle: template.secondaryMuscle,
            equipment: exercise.equipment.isEmpty ? template.equipment : exercise.equipment,
            steps: exercise.steps.isEmpty ? template.steps : exercise.steps,
            tips: exercise.tips.isEmpty ? template.tips : exercise.tips,
            references: exercise.references.isEmpty ? template.references : exercise.references,
            pdfPaths: template.pdfPaths,
            imageFilename: template.imageFilename, animationFilename: template.animationFilename,
            originalTitle: exercise.originalTitle
        )
    }

    /// A custom exercise with no muscles and no catalog twin still counts toward a
    /// group when its name says which (an imported "Seated Triceps Press" counted
    /// nowhere). In memory only, never written back; a muscle the person sets wins.
    static func namingMuscle(_ exercise: Exercise) -> Exercise {
        guard let muscle = inferredPrimaryMuscle(for: exercise.title) else { return exercise }
        return Exercise(
            uuid: exercise.uuid, everkineticId: exercise.everkineticId,
            title: exercise.title, alias: exercise.alias, description: exercise.description,
            primaryMuscle: [muscle], secondaryMuscle: [],
            equipment: exercise.equipment, steps: exercise.steps, tips: exercise.tips,
            references: exercise.references, pdfPaths: exercise.pdfPaths,
            imageFilename: exercise.imageFilename, animationFilename: exercise.animationFilename,
            originalTitle: exercise.originalTitle
        )
    }

    /// The first rule whose words appear in the name, in order, so "Leg Curl" is
    /// hamstrings before "Curl" is biceps and "Back Extension" is lower back before
    /// "Leg Extension" is quads. Names are catalog muscle names `Exercise` groups.
    public static func inferredPrimaryMuscle(for title: String) -> String? {
        let key = " " + nameKey(title) + " "
        func has(_ words: String...) -> Bool { words.contains { key.contains(" " + $0 + " ") } }
        func starts(_ stems: String...) -> Bool { stems.contains { key.contains(" " + $0) } }
        if has("leg curl", "hamstring curl", "romanian deadlift", "rdl", "good morning", "nordic") || starts("hamstring") { return "hamstrings" }
        if starts("calf", "calves") { return "calves" }
        if has("hip thrust", "glute bridge", "abduction", "donkey kick") || starts("glute") { return "glutes" }
        if has("back extension", "hyperextension", "superman") { return "erector spinae" }
        if has("squat", "leg press", "leg extension", "lunge", "lunges", "step up", "hack") { return "quadriceps" }
        if starts("tricep", "skull") || has("pushdown", "dip", "dips", "kickback", "kickbacks") { return "triceps" }
        if starts("bicep", "curl", "preacher") || has("hammer curl") { return "biceps" }
        if starts("wrist", "forearm") || has("grip") { return "forearms" }
        if starts("shrug") { return "trapezius" }
        if has("lateral raise", "front raise", "rear delt", "face pull", "overhead press", "shoulder press",
               "military press", "arnold press", "upright row") || starts("delt") { return "deltoids" }
        if has("pulldown", "pull up", "pullup", "pull ups", "chin up", "chinup", "lat") { return "latissimus dorsi" }
        if starts("row") { return "upper back" }
        if has("bench", "chest", "fly", "flye", "flyes", "pec", "push up", "pushup", "push ups") { return "pectorals" }
        if has("crunch", "plank", "sit up", "situp", "ab", "abs", "core", "leg raise", "russian twist", "woodchop")
            || starts("oblique") { return "abdominals" }
        return nil
    }

    public static func nameKey(_ name: String) -> String {
        if let key = asciiNameKey(name) { return key }
        return name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: posixLocale)
            .components(separatedBy: nameSeparators)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let nameSeparators = CharacterSet.alphanumerics.inverted

    /// `nameKey` for plain ASCII, which is nearly every catalog name and alias. There, folding is
    /// lowercasing and every byte that isn't a letter or digit separates words, so this returns the
    /// same key without Foundation's folding; launch keys thousands of names on the main thread.
    private static func asciiNameKey(_ name: String) -> String? {
        var key: [UInt8] = []
        key.reserveCapacity(name.utf8.count)
        var separated = false
        for byte in name.utf8 {
            let folded: UInt8
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"): folded = byte
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): folded = byte + 32
            case 0x80...: return nil
            default:
                separated = true
                continue
            }
            if separated, !key.isEmpty { key.append(UInt8(ascii: " ")) }
            separated = false
            key.append(folded)
        }
        return String(decoding: key, as: UTF8.self)
    }

    private static func copy(_ exercise: Exercise, title: String? = nil, aliases: [String]) -> Exercise {
        Exercise(
            uuid: exercise.uuid, everkineticId: exercise.everkineticId,
            title: title ?? exercise.title, alias: aliases, description: exercise.description,
            primaryMuscle: exercise.primaryMuscle, secondaryMuscle: exercise.secondaryMuscle,
            equipment: exercise.equipment, steps: exercise.steps, tips: exercise.tips,
            references: exercise.references, pdfPaths: exercise.pdfPaths,
            imageFilename: exercise.imageFilename, animationFilename: exercise.animationFilename,
            originalTitle: exercise.originalTitle
        )
    }
}
