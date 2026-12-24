// The muscle names used in the exercise lists, each with its plain name and its muscle group.

import Foundation

extension Exercise {
    private static let muscles: [String: (plainName: String, group: String)] = [
        "abdominals": ("abdominals", "abdominals"),
        "abductors": ("abductors", "legs"),
        "abs": ("abdominals", "abdominals"),
        "adductors": ("adductors", "legs"),
        "biceps": ("biceps", "arms"),
        "biceps brachii": ("biceps", "arms"),
        "calves": ("calves", "legs"),
        "cardiovascular system": ("cardio", "cardio"),
        "deltoid": ("shoulders", "shoulders"),
        "deltoids": ("shoulders", "shoulders"),
        "delts": ("shoulders", "shoulders"),
        "erector spinae": ("lower back", "back"),
        "forearms": ("forearms", "arms"),
        "gastrocnemius": ("calves", "legs"),
        "glutaeus maximus": ("glutes", "legs"),
        "glutes": ("glutes", "legs"),
        "hamstrings": ("hamstrings", "legs"),
        "ischiocrural muscles": ("hamstrings", "legs"),
        "latissimus dorsi": ("latissimus", "back"),
        "lats": ("latissimus", "back"),
        "levator scapulae": ("trapezius", "back"),
        "obliques": ("obliques", "abdominals"),
        "pectoralis major": ("chest", "chest"),
        "pectorals": ("chest", "chest"),
        "quadriceps": ("quadriceps", "legs"),
        "quads": ("quadriceps", "legs"),
        "serratus anterior": ("serratus", "chest"),
        "soleus": ("calves", "legs"),
        "spine": ("lower back", "back"),
        "trapezius": ("trapezius", "back"),
        "traps": ("trapezius", "back"),
        "triceps": ("triceps", "arms"),
        "triceps brachii": ("triceps", "arms"),
        "upper back": ("upper back", "back"),
    ]

    /// The plain name of a muscle as the exercise lists call it, nil for an unknown one.
    public static func commonMuscleName(for muscle: String) -> String? {
        muscles[muscle]?.plainName
    }

    /// The muscle group of a muscle as the exercise lists call it, nil for an unknown one.
    public static func muscleGroup(for muscle: String) -> String? {
        muscles[muscle]?.group
    }

    /// Every name with a plain name, sorted.
    public static let muscleNames: [String] = muscles.keys.sorted()
}
