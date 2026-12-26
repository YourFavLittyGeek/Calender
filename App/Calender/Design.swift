import SwiftUI

// MARK: - Theme tokens
//
// Two themes from the mockup: AMOLED black in the dark, warm paper in the
// light. Text and separators otherwise use the system's semantic colors, so
// Increase Contrast and Dynamic Type keep working. Category and project
// colors are stored as one hex value; `Color.text(hex:)` derives the darker
// (light theme) or lighter (dark theme) partner that text and icons need to
// reach 4.5:1, while `Color.fill(hex:)` keeps the stored color for dots,
// rings and other non-text marks.

extension Color {
    /// The page behind everything. True black in the dark.
    static let page = adaptive(light: 0xF7F5F0, dark: 0x000000)
    /// The same black or white as `primary`, but fixed: on glass the system blends `primary` into what is behind.
    static let ink = adaptive(light: 0x1A1712, dark: 0xF5F2EA)
    /// Warm secondary text, >=4.5:1 on page and card (plan Phase 1).
    static let secondaryText = adaptive(light: 0x6E675C, dark: 0xA79E90)
    static let card = adaptive(light: 0xFFFFFF, dark: 0x0E0E11)
    static let elevated = adaptive(light: 0xFFFFFF, dark: 0x121216)
    static let cardHover = adaptive(light: 0xF2EFE9, dark: 0x16161B)
    /// Hairline borders on cards and pads.
    static let hairline = adaptive(light: 0x18181B, dark: 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.10)
    static let hairlineStrong = adaptive(light: 0x18181B, dark: 0xFFFFFF, lightAlpha: 0.16, darkAlpha: 0.16)
    /// The quiet fill behind an unselected pill.
    static let pill = adaptive(light: 0x18181B, dark: 0xFFFFFF, lightAlpha: 0.06, darkAlpha: 0.08)
    /// Diagonal hatching for time outside working hours.
    static let hatch = adaptive(light: 0x18181B, dark: 0xFFFFFF, lightAlpha: 0.05, darkAlpha: 0.05)
    /// Only for what is overdue or destructive.
    static let overdue = adaptive(light: 0xB42318, dark: 0xFF8A80)
    /// Real paper for the calendar pad: lit at the top, warm at the
    /// bottom edge, never a flat cartoon fill.
    static let paperTop = adaptive(light: 0xFFFFFF, dark: 0x1A1A20)
    static let paperBottom = adaptive(light: 0xF3EFE6, dark: 0x0C0C10)
    static let paperBorder = adaptive(light: 0x8A7F6A, dark: 0xFFFFFF, lightAlpha: 0.22, darkAlpha: 0.12)
    static let punchHole = adaptive(light: 0x35302A, dark: 0x000000)
    /// Milestones and other "mark of note" badges.
    static let milestone = adaptive(light: 0x92400E, dark: 0xFBBF24)
    /// Tint for system controls (toggles, pickers, links). Never
    /// `.primary`: in AMOLED that made toggle tracks and prominent
    /// buttons white with a white knob/label (device feedback
    /// 2026-12-25). Ink on paper; green on black, white knob reads.
    static let controlTint = adaptive(light: 0x1A1712, dark: 0x30D158)

    private static func adaptive(
        light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1
    ) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let value = isDark ? dark : light
            func part(_ shift: UInt32) -> CGFloat { CGFloat((value >> shift) & 0xFF) / 255 }
            return UIColor(
                red: part(16), green: part(8), blue: part(0),
                alpha: isDark ? darkAlpha : lightAlpha
            )
        })
    }

    /// A stored color as-is, for dots, rings, glows and fills. Falls back to
    /// a neutral gray for a value that is not `#RRGGBB`.
    static func fill(hex: String) -> Color {
        guard let rgb = RGB(hex: hex) else { return .gray }
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// Text/icon colour ON a stored-colour fill (spine, chapter band,
    /// colour swatch): white or warm ink, whichever contrasts more.
    /// White alone failed 4.5:1 on most seed area colours (2.54:1 on
    /// #10B981); ink reaches >=4.5:1 on every seed except the two
    /// darkest blues/purple, where white wins. Computed 2026-12-25,
    /// see docs/accessibility-pass.md.
    static func onFill(hex: String) -> Color {
        guard let rgb = RGB(hex: hex) else { return .white }
        func ratio(_ other: RGB) -> Double {
            let (hi, lo) = (max(rgb.luminance, other.luminance),
                            min(rgb.luminance, other.luminance))
            return (hi + 0.05) / (lo + 0.05)
        }
        let white = RGB(red: 1, green: 1, blue: 1)
        let ink = RGB(red: 0x1A / 255, green: 0x17 / 255, blue: 0x12 / 255)
        return ratio(white) >= ratio(ink) ? .white
            : Color(red: ink.red, green: ink.green, blue: ink.blue)
    }

    /// A stored color made readable as text or an icon: darkened against the
    /// warm paper, lightened against the black, until it reaches 4.5:1.
    static func text(hex: String) -> Color {
        guard let rgb = RGB(hex: hex) else { return .primary }
        return Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let adjusted = rgb.adjustedForContrast(onDark: isDark)
            return UIColor(
                red: CGFloat(adjusted.red), green: CGFloat(adjusted.green),
                blue: CGFloat(adjusted.blue), alpha: 1
            )
        })
    }
}

/// An sRGB triple in 0...1, with the contrast maths the design needs.
struct RGB: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    /// WCAG relative luminance.
    var luminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// Moves toward black (light theme) or white (dark theme) in small steps
    /// until the contrast against the page reaches 4.5:1. The hue survives
    /// because every channel moves by the same factor.
    func adjustedForContrast(onDark: Bool) -> RGB {
        // Page luminance: warm paper #F7F5F0, or true black.
        let pageLuminance = onDark
            ? 0.0
            : RGB(red: 247.0 / 255, green: 245.0 / 255, blue: 240.0 / 255).luminance
        func contrast(_ color: RGB) -> Double {
            let lighter = max(color.luminance, pageLuminance)
            let darker = min(color.luminance, pageLuminance)
            return (lighter + 0.05) / (darker + 0.05)
        }
        var result = self
        var steps = 0
        while contrast(result) < 4.5, steps < 60 {
            if onDark {
                result = RGB(
                    red: result.red + (1 - result.red) * 0.08,
                    green: result.green + (1 - result.green) * 0.08,
                    blue: result.blue + (1 - result.blue) * 0.08
                )
            } else {
                result = RGB(red: result.red * 0.92, green: result.green * 0.92, blue: result.blue * 0.92)
            }
            steps += 1
        }
        return result
    }
}


// MARK: - Type, spacing, radius, shadow tokens (design audit Phase 1)
//
// One scale everywhere. Caption is for meta only, never titles or labels;
// numbers are tabular. Didot is the display face (heroes, room titles);
// SF carries everything readable.

enum TypeScale {
    static func display(_ size: CGFloat) -> Font { .custom("Didot", size: size, relativeTo: .largeTitle) }
    static let roomTitle = display(34)
    // Text styles, not fixed points, so Dynamic Type actually scales
    // (fixed .system(size:) ignored it). Default sizes are unchanged:
    // title2 22, headline 17, callout 16, subheadline 15, footnote 13
    // (subhead was 14 medium; footnote medium is the nearest scaling
    // style), caption 12, caption2 11. Fixed-layout surfaces cap
    // growth with .dynamicTypeSize(...) at the call site instead.
    static let title = Font.system(.title2, weight: .semibold)
    static let headline = Font.system(.headline, weight: .semibold)
    static let body = Font.system(.callout)
    static let callout = Font.system(.subheadline)
    static let subhead = Font.system(.footnote, weight: .medium)
    static let caption = Font.system(.caption, weight: .medium)
    static let micro = Font.system(.caption2, weight: .semibold)
    /// SF Symbols: light weight, 20-24pt, one weight everywhere.
    static func icon(_ size: CGFloat = 20) -> Font { .system(size: size, weight: .light) }
}

enum Spacing {
    static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16
    static let xl: CGFloat = 20, xxl: CGFloat = 24, section: CGFloat = 28, huge: CGFloat = 32
    static let screenInset: CGFloat = 20
    static let cardPadding: CGFloat = 16
}

enum Radius {
    static let card: CGFloat = 20
    static let sheet: CGFloat = 28
    static let control: CGFloat = 14
    static let tile: CGFloat = 10
    static let pill: CGFloat = 99
}

/// Shadows exist in light only; dark separates with hairlines instead.
struct TokenShadow: ViewModifier {
    enum Level { case card, lifted, pad }
    let level: Level
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        if scheme == .dark { content } else {
            switch level {
            case .card: content.shadow(color: .black.opacity(0.06), radius: 16, y: 6)
            case .lifted: content.shadow(color: .black.opacity(0.14), radius: 24, y: 10)
            case .pad: content.shadow(color: .black.opacity(0.12), radius: 28, y: 12)
            }
        }
    }
}

extension View {
    func tokenShadow(_ level: TokenShadow.Level) -> some View { modifier(TokenShadow(level: level)) }
}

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
    /// Tab bar: after a room SWIPE, how long the capsule waits for
    /// the page to settle before following (taps are immediate).
    /// Lower if the capsule feels late; 160ms is the first candidate.
    static let capsuleFollowDelay: Duration = .milliseconds(90)
    /// Calendar peel: full flip duration; release past this share of
    /// pad height (or a flick) completes, else it springs back.
    static let peelDuration: Double = 0.45
    static let peelCommitFraction: CGFloat = 0.28
    /// Calendar peel: height of the curling page-back band.
    static let peelCurlHeight: CGFloat = 56
    /// Areas wheel (A1, no ring): page spacing, card size, arc.
    /// Higher step = pages spread wider / shorter drag per page.
    static let wheelStepDegrees: Double = 34
    static let wheelTiltDegrees: Double = 12
    static let wheelRadiusX: CGFloat = 126
    static let wheelArcDrop: CGFloat = 52
    static let wheelCardWidth: CGFloat = 124
    static let wheelCardHeight: CGFloat = 156
    static let wheelHeight: CGFloat = 198
    /// Front-page tick under the card (the only indicator).
    static let wheelTickWidth: CGFloat = 22
    static let wheelTickHeight: CGFloat = 3
    static let wheelTickGap: CGFloat = 9
    /// Drag-angle centre below the cards (gesture maths only).
    static let wheelCenterDrop: CGFloat = 96
    /// Past the first/last page the wheel resists (rubber band),
    /// and a flick's velocity carries this many pages per pt/s.
    static let wheelRubberBand: Double = 0.35
    static let wheelFlickDivisor: Double = 850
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

    func body(content: Content) -> some View {
        content
            .background(Color.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.hairline, lineWidth: 1)
            }
            .tokenShadow(.card)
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
            Text(title.uppercased())
                .font(TypeScale.micro)
                .tracking(1.4)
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
                    .font(.system(size: labelSize, weight: .semibold, design: .monospaced))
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
                if let dotColor {
                    Circle().fill(dotColor).frame(width: 7, height: 7)
                }
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.page : Color.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background {
                if isSelected {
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
            .opacity(colorScheme == .dark ? 0.16 : 0.10)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
                Image(systemName: systemImage).font(.caption2.weight(.semibold))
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

/// The metal spiral clips over a paper page's top edge, shared by the
/// Today desk page and the Calendar pad so both catch the light the
/// same way. Count and geometry are the caller's (desk page: 8 clips,
/// 6×17, inset 14; calendar pad: 11 clips, 7×19, inset 20) — this
/// view only changes how each clip is lit, never where it sits, so
/// swapping it in moves nothing.
///
/// Each clip is a wire loop seen edge-on: a multi-stop metallic
/// gradient (dark edge, bright spine highlight, mid gray, dark jaw),
/// a narrow specular streak down the spine, a soft shadow where the
/// wire meets the paper, and a punched hole with a lit rim under it.
struct SpiralClips: View {
    let count: Int
    var horizontalPadding: CGFloat = 20
    var clipWidth: CGFloat = 7
    var clipHeight: CGFloat = 19
    /// How far the clips rise above the page's top edge.
    var clipOffsetY: CGFloat = -9
    /// How far below the top edge the punched holes sit.
    var holeOffsetY: CGFloat = 7

    var body: some View {
        ZStack(alignment: .top) {
            // Punched holes first, under the wire.
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { _ in
                    punchHole
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .offset(y: holeOffsetY)
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { _ in
                    clip
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .offset(y: clipOffsetY)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// One hole: dark center, a hairline of light on the lower rim
    /// where the paper's thickness catches it, a faint shadow above.
    private var punchHole: some View {
        Circle()
            .fill(RadialGradient(
                colors: [Color.black.opacity(0.85), Color.punchHole],
                center: .center, startRadius: 0, endRadius: 2.5
            ))
            .frame(width: 5, height: 5)
            .overlay {
                Circle().strokeBorder(
                    LinearGradient(
                        colors: [Color.black.opacity(0.25), Color.white.opacity(0.45)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
            }
            .shadow(color: .black.opacity(0.18), radius: 0.6, y: 0.6)
    }

    /// One wire clip: metallic gradient across its width, a specular
    /// streak, a darker jaw at the bottom where it turns into the
    /// hole, and the shadow it casts on the paper.
    private var clip: some View {
        Capsule()
            .fill(LinearGradient(
                stops: [
                    .init(color: Color(red: 0.20, green: 0.20, blue: 0.23), location: 0),
                    .init(color: Color(red: 0.52, green: 0.52, blue: 0.56), location: 0.22),
                    .init(color: Color(red: 0.92, green: 0.93, blue: 0.96), location: 0.42),
                    .init(color: Color.white, location: 0.50),
                    .init(color: Color(red: 0.68, green: 0.68, blue: 0.72), location: 0.64),
                    .init(color: Color(red: 0.38, green: 0.38, blue: 0.41), location: 0.84),
                    .init(color: Color(red: 0.16, green: 0.16, blue: 0.18), location: 1),
                ],
                startPoint: .leading, endPoint: .trailing
            ))
            .overlay {
                // Specular streak down the spine, fading at both ends.
                Capsule()
                    .fill(LinearGradient(
                        colors: [
                            Color.white.opacity(0),
                            Color.white.opacity(0.85),
                            Color.white.opacity(0.10),
                        ],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .frame(width: max(1.2, clipWidth * 0.22))
                    .offset(x: -clipWidth * 0.08)
            }
            .overlay {
                // The jaw: the wire darkens as it turns into the hole.
                Capsule()
                    .fill(LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.28)],
                        startPoint: .center, endPoint: .bottom
                    ))
            }
            .overlay {
                Capsule().strokeBorder(Color.black.opacity(0.22), lineWidth: 0.5)
            }
            .frame(width: clipWidth, height: clipHeight)
            .shadow(color: .black.opacity(0.30), radius: 1.5, y: 1.5)
            .shadow(color: .black.opacity(0.12), radius: 3.5, y: 3)
    }
}

// MARK: - Primary pill + live theme (device feedback 2026-12-25)

/// The one prominent action: ink pill, page-coloured label, in both
/// themes. Replaces `.borderedProminent`, whose white-on-white label
/// in AMOLED came from the old `.tint(.primary)`.
struct PrimaryPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TypeScale.body.weight(.semibold))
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
    func body(content: Content) -> some View {
        content
            .preferredColorScheme(
                (AppearanceSetting(rawValue: appearanceRaw) ?? .system).colorScheme
            )
            .presentationBackground(Color.page)
    }
}

extension View {
    func liveTheme() -> some View { modifier(LiveTheme()) }
}
