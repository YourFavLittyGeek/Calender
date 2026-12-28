import SwiftUI
import WidgetKit

// MARK: - Watch complications
//
// Ring, Focus and Capture. Tap opens the watch app on the
// matching page (desk / next / capture dictation) — complications
// are buttons, so they tap; the swipe lives on the Next page.
//
// Data is the last snapshot the watch app received from the
// phone, kept in the shared App Group (WatchLocalStore). Stale
// or absent: the complication says so instead of showing
// yesterday's count. The watch app reloads these timelines when
// a fresh snapshot lands or an optimistic swipe changes it;
// entries also roll at midnight so staleness appears on time.

struct WatchEntry: TimelineEntry {
    var date: Date
    var snapshot: WatchSnapshot?

    var fresh: WatchSnapshot? {
        guard let snapshot, !snapshot.isStale(on: date) else {
            return nil
        }
        return snapshot
    }

    /// Settings → Design on the phone; also right on a later day.
    var isGlow: Bool { snapshot?.isGlow == true }
}

struct WatchProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchEntry {
        WatchEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(
        in context: Context,
        completion: @escaping (WatchEntry) -> Void
    ) {
        completion(WatchEntry(
            date: Date(), snapshot: WatchLocalStore.snapshot
        ))
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<WatchEntry>) -> Void
    ) {
        let now = Date()
        let midnight = Calendar.current.startOfDay(for: now)
            .addingTimeInterval(86_400)
        let snapshot = WatchLocalStore.snapshot
        completion(Timeline(
            entries: [
                WatchEntry(date: now, snapshot: snapshot),
                WatchEntry(date: midnight, snapshot: snapshot),
            ],
            policy: .after(midnight)
        ))
    }
}

/// Ring with % centred inside its own frame.
struct ComplicationRing: View {
    var fraction: Double
    var label: String
    var isGlow = false

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Circle()
                .stroke(Color.white.opacity(0.25), lineWidth: 3.5)
                .padding(2)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(
                    isGlow ? GlowColor.litTop : Color.watchGreen,
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(2)
            Text(label)
                .font(isGlow ? .outfit(17) : .system(size: 13, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

// MARK: Ring

struct RingComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "CalenderWatchRing", provider: WatchProvider()
        ) { entry in
            RingView(entry: entry)
                .containerBackground(.clear, for: .widget)
                .widgetURL(WatchLink.deskURL)
        }
        .configurationDisplayName("Today Ring")
        .description("How much of today is done. Tap for the desk page.")
        .supportedFamilies([
            .accessoryCircular, .accessoryRectangular, .accessoryInline,
        ])
    }
}

struct RingView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchEntry

    /// Glow counts what is left, Paper shows how much is done.
    private func label(_ snapshot: WatchSnapshot, _ percent: Int) -> String {
        if snapshot.openCount == 0, snapshot.totalCount > 0 { return "✓" }
        return entry.isGlow ? "\(snapshot.openCount)" : "\(percent)%"
    }

    var body: some View {
        if let snapshot = entry.fresh {
            let percent = Int(
                (snapshot.doneFraction * 100).rounded()
            )
            switch family {
            case .accessoryRectangular:
                HStack(spacing: 8) {
                    ComplicationRing(
                        fraction: snapshot.doneFraction,
                        label: label(snapshot, percent),
                        isGlow: entry.isGlow
                    )
                    .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(snapshot.openCount) left")
                            .font(.headline)
                            .monospacedDigit()
                        // Without a title only because titles are
                        // hidden: then there is still a next task.
                        Text(snapshot.nextItem.map { $0.title ?? "Next task" }
                            ?? (snapshot.totalCount == 0
                                ? "Nothing planned" : "All done"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            case .accessoryInline:
                Text("\(percent)% · \(snapshot.openCount) left")
                    .monospacedDigit()
            default:
                ComplicationRing(
                    fraction: snapshot.doneFraction,
                    label: label(snapshot, percent),
                    isGlow: entry.isGlow
                )
            }
        } else {
            switch family {
            case .accessoryRectangular:
                HStack(spacing: 8) {
                    ComplicationRing(fraction: 0, label: "—")
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Calender")
                            .font(.headline)
                        Text("Open iPhone app")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            case .accessoryInline:
                Text("Calender — open iPhone")
            default:
                ComplicationRing(fraction: 0, label: "—")
            }
        }
    }
}

// MARK: Focus

struct FocusComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "CalenderWatchFocus", provider: WatchProvider()
        ) { entry in
            FocusView(entry: entry)
                .containerBackground(.clear, for: .widget)
                .widgetURL(WatchLink.focusURL)
        }
        .configurationDisplayName("Focus")
        .description("Start Focus on the next task, or see the running session. Tap to open.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

struct FocusView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchEntry

    private var amber: Color { entry.isGlow ? GlowColor.link : Color.watchAmber }
    private var symbol: String { entry.isGlow ? "clock" : "scope" }

    var body: some View {
        let focus = entry.fresh?.focus
        switch family {
        case .accessoryRectangular:
            HStack(spacing: 8) {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: focus?.isActive == true
                        ? (focus?.isPaused == true ? "pause" : symbol)
                        : symbol)
                        .font(TypeScale.icon(18))
                        .foregroundStyle(amber)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    if let focus, focus.isActive {
                        if focus.isPaused {
                            Text("Paused")
                                .font(.headline)
                        } else if let end = focus.endDate {
                            Text(
                                timerInterval: Date()...end,
                                countsDown: true
                            )
                            .font(.headline)
                            .monospacedDigit()
                        }
                        Text(focus.taskTitle ?? "Focus")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let focus, focus.nextTaskID != nil {
                        Text("Focus \(focus.startMinutes)m")
                            .font(.headline)
                            .monospacedDigit()
                        Text(focus.nextTaskTitle ?? "Next task")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Focus")
                            .font(.headline)
                        Text(entry.fresh == nil
                            ? "Open iPhone app" : "Nothing to focus")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
        default:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: focus?.isActive == true
                    && focus?.isPaused == true ? "pause" : symbol)
                    .font(TypeScale.icon(20))
                    .foregroundStyle(amber)
            }
        }
    }
}

// MARK: Capture

struct CaptureComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "CalenderWatchCapture", provider: WatchProvider()
        ) { entry in
            CaptureView(entry: entry)
                .containerBackground(.clear, for: .widget)
                .widgetURL(WatchLink.captureURL)
        }
        .configurationDisplayName("Capture")
        .description("Dictate a task. Tap to capture.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

struct CaptureView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchEntry

    var body: some View {
        switch family {
        case .accessoryRectangular:
            HStack(spacing: 8) {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "mic")
                        .font(TypeScale.icon(18))
                        .foregroundStyle(entry.isGlow ? GlowColor.link : Color.primary)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Capture")
                        .font(.headline)
                    Text("Dictate a task")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        default:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "mic")
                    .font(TypeScale.icon(20))
                    .foregroundStyle(entry.isGlow ? GlowColor.link : Color.primary)
            }
        }
    }
}

@main
struct CalenderWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        RingComplication()
        FocusComplication()
        CaptureComplication()
    }
}
