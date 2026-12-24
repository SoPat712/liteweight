// The home screen widget that shows how long ago the last workout was.

import CoreData
import os.log
import SwiftUI
import WidgetKit
import WorkoutDataKit

struct LastWorkoutWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.lastWorkout.rawValue, provider: LastWorkoutProvider()) { entry in
            LastWorkoutView(entry: entry)
        }
        .configurationDisplayName("Last Workout")
        .description("The number of days since the last workout.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Data

private struct FinishedWorkout {
    let start: Date
    let end: Date

    /// The newest finished workout in the database.
    static func newest() -> FinishedWorkout? {
        guard WorkoutDataStorage.shared.isLoaded else { return nil }

        // Only the two dates are read, not whole workouts.
        let request = NSFetchRequest<NSDictionary>(entityName: "Workout")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["start", "end"]
        request.predicate = NSPredicate(format: "isCurrentWorkout != YES AND start != nil AND end != nil")
        request.sortDescriptors = [NSSortDescriptor(key: "start", ascending: false)]
        request.fetchLimit = 1

        // WidgetKit may ask on any thread, so this can't use the main context.
        let context = WorkoutDataStorage.shared.persistentContainer.newBackgroundContext()
        return context.performAndWait {
            do {
                guard let row = try context.fetch(request).first,
                      let start = row["start"] as? Date,
                      let end = row["end"] as? Date
                else { return nil }
                return FinishedWorkout(start: start, end: end)
            } catch {
                os_log("Could not fetch the last workout: %{public}@", log: .widgets, type: .error, error.localizedDescription)
                return nil
            }
        }
    }

    /// A made-up workout two days before `date`.
    static func sample(before date: Date) -> FinishedWorkout {
        let start = Calendar.current.date(byAdding: .day, value: -2, to: date) ?? date
        return FinishedWorkout(start: start, end: start.addingTimeInterval(72 * 60))
    }

    /// Calendar days from the workout to `date`: a workout yesterday evening is one day ago this morning.
    func daysAgo(at date: Date, calendar: Calendar = .current) -> Int {
        let workoutDay = calendar.startOfDay(for: start)
        // Counted to noon: where the clocks change at midnight, a day starts at 1:00, less than a full day before the next.
        let noon = calendar.startOfDay(for: date).addingTimeInterval(12 * 60 * 60)
        let days = calendar.dateComponents([.day], from: workoutDay, to: noon).day ?? 0
        // A workout in the future comes from a changed clock.
        return max(0, days)
    }

    func durationText(width: Duration.UnitsFormatStyle.UnitWidth) -> String {
        Duration.seconds(max(0, end.timeIntervalSince(start)))
            .formatted(.units(allowed: [.hours, .minutes], width: width, fractionalPart: .hide(rounded: .down)))
    }
}

// MARK: - Timeline

private struct LastWorkoutEntry: TimelineEntry {
    let date: Date
    let workout: FinishedWorkout?
}

private struct LastWorkoutProvider: TimelineProvider {
    func placeholder(in context: Context) -> LastWorkoutEntry {
        entry(showsSample: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (LastWorkoutEntry) -> Void) {
        completion(entry(showsSample: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LastWorkoutEntry>) -> Void) {
        let entry = entry(showsSample: false)
        // The number of days changes at midnight.
        let midnight = Calendar.current.dateInterval(of: .day, for: entry.date)?.end
            ?? entry.date.addingTimeInterval(24 * 60 * 60)
        completion(Timeline(entries: [entry], policy: .after(midnight)))
    }

    private func entry(showsSample: Bool) -> LastWorkoutEntry {
        let now = Date()
        return LastWorkoutEntry(date: now, workout: .newest() ?? (showsSample ? .sample(before: now) : nil))
    }
}

// MARK: - View

private struct LastWorkoutView: View {
    let entry: LastWorkoutEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Last Workout", systemImage: "figure.strengthtraining.traditional")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(headline)
                .font(.liteweightMetric(.title2))
                .foregroundStyle((daysAgo ?? 0) > 1 ? LiteweightTheme.metricTime : LiteweightTheme.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            detail
                .font(.caption)
                .foregroundStyle(LiteweightTheme.secondaryText)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSentence)
        .widgetURL(DeepLink.url(for: .startWorkout))
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var daysAgo: Int? {
        entry.workout?.daysAgo(at: entry.date)
    }

    private var headline: String {
        switch daysAgo {
        case nil: "—"
        case 0: "Today"
        case 1: "Yesterday"
        case let days?: "\(days) days"
        }
    }

    private var detail: Text {
        guard let workout = entry.workout else { return Text("No workouts logged yet.") }
        let duration = Text(workout.durationText(width: .narrow))
            .font(.liteweightMetric(.caption, weight: .semibold))
            .foregroundStyle(LiteweightTheme.metricTime)
        return Text("\(duration) · \(workout.start.formatted(.dateTime.month(.abbreviated).day()))")
    }

    private var spokenSentence: String {
        guard let workout = entry.workout, let daysAgo else { return "No workouts logged yet." }
        let day = switch daysAgo {
        case 0: "today"
        case 1: "yesterday"
        default: "\(daysAgo) days ago"
        }
        let date = workout.start.formatted(.dateTime.month(.wide).day())
        return "The last workout was \(day), on \(date), and took \(workout.durationText(width: .wide))."
    }
}

// MARK: - Previews

#Preview("With a workout", as: .systemSmall) {
    LastWorkoutWidget()
} timeline: {
    LastWorkoutEntry(date: Date(), workout: .sample(before: Date()))
}

#Preview("Without a workout", as: .systemSmall) {
    LastWorkoutWidget()
} timeline: {
    LastWorkoutEntry(date: Date(), workout: nil)
}
