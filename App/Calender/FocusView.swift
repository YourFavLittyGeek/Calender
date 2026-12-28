import SwiftUI
import AVFoundation
import Domain
import Application

/// Focus, from the real session, under a desk lamp: a dark ambient room
/// with a warm glow breathing slowly behind Didot timer numerals and a
/// thin progress arc, pause/resume, extend and finish as icon-only
/// glass circles (the consistent trio, as on the Live Activity),
/// minimizable to a persistent pill. The timer is computed from
/// the session's own timestamps, so it stays right while the app is
/// closed. The room is dark in both themes — that is the point of the
/// lamp — so the overlay forces the dark color scheme for its materials
/// and semantic colors. The glow holds still under Reduce Motion or the
/// app's own Reduce Animation setting, and dims while paused.
///
/// This is deliberately not a fake Dynamic Island. The real one is
/// the Live Activity in the CalenderWidgets extension (same lamp,
/// Didot timer, pause/extend/finish buttons), driven from the
/// session by FocusLiveActivity.swift; this overlay is its in-app
/// room. See docs/live-activity-design.md.
struct FocusOverlay: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppSettings.reduceAnimationKey) private var reduceAnimation = false
    @Environment(\.colorScheme) private var scheme
    let session: FocusSession
    let minimize: () -> Void

    /// Restarts the sound watch when the session's shape changes
    /// (extend, pause, resume), not just its identity.
    private var soundWatchID: String {
        "\(session.id)-\(session.plannedDuration)-\(session.stretches.count)"
            + "-\(session.runningSince?.timeIntervalSinceReferenceDate ?? 0)"
    }
    @State private var breathing = false

    /// Either calm setting stills the lamp.
    private var calm: Bool { reduceMotion || reduceAnimation }

    private var taskTitle: String {
        model.taskRow(session.taskID)?.task.title ?? "Focus"
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = session.remaining(at: context.date)
            let focused = session.focused(at: context.date)
            let progress = session.plannedDuration > 0
                ? min(1, focused / session.plannedDuration) : 0

            if Look.isGlow {
                glowRoom(remaining: remaining, focused: focused, progress: progress)
            } else {
            VStack(spacing: Spacing.section) {
                HStack {
                    Button {
                        minimize()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(TypeScale.bodySemibold)
                            .foregroundStyle(Color.warmWhite)
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay {
                                Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Minimize focus")
                    Spacer()
                    statusPill
                }

                Spacer(minLength: 0)

                ZStack {
                    progressArc(progress)
                    VStack(spacing: 8) {
                        // Didot ships with iOS; if unavailable the system
                        // font substitutes. No tabular figures, so a fixed
                        // centered frame keeps the numerals from shifting
                        // as digits change width.
                        Text(timeText(remaining))
                            .font(TypeScale.display(76))
                            .monospacedDigit()
                            .foregroundStyle(Color.warmWhite)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: 230)
                            .contentTransition(.numericText(value: remaining))
                        Text(remaining > 0 ? "remaining" : "planned time done")
                            .font(TypeScale.micro)
                            .tracking(1.4)
                            .textCase(.uppercase)
                            .foregroundStyle(Color.lamp.opacity(0.85))
                    }
                }
                .background { lampGlow }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(timeText(remaining)) remaining")

                VStack(spacing: 6) {
                    Text(taskTitle)
                        .font(TypeScale.title)
                        .foregroundStyle(Color.warmWhite)
                        .multilineTextAlignment(.center)
                    Text("\(durationText(session.plannedDuration)) planned · \(durationText(focused)) focused")
                        .font(TypeScale.mono(14))
                        .foregroundStyle(Color.white.opacity(0.60))
                        .monospacedDigit()
                }

                Spacer(minLength: 0)

                HStack(spacing: Spacing.l) {
                    if session.isPaused {
                        focusButton("Resume focus", symbol: "play", prominent: true) {
                            Task { await model.focus(.resume) }
                        }
                    } else {
                        focusButton("Pause focus", symbol: "pause", prominent: false) {
                            Task { await model.focus(.pause) }
                        }
                    }
                    focusButton(
                        "Extend \(AppSettings.focusExtendMinutes) minutes",
                        symbol: "plus.circle", prominent: false
                    ) {
                        Task {
                            await model.focus(
                                .extend(TimeInterval(AppSettings.focusExtendMinutes * 60))
                            )
                        }
                    }
                    focusButton("Finish focus", symbol: "checkmark", prominent: true) {
                        Task { await model.focus(.finish) }
                    }
                }
            }
            .padding(.horizontal, Spacing.xxl)
            .padding(.vertical, Spacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { roomBackground }
            }
        }
        // The lamp is always in a dark room; the Glow design follows the app.
        .environment(\.colorScheme, Look.isGlow ? scheme : .dark)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
        .task(id: soundWatchID) {
            // End-of-focus sound: watch the planned end arrive.
            // Only while the app is in front (overlay or pill);
            // there is no background sound, and the Live Activity
            // is what carries the end on the Lock Screen.
            while !Task.isCancelled {
                FocusEndSoundPlayer.shared.observe(session: session, at: Date())
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onAppear { startBreathing() }
        .onChange(of: calm) { _, isCalm in
            if isCalm {
                withAnimation(nil) { breathing = false }
            } else {
                startBreathing()
            }
        }
    }

    // MARK: In the Glow design

    /// The glow becomes the ring; the buttons are the ones of the bar.
    private func glowRoom(remaining: TimeInterval, focused: TimeInterval, progress: Double) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: minimize) {
                    Image(systemName: "chevron.down")
                        .font(TypeScale.icon(20))
                        .foregroundStyle(Color.ink)
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(GlowFlatButtonStyle(radius: 17))
                .accessibilityLabel("Minimize focus")
                Spacer()
                Text(session.isPaused ? "Paused" : "Focusing")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.trailing, 6)
            }
            Spacer(minLength: Spacing.l)
            glowDial(remaining: remaining, progress: progress)
            VStack(spacing: 6) {
                Text(taskTitle)
                    .font(TypeScale.display(38))
                    .tracking(-1.4)
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                Text("\(durationText(session.plannedDuration)) planned, \(durationText(focused)) focused")
                    .font(TypeScale.subhead)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
            }
            .padding(.top, 44)
            Spacer(minLength: Spacing.l)
            glowKeys
        }
        .padding(.horizontal, Spacing.xxl)
        .padding(.vertical, Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { PageBackground() }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func glowDial(remaining: TimeInterval, progress: Double) -> some View {
        let light = LinearGradient(colors: [GlowColor.litTop, GlowColor.litBottom], startPoint: .top, endPoint: .bottom)
        return ZStack {
            GlowRaised(radius: 160).frame(width: 320, height: 320)
            GlowSunken(radius: 141).frame(width: 282, height: 282)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(light, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: GlowColor.halo, radius: 8)
                .frame(width: 262, height: 262)
                .opacity(session.isPaused ? 0.45 : 1)
                .animation(Motion.number(reduceMotion: reduceMotion), value: progress)
                .accessibilityHidden(true)
            VStack(spacing: 2) {
                Text(timeText(remaining))
                    .font(.custom(TypeScale.GlowWeight.extraLight.rawValue, fixedSize: 76))
                    .tracking(-3)
                    .monospacedDigit()
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: 214)
                    .contentTransition(.numericText(value: remaining))
                Text(remaining > 0 ? "remaining" : "planned time done")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(timeText(remaining)) remaining")
    }

    private var glowKeys: some View {
        let step = AppSettings.focusExtendMinutes
        return HStack(spacing: 0) {
            if session.isPaused {
                glowKey("Resume", "play", spoken: "Resume focus") { await model.focus(.resume) }
            } else {
                glowKey("Pause", "pause", spoken: "Pause focus") { await model.focus(.pause) }
            }
            glowKey("\(step) min", "plus", spoken: "Extend \(step) minutes") {
                await model.focus(.extend(TimeInterval(step * 60)))
            }
            glowKey("Finish", "checkmark", spoken: "Finish focus") { await model.focus(.finish) }
        }
        .padding(7)
        .frame(maxWidth: 320)
        .background { GlowRaised(radius: 32, depth: .card) }
    }

    private func glowKey(
        _ title: String, _ symbol: String, spoken: String, action: @escaping () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            VStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(TypeScale.icon(21))
                    .frame(height: 24)
                Text(title).font(TypeScale.caption).lineLimit(1)
            }
            .foregroundStyle(Color.ink)
            .frame(maxWidth: .infinity, minHeight: 70)
        }
        .buttonStyle(GlowFlatButtonStyle(radius: 25))
        .accessibilityLabel(spoken)
    }

    // MARK: The lamp

    /// The dark room: warm near-black, vignetted at the edges so the
    /// lamp's pool of light is the only bright thing in it.
    private var roomBackground: some View {
        ZStack {
            Color.lampRoom
            RadialGradient(
                colors: [Color.clear, Color.black.opacity(0.55)],
                center: .center, startRadius: 180, endRadius: 560
            )
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// The lamp itself: a warm radial glow behind the timer, breathing
    /// on a slow scale/opacity cycle, with a fainter halo tinted by the
    /// task's area or project color. Static (mid-breath) when calm,
    /// dimmed while paused. Sized in a background so it never affects
    /// layout.
    private var lampGlow: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(
                    colors: [glowColor.opacity(0.20), Color.clear],
                    center: .center, startRadius: 0, endRadius: 260
                ))
                .frame(width: 520, height: 520)
            Circle()
                .fill(RadialGradient(
                    colors: [
                        Color.lamp.opacity(0.35),
                        Color.lamp.opacity(0.14),
                        Color.clear,
                    ],
                    center: .center, startRadius: 0, endRadius: 230
                ))
                .frame(width: 460, height: 460)
                .scaleEffect(breathing ? 1.10 : 1.0)
                .opacity(breathing ? 1.0 : 0.72)
        }
        .opacity(session.isPaused ? 0.45 : 1)
        .animation(.easeInOut(duration: 0.6), value: session.isPaused)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func startBreathing() {
        guard !calm, !breathing else { return }
        withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) {
            breathing = true
        }
    }

    /// A thin arc of lamp light around the numerals; the unlit remainder
    /// is a faint white track.
    private func progressArc(_ progress: Double) -> some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.14), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(
                    Color.lamp,
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: Color.lamp.opacity(0.35), radius: 6)
                .animation(Motion.number(reduceMotion: reduceMotion), value: progress)
        }
        .frame(width: 272, height: 272)
        .accessibilityHidden(true)
    }

    private var statusPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(session.isPaused ? Color.white.opacity(0.45) : Color.lamp)
                .frame(width: 7, height: 7)
                .shadow(
                    color: session.isPaused ? Color.clear : Color.lamp.opacity(0.35),
                    radius: 5
                )
            Image(systemName: session.isPaused ? "pause" : "timer")
                .font(TypeScale.micro)
            Text(session.isPaused ? "Paused" : "Focusing")
                .font(TypeScale.caption)
                .lineLimit(1)
        }
        .foregroundStyle(Color.white.opacity(0.85))
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1) }
    }

    private var glowColor: Color {
        let row = model.taskRow(session.taskID)
        if let hex = model.category(row?.task.categoryID)?.colorHex
            ?? model.project(row?.task.projectID)?.colorHex {
            return Color.fill(hex: hex)
        }
        return .gray
    }

    /// An icon-only glass circle on the dark room — the consistent
    /// trio (pause/play · extend · finish), same positions and
    /// symbols as the Live Activity. No text; VoiceOver gets the
    /// name from the accessibility label. Prominent actions carry
    /// more of the lamp's warmth in the glass; the rest stay clear.
    private func focusButton(
        _ label: String, symbol: String, prominent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(TypeScale.icon(22))
                .foregroundStyle(Color.warmWhite)
                .frame(width: 56, height: 56)
                .background(.ultraThinMaterial, in: Circle())
                .overlay {
                    Circle().fill(
                        prominent ? Color.lamp.opacity(0.30) : Color.white.opacity(0.05)
                    )
                }
                .overlay {
                    Circle().strokeBorder(
                        Color.white.opacity(prominent ? 0.45 : 0.18), lineWidth: 1
                    )
                }
                .shadow(
                    color: prominent ? Color.lamp.opacity(0.35) : Color.black.opacity(0.30),
                    radius: 12, x: 0, y: 4
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func timeText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The minimized focus session: a dark glass pill lit by the same lamp —
/// a warm glowing dot and Didot time — that stays above the rooms until
/// the session finishes. Tapping it brings the overlay back.
struct FocusPill: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppSettings.reduceAnimationKey) private var reduceAnimation = false
    let session: FocusSession
    let expand: () -> Void

    private var soundWatchID: String {
        "\(session.id)-\(session.plannedDuration)-\(session.stretches.count)"
            + "-\(session.runningSince?.timeIntervalSinceReferenceDate ?? 0)"
    }
    @State private var pulsing = false
    @Environment(\.colorScheme) private var scheme

    /// Raised, with a lit dot.
    private var glowLabel: some View {
        HStack(spacing: 11) {
            Circle()
                .fill(session.isPaused ? Color.secondaryText : GlowColor.litBottom)
                .frame(width: 8, height: 8)
                .shadow(color: session.isPaused ? Color.clear : GlowColor.halo, radius: 5)
                .opacity(pulsing && !session.isPaused ? 0.55 : 1)
            Text(model.taskRow(session.taskID)?.task.title ?? "Focus")
                .font(TypeScale.callout)
                .foregroundStyle(Color.ink)
                .lineLimit(1)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(timeText(session.remaining(at: context.date)))
                    .font(TypeScale.bodySemibold)
                    .monospacedDigit()
                    .foregroundStyle(GlowColor.link)
                    .contentTransition(.numericText(value: session.remaining(at: context.date)))
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 48)
        .background { GlowRaised(radius: 18, depth: .button) }
        .contentShape(Rectangle())
    }

    var body: some View {
        Button(action: expand) {
            if Look.isGlow { glowLabel } else {
            HStack(spacing: 10) {
                Circle()
                    .fill(session.isPaused ? Color.white.opacity(0.45) : Color.lamp)
                    .frame(width: 8, height: 8)
                    .shadow(
                        color: session.isPaused ? Color.clear : Color.lamp.opacity(0.35),
                        radius: 6
                    )
                    .scaleEffect(pulsing && !session.isPaused ? 1.35 : 1)
                    .opacity(pulsing && !session.isPaused ? 0.60 : 1)
                Text(model.taskRow(session.taskID)?.task.title ?? "Focus")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.warmWhite)
                    .lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    // Below the 28pt Didot floor, so the pill timer
                    // is mono SF (the overlay's 76pt timer is Didot).
                    Text(timeText(session.remaining(at: context.date)))
                        .font(TypeScale.monoText(.headline, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.warmWhite)
                        .contentTransition(.numericText(value: session.remaining(at: context.date)))
                }
                Image(systemName: session.isPaused ? "pause" : "timer")
                    .font(TypeScale.captionSemibold)
                    .foregroundStyle(Color.white.opacity(0.65))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Color.black.opacity(0.45))
            }
            .overlay { RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Color.white.opacity(0.20), lineWidth: 1) }
            .shadow(color: Color.lamp.opacity(0.22), radius: 14, x: 0, y: 6)
            .shadow(color: .black.opacity(0.30), radius: 10, x: 0, y: 4)
            .contentShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .environment(\.colorScheme, Look.isGlow ? scheme : .dark)
        .accessibilityLabel("Focus session running. Tap to open.")
        .task(id: soundWatchID) {
            while !Task.isCancelled {
                FocusEndSoundPlayer.shared.observe(session: session, at: Date())
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onAppear {
            guard !reduceMotion, !reduceAnimation else { return }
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


// MARK: - End-of-focus sound

/// The sound when the planned focus time is done, if Settings →
/// Focus → End-of-focus sound asks for it (default: none, silent,
/// as before). A short two-tone chime, synthesized — no audio
/// asset, and no system-sound ID to guess at.
///
/// It respects the silent switch: the audio session is `.ambient`,
/// which iOS silences with the ring/silent switch and mixes with
/// other audio instead of interrupting it. It plays only while
/// the app is in front (the overlay or the minimized pill is
/// watching); finishing early by tapping Finish does not play it,
/// and neither does reopening the app after the end already
/// passed — it sounds when the end arrives, once per planned
/// length, so extending re-arms it.
@MainActor
final class FocusEndSoundPlayer {
    static let shared = FocusEndSoundPlayer()

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var isPrepared = false
    /// Planned lengths seen still running; only those may sound.
    private var armed: Set<String> = []
    private var sounded: Set<String> = []

    private init() {}

    func observe(session: FocusSession, at date: Date) {
        guard AppSettings.focusEndSound == .system else { return }
        let key = "\(session.id)-\(session.plannedDuration)"
        if session.remaining(at: date) > 0 {
            if !session.isPaused { armed.insert(key) }
            return
        }
        guard armed.contains(key), !sounded.contains(key) else { return }
        sounded.insert(key)
        armed.remove(key)
        play()
    }

    private func play() {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            // .ambient: obeys the silent switch, mixes with other
            // audio, and does not claim the speaker.
            try audioSession.setCategory(.ambient, mode: .default)
            try audioSession.setActive(true)
            if !isPrepared {
                engine.attach(player)
                let format = AVAudioFormat(
                    standardFormatWithSampleRate: 44_100, channels: 1
                )
                engine.connect(player, to: engine.mainMixerNode, format: format)
                isPrepared = true
            }
            guard let buffer = Self.chimeBuffer() else { return }
            if !engine.isRunning { try engine.start() }
            // Called on an audio thread, so not on the main actor.
            player.scheduleBuffer(buffer) { @Sendable [weak self] in
                Task { @MainActor in
                    self?.engine.stop()
                    try? AVAudioSession.sharedInstance()
                        .setActive(false, options: .notifyOthersOnDeactivation)
                }
            }
            player.play()
        } catch {
            // A sound that cannot play must never break Focus.
        }
    }

    /// 880 Hz then 659 Hz, each decaying — a quiet desk-lamp chime,
    /// not an alarm.
    private static func chimeBuffer() -> AVAudioPCMBuffer? {
        let sampleRate = 44_100.0
        let duration = 0.95
        let frames = AVAudioFrameCount(sampleRate * duration)
        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: sampleRate, channels: 1
        ), let buffer = AVAudioPCMBuffer(
            pcmFormat: format, frameCapacity: frames
        ), let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frames
        for frame in 0..<Int(frames) {
            let time = Double(frame) / sampleRate
            let (frequency, localTime) = time < 0.35
                ? (880.0, time) : (659.25, time - 0.35)
            let decay = exp(-3.2 * localTime)
            channel[frame] = Float(
                0.22 * decay * sin(2 * Double.pi * frequency * time)
            )
        }
        return buffer
    }
}
