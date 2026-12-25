import SwiftUI
import Domain
import Application

/// Focus, from the real session: a full-screen overlay with a live ring
/// and timer, pause/resume, +5 minutes and finish, minimizable to a
/// persistent pill. The timer is computed from the session's own
/// timestamps, so it stays right while the app is closed.
///
/// This is deliberately not a fake Dynamic Island. A Live Activity needs a
/// widget extension target, which is remaining work (see docs/app.md).
struct FocusOverlay: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: FocusSession
    let minimize: () -> Void

    private var taskTitle: String {
        model.taskRow(session.taskID)?.task.title ?? "Focus"
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = session.remaining(at: context.date)
            let focused = session.focused(at: context.date)
            let progress = session.plannedDuration > 0
                ? min(1, focused / session.plannedDuration) : 0

            VStack(spacing: 28) {
                HStack {
                    Button {
                        minimize()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.body.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Minimize focus")
                    Spacer()
                    TagPill(
                        text: session.isPaused ? "Paused" : "Focusing",
                        systemImage: session.isPaused ? "pause.fill" : "timer"
                    )
                }

                Spacer(minLength: 0)

                ZStack {
                    ProgressRing(
                        progress: progress,
                        color: .primary,
                        size: 240, lineWidth: 10
                    )
                    VStack(spacing: 6) {
                        Text(timeText(remaining))
                            .font(.system(size: 54, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: remaining))
                        Text(remaining > 0 ? "remaining" : "planned time done")
                            .font(.caption.monospaced())
                            .tracking(1.4)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(timeText(remaining)) remaining")

                VStack(spacing: 6) {
                    Text(taskTitle)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text("\(durationText(session.plannedDuration)) planned · \(durationText(focused)) focused")
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer(minLength: 0)

                HStack(spacing: 12) {
                    if session.isPaused {
                        focusButton("Resume", symbol: "play.fill", prominent: true) {
                            Task { await model.focus(.resume) }
                        }
                    } else {
                        focusButton("Pause", symbol: "pause.fill", prominent: false) {
                            Task { await model.focus(.pause) }
                        }
                    }
                    focusButton(
                        "+\(AppSettings.focusExtendMinutes) min",
                        symbol: "plus", prominent: false
                    ) {
                        Task {
                            await model.focus(
                                .extend(TimeInterval(AppSettings.focusExtendMinutes * 60))
                            )
                        }
                    }
                    focusButton("Finish", symbol: "checkmark", prominent: true) {
                        Task { await model.focus(.finish) }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.page.ignoresSafeArea())
            .overlay(alignment: .top) {
                AmbientGlow(color: glowColor)
                    .offset(y: -70)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var glowColor: Color {
        let row = model.taskRow(session.taskID)
        if let hex = model.category(row?.task.categoryID)?.colorHex
            ?? model.project(row?.task.projectID)?.colorHex {
            return Color.fill(hex: hex)
        }
        return .gray
    }

    private func focusButton(
        _ title: String, symbol: String, prominent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.subheadline.weight(.semibold))
                Text(title).font(.body.weight(.semibold))
            }
            .foregroundStyle(prominent ? Color.page : Color.primary)
            .padding(.horizontal, 18)
            .frame(minHeight: 52)
            .background(
                prominent ? AnyShapeStyle(Color.primary) : AnyShapeStyle(Color.pill),
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func timeText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The minimized focus session: a glass pill that stays above the rooms
/// until the session finishes. Tapping it brings the overlay back.
struct FocusPill: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: FocusSession
    let expand: () -> Void
    @State private var pulsing = false

    var body: some View {
        Button(action: expand) {
            HStack(spacing: 10) {
                Circle()
                    .fill(Color.primary)
                    .frame(width: 8, height: 8)
                    .scaleEffect(pulsing && !session.isPaused ? 1.35 : 1)
                    .opacity(pulsing && !session.isPaused ? 0.55 : 1)
                Text(model.taskRow(session.taskID)?.task.title ?? "Focus")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(timeText(session.remaining(at: context.date)))
                        .font(.subheadline.monospaced().weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: session.remaining(at: context.date)))
                }
                Image(systemName: session.isPaused ? "pause.fill" : "timer")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.hairlineStrong, lineWidth: 1) }
            .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 6)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Focus session running. Tap to open.")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
    }

    private func timeText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
