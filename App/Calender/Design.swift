import SwiftUI

// MARK: - App-only design (components, motion, tuning)
//
// Colour/type/spacing/radius/shadow tokens live in
// App/Shared/DesignTokensShared.swift, compiled into the app,
// both widget extensions, notification content, share, watch and
// watch widgets. What remains here is app-only: it reads
// AppSettings (Motion, LiveTheme) or builds app components, so it
// cannot join the shared file. Do not restate token values here.

// MARK: - Tuning (device-feel constants, one place)
//
// Every number that can only be judged by a thumb on a real phone.
// Change here, nowhere else; call sites reference these. Test script
// and what to report back: docs/device-tuning.md.
enum Tuning {
    /// Swipe: finger travel before a swipe can engage at all.
    /// Higher = scrolls/taps safer, swipe feels stickier to start.
    static let swipeMinimumDistance: CGFloat = 12
    /// Swipe: release past this runs the SHORT action. Lower = easier
    /// Complete/Tomorrow, more accidental fires while paging rooms.
    static let swipeShort: CGFloat = 72
    /// Swipe: release past this runs the LONG action (Focus/Delete).
    /// Must stay deliberate but reachable without regripping.
    static let swipeLong: CGFloat = 128
    /// Swipe: tier entry/exit gap so the icon/haptic don't flicker
    /// when the finger hovers on a threshold.
    static let swipeHysteresis: CGFloat = 10
    /// Swipe: card movement per extra point past `swipeLong`
    /// (rubber-band resistance; 1 = no resistance, 0 = hard wall).
    static let swipeResistance: CGFloat = 0.35
    /// Swipe: how much release velocity projects the end point.
    /// Higher = flicks commit/cancel more eagerly.
    static let swipeProjectionFactor: CGFloat = 0.35
    /// Swipe settle spring (response/damping) + tier colour crossfade.
    static let swipeSettleResponse: Double = 0.24
    static let swipeSettleDamping: Double = 0.82
    static let swipeTierCrossfade: Double = 0.18
    /// One-time teaching peek: first card nudges this far (negative =
    /// toward Complete) to hint the gesture.
    static let peekOffset: CGFloat = -34
    /// Tab bar capsule follows the room swipe immediately, during
    /// the drag — no follow delay constant anymore.
    /// Calendar peel: full flip duration; release past this share of
    /// pad height (or a flick) completes, else it springs back.
    static let peelDuration: Double = 0.45
    static let peelCommitFraction: CGFloat = 0.28
    /// Calendar peel: height of the curling page-back band.
    static let peelCurlHeight: CGFloat = 56
    /// Areas wheel (flow mockup): equal linear pitch, so the strip
    /// each neighbour exposes is the same on both sides of the front
    /// card. Drag is 1:1 — one pitch of finger travel is one page.
    /// The cards of the Glow design are larger and stand further apart.
    static var wheelPitch: CGFloat { Look.isGlow ? 114 : 88 }
    static var wheelCardWidth: CGFloat { Look.isGlow ? 140 : 116 }
    static var wheelCardHeight: CGFloat { Look.isGlow ? 172 : 148 }
    static var wheelHeight: CGFloat { Look.isGlow ? 222 : 192 }
    /// Side pages turn away around the vertical axis, this many
    /// degrees per page from the front.
    static let wheelTurnDegrees: Double = 26
    /// Front-page tick under the card (the only indicator).
    static let wheelTickWidth: CGFloat = 22
    static let wheelTickHeight: CGFloat = 3
    static let wheelTickGap: CGFloat = 9
    /// A flick carries the wheel one page for each of these pt/s.
    static let wheelFlickDivisor: CGFloat = 850
    // Haptics are semantic, not numeric: .selection on tab/tier
    // change, .success on commit, .impact on threshold/destructive
    // (gated by Settings → Haptics via AppSensoryFeedback). Tune by
    // swapping the semantic at the call site, listed in the doc.
}

// MARK: - Motion
//
// Interruptible springs everywhere; nothing here blocks a touch. Every
// helper takes the Reduce Motion setting and degrades to a short fade or
// no movement at all.

enum Motion {
    /// The system Reduce Motion, or the app's own Reduce Animation
    /// setting on top of it. Either one calms every animation here.
    private static func reduced(_ reduceMotion: Bool) -> Bool {
        reduceMotion || AppSettings.reduceAnimation
    }

    /// Room changes, sheets, card entrances. The mockup's smooth curve.
    static func smooth(reduceMotion: Bool) -> Animation? {
        reduced(reduceMotion) ? .easeOut(duration: 0.18) : .spring(response: 0.30, dampingFraction: 0.88)
    }

    /// Selection pills, segmented control, checkbox. Quick, slight overshoot.
    static func snappy(reduceMotion: Bool) -> Animation? {
        reduced(reduceMotion) ? .easeOut(duration: 0.15) : .spring(response: 0.24, dampingFraction: 0.82)
    }

    /// The calendar page flip and other large, physical moves.
    static func page(reduceMotion: Bool) -> Animation? {
        reduced(reduceMotion) ? .easeInOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.86)
    }

    /// Odometer digits and progress rings.
    static func number(reduceMotion: Bool) -> Animation? {
        reduced(reduceMotion) ? nil : .spring(response: 0.32, dampingFraction: 0.92)
    }
}

/// Haptic feedback that obeys Settings → Interaction → Haptics. Use this
/// instead of `.sensoryFeedback` directly, so the toggle gates every site.
struct AppSensoryFeedback<Trigger: Equatable>: ViewModifier {
    let feedback: SensoryFeedback
    let trigger: Trigger
    @AppStorage(AppSettings.hapticsKey) private var haptics = true

    func body(content: Content) -> some View {
        if haptics {
            content.sensoryFeedback(feedback, trigger: trigger)
        } else {
            content
        }
    }
}

extension View {
    func appSensoryFeedback<Trigger: Equatable>(
        _ feedback: SensoryFeedback, trigger: Trigger
    ) -> some View {
        modifier(AppSensoryFeedback(feedback: feedback, trigger: trigger))
    }
}

// MARK: - Shared components

/// A card on the page: fill, hairline, soft shadow, generous corners.
struct CardSurface: ViewModifier {
    var radius: CGFloat = Radius.card

    @Environment(\.isRowInCard) private var isRowInCard

    func body(content: Content) -> some View {
        if isRowInCard {
            content
        } else if Look.isGlow {
            content.background { GlowRaised(radius: radius, depth: .card) }
        } else {
            content
                .background(Color.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.hairline, lineWidth: 1)
                }
                .tokenShadow(.card)
        }
    }
}

extension View {
    func cardSurface(radius: CGFloat = Radius.card) -> some View {
        modifier(CardSurface(radius: radius))
    }
}

/// Small caps mono section label, as in the mockup ("ALL PROJECTS").
struct SectionHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(Look.isGlow ? title : title.uppercased())
                .font(Look.isGlow ? TypeScale.subhead : TypeScale.micro)
                .tracking(Look.isGlow ? 0 : 1.4)
                .foregroundStyle(Color.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, Look.isGlow ? 6 : 0)
        .accessibilityElement(children: .combine)
    }
}

/// A ring showing a share done, with an optional center label.
struct ProgressRing: View {
    /// 0...1.
    let progress: Double
    var color: Color = .primary
    var size: CGFloat = 44
    var lineWidth: CGFloat = 4
    var label: String?
    var labelSize: CGFloat = 11
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.pill, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.number(reduceMotion: reduceMotion), value: progress)
            if let label {
                Text(label)
                    .font(TypeScale.mono(labelSize, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(label == nil)
    }
}

/// A number that rolls like an odometer when it changes.
struct OdometerNumber: View {
    let value: Double
    var fractionDigits: Int = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(value.formatted(.number.precision(.fractionLength(fractionDigits))))
            .monospacedDigit()
            .contentTransition(.numericText(value: value))
            .animation(Motion.number(reduceMotion: reduceMotion), value: value)
    }
}

/// One filter pill. The selected pill's background slides between pills in
/// the same row through `namespace`; the touch target stays 44pt tall even
/// though the visible pill is shorter.
struct FilterPill: View {
    let title: String
    var dotColor: Color?
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(Motion.snappy(reduceMotion: reduceMotion)) { action() }
        } label: {
            HStack(spacing: 6) {
                if let dotColor, !Look.isGlow {
                    Circle().fill(dotColor).frame(width: 7, height: 7)
                }
                Text(title)
                    .font(Look.isGlow ? TypeScale.subheadSemibold
                          : .system(size: 14, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Look.isGlow
                ? (isSelected ? Color.ink : Color.secondaryText)
                : (isSelected ? Color.page : Color.ink))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background {
                if Look.isGlow {
                    GlowBuried(radius: 15).opacity(isSelected ? 1 : 0)
                } else if isSelected {
                    Capsule()
                        .fill(Color.ink)
                        .matchedGeometryEffect(id: "filter-pill-selection", in: namespace)
                } else {
                    Capsule().fill(Color.pill)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The animated round checkbox. The fill springs in and the tick pops;
/// with Reduce Motion it simply appears.
struct AnimatedCheckbox: View {
    let isDone: Bool
    var color: Color = .primary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if Look.isGlow {
            GlowCheckbox(isDone: isDone)
                .animation(Motion.snappy(reduceMotion: reduceMotion), value: isDone)
                .accessibilityHidden(true)
        } else {
            tick
        }
    }

    private var tick: some View {
        ZStack {
            Circle()
                .strokeBorder(isDone ? color : Color.hairlineStrong, lineWidth: 1.6)
                .frame(width: 24, height: 24)
            Circle()
                .fill(color)
                .frame(width: 24, height: 24)
                .scaleEffect(isDone ? 1 : 0.2)
                .opacity(isDone ? 1 : 0)
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.page)
                .scaleEffect(isDone ? 1 : 0.4)
                .opacity(isDone ? 1 : 0)
        }
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: isDone)
        .accessibilityHidden(true)
    }
}

/// Diagonal hatching, for time outside working hours.
struct HatchPattern: View {
    var spacing: CGFloat = 9

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += spacing
            }
            context.stroke(path, with: .color(Color.hatch), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// A soft colored glow behind a header, tinted by the selected area.
struct AmbientGlow: View {
    let color: Color
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Ellipse()
            .fill(color)
            .frame(width: 320, height: 170)
            .blur(radius: 52)
            // Drawn once, not blurred again for every frame of a swipe.
            .padding(120)
            .drawingGroup()
            .padding(-120)
            .opacity(colorScheme == .dark ? 0.16 : 0.10)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Scrolls back to the top whenever the value changes.
private struct ScrollsToTop: ViewModifier {
    let trigger: Int
    @State private var position = ScrollPosition(edge: .top)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onChange(of: trigger) {
                withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                    position.scrollTo(edge: .top)
                }
            }
    }
}

extension View {
    /// For a room's own scroll view, with the count of taps on its button.
    func scrollsToTop(on trigger: Int) -> some View {
        modifier(ScrollsToTop(trigger: trigger))
    }
}

/// Cards rise and fade in, staggered by position, once. Reduce Motion gets
/// a plain fade; later data changes do not replay the entrance.
struct StaggeredAppear: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 14)
            .onAppear {
                guard !shown else { return }
                let delay = reduceMotion ? 0 : Double(min(index, 8)) * 0.045
                withAnimation(Motion.smooth(reduceMotion: reduceMotion)?.delay(delay)) {
                    shown = true
                }
            }
    }
}

extension View {
    func staggeredAppear(index: Int) -> some View {
        modifier(StaggeredAppear(index: index))
    }
}

/// A small tag: an area, a project, a priority, a streak.
struct TagPill: View {
    let text: String
    var systemImage: String?
    var color: Color = .secondaryText

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(TypeScale.micro)
            }
            Text(text).font(TypeScale.caption).lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.pill, in: Capsule())
    }
}

// MARK: - Spiral clips
//
// Moved to App/Shared/DesignTokensShared.swift (STEP 5): the
// through-paper clip is one shared component for desk, pad, day
// sheet, widgets and notification, and only the shared file is
// compiled into the widget/notification targets. Do not restate
// it here.

// MARK: - Primary pill + live theme (device feedback 2026-12-25)

/// The one prominent action: ink pill, page-coloured label, in both
/// themes. Replaces `.borderedProminent`, whose white-on-white label
/// in AMOLED came from the old `.tint(.primary)`.
struct PrimaryPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        if Look.isGlow {
            configuration.label
                .font(TypeScale.bodySemibold)
                .foregroundStyle(GlowColor.link)
                .padding(.horizontal, Spacing.xl)
                .frame(minHeight: 46)
                .background { GlowBuried(radius: 17).opacity(configuration.isPressed ? 1 : 0) }
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.18), value: configuration.isPressed)
        } else {
            pill(configuration)
        }
    }

    private func pill(_ configuration: Configuration) -> some View {
        configuration.label
            .font(TypeScale.bodySemibold)
            .foregroundStyle(Color.page)
            .padding(.horizontal, Spacing.xl)
            .frame(minHeight: 44)
            .background(Color.ink.opacity(isEnabled ? 1 : 0.35), in: Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

/// Applies the chosen appearance INSIDE a sheet. A sheet captures
/// the colour scheme when presented, so changing Appearance in the
/// open Menu/Settings sheet left the sheet itself in the old theme
/// (device feedback). Reading the setting here re-renders the sheet
/// content live; the presentation background follows too.
struct LiveTheme: ViewModifier {
    @AppStorage(AppSettings.appearanceKey)
    private var appearanceRaw = AppearanceSetting.system.rawValue
    @AppStorage(AppSettings.designKey) private var designRaw = DesignSetting.paper.rawValue
    func body(content: Content) -> some View {
        let _ = DesignSetting.use(designRaw)
        content
            .preferredColorScheme(
                (AppearanceSetting(rawValue: appearanceRaw) ?? .system).colorScheme
            )
            .presentationBackground { PageBackground() }
    }
}

extension View {
    func liveTheme() -> some View { modifier(LiveTheme()) }
}
