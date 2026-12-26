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
// are the shared fixed lamp tokens (DesignTokensShared.swift,
// compiled into this target; app-only Design.swift stays unshared
// because it reads AppSettings).
//
// The countdown is `Text(timerInterval:)` /
// `ProgressView(timerInterval:)` wherever the session is running:
// iOS animates those itself, so the timer stays right with no
// updates from the app. While paused the frozen remaining time is
// drawn as plain text. Buttons are the shared App Intents; see
// FocusActivityShared.swift for how a tap reaches the real session.

struct FocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            // Lock Screen, and StandBy (which draws this same card,
            // larger — `activityFamily` says how much room there is).
            FocusLockScreenCard(context: context)
                .activityBackgroundTint(Color.lampRoom)
                .activitySystemActionForegroundColor(Color.lamp)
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
                            .foregroundStyle(Color.warmWhite)
                            .lineLimit(1)
                        if let area = context.attributes.areaName {
                            Text(area)
                                .font(.system(.caption, weight: .medium))
                                .foregroundStyle(Color.lamp.opacity(0.85))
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
                        .font(TypeScale.icon(11))
                        .foregroundStyle(Color.lamp)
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
            .keylineTint((context.attributes.areaColorHex.map { Color.fill(hex: $0) } ?? Color.lamp))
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
                ? Color.white.opacity(0.45) : Color.lamp)
            .frame(width: size, height: size)
            .overlay {
                Circle().strokeBorder(
                    (context.attributes.areaColorHex.map { Color.fill(hex: $0) } ?? Color.lamp)
                        .opacity(0.55),
                    lineWidth: 1.5
                )
                .frame(width: size + 6, height: size + 6)
            }
            .shadow(
                color: context.state.isPaused
                    ? Color.clear : Color.lamp.opacity(0.55),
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
        // Didot at display sizes; the compact island (15pt) is
        // below the 28pt floor, so it takes mono SF instead.
        .font(size >= 28 ? TypeScale.display(size)
              : TypeScale.mono(size, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(Color.warmWhite)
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
        .tint(Color.lamp)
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
        .tint(Color.lamp)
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
                .font(TypeScale.icon(diameter * 0.42))
                .foregroundStyle(Color.warmWhite)
                .frame(width: diameter, height: diameter)
                .background(
                    prominent
                        ? Color.lamp.opacity(0.30) : Color.white.opacity(0.08),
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
                        .foregroundStyle(Color.warmWhite)
                        .lineLimit(1)
                    Text(statusText)
                        .font(.system(
                            size: isStandBy ? 15 : 12, weight: .medium
                        ))
                        .foregroundStyle(Color.lamp.opacity(0.85))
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
                Color.lampRoom
                RadialGradient(
                    colors: [
                        (context.attributes.areaColorHex.map { Color.fill(hex: $0) } ?? Color.lamp)
                            .opacity(0.16),
                        Color.clear,
                    ],
                    center: .topLeading, startRadius: 0, endRadius: 300
                )
                RadialGradient(
                    colors: [
                        Color.lamp.opacity(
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
