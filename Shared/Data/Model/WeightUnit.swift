// Kilograms and pounds: converting, showing and reading weights, and the steps of the usual gym equipment.

import Foundation

enum WeightUnit: String, CaseIterable, Hashable {
    case metric
    case imperial

    var title: String {
        switch self {
        case .metric: return "Metric (kg)"
        case .imperial: return "Imperial (lb)"
        }
    }

    var unit: UnitMass {
        switch self {
        case .metric: return .kilograms
        case .imperial: return .pounds
        }
    }

    /// The smallest step on a barbell: a pair of the smallest usual plates.
    var barbellIncrement: Double {
        switch self {
        case .metric: return 2.5
        case .imperial: return 5
        }
    }

    /// The weight of an empty bar.
    var barbellWeight: Double {
        switch self {
        case .metric: return 20
        case .imperial: return 45
        }
    }

    /// How finely a weight is entered and shown.
    static let maximumFractionDigits = 3

    /// One press of + or - in the workout logger. Finer than a pair of plates on purpose.
    var adjustmentStep: Double { 2.5 }

    static func convert(weight: Double, from: WeightUnit, to: WeightUnit) -> Double {
        Measurement(value: weight, unit: from.unit).converted(to: to.unit).value
    }
}

// MARK: - Formatters

/// Each formatter is a new object, never a copy of a shared one: a copy still shares its internal state, and using it
/// off the main thread while another thread formats has crashed.
extension WeightUnit {
    /// For editing a weight.
    var numberFormatter: NumberFormatter {
        Self.makeNumberFormatter(maximumFractionDigits: Self.maximumFractionDigits, usesGrouping: false)
    }

    /// For showing a weight.
    var displayNumberFormatter: NumberFormatter {
        Self.makeNumberFormatter(maximumFractionDigits: Self.maximumFractionDigits, usesGrouping: true)
    }

    /// For estimates and totals: "143.333 lb" would claim a precision no estimate has.
    var estimateNumberFormatter: NumberFormatter {
        Self.makeNumberFormatter(maximumFractionDigits: 1, usesGrouping: true)
    }

    /// Shows a mass in the unit it has, without converting it.
    var formatter: MeasurementFormatter {
        formatter(locale: .current)
    }

    func formatter(locale: Locale) -> MeasurementFormatter {
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitOptions = .providedUnit
        formatter.numberFormatter = Self.makeNumberFormatter(
            maximumFractionDigits: Self.maximumFractionDigits, usesGrouping: true, locale: locale
        )
        return formatter
    }

    private static func makeNumberFormatter(
        maximumFractionDigits: Int,
        usesGrouping: Bool,
        locale: Locale = .current
    ) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = maximumFractionDigits
        formatter.usesGroupingSeparator = usesGrouping
        return formatter
    }
}

// MARK: - Weights as text

extension WeightUnit {
    /// The converted weight with its unit. Fast enough for every row of a scrolling list, and safe on any thread.
    static func format(weight: Double, from: WeightUnit, to: WeightUnit, locale: Locale = .current) -> String {
        WeightTextCache.shared.string(weight: convert(weight: weight, from: from, to: to), unit: to, locale: locale)
    }
}

/// Keeps one formatter per unit and locale, since making one for every row is slow. They never leave this class and are
/// only used under the lock.
private final class WeightTextCache {
    static let shared = WeightTextCache()

    private struct Key: Hashable {
        let unit: WeightUnit
        let locale: Locale
    }

    private let lock = NSLock()
    private var formatters: [Key: MeasurementFormatter] = [:]

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.removeAll()
        }
    }

    func string(weight: Double, unit: WeightUnit, locale: Locale) -> String {
        lock.withLock {
            let key = Key(unit: unit, locale: locale)
            let formatter = formatters[key] ?? unit.formatter(locale: locale)
            formatters[key] = formatter
            return formatter.string(from: Measurement(value: weight, unit: unit.unit))
        }
    }

    private func removeAll() {
        lock.withLock { formatters.removeAll() }
    }
}

// MARK: - Typed weights

extension WeightUnit {
    /// Reduces what someone typed or pasted into a weight field to digits and at most one decimal separator.
    static func sanitizedDecimalInput(
        _ input: String,
        maximumFractionDigits: Int,
        decimalSeparator: String = Locale.current.decimalSeparator ?? ".",
        groupingSeparator: String = Locale.current.groupingSeparator ?? ","
    ) -> String {
        // Some keyboards and pasted texts have a point where the locale writes a comma.
        let acceptsPoint = decimalSeparator == ","
            && !input.contains(",")
            && !(groupingSeparator == "." && looksLikeThousandsGroupedWithPoints(input))

        var wholeDigits = ""
        var fractionDigits = ""
        var hasSeparator = false
        for character in input {
            if let digit = decimalDigit(character) {
                if !hasSeparator {
                    wholeDigits += digit
                } else if fractionDigits.count < maximumFractionDigits {
                    fractionDigits += digit
                }
            } else if String(character) == decimalSeparator || (acceptsPoint && character == ".") {
                hasSeparator = true
            }
        }

        guard hasSeparator, maximumFractionDigits > 0 else { return wholeDigits }
        return (wholeDigits.isEmpty ? "0" : wholeDigits) + decimalSeparator + fractionDigits
    }

    /// Whether the digits and points of the text are one to three digits followed by groups of exactly three: "1.005".
    /// "0.125" isn't: nobody writes a thousand with a leading zero.
    private static func looksLikeThousandsGroupedWithPoints(_ input: String) -> Bool {
        let groups = input
            .filter { $0 == "." || decimalDigit($0) != nil }
            .split(separator: ".", omittingEmptySubsequences: false)
        guard let first = groups.first, groups.count > 1 else { return false }
        return (1...3).contains(first.count) && decimalDigit(first[first.startIndex]) != "0"
            && groups.dropFirst().allSatisfy { $0.count == 3 }
    }

    /// "0" to "9" for a decimal digit of any script. Superscripts, fractions and the like are no digits here.
    private static func decimalDigit(_ character: Character) -> String? {
        guard character.unicodeScalars.first?.properties.numericType == .decimal,
              let value = character.unicodeScalars.first?.properties.numericValue
        else { return nil }
        return String(Int(value))
    }
}
