import SwiftUI
import WidgetKit
import AppIntents

// MARK: - Control Center controls (iOS 18)
//
// Three tap tiles — buttons already, so no swipe here, by the
// same rule as the Shortcuts tiles. They read the same
// WidgetSnapshot as the home widgets (the app reloads controls
// with timelines on every snapshot change) and act through the
// same queues: Capture and Today open the app and leave a
// PendingUIRequest RootView consumes; Focus pauses/resumes a
// running session in place (the lamp widget's command) or, idle,
// opens the app and queues the start — never a faked timer.
// Stale/absent snapshot: Capture still opens capture; Today and
// Focus say Calender needs opening rather than showing
// yesterday's count. See docs/shortcuts-design.md.

/// Capture tile tap: open the app onto quick capture.
struct OpenCaptureControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Task"
    static var isDiscoverable: Bool { false }
    static var openAppWhenRun: Bool { true }

    init() {}

    func perform() async throws -> some IntentResult {
        PendingUIRequest.post(.capture)
        return .result()
    }
}

/// Today tile tap: open the app onto the Today room.
struct OpenTodayControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Today"
    static var isDiscoverable: Bool { false }
    static var openAppWhenRun: Bool { true }

    init() {}

    func perform() async throws -> some IntentResult {
        PendingUIRequest.post(.today)
        return .result()
    }
}

struct CaptureControl: ControlWidget {
    static let kind = "CalenderCaptureControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenCaptureControlIntent()) {
                Label("Capture", systemImage: "plus.circle")
            }
        }
        .displayName("Capture")
        .description("Open Calender quick capture.")
    }
}

/// Open count for the Today tile; -1 when the snapshot is absent
/// or yesterday's, so the tile never shows a stale number.
struct TodayControlValueProvider: ControlValueProvider {
    var previewValue: Int { 5 }

    func currentValue() async throws -> Int {
        ShortcutCommands.currentSnapshot?.openCount ?? -1
    }
}

struct TodayControl: ControlWidget {
    static let kind = "CalenderTodayControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: Self.kind, provider: TodayControlValueProvider()
        ) { openCount in
            ControlWidgetButton(action: OpenTodayControlIntent()) {
                if openCount < 0 {
                    Label("Today", systemImage: "sun.max")
                } else if openCount == 0 {
                    Label("All done", systemImage: "checkmark.circle")
                } else {
                    // The desk-page ring, as a gauge: fraction done
                    // around the sun, count in the words.
                    Gauge(
                        value: ShortcutCommands.currentSnapshot?
                            .doneFraction ?? 0
                    ) {
                        Image(systemName: "sun.max")
                    }
                    Text("\(openCount) left")
                }
            }
        }
        .displayName("Today")
        .description("Tasks left today; tap opens the Today room.")
    }
}

/// Whether a focus session is active, for the Focus tile.
struct FocusControlValueProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        ShortcutCommands.currentSnapshot?.focus.isActive ?? false
    }
}

struct FocusControl: ControlWidget {
    static let kind = "CalenderFocusControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: Self.kind, provider: FocusControlValueProvider()
        ) { isActive in
            let snapshot = ShortcutCommands.currentSnapshot
            if isActive {
                // Running/paused: tap pauses or resumes in place,
                // the lamp widget's command; app stays closed.
                ControlWidgetButton(action: ToggleWidgetFocusIntent()) {
                    Label(
                        snapshot?.focus.isPaused == true
                            ? "Resume Focus" : "Pause Focus",
                        systemImage: snapshot?.focus.isPaused == true
                            ? "play.circle" : "pause.circle"
                    )
                }
            } else {
                // Idle: tap opens the app and queues the start on
                // the next task, exactly like the lamp's play.
                ControlWidgetButton(action: StartWidgetFocusIntent(
                    taskID: snapshot?.focus.nextTaskID
                )) {
                    Label("Focus", systemImage: "scope")
                }
            }
        }
        .displayName("Focus")
        .description("Start Focus on the next task, or pause and resume it.")
    }
}
