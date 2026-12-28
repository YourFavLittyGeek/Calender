import SwiftUI
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

// MARK: - Shared design tokens (Step 3 consistency)
//
// The ONE token source for every UI target: Calender (app),
// CalenderWidgets, CalenderNotificationContent, CalenderShare,
// CalenderWatch and CalenderWatchWidgets all compile this file
// (explicit PBXBuildFile per target in project.pbxproj; it is not
// in any file-system-synchronized folder, so membership is exactly
// those six). Extensions/watch/share must not restate these values
// locally — that drift (paper/ink/secondary/Didot/mono copied into
// five files) is what this file ends. App-only components, motion
// and tuning stay in App/Calender/Design.swift, which depends on
// AppSettings and therefore cannot be shared.
//
// Rules codified here:
// - Didot: one spelling, "Didot", always relativeTo .largeTitle,
//   display only at >= 28pt (TypeScale.display clamps the floor;
//   smaller numerals are SF/mono, never small Didot).
// - Mono: TypeScale.mono / monoText only; no ad-hoc
//   design: .monospaced at call sites.
// - Icons: light weight, sized by role (badge 15 / tab 20 /
//   swipe 24 / row 17). Documented exceptions: inline glyphs set
//   in the size/weight of their adjacent label (chevrons, check
//   tick, pill dismiss, sparkles/status marks) for legibility at
//   caption sizes; system surfaces that render their own glyphs
//   (menus, Control Center controls, accessory gauges, Label in
//   system lists) inherit platform weight.
// - Filled glyphs: status marks only (warning triangle, success
//   check, streak flame, the literal half-filled appearance
//   glyph, the diamond ornament dot). Actions and navigation are
//   always outline: trash, play, xmark.circle — never .fill.
// - Glyph semantics: Glyph.settings / .area / .project / .tag /
//   .rooms below; one concept, one glyph, everywhere.

// MARK: - Look
//
// Settings → Design, as the tokens below read it. Only the app sets it, before
// it draws; widgets, the Watch and the share sheet keep the Paper design.

enum Look {
    nonisolated(unsafe) static var isGlow = false
}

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
    static var page: Color { Look.isGlow ? glowPage : plainPage }
    private static let plainPage = adaptive(light: 0xF7F5F0, dark: 0x000000)
    private static let glowPage = adaptive(light: 0xE4E6EB, dark: 0x15161A)
    /// The same black or white as `primary`, but fixed: on glass the system blends `primary` into what is behind.
    static var ink: Color { Look.isGlow ? glowInk : plainInk }
    private static let plainInk = adaptive(light: 0x1A1712, dark: 0xF5F2EA)
    private static let glowInk = adaptive(light: 0x212228, dark: 0xF3F3F6)
    /// Warm secondary text, >=4.5:1 on page and card (plan Phase 1).
    static var secondaryText: Color { Look.isGlow ? glowSecondaryText : plainSecondaryText }
    private static let plainSecondaryText = adaptive(light: 0x6E675C, dark: 0xA79E90)
    private static let glowSecondaryText = adaptive(light: 0x5F626C, dark: 0x9A9BA3)
    static var card: Color { Look.isGlow ? glowCard : plainCard }
    private static let plainCard = adaptive(light: 0xFFFFFF, dark: 0x0E0E11)
    private static let glowCard = adaptive(light: 0xF1F3F6, dark: 0x26272C)
    static var elevated: Color { Look.isGlow ? glowElevated : plainElevated }
    private static let plainElevated = adaptive(light: 0xFFFFFF, dark: 0x121216)
    private static let glowElevated = adaptive(light: 0xFAFBFC, dark: 0x303136)
    static var cardHover: Color { Look.isGlow ? glowCardHover : plainCardHover }
    private static let plainCardHover = adaptive(light: 0xF2EFE9, dark: 0x16161B)
    private static let glowCardHover = adaptive(light: 0xE9EBEF, dark: 0x2C2D32)
    /// Hairline borders on cards and pads.
    static var hairline: Color { Look.isGlow ? glowHairline : plainHairline }
    private static let plainHairline = adaptive(light: 0x18181B, dark: 0xFFFFFF, lightAlpha: 0.09, darkAlpha: 0.10)
    private static let glowHairline = adaptive(light: 0x5C6478, dark: 0xFFFFFF, lightAlpha: 0.16, darkAlpha: 0.09)
    static var hairlineStrong: Color { Look.isGlow ? glowHairlineStrong : plainHairlineStrong }
    private static let plainHairlineStrong = adaptive(light: 0x18181B, dark: 0xFFFFFF, lightAlpha: 0.16, darkAlpha: 0.16)
    private static let glowHairlineStrong = adaptive(light: 0x5C6478, dark: 0xFFFFFF, lightAlpha: 0.28, darkAlpha: 0.15)
    /// The quiet fill behind an unselected pill.
    static var pill: Color { Look.isGlow ? glowPill : plainPill }
    private static let plainPill = adaptive(light: 0x18181B, dark: 0xFFFFFF, lightAlpha: 0.06, darkAlpha: 0.08)
    private static let glowPill = adaptive(light: 0x5C6478, dark: 0x000000, lightAlpha: 0.13, darkAlpha: 0.32)
    /// Diagonal hatching for time outside working hours.
    static let hatch = adaptive(light: 0x18181B, dark: 0xFFFFFF, lightAlpha: 0.05, darkAlpha: 0.05)
    /// Only for what is overdue or destructive.
    static let overdue = adaptive(light: 0xB42318, dark: 0xFF8A80)
    /// Saturday and Sunday in the calendar.
    static var weekend: Color { Look.isGlow ? glowWeekend : plainWeekend }
    private static let plainWeekend = adaptive(light: 0x1D4ED8, dark: 0x7DB2FF)
    private static let glowWeekend = adaptive(light: 0x212228, dark: 0xF3F3F6)
    /// Real paper for the calendar pad: lit at the top, warm at the
    /// bottom edge, never a flat cartoon fill.
    static var paperTop: Color { Look.isGlow ? glowPaperTop : plainPaperTop }
    private static let plainPaperTop = adaptive(light: 0xFFFFFF, dark: 0x1A1A20)
    private static let glowPaperTop = adaptive(light: 0xFAFBFC, dark: 0x333439)
    static var paperBottom: Color { Look.isGlow ? glowPaperBottom : plainPaperBottom }
    private static let plainPaperBottom = adaptive(light: 0xF3EFE6, dark: 0x0C0C10)
    private static let glowPaperBottom = adaptive(light: 0xDFE2E8, dark: 0x1A1B20)
    static var paperBorder: Color { Look.isGlow ? glowPaperBorder : plainPaperBorder }
    private static let plainPaperBorder = adaptive(light: 0x8A7F6A, dark: 0xFFFFFF, lightAlpha: 0.22, darkAlpha: 0.12)
    private static let glowPaperBorder = adaptive(light: 0x5C6478, dark: 0xFFFFFF, lightAlpha: 0.14, darkAlpha: 0.10)
    static let punchHole = adaptive(light: 0x35302A, dark: 0x000000)
    /// Amber for "mark of note" badges (streaks, stalled projects).
    static let amber = adaptive(light: 0x92400E, dark: 0xFBBF24)
    /// Tint for system controls (toggles, pickers, links). Never
    /// `.primary`: in AMOLED that made toggle tracks and prominent
    /// buttons white with a white knob/label (device feedback
    /// 2026-12-25). Ink on paper; green on black, white knob reads.
    static var controlTint: Color { Look.isGlow ? glowControlTint : plainControlTint }
    private static let plainControlTint = adaptive(light: 0x1A1712, dark: 0x30D158)
    private static let glowControlTint = adaptive(light: 0xB3291C, dark: 0x5F9FC6)
    /// Focus lamp, identical in the app overlay, Live Activity and
    /// widgets (was restated in four files). The room stays dark in
    /// both themes, so these are fixed, not adaptive.
    static let lamp = Color(red: 1.0, green: 0.76, blue: 0.42)
    static let lampRoom = Color(red: 0.035, green: 0.028, blue: 0.022)
    static let warmWhite = Color(red: 1.0, green: 0.96, blue: 0.90)
    /// Progress-ring green (desk page, widgets, complications use
    /// the wrist variant below).
    static let ringGreen = Color(red: 0.18, green: 0.70, blue: 0.42)
    /// Swipe Tomorrow's indigo as drawn outside the app (widget
    /// sunrise circle); the in-app swipe tint is `actionTomorrow`.
    static let tomorrow = adaptive(light: 0x4047D9, dark: 0x8C94FF)
    /// Swipe/action palette: one tint per action kind, shared by
    /// the swipe layer, history rows and undo (was restated).
    static let actionComplete = Color(red: 0.16, green: 0.55, blue: 0.30)
    static let actionTomorrow = Color(red: 0.35, green: 0.32, blue: 0.85)
    static let actionReschedule = Color(red: 0.13, green: 0.42, blue: 0.85)
    static let actionFocus = Color(red: 0.45, green: 0.30, blue: 0.80)
    static let actionSkip = Color(red: 0.42, green: 0.42, blue: 0.46)
    static let actionArchive = Color(red: 0.36, green: 0.36, blue: 0.40)
    static let actionDelete = Color(red: 0.78, green: 0.16, blue: 0.14)
    /// Wrist palette: brighter than the phone's for the small,
    /// always-dark watch face; shared by watch app + complications
    /// (amber/green were restated in the complications).
    static let watchRed = Color(red: 0.85, green: 0.23, blue: 0.20)
    static let watchGreen = Color(red: 0.20, green: 0.78, blue: 0.35)
    static let watchIndigo = Color(red: 0.35, green: 0.38, blue: 0.95)
    static let watchAmber = Color(red: 0.95, green: 0.62, blue: 0.15)
    /// Spiral-clip metal, simplified three-stop form. The clips
    /// themselves are the shared `SpiralClips` at the end of this
    /// file (STEP 5), which draws its own multi-stop gradient of
    /// the same metal; these stops remain for any flat use.
    static let clipHighlight = Color(red: 0.92, green: 0.93, blue: 0.95)
    static let clipMid = Color(red: 0.62, green: 0.64, blue: 0.68)
    static let clipShadow = Color(red: 0.38, green: 0.39, blue: 0.43)

    static func adaptive(
        light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1
    ) -> Color {
        #if canImport(UIKit) && !os(watchOS)
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let value = isDark ? dark : light
            func part(_ shift: UInt32) -> CGFloat { CGFloat((value >> shift) & 0xFF) / 255 }
            return UIColor(
                red: part(16), green: part(8), blue: part(0),
                alpha: isDark ? darkAlpha : lightAlpha
            )
        })
        #else
        // watchOS: no UIColor trait colours, and the face is always
        // dark, so the dark partner is the token.
        Color(
            red: Double((dark >> 16) & 0xFF) / 255,
            green: Double((dark >> 8) & 0xFF) / 255,
            blue: Double(dark & 0xFF) / 255
        ).opacity(darkAlpha)
        #endif
    }

    /// A stored color as-is, for dots, rings, glows and fills. Falls back to
    /// a neutral gray for a value that is not `#RRGGBB`.
    static func fill(hex: String) -> Color {
        guard let rgb = RGB(hex: hex) else { return .gray }
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// Optional-hex form for snapshot-driven surfaces (widgets,
    /// watch): absent/bad hex is secondary ink, never invented.
    static func fill(hex: String?) -> Color {
        guard let hex else { return .secondaryText }
        return fill(hex: hex)
    }

    /// Optional-hex form of `onFill(hex:)`; absent/bad is white,
    /// matching the widget rule this replaces.
    static func onFill(hex: String?) -> Color {
        guard let hex else { return .white }
        return onFill(hex: hex)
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
        #if canImport(UIKit) && !os(watchOS)
        return Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let adjusted = rgb.adjustedForContrast(onDark: isDark)
            return UIColor(
                red: CGFloat(adjusted.red), green: CGFloat(adjusted.green),
                blue: CGFloat(adjusted.blue), alpha: 1
            )
        })
        #else
        let adjusted = rgb.adjustedForContrast(onDark: true)
        return Color(red: adjusted.red, green: adjusted.green, blue: adjusted.blue)
        #endif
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
    /// The Glow design's one typeface, in the weights the app carries.
    enum GlowWeight: String {
        case extraLight = "Outfit-ExtraLight", light = "Outfit-Light", regular = "Outfit-Regular"
        case medium = "Outfit-Medium", semibold = "Outfit-SemiBold"
    }

    /// Nil in the Paper design.
    static func glow(_ size: CGFloat, _ style: Font.TextStyle, _ weight: GlowWeight) -> Font? {
        Look.isGlow ? .custom(weight.rawValue, size: size, relativeTo: style) : nil
    }

    /// Didot, display only. One spelling ("Didot", never the
    /// PostScript "Didot-Bold"), one relativeTo (.largeTitle), and
    /// a 28pt floor: below that Didot's hairlines vanish, so small
    /// numerals use SF/mono instead (focus pill, history day,
    /// repetition preview and the compact island were leaks).
    /// The clamp is a guard, not a licence to pass small sizes.
    static func display(_ size: CGFloat) -> Font {
        glow(max(28, size), .largeTitle, .extraLight)
            ?? .custom("Didot", size: max(28, size), relativeTo: .largeTitle)
    }
    /// Bold display (date-column day numbers): same face, weight
    /// applied to the one spelling above.
    static func displayBold(_ size: CGFloat) -> Font { display(size).weight(.bold) }
    static var roomTitle: Font { display(Look.isGlow ? 42 : 34) }
    /// Mono token: stamps, months, links, timer-adjacent numerals.
    /// Fixed-size form for fixed-layout surfaces (widgets, date
    /// columns); `monoText` scales with Dynamic Type.
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func monoText(
        _ style: Font.TextStyle, weight: Font.Weight = .regular
    ) -> Font {
        .system(style, design: .monospaced, weight: weight)
    }
    // Text styles, not fixed points, so Dynamic Type actually scales
    // (fixed .system(size:) ignored it). Default sizes are unchanged:
    // title2 22, headline 17, callout 16, subheadline 15, footnote 13
    // (subhead was 14 medium; footnote medium is the nearest scaling
    // style), caption 12, caption2 11. Fixed-layout surfaces cap
    // growth with .dynamicTypeSize(...) at the call site instead.
    static var title: Font { glow(23, .title2, .regular) ?? Font.system(.title2, weight: .semibold) }
    static var headline: Font { glow(18, .headline, .medium) ?? Font.system(.headline, weight: .semibold) }
    static var body: Font { glow(17, .callout, .regular) ?? Font.system(.callout) }
    static var callout: Font { glow(16, .subheadline, .regular) ?? Font.system(.subheadline) }
    static var subhead: Font { glow(14.5, .footnote, .regular) ?? Font.system(.footnote, weight: .medium) }
    static var caption: Font { glow(13, .caption, .regular) ?? Font.system(.caption, weight: .medium) }
    static var micro: Font { glow(12, .caption2, .medium) ?? Font.system(.caption2, weight: .semibold) }
    // Named weight variants, so call sites do not re-weight tokens
    // ad hoc. Remaining `.weight(...)` at a call site means state
    // (selected/unselected) or a documented glyph exception.
    static var headlineRegular: Font { glow(18, .headline, .regular) ?? Font.system(.headline, weight: .regular) }
    static var bodyMedium: Font { glow(17, .callout, .regular) ?? Font.system(.callout, weight: .medium) }
    static var bodySemibold: Font { glow(17, .callout, .medium) ?? Font.system(.callout, weight: .semibold) }
    static var calloutMedium: Font { glow(16, .subheadline, .regular) ?? Font.system(.subheadline, weight: .medium) }
    static var calloutSemibold: Font { glow(16, .subheadline, .medium) ?? Font.system(.subheadline, weight: .semibold) }
    static var subheadSemibold: Font { glow(14.5, .footnote, .medium) ?? Font.system(.footnote, weight: .semibold) }
    static var captionSemibold: Font { glow(13, .caption, .medium) ?? Font.system(.caption, weight: .semibold) }
    static var captionBold: Font { glow(13, .caption, .semibold) ?? Font.system(.caption, weight: .bold) }
    static var microBold: Font { glow(12, .caption2, .semibold) ?? Font.system(.caption2, weight: .bold) }
    /// SF Symbols: light weight everywhere (exceptions in the
    /// file header). Sized by role; the raw-size form is only for
    /// documented one-offs (hero/empty-state glyphs, tiles whose
    /// icon scales with the tile, inline caption glyphs).
    static func icon(_ role: IconRole) -> Font { icon(role.size) }
    static func icon(_ size: CGFloat = 20) -> Font { .system(size: size, weight: .light) }
}

/// Icon size roles — the only four sizes a primary icon takes.
/// badge: glyph inside a tinted badge/tile (Settings rows).
/// tab: room tab bar. swipe: behind-card swipe action (docs/
/// ui-gestures.md: 24pt light outline). row: leading glyph of a
/// plain row / round corner button.
enum IconRole {
    case badge, tab, swipe, row
    var size: CGFloat {
        switch self {
        case .badge: 15
        case .tab: 20
        case .swipe: 24
        case .row: 17
        }
    }
}

/// Glyph semantics: one concept, one glyph, in every target.
/// Stored per-area `iconName` values are user data and are NOT
/// rewritten to these; these name the concept glyphs around them.
/// Note rooms (the three-room collection) vs area (one category)
/// vs tag (a +tag) vs project (a folder) are four concepts and
/// keep four glyphs — they were previously conflated.
enum Glyph {
    /// Settings/menu entry, incl. "open iOS Settings" (was "gear").
    static let settings = "gearshape"
    /// An area as a concept: Manage Areas, editor Area row,
    /// default-area row, @Area capture pill, no-area fallback.
    static let area = "square.grid.2x2"
    /// A project.
    static let project = "folder"
    /// A +tag (never an area).
    static let tag = "tag"
    /// The rooms collection (Start room row; Areas tab keeps its
    /// stack, which is this glyph's room identity).
    static let rooms = "square.stack.3d.up"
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

// MARK: - Spiral clips through the paper (STEP 5)
//
// ONE clip component for every paper surface: Today desk page,
// Calendar pad, day sheet, widgets, notification rich view +
// in-app preview (the icon generator mirrors this geometry in
// scripts/make-app-icon.py). It lives in the shared file because
// widgets and the notification extension compile this file, not
// the app's Design.swift — the old app-only SpiralClips plus the
// widget/notification capsule copies are gone.
//
// Geometry, by construction (mockup rule: leg centre = hole
// centre). Each clip is ONE cell; the front leg and the punch
// hole share the cell's centre line, and the hole's centre is
// derived from the leg, never placed separately:
//
//   holeCentreY = clipOffsetY + clipHeight - clipWidth / 2
//                 (below the paper's top edge)
//
// i.e. the centre of the front leg's rounded end cap IS the
// hole centre, in x and y. The leg tip passes through the
// centre and darkens into the hole (the jaw gradient), so the
// wire reads as going THROUGH the paper, not sitting on it.
// Counts and footprints are each surface's existing ones
// (desk 8, pad/day sheet 11, widgets 3/3/5/7, notification 2);
// this component changes only how a clip is drawn.
//
// Layers: the wire loop rises above the top edge, the back leg
// runs down BEHIND the paper, the front leg runs over the paper
// into the hole. Surfaces that own their paper view sandwich it:
// `SpiralClips(layer: .behindPaper)`, paper,
// `SpiralClips(layer: .overPaper)` in one top-aligned ZStack
// (desk, pad, day sheet, notification). Widgets cannot: their
// paper is the WidgetKit containerBackground, behind everything,
// so they use `.complete`, which edge-clips the back leg at the
// paper's top edge — the same visible result (back leg never
// shows below the edge), without a sandwich.
private struct DrawnOnce: ViewModifier {
    let isOn: Bool
    /// Room for the soft edges, which reach past the clips.
    private let edge: CGFloat = 12

    func body(content: Content) -> some View {
        if isOn {
            content.padding(edge).drawingGroup().padding(-edge)
        } else {
            content
        }
    }
}

struct SpiralClips: View {
    enum Layer {
        /// Loop + back leg only; place behind the paper view.
        case behindPaper
        /// Hole, paper lift and front leg; place over the paper.
        case overPaper
        /// Both, back leg clipped at the top edge (widgets).
        case complete
    }

    enum Distribution {
        /// Equal cells across the padded width, clip centred in
        /// each (desk page, pad, day sheet — their existing
        /// centres, unchanged). `horizontalPadding` insets the
        /// cell row.
        case equalCells
        /// First/last clip centres `horizontalPadding` from the
        /// edges, the rest evenly between (widgets over their
        /// date column / grid columns, notification's two clips
        /// at their existing centres).
        case edgeCentres
    }

    let count: Int
    var layer: Layer = .complete
    var distribution: Distribution = .equalCells
    var horizontalPadding: CGFloat = 20
    /// Wire diameter (the front leg's width).
    var clipWidth: CGFloat = 7
    /// Loop top to front-leg tip; also the layout height, so
    /// swapping this in moves no surface's budget.
    var clipHeight: CGFloat = 19
    /// Loop top relative to the paper's top edge (negative:
    /// the loop rises above the edge by this much).
    var clipOffsetY: CGFloat = -9

    /// Paper top edge, from the cell's top.
    private var edgeY: CGFloat { -clipOffsetY }
    /// Hole centre below the top edge — derived from the leg
    /// (see header), so leg centre = hole centre exactly.
    private var holeCentreY: CGFloat {
        clipOffsetY + clipHeight - clipWidth / 2
    }
    /// Wider than the wire, so a rim of hole shows around the
    /// leg on both sides and below its tip.
    private var holeDiameter: CGFloat { clipWidth + 4 }
    /// Back leg's depth offset: it peeks out beside the front
    /// leg above the edge, darker, then disappears behind the
    /// paper. Small enough that the pair still reads as one
    /// wire loop seen edge-on.
    private var backOffset: CGFloat { max(2, clipWidth * 0.38) }
    private var cellWidth: CGFloat { holeDiameter + backOffset }

    var body: some View {
        Group {
            switch distribution {
            case .equalCells:
                HStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { _ in
                        clipCell.frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, horizontalPadding)
            case .edgeCentres:
                HStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { index in
                        clipCell
                        if index < count - 1 {
                            Spacer(minLength: 0)
                        }
                    }
                }
                // Padding is to the first/last CENTRE, not the
                // cell edge: inset by centre minus half a cell.
                .padding(
                    .horizontal,
                    max(0, horizontalPadding - cellWidth / 2)
                )
            }
        }
        .modifier(DrawnOnce(isOn: layer != .complete))
        .frame(height: clipHeight)
        // Visual only (layout height stays clipHeight): the
        // loop rises above the paper's top edge, which the
        // caller aligns this view's layout top with.
        .offset(y: clipOffsetY)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// One clip, centred in its cell: back loop (behind layer),
    /// then hole + lift + front leg (over layer). Front leg and
    /// hole are both centred on x = 0 here; the hole's y is the
    /// leg end-cap centre by the derivation above.
    private var clipCell: some View {
        ZStack {
            if layer != .overPaper { backLoop }
            if layer != .behindPaper {
                holeAndLift
                frontLeg
            }
        }
        .frame(width: cellWidth, height: clipHeight)
    }

    // MARK: Behind the paper: loop + back leg

    @ViewBuilder
    private var backLoop: some View {
        let loop = ZStack {
            // The shadowed gap inside the loop, between the legs.
            Capsule()
                .fill(Color.black.opacity(0.20))
                .frame(
                    width: max(1.5, backOffset),
                    height: max(2, edgeY)
                )
                .offset(
                    x: backOffset / 2,
                    y: -clipHeight / 2 + edgeY / 2 + clipWidth * 0.25
                )
                .blur(radius: 0.8)
            // The loop's crown, joining back leg to front leg
            // above the edge; the front leg covers its left end.
            Capsule()
                .fill(LinearGradient(
                    colors: [
                        Color(red: 0.30, green: 0.30, blue: 0.33),
                        Color(red: 0.78, green: 0.79, blue: 0.83),
                        Color(red: 0.42, green: 0.42, blue: 0.46),
                    ],
                    startPoint: .top, endPoint: .bottom
                ))
                .frame(
                    width: backOffset + clipWidth,
                    height: clipWidth
                )
                .offset(
                    x: backOffset / 2,
                    y: -clipHeight / 2 + clipWidth / 2
                )
            // Back leg: darker (behind the paper, out of the
            // light), running down to the same hole. In the
            // behindPaper layer the paper itself hides everything
            // below the edge; in .complete the mask does.
            Capsule()
                .fill(LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.14, green: 0.14, blue: 0.16), location: 0),
                        .init(color: Color(red: 0.38, green: 0.38, blue: 0.41), location: 0.35),
                        .init(color: Color(red: 0.58, green: 0.58, blue: 0.62), location: 0.55),
                        .init(color: Color(red: 0.24, green: 0.24, blue: 0.27), location: 1),
                    ],
                    startPoint: .leading, endPoint: .trailing
                ))
                .overlay {
                    Capsule().strokeBorder(
                        Color.black.opacity(0.25), lineWidth: 0.5
                    )
                }
                .frame(width: clipWidth * 0.94, height: clipHeight - 1)
                .offset(x: backOffset, y: 0.5)
        }
        if layer == .complete {
            // No paper to hide behind (widget container
            // background): clip the back leg at the top edge.
            loop.mask(alignment: .top) {
                Rectangle().frame(height: edgeY)
            }
        } else {
            loop
        }
    }

    // MARK: Over the paper: hole, lift, front leg

    /// Hole centre offset from the cell centre: the leg's
    /// end-cap centre (clipHeight - clipWidth/2 from the top).
    private var holeOffsetY: CGFloat {
        clipHeight / 2 - clipWidth / 2
    }

    private var holeAndLift: some View {
        ZStack {
            // Paper lift: the sheet is pulled up around the hole
            // — a soft shadow crescent under its lower rim and a
            // lit crescent over the top, both tight to the hole.
            Ellipse()
                .fill(Color.black.opacity(0.20))
                .frame(
                    width: holeDiameter + 5,
                    height: holeDiameter + 2
                )
                .offset(y: 2.2)
                .blur(radius: 2)
            Ellipse()
                .fill(Color.white.opacity(0.45))
                .frame(
                    width: holeDiameter + 4,
                    height: holeDiameter + 1
                )
                .offset(y: -1.4)
                .blur(radius: 1.6)
            // The hole itself: near-black centre, inner shadow
            // on the upper inner wall, lit lower rim where the
            // paper's thickness catches the light.
            Circle()
                .fill(RadialGradient(
                    colors: [Color.black.opacity(0.92), Color.punchHole],
                    center: .center, startRadius: 0,
                    endRadius: holeDiameter / 2
                ))
                .frame(width: holeDiameter, height: holeDiameter)
                .overlay {
                    // Inner shadow rim (top inner wall).
                    Circle()
                        .trim(from: 0.58, to: 0.92)
                        .stroke(
                            Color.black.opacity(0.60),
                            lineWidth: 1.4
                        )
                        .padding(0.7)
                        .blur(radius: 0.4)
                }
                .overlay {
                    // Lit rim (bottom inner wall).
                    Circle()
                        .trim(from: 0.08, to: 0.42)
                        .stroke(
                            Color.white.opacity(0.55),
                            lineWidth: 1.1
                        )
                        .padding(0.6)
                        .blur(radius: 0.4)
                }
                .overlay {
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.black.opacity(0.30),
                                Color.white.opacity(0.50),
                            ],
                            startPoint: .top, endPoint: .bottom
                        ),
                        lineWidth: 0.6
                    )
                }
            // Tight contact shadow where the leg enters: small,
            // dark, hugging the hole — not a soft drop shadow.
            Ellipse()
                .fill(Color.black.opacity(0.30))
                .frame(
                    width: holeDiameter * 0.92,
                    height: holeDiameter * 0.55
                )
                .offset(y: holeDiameter * 0.20)
                .blur(radius: 1.1)
        }
        .offset(y: holeOffsetY)
    }

    /// Front leg: over the paper from the loop crown down into
    /// the hole centre. Multi-stop metallic gradient across the
    /// wire, specular streak down the spine, jaw darkening as
    /// it turns into the hole, one small tight contact shadow.
    private var frontLeg: some View {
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
                // Specular streak down the spine, fading at
                // both ends.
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
                // The jaw: the wire darkens into the hole, so
                // its tip disappears through the paper.
                Capsule()
                    .fill(LinearGradient(
                        stops: [
                            .init(color: Color.clear, location: 0.55),
                            .init(color: Color.black.opacity(0.18), location: 0.82),
                            .init(color: Color.black.opacity(0.48), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    ))
            }
            .overlay {
                Capsule().strokeBorder(
                    Color.black.opacity(0.22), lineWidth: 0.5
                )
            }
            .frame(width: clipWidth, height: clipHeight)
            // Small, tight, dark contact shadow on the paper.
            .shadow(color: .black.opacity(0.38), radius: 1, y: 1)
    }
}
