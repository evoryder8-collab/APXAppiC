import SwiftUI
import WidgetKit

@main
struct APEXWidgets: WidgetBundle {
    var body: some Widget {
        NextStepWidget()
        WaterWidget()
        WorkoutLiveActivity()
        CookLiveActivity()
    }
}

struct DayEntry: TimelineEntry {
    let date: Date
    var face: WidgetDay.Face?
}

/// Reads the file of the app. It holds every change of today and tomorrow, so nothing has to be asked again before the
/// app writes a new one.
struct DayTimeline: TimelineProvider {
    func placeholder(in context: Context) -> DayEntry { DayEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        completion(DayEntry(date: .now, face: WidgetDay.read(from: WidgetDay.file)?.face(at: .now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        let now = Date.now, day = WidgetDay.read(from: WidgetDay.file)
        let entries = ([now] + (day?.changes(after: now) ?? [])).map { DayEntry(date: $0, face: day?.face(at: $0)) }
        // Before the first unlock of the phone the file cannot be read yet, and the app has no reason to write it again.
        completion(Timeline(entries: entries, policy: day == nil ? .after(now + 900) : .never))
    }
}

struct NextStepWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "next-step", provider: DayTimeline()) { NextStepFace(face: $0.face) }
            .configurationDisplayName("Next step")
            .description("What to log now, with one tap.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
            // On a phone that stands on its charger everybody in the room could read what the person eats.
            .disfavoredLocations([.standBy], for: [.systemSmall])
    }
}

struct WaterWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "water", provider: DayTimeline()) { WaterFace(face: $0.face) }
            .configurationDisplayName("Water")
            .description("Today's water, and one tap for another glass.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}
