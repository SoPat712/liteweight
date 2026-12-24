//
//  LiteweightChartKit.swift
//  liteweight
//

import SwiftUI
import Charts

/// One look for every Swift Chart, modeled on the Health app: a caption, a large value and a
/// date range above the plot, values on a trailing axis with hairline gridlines, and small date
/// labels below. Selecting a mark rewrites the header instead of floating a callout over the data.
struct LiteweightChartHeader: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let caption: String
    let value: Text
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption)
                .font(.caption.weight(.semibold))
                .foregroundStyle(LiteweightTheme.secondaryText)
                .textCase(.uppercase)
            value
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(LiteweightTheme.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

enum LiteweightChartText {
    /// The header's large number in its metric color, with the unit small and secondary.
    static func value(_ number: String, unit: String? = nil, tint: Color, style: Font.TextStyle = .title2) -> Text {
        let main = Text(number).font(.liteweightMetric(style, weight: .bold)).foregroundColor(tint)
        guard let unit, !unit.isEmpty else { return main }
        return main + Text(" " + unit).font(.subheadline.weight(.semibold)).foregroundColor(LiteweightTheme.secondaryText)
    }

    /// "Oct 3 – Nov 2", or a single date when both ends fall on the same day.
    static func range(_ start: Date, _ end: Date) -> String {
        if Calendar.current.isDate(start, inSameDayAs: end) {
            return start.formatted(.dateTime.month(.abbreviated).day().year())
        }
        let sameYear = Calendar.current.isDate(start, equalTo: end, toGranularity: .year)
        let first = sameYear ? start.formatted(.dateTime.month(.abbreviated).day()) : start.formatted(.dateTime.month(.abbreviated).day().year())
        return first + " – " + end.formatted(.dateTime.month(.abbreviated).day().year())
    }
}

/// The vertical rule under the finger while scrubbing.
struct LiteweightChartSelectionRule: ChartContent {
    let date: Date

    var body: some ChartContent {
        RuleMark(x: .value("Selected", date))
            .lineStyle(StrokeStyle(lineWidth: 1))
            .foregroundStyle(LiteweightTheme.secondaryText.opacity(0.45))
    }
}

/// Marks a chart dims when another one is selected.
enum LiteweightChartEmphasis {
    static let dimmed = 0.4
    static func opacity(isSelected: Bool, hasSelection: Bool) -> Double {
        !hasSelection || isSelected ? 1 : dimmed
    }
}

extension View {
    /// Values on the trailing edge with hairline gridlines, as in Health.
    func liteweightValueAxis(_ values: AxisMarkValues = .automatic(desiredCount: 3), label: @escaping (Double) -> String) -> some View {
        chartYAxis {
            AxisMarks(position: .trailing, values: values) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(LiteweightTheme.outline)
                AxisValueLabel {
                    if let raw = value.as(Double.self) {
                        Text(label(raw))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(LiteweightTheme.secondaryText)
                    }
                }
            }
        }
    }

    /// The same axis at explicit tick values, for charts that pick round steps themselves.
    func liteweightValueAxis(ticks: [Double], label: @escaping (Double) -> String) -> some View {
        chartYAxis {
            AxisMarks(position: .trailing, values: ticks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(LiteweightTheme.outline)
                AxisValueLabel {
                    if let raw = value.as(Double.self) {
                        Text(label(raw))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(LiteweightTheme.secondaryText)
                    }
                }
            }
        }
    }

    /// Small dates under the plot, with a faint guide at each label.
    func liteweightDateAxis(_ values: AxisMarkValues = .automatic(desiredCount: 4), format: Date.FormatStyle) -> some View {
        chartXAxis {
            AxisMarks(values: values) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(LiteweightTheme.outline)
                AxisValueLabel(anchor: .topLeading) {
                    if let date = value.as(Date.self) {
                        Text(date, format: format)
                            .font(.caption2)
                            .foregroundStyle(LiteweightTheme.secondaryText)
                    }
                }
            }
        }
    }
}
