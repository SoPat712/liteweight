// An exercise, from the built-in list or made by the person, and how it is stored as JSON.

import Foundation

public struct Exercise: Hashable, Sendable, Codable, Identifiable {
    public let uuid: UUID
    public let catalogNumber: Int
    public let title: String
    public let originalTitle: String
    public let alias: [String]
    public let description: String?
    public let primaryMuscle: [String]
    public let secondaryMuscle: [String]
    public let equipment: [String]
    public let steps: [String]
    public let tips: [String]
    public let references: [String]
    public let pdfPaths: [String]
    public let imageFilename: String?
    public let animationFilename: String?

    public var id: UUID { uuid }

    public init(
        uuid: UUID,
        catalogNumber: Int,
        title: String,
        alias: [String] = [],
        description: String? = nil,
        primaryMuscle: [String] = [],
        secondaryMuscle: [String] = [],
        equipment: [String] = [],
        steps: [String] = [],
        tips: [String] = [],
        references: [String] = [],
        pdfPaths: [String] = [],
        imageFilename: String? = nil,
        animationFilename: String? = nil,
        originalTitle: String? = nil
    ) {
        self.uuid = uuid
        self.catalogNumber = catalogNumber
        self.title = title
        self.originalTitle = originalTitle ?? title
        self.alias = alias
        self.description = description
        self.primaryMuscle = primaryMuscle
        self.secondaryMuscle = secondaryMuscle
        self.equipment = equipment
        self.steps = steps
        self.tips = tips
        self.references = references
        self.pdfPaths = pdfPaths
        self.imageFilename = imageFilename
        self.animationFilename = animationFilename
    }

    // Equality compares every field; the identifier alone is enough to spread the hashes, and much
    // cheaper than hashing all the texts.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(uuid)
    }
}

// MARK: - JSON

extension Exercise {
    private enum CodingKeys: String, CodingKey {
        case uuid
        case catalogNumber = "id"
        case title
        case alias
        case description = "primer"
        case primaryMuscle = "primary"
        case secondaryMuscle = "secondary"
        case equipment
        case steps
        case tips
        case references
        case pdfPaths = "pdf"
        case imageFilename = "image"
        case animationFilename = "animation"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)

        func optionalList(_ key: CodingKeys) throws -> [String] {
            try values.decodeIfPresent([String].self, forKey: key) ?? []
        }

        self.init(
            uuid: try values.decode(UUID.self, forKey: .uuid),
            catalogNumber: try values.decode(Int.self, forKey: .catalogNumber),
            title: try values.decode(String.self, forKey: .title),
            alias: try optionalList(.alias),
            description: try values.decodeIfPresent(String.self, forKey: .description),
            primaryMuscle: try values.decode([String].self, forKey: .primaryMuscle),
            secondaryMuscle: try values.decode([String].self, forKey: .secondaryMuscle),
            equipment: try values.decode([String].self, forKey: .equipment),
            steps: try optionalList(.steps),
            tips: try optionalList(.tips),
            references: try optionalList(.references),
            pdfPaths: try optionalList(.pdfPaths),
            imageFilename: try values.decodeIfPresent(String.self, forKey: .imageFilename),
            animationFilename: try values.decodeIfPresent(String.self, forKey: .animationFilename)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(uuid, forKey: .uuid)
        try values.encode(catalogNumber, forKey: .catalogNumber)
        // The nicer title belongs to the app, not to the data, and may change with any version.
        try values.encode(originalTitle, forKey: .title)
        try values.encode(alias, forKey: .alias)
        try values.encodeIfPresent(description, forKey: .description)
        try values.encode(primaryMuscle, forKey: .primaryMuscle)
        try values.encode(secondaryMuscle, forKey: .secondaryMuscle)
        try values.encode(equipment, forKey: .equipment)
        try values.encode(steps, forKey: .steps)
        try values.encode(tips, forKey: .tips)
        try values.encode(references, forKey: .references)
        try values.encode(pdfPaths, forKey: .pdfPaths)
        try values.encodeIfPresent(imageFilename, forKey: .imageFilename)
        try values.encodeIfPresent(animationFilename, forKey: .animationFilename)
    }
}

// MARK: - Own exercises

extension Exercise {
    /// The catalog number of every exercise that a person makes.
    public static let customCatalogNumber = 10_000

    public var isCustom: Bool { catalogNumber >= Self.customCatalogNumber }
}

// MARK: - Equipment

extension Exercise {
    public enum ExerciseType: CaseIterable {
        case barbell
        case dumbbell
        case other

        public var title: String {
            switch self {
            case .barbell: return "barbell based"
            case .dumbbell: return "dumbbell based"
            case .other: return "other"
            }
        }

        public var equipment: String? {
            switch self {
            case .barbell: return "barbell"
            case .dumbbell: return "dumbbell"
            case .other: return nil
            }
        }
    }

    public var type: ExerciseType {
        if equipment.contains(where: { $0.contains("barbell") || $0 == "trap bar" || $0 == "ez bar" }) {
            return .barbell
        }
        if equipment.contains(where: { $0.contains("dumbbell") }) {
            return .dumbbell
        }
        return .other
    }
}

// MARK: - Muscles

extension Exercise {
    /// The group of the first primary muscle, "other" without a known one.
    public var muscleGroup: String {
        primaryMuscle.first.flatMap(Self.muscleGroup(for:)) ?? "other"
    }

    public var primaryMuscleCommonName: [String] { Self.commonNames(of: primaryMuscle) }

    public var secondaryMuscleCommonName: [String] { Self.commonNames(of: secondaryMuscle) }

    private static func commonNames(of muscles: [String]) -> [String] {
        var names: [String] = []
        for muscle in muscles {
            let name = commonMuscleName(for: muscle) ?? muscle
            if !names.contains(name) {
                names.append(name)
            }
        }
        return names
    }
}
