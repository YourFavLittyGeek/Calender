import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

// MARK: - Focus Live Activity: the desk lamp, outside the app
//
// The same room as FocusView, shrunk to what each surface allows:
// a warm lamp dot and Didot timer in the Dynamic Island, the full
// lamp card on the Lock Screen and in StandBy. The room stays dark
// in both themes — that is the point of the lamp — so colours here
// are fixed, restated from FocusView (the extension cannot see the
// app's Design.swift, and sharing it would mean sharing AppSettings
// too; restated tokens are the smaller change, as with the
// notification content extension).
//
// The countdown is `Text(timerInterval:)` /
// `ProgressView(timerInterval:)` wherever the session is running:
// iOS animates those itself, so the timer stays right with no
// updates from the app. While paused the frozen remaining time is
// drawn as plain text. Buttons are the shared App Intents; see
// FocusActivityShared.swift for how a tap reaches the real session.

private enum Lamp {
    static let light = Color(red: 1.0, green: 0.76, blue: 0.42)
    static let warmWhite = Color(red: 1.0, green: 0.96, blue: 0.90)
    /// The dark room behind the Lock Screen card.
    static let room = Color(red: 0.035, green: 0.028, blue: 0.022)

    static func didot(_ size: CGFloat) -> Font {
        .custom("Didot", size: size, relativeTo: .largeTitle)
    }

    /// Area colour from its stored hex ("#C96F2E"), lamp light when
    /// the task has no area or the hex does not parse.
    static func areaColor(hex: String?) -> Color {
        guard let hex else { return light }
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16)
        else { return light }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

struct FocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            // Lock Screen, and StandBy (which draws this same card,
            // larger — `activityFamily` says how much room there is).
            FocusLockScreenCard(context: context)
                .activityBackgroundTint(Lamp.room)
                .activitySystemActionForegroundColor(Lamp.light)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LampDot(context: context, size: 14)
                        .padding(.leading, 6)
                        .padding(.top, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    FocusTimerText(context: context, size: 30)
                        .padding(.trailing, 6)
                        .padding(.top, 2)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(context.attributes.taskTitle)
                            .font(.system(.subheadline, weight: .semibold))
                            .foregroundStyle(Lamp.warmWhite)
                            .lineLimit(1)
                        if let area = context.attributes.areaName {
                            Text(area)
                                .font(.system(.caption, weight: .medium))
                                .foregroundStyle(Lamp.light.opacity(0.85))
                                .lineLimit(1)
                        }
                    }
                    .padding(.top, 4)
                    // Island geometry is fixed; cap text, buttons
                    // stay 44pt circles with spoken labels.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        FocusProgressBar(context: context)
                        FocusButtons(context: context)
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 6)
                }
            } compactLeading: {
                LampDot(context: context, size: 10)
            } compactTrailing: {
                if context.state.isPaused {
                    Image(systemName: "pause")
                        .font(.system(size: 11, weight: .light))
                        .foregroundStyle(Lamp.light)
                } else {
                    FocusTimerText(context: context, size: 15)
                        .frame(maxWidth: 52)
                }
            } minimal: {
                // Several activities at once: just the lamp, ringed
                // by progress when there is room for the ring.
                ZStack {
                    FocusProgressRing(context: context)
                    LampDot(context: context, size: 7)
                }
            }
            .keylineTint(Lamp.areaColor(hex: context.attributes.areaColorHex))
        }
    }
}

// MARK: - Pieces

/// The lamp: a warm glowing dot, ringed faintly in the area colour,
/// dimmed while paused.
private struct LampDot: View {
    let context: ActivityViewContext<FocusActivityAttributes>
    var size: CGFloat

    var body: some View {
        Circle()
            .fill(context.state.isPaused
                ? Color.white.opacity(0.45) : Lamp.light)
            .frame(width: size, height: size)
            .overlay {
                Circle().strokeBorder(
                    Lamp.areaColor(hex: context.attributes.areaColorHex)
                        .opacity(0.55),
                    lineWidth: 1.5
                )
                .frame(width: size + 6, height: size + 6)
            }
            .shadow(
                color: context.state.isPaused
                    ? Color.clear : Lamp.light.opacity(0.55),
                radius: 5
            )
            .accessibilityLabel(context.state.isPaused ? "Focus paused" : "Focusing")
    }
}

/// Didot countdown. Running: `Text(timerInterval:)` so iOS ticks it
/// without the app. Paused: the frozen remaining time. Past the end
/// (working longer than planned is allowed) it rests at 0:00; the
/// stale date dims the activity half an hour after the end.
private struct FocusTimerText: View {
    let context: ActivityViewContext<FocusActivityAttributes>
    var size: CGFloat

    var body: some View {
        Group {
            if let end = context.state.endDate, !context.state.isPaused {
                // Clamp the start so an already-passed end is a
                // zero-length interval (0:00), never an invalid one.
                Text(
                    timerInterval: min(Date(), end)...end,
                    countsDown: true
                )
            } else {
                Text(Self.timeText(context.state.pausedRemaining))
            }
        }
        .font(Lamp.didot(size))
        .monospacedDigit()
        .foregroundStyle(Lamp.warmWhite)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    static func timeText(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Thin progress of lamp light. Running: a timer-interval progress
/// view over `end - planned ... end`, animated by iOS. Paused: the
/// frozen fraction.
private struct FocusProgressBar: View {
    let context: ActivityViewContext<FocusActivityAttributes>

    var body: some View {
        Group {
            if let end = context.state.endDate, !context.state.isPaused,
               context.state.plannedDuration > 0 {
                ProgressView(
                    timerInterval: end.addingTimeInterval(
                        -context.state.plannedDuration
                    )...end,
                    countsDown: false
                )
            } else {
                ProgressView(value: pausedFraction)
            }
        }
        .progressViewStyle(.linear)
        .tint(Lamp.light)
    }

    private var pausedFraction: Double {
        guard context.state.plannedDuration > 0 else { return 0 }
        return min(1, max(0,
            1 - context.state.pausedRemaining / context.state.plannedDuration
        ))
    }
}

/// The same progress as a ring, for the minimal Dynamic Island.
private struct FocusProgressRing: View {
    let context: ActivityViewContext<FocusActivityAttributes>

    var body: some View {
        Group {
            if let end = context.state.endDate, !context.state.isPaused,
               context.state.plannedDuration > 0 {
                ProgressView(
                    timerInterval: end.addingTimeInterval(
                        -context.state.plannedDuration
                    )...end,
                    countsDown: false
                )
            } else {
                ProgressView(
                    value: context.state.plannedDuration > 0
                        ? min(1, max(0, 1 - context.state.pausedRemaining
                            / context.state.plannedDuration))
                        : 0
                )
            }
        }
        .progressViewStyle(.circular)
        .tint(Lamp.light)
        .scaleEffect(0.62)
    }
}

/// Pause/resume, extend, finish — icon-only glass circles, the
/// consistent trio in fixed positions, mirroring in-app Focus.
/// No text: VoiceOver gets the names from the accessibility labels.
/// Each button is a shared App Intent; the tap updates this activity
/// at once and queues the command for the app (see the shared file).
private struct FocusButtons: View {
    let context: ActivityViewContext<FocusActivityAttributes>
    /// 44 on the Lock Screen and in the Island; StandBy, read
    /// across the room, gets the larger circle.
    var diameter: CGFloat = 44

    var body: some View {
        HStack(spacing: 14) {
            if context.state.isPaused {
                iconButton(
                    "Resume focus", symbol: "play", prominent: true,
                    intent: ToggleFocusPauseIntent()
                )
            } else {
                iconButton(
                    "Pause focus", symbol: "pause", prominent: false,
                    intent: ToggleFocusPauseIntent()
                )
            }
            iconButton(
                "Extend \(context.state.extendMinutes) minutes",
                symbol: "plus.circle", prominent: false,
                intent: ExtendFocusIntent()
            )
            iconButton(
                "Finish focus", symbol: "checkmark", prominent: true,
                intent: FinishFocusIntent()
            )
        }
    }

    private func iconButton(
        _ label: String, symbol: String, prominent: Bool,
        intent: some LiveActivityIntent
    ) -> some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.system(size: diameter * 0.42, weight: .light))
                .foregroundStyle(Lamp.warmWhite)
                .frame(width: diameter, height: diameter)
                .background(
                    prominent
                        ? Lamp.light.opacity(0.30) : Color.white.opacity(0.08),
                    in: Circle()
                )
                .overlay {
                    Circle().strokeBorder(
                        Color.white.opacity(prominent ? 0.45 : 0.18),
                        lineWidth: 1
                    )
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The Lock Screen / StandBy card: lamp glow over the dark room,
/// task and area on the left, Didot timer on the right, progress
/// and buttons under. StandBy's larger family gets larger type.
private struct FocusLockScreenCard: View {
    let context: ActivityViewContext<FocusActivityAttributes>
    @Environment(\.activityFamily) private var family

    private var isStandBy: Bool { family == .medium }

    var body: some View {
        VStack(spacing: isStandBy ? 16 : 12) {
            HStack(alignment: .center, spacing: 12) {
                LampDot(context: context, size: isStandBy ? 16 : 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.taskTitle)
                        .font(.system(
                            size: isStandBy ? 22 : 17, weight: .semibold
                        ))
                        .foregroundStyle(Lamp.warmWhite)
                        .lineLimit(1)
                    Text(statusText)
                        .font(.system(
                            size: isStandBy ? 15 : 12, weight: .medium
                        ))
                        .foregroundStyle(Lamp.light.opacity(0.85))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                FocusTimerText(
                    context: context, size: isStandBy ? 54 : 38
                )
            }
            FocusProgressBar(context: context)
            FocusButtons(context: context, diameter: isStandBy ? 56 : 44)
        }
        .padding(isStandBy ? 22 : 16)
        .background {
            // The lamp's pool of light, area-tinted halo behind it.
            ZStack {
                Lamp.room
                RadialGradient(
                    colors: [
                        Lamp.areaColor(hex: context.attributes.areaColorHex)
                            .opacity(0.16),
                        Color.clear,
                    ],
                    center: .topLeading, startRadius: 0, endRadius: 300
                )
                RadialGradient(
                    colors: [
                        Lamp.light.opacity(
                            context.state.isPaused ? 0.14 : 0.30
                        ),
                        Color.clear,
                    ],
                    center: .topLeading, startRadius: 0, endRadius: 230
                )
            }
        }
    }

    private var statusText: String {
        let state = context.state.isPaused ? "Paused" : "Focusing"
        if let area = context.attributes.areaName {
            return "\(state) · \(area)"
        }
        return state
    }
}
