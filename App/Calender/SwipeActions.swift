import SwiftUI
import Domain
import Application

// MARK: - Swipe action catalog
//
// A card has four swipes: a short and a long one in each direction, and each
// runs automatically on release. There are no revealed button rows, and
// letting go early does nothing. What they do is worked out from the thing on
// the card, not from the screen: `SwipePlan` in Packages/Core has the rules
// and their tests, docs/ui-gestures.md the table. Left gets it done, right
// says when. In Settings a swipe can be given one fixed action instead; where
// that does not apply to a card, the card's own one runs.
//
// Native list swipe actions cannot express this (a short swipe there only
// reveals buttons; the one automatic action is the full swipe), so the
// drag is custom: the card follows the finger, the action it would run
// shows behind it, and crossing into the long tier swaps that action.
// Everything a card can do is also in the long-press menu and in the
// VoiceOver actions.
//
// Direction naming follows the finger, not the edge, because that is how
// the user described it: "right to left" is a leftward swipe, "left to
// right" is rightward.

/// Everything a swipe slot (or the long-press menu) can do to a Today
/// card.
enum SwipeActionKind: String, CaseIterable, Identifiable {
    /// Only in Settings: what fits the card.
    case automatic
    case complete
    /// Today, tomorrow or the next day, whichever the plan of the card says.
    case moveDay
    case rescheduleTomorrow
    case reschedulePicker
    case focus
    case skipOccurrence
    case archive
    /// Choose the project.
    case file
    case edit
    case delete
    case none

    var id: Self { self }

    /// Full name, for Settings and menus.
    var title: String {
        switch self {
        case .automatic: "What fits"
        case .moveDay: "Today / Next Day"
        case .file: "Choose Project…"
        case .edit: "Edit…"
        case .complete: "Complete / Reopen"
        case .rescheduleTomorrow: "Reschedule to Tomorrow"
        case .reschedulePicker: "Reschedule…"
        case .focus: "Focus"
        case .skipOccurrence: "Skip Occurrence"
        case .archive: "Archive"
        case .delete: "Delete (Trash)"
        case .none: "None"
        }
    }

    /// Short name shown behind the card while swiping.
    var shortTitle: String {
        switch self {
        case .automatic: "What fits"
        case .moveDay: "Move"
        case .file: "Project"
        case .edit: "Edit"
        case .complete: "Complete"
        case .rescheduleTomorrow: "Tomorrow"
        case .reschedulePicker: "Reschedule"
        case .focus: "Focus"
        case .skipOccurrence: "Skip"
        case .archive: "Archive"
        case .delete: "Delete"
        case .none: "None"
        }
    }

    /// Icon for menus and Settings pickers, where it sits beside text.
    /// SF Symbols throughout: weights and scales align with the system
    /// font and Dynamic Type, which web-first sets (Lucide, Phosphor,
    /// Tabler) would not, and there are no assets or licences to carry.
    /// This mapping is the one place to swap an icon.
    var symbol: String {
        switch self {
        case .automatic: "sparkles"
        case .moveDay: "sun.max"
        case .file: "folder"
        case .edit: "pencil"
        case .complete: "checkmark.circle"
        case .rescheduleTomorrow: "sunrise"
        case .reschedulePicker: "calendar"
        case .focus: "scope"
        case .skipOccurrence: "forward.end"
        case .archive: "archivebox"
        case .delete: "trash"
        case .none: "minus.circle"
        }
    }

    /// Icon shown alone behind the card while swiping — no text label
    /// there. Light outline style throughout, no filled variants: a
    /// plain check instead of the circled one, the rest matching
    /// `symbol`. VoiceOver still hears the action's name; only the
    /// visual label is gone.
    var swipeSymbol: String {
        switch self {
        case .complete: "checkmark"
        default: symbol
        }
    }

    /// Colour of the soft tint and the light icon behind the card
    /// while swiping (flow mockup): the fill is this colour at low
    /// opacity, never a saturated slab. Tomorrow is indigo and
    /// Reschedule… is blue, so the two reschedules are told apart
    /// mid-swipe; delete uses the destructive red.
    var tint: Color {
        switch self {
        case .automatic: Color.secondaryText
        case .moveDay: Color.actionTomorrow
        case .file: Color.actionReschedule
        case .edit: Color.actionReschedule
        case .complete: Color.actionComplete
        case .rescheduleTomorrow: Color.actionTomorrow
        case .reschedulePicker: Color.actionReschedule
        case .focus: Color.actionFocus
        case .skipOccurrence: Color.actionSkip
        case .archive: Color.actionArchive
        case .delete: Color.actionDelete
        case .none: .gray
        }
    }

    var isDestructive: Bool { self == .delete }

    /// Whether running this takes the card out of its section, so the
    /// card slides out on release instead of springing back. Focus and
    /// the reschedule picker open something over Today; the card stays.
    var removesCard: Bool {
        switch self {
        case .complete, .moveDay, .rescheduleTomorrow, .skipOccurrence, .archive, .delete: true
        case .automatic, .reschedulePicker, .focus, .file, .edit, .none: false
        }
    }
}

extension SwipeActionKind {
    init(_ action: SwipePlan.Action) {
        self = switch action {
        case .complete, .reopen: .complete
        case .focus: .focus
        case .archive: .archive
        case .delete: .delete
        case .skip: .skipOccurrence
        case .edit: .edit
        case .move: .moveDay
        }
    }
}

extension SwipePlan {
    /// The day that the short swipe to the right moves to.
    var day: LocalDay? {
        if case .move(let day) = rightShort { day } else { nil }
    }
}

/// What moving to a day is called and looks like.
struct SwipeDayWords {
    let name: String
    let symbol: String
    /// Moving to tomorrow is one action, however it was asked for.
    let dedupeKey: String

    init(_ day: LocalDay, today: LocalDay) {
        let isTomorrow = day == today.adding(days: 1)
        name = day == today ? "Today" : isTomorrow ? "Tomorrow" : day.shortText
        symbol = day == today ? "sun.max" : isTomorrow ? "sunrise" : "calendar.badge.plus"
        dedupeKey = isTomorrow ? SwipeActionKind.rescheduleTomorrow.rawValue : SwipeActionKind.moveDay.rawValue
    }
}

/// Which way the finger moves.
enum SwipeDirection {
    /// Right to left: get it done.
    case left
    /// Left to right: say when.
    case right

    var title: String {
        switch self {
        case .left: "Swipe left (right to left)"
        case .right: "Swipe right (left to right)"
        }
    }

    /// Sign of the drag translation in this direction.
    var sign: CGFloat { self == .left ? -1 : 1 }
}

/// How far the swipe went.
enum SwipeTier {
    case short
    case long

    var title: String {
        switch self {
        case .short: "Short swipe"
        case .long: "Long swipe"
        }
    }
}

/// The drag numbers, in one place so feel can be tuned on a device.
/// Distances are points of finger travel, not card offset: past the long
/// threshold the card itself moves with resistance (see `cardOffset`).
enum SwipeThresholds {
    /// The drag must travel this far before it can engage at all, so
    /// taps and the start of a scroll are never a swipe.
    static let minimumDistance: CGFloat = Tuning.swipeMinimumDistance
    /// Releasing past this runs the short action.
    /// DEVICE-TUNE: verify 72pt on device (plan Phase 3) — short must
    /// stay easy without firing while paging between rooms.
    static let short: CGFloat = Tuning.swipeShort
    /// Releasing past this runs the long action instead.
    /// DEVICE-TUNE: verify 128pt on device; long (Delete/Focus) must
    /// stay deliberate but reachable without regripping.
    static let long: CGFloat = Tuning.swipeLong
    /// How much of the extra travel past `long` the card itself shows:
    /// rubber-band resistance, never a hard cap.
    static let resistance: CGFloat = Tuning.swipeResistance
    /// A tier is entered at its threshold and left this far below it, so
    /// the action does not flicker when the finger hovers on a boundary.
    /// DEVICE-TUNE: verify 10pt hysteresis on device — enough to stop
    /// flicker/haptic repeats, small enough that backing out feels live.
    static let hysteresis: CGFloat = Tuning.swipeHysteresis
    /// Release is velocity-aware: the tier is decided by where the swipe
    /// is heading, not only where it stopped. The projection blends the
    /// release point with the gesture's predicted end by this factor —
    /// a quick flick past the short threshold commits short even if
    /// released early, a flick back toward the centre cancels even past
    /// a threshold, and a hard flick from the short tier can reach long
    /// without the finger travelling the whole way.
    static let projectionFactor: CGFloat = Tuning.swipeProjectionFactor
    /// The one-time teaching peek: how far the first card nudges.
    static let peek: CGFloat = Tuning.peekOffset

    /// Where a released swipe counts as ending, for tier purposes.
    static func projectedEnd(translation: CGFloat, predictedEnd: CGFloat) -> CGFloat {
        translation + (predictedEnd - translation) * projectionFactor
    }

    /// Rough finger velocity in points per second, from how far past
    /// the release point the gesture predicted it would travel. Feeds
    /// the settle spring so release has no speed discontinuity.
    static func velocity(translation: CGFloat, predictedEnd: CGFloat) -> CGFloat {
        (predictedEnd - translation) * 3.3
    }

    /// Where the card sits for a given finger translation: one-to-one
    /// until the long threshold, resistant after it.
    static func cardOffset(for translation: CGFloat) -> CGFloat {
        let magnitude = abs(translation)
        guard magnitude > long else { return translation }
        let shown = long + (magnitude - long) * resistance
        return translation < 0 ? -shown : shown
    }
}

/// The swipe's springs, in one place with the thresholds so the feel can
/// be tuned together on a device.
enum SwipeMotion {
    /// Settle spring: spring-back and slide-out.
    static let response: Double = Tuning.swipeSettleResponse
    static let dampingFraction: Double = Tuning.swipeSettleDamping
    /// Background colour crossfade between the short and long actions.
    static let tierCrossfade: Double = Tuning.swipeTierCrossfade

    /// The settle animation, carrying the gesture's velocity into the
    /// spring. Reduce Motion / Reduce Animation get a short ease.
    /// Reduce Motion audit (Phase 3): settle and pop degrade to eases,
    /// the peek and drag lift scale are suppressed, the tier icon fades
    /// instead of scaling; the card still follows the finger 1:1 and a
    /// committed card still slides out, because both are the direct
    /// result of the user's own drag.
    /// - Parameters:
    ///   - velocity: Of the finger, in points per second.
    ///   - distance: What is left to travel, in points, with its sign.
    static func settle(
        reduceMotion: Bool, velocity: CGFloat = 0, distance: CGFloat = 0
    ) -> Animation? {
        if reduceMotion || AppSettings.reduceAnimation {
            return .easeOut(duration: 0.18)
        }
        // interpolatingSpring takes mass/stiffness/damping; these are
        // the response/dampingFraction above in that form, so the
        // spring can start at the finger's speed.
        let stiffness = pow(2 * Double.pi / response, 2)
        let damping = 2 * dampingFraction * sqrt(stiffness)
        // A spring counts its speed in shares of the way it has to go,
        // not in points.
        let initialVelocity = abs(distance) < 1 ? 0 : Double(velocity / distance)
        return .interpolatingSpring(
            mass: 1, stiffness: stiffness, damping: damping,
            initialVelocity: initialVelocity
        )
    }

    /// Icon pop when the tier changes.
    static func pop(reduceMotion: Bool) -> Animation? {
        (reduceMotion || AppSettings.reduceAnimation)
            ? .easeOut(duration: 0.15)
            : .spring(response: 0.3, dampingFraction: 0.7)
    }
}

// MARK: - Stored settings
//
// One @AppStorage value per slot, so Settings binds to them directly and
// a change applies to the next swipe with no save step. The old
// revealed-button keys are gone; they are listed once so Reset All
// Settings can still clear them off a device that has them.

enum SwipeSettings {
    static let leftShortKey = "swipe.left.short"
    static let leftLongKey = "swipe.left.long"
    static let rightShortKey = "swipe.right.short"
    static let rightLongKey = "swipe.right.long"

    static let allKeys = [leftShortKey, leftLongKey, rightShortKey, rightLongKey]

    /// Keys from the revealed-buttons design, cleared on reset only.
    static let legacyKeys = [
        "swipe.leftward.primary", "swipe.leftward.longSwipe",
        "swipe.leftward.revealed1", "swipe.leftward.revealed2",
        "swipe.leftward.revealed3", "swipe.leftward.revealed4",
        "swipe.rightward.primary", "swipe.rightward.longSwipe",
        "swipe.rightward.revealed1", "swipe.rightward.revealed2",
        "swipe.rightward.revealed3", "swipe.rightward.revealed4"
    ]

    /// All four follow the card until one is given a fixed action.
    static let defaultAction = SwipeActionKind.automatic
}

/// A swipe action resolved for one card: what it is called on this card
/// ("Reopen", or "Skip" for deleting an occurrence), and what it does.
struct ResolvedSwipeAction: Identifiable {
    let kind: SwipeActionKind
    /// Identity for de-duplication: deleting an occurrence and skipping it
    /// are the same operation, so a menu never shows both.
    let dedupeKey: String
    let title: String
    let shortTitle: String
    /// Spoken name for VoiceOver custom actions, naming the card too.
    let accessibilityTitle: String
    let symbol: String
    /// Large icon for the swipe background (see `SwipeActionKind.swipeSymbol`).
    let swipeSymbol: String
    let tint: Color
    let isDestructive: Bool
    let perform: () -> Void

    var id: String { dedupeKey }
    var removesCard: Bool { kind.removesCard }
}

// MARK: - Reading the settings in a card

/// The four stored slot choices, as a dynamic property so a card
/// re-renders the moment Settings changes one.
struct SwipePreferences: DynamicProperty {
    @AppStorage(SwipeSettings.leftShortKey)
    var leftShortRaw = SwipeSettings.defaultAction.rawValue
    @AppStorage(SwipeSettings.leftLongKey)
    var leftLongRaw = SwipeSettings.defaultAction.rawValue
    @AppStorage(SwipeSettings.rightShortKey)
    var rightShortRaw = SwipeSettings.defaultAction.rawValue
    @AppStorage(SwipeSettings.rightLongKey)
    var rightLongRaw = SwipeSettings.defaultAction.rawValue

    func action(_ direction: SwipeDirection, _ tier: SwipeTier) -> SwipeActionKind {
        let raw: String
        switch (direction, tier) {
        case (.left, .short): raw = leftShortRaw
        case (.left, .long): raw = leftLongRaw
        case (.right, .short): raw = rightShortRaw
        case (.right, .long): raw = rightLongRaw
        }
        return SwipeActionKind(rawValue: raw) ?? SwipeSettings.defaultAction
    }
}

// MARK: - The swipeable card

/// Wraps a Today card with the four automatic swipe actions, the
/// long-press menu with every applicable action, and the same as
/// VoiceOver custom actions, so nothing is swipe-only. The card supplies
/// how each catalog action resolves on it (nil when it does not apply).
///
/// Gesture arbitration is the honest risk here and needs a device check:
/// the drag engages only once the finger has moved `minimumDistance`
/// and is clearly horizontal (|dx| > |dy| × 1.4); a vertical-dominant
/// start is ignored for the rest of that drag so Today scrolls. A
/// horizontal drag starting on a card acts on the card; room paging
/// starts from the header, the gaps between cards, or the labelled bar.
/// A long-press/VoiceOver menu extra on a swipe card. Top-level,
/// not nested in the generic card, so callers can name it.
struct SwipeExtraMenuItem: Identifiable {
    let title: String
    let symbol: String
    let perform: () -> Void
    var id: String { title }
}

struct TodaySwipeCard<Content: View>: View {
    /// The name on top of the long-press menu.
    let title: String
    /// What the swipes do on this card.
    let plan: SwipePlan
    let resolve: (SwipeActionKind) -> ResolvedSwipeAction?
    /// Catalog order for the long-press menu, before filtering.
    let menuKinds: [SwipeActionKind]
    /// True only for the first swipeable card while Today is the visible
    /// room and no sheet covers it: that card plays the one-time peek.
    var peekActive = false
    /// Menu-only extras after the catalog actions (for example
    /// Repetition…): in the long-press menu and VoiceOver actions,
    /// never a swipe. The four swipe slots stay exactly four.
    var extraMenuItems: [SwipeExtraMenuItem] = []
    @ViewBuilder let content: Content


    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppSettings.seenSwipeHintKey) private var seenSwipeHint = false
    @Environment(\.isRowInCard) private var isRowInCard
    private let preferences = SwipePreferences()

    /// Where the card is drawn, horizontally.
    @State private var offset: CGFloat = 0
    /// The current drag, once its axis is decided: true = horizontal and
    /// ours, false = vertical, ignore it and let Today scroll.
    @State private var axisIsHorizontal: Bool?
    /// 0 = below the short threshold, 1 = short tier, 2 = long tier.
    @State private var tier = 0
    /// Bumped on every threshold crossing upward, to tick the haptic.
    @State private var thresholdTick = 0
    /// Bumped when falling back below a threshold: a softer tick.
    @State private var thresholdTickDown = 0
    /// The card is lifted while a horizontal drag is engaged.
    @State private var isDragging = false
    /// True between release and the action running, so a second drag
    /// cannot start on a card that is already leaving.
    @State private var isCommitting = false

    var body: some View {
        ZStack {
            actionLayer
            content
                // 1:1 with the finger: offset is set directly during
                // the drag, with no animation on it, so there is no lag.
                // A row without its own surface gets one while it moves over the action.
                .background {
                    if isRowInCard, offset != 0 {
                        RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Color.card)
                    }
                }
                .offset(x: offset)
                .scaleEffect(isDragging && !reduceMotion && !AppSettings.reduceAnimation ? 1.01 : 1)
                // tokenShadow(.lifted) values, only while dragging.
                .shadow(
                    color: .black.opacity(isDragging ? 0.14 : 0),
                    radius: isDragging ? 24 : 0, y: isDragging ? 10 : 0
                )
                .animation(SwipeMotion.settle(reduceMotion: reduceMotion), value: isDragging)
        }
        .contentShape(Rectangle())
        .gesture(drag)
        .holdMenu(
            title, radius: isRowInCard ? 20 : Radius.card, bleed: isRowInCard ? 12 : 0, speaks: false
        ) { holdItems }
        .accessibilityActions {
            ForEach(menu) { action in
                Button(action.accessibilityTitle) { action.perform() }
            }
            ForEach(extraMenuItems) { item in
                Button(item.title) { item.perform() }
            }
        }
        .appSensoryFeedback(.selection, trigger: thresholdTick)
        .appSensoryFeedback(.impact(weight: .light), trigger: thresholdTickDown)
        .task(id: peekActive && !seenSwipeHint) {
            await peekIfNeeded()
        }
    }

    /// What gets rid of it comes last.
    private var holdItems: [HoldMenuItem] {
        let actions = menu
        func item(_ action: ResolvedSwipeAction) -> HoldMenuItem {
            HoldMenuItem(action.title, action.symbol, isDestructive: action.isDestructive, action: action.perform)
        }
        return actions.filter { !$0.isDestructive }.map(item)
            + extraMenuItems.map { HoldMenuItem($0.title, $0.symbol, action: $0.perform) }
            + actions.filter(\.isDestructive).map(item)
    }

    /// Every applicable action, for the menu and VoiceOver.
    private var menu: [ResolvedSwipeAction] {
        var seen: Set<String> = []
        var result: [ResolvedSwipeAction] = []
        for kind in menuKinds {
            guard let action = resolve(kind), !seen.contains(action.dedupeKey) else { continue }
            seen.insert(action.dedupeKey)
            result.append(action)
        }
        return result
    }

    // MARK: What shows behind the card

    /// The kind for one swipe: the fixed one from Settings if it applies to
    /// this card, else what the plan of the card says.
    private func kind(_ direction: SwipeDirection, _ tier: SwipeTier) -> SwipeActionKind {
        let chosen = preferences.action(direction, tier)
        if chosen == .none || (chosen != .automatic && resolve(chosen) != nil) { return chosen }
        let action = switch (direction, tier) {
        case (.left, .short): plan.leftShort
        case (.left, .long): plan.leftLong
        case (.right, .short): plan.rightShort
        case (.right, .long): plan.rightLong
        }
        return action.map { SwipeActionKind($0) } ?? .none
    }

    /// The kind for the current tier. Nil below the short threshold.
    private var currentKind: SwipeActionKind? {
        guard tier > 0, offset != 0 else { return nil }
        return kind(offset < 0 ? .left : .right, tier == 2 ? .long : .short)
    }

    private var currentAction: ResolvedSwipeAction? { currentKind.flatMap(resolve) }

    @ViewBuilder
    private var actionLayer: some View {
        if let kind = currentKind, kind != .none {
            let action = currentAction
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                // Soft tint only: it deepens a little as the drag
                // grows, and the icon carries the action's colour.
                .fill((action?.tint ?? Color.gray)
                    .opacity(0.08 + 0.12 * min(1, Double(abs(offset) / SwipeThresholds.long))))
                // The short and long colours crossfade instead of snapping.
                .animation(.easeInOut(duration: SwipeMotion.tierCrossfade), value: kind)
                .overlay(alignment: offset < 0 ? .trailing : .leading) {
                    // Icon only, light outline: no text label behind
                    // the card. The name lives in VoiceOver, the menu
                    // and Settings, where there is room to read it.
                    Image(systemName: action?.swipeSymbol ?? kind.swipeSymbol)
                        .font(TypeScale.icon(.swipe))
                        .foregroundStyle((action?.tint ?? Color.gray)
                            .opacity(action == nil ? 0.55 : 1))
                        .padding(.horizontal, 22)
                        // A new tier pops in from 0.8 scale; the identity
                        // change is what replays it on every crossing.
                        .id("\(kind.rawValue)-\(tier)")
                        .transition(reduceMotion || AppSettings.reduceAnimation ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
                        .animation(SwipeMotion.pop(reduceMotion: reduceMotion), value: tier)
                        // Slight parallax with the drag, outside the pop
                        // animation so it tracks the finger directly.
                        .offset(x: offset * 0.10)
                }
                .opacity(min(1, Double(abs(offset)) / 24))
                .accessibilityHidden(true)
        }
    }

    // MARK: The drag

    private var drag: some Gesture {
        DragGesture(minimumDistance: SwipeThresholds.minimumDistance)
            .onChanged { value in
                guard !isCommitting, !HoldMenu.isOpen else { return }
                if axisIsHorizontal == nil {
                    axisIsHorizontal =
                        abs(value.translation.width) > abs(value.translation.height) * 1.4
                    if axisIsHorizontal == true { isDragging = true }
                }
                guard axisIsHorizontal == true else { return }
                // Direct assignment, no animation: the card is glued to
                // the finger (with rubber-band resistance past long).
                offset = SwipeThresholds.cardOffset(for: value.translation.width)
                updateTier(for: value.translation.width)
            }
            .onEnded { value in
                // The tier stays set while a committed card slides out,
                // so its action colour stays behind it; commit() clears it.
                defer {
                    axisIsHorizontal = nil
                    isDragging = false
                }
                let translation = value.translation.width
                let velocity = SwipeThresholds.velocity(
                    translation: translation,
                    predictedEnd: value.predictedEndTranslation.width
                )
                guard axisIsHorizontal == true, !isCommitting else {
                    tier = 0
                    springBack(velocity: velocity)
                    return
                }
                // Velocity decides: the projected end, not just the
                // release point. A flick back across the centre cancels
                // outright rather than running the opposite action.
                let projected = SwipeThresholds.projectedEnd(
                    translation: translation,
                    predictedEnd: value.predictedEndTranslation.width
                )
                guard projected * translation > 0,
                      abs(projected) >= SwipeThresholds.short else {
                    tier = 0
                    springBack(velocity: velocity)
                    return
                }
                let direction: SwipeDirection = translation < 0 ? .left : .right
                let kind = self.kind(direction, abs(projected) >= SwipeThresholds.long ? .long : .short)
                guard let action = resolve(kind) else {
                    // None, or does not apply to this card: nothing runs.
                    tier = 0
                    springBack(velocity: velocity)
                    return
                }
                commit(action, direction: direction, velocity: velocity)
            }
    }

    /// Tier from finger travel, with hysteresis: enter at the threshold,
    /// leave `hysteresis` points below it, so hovering on a boundary
    /// does not flicker the action or repeat the haptic.
    private func updateTier(for translation: CGFloat) {
        let magnitude = abs(translation)
        let newTier: Int
        switch tier {
        case 2:
            newTier = magnitude >= SwipeThresholds.long - SwipeThresholds.hysteresis ? 2
                : magnitude >= SwipeThresholds.short - SwipeThresholds.hysteresis ? 1 : 0
        case 1:
            newTier = magnitude >= SwipeThresholds.long ? 2
                : magnitude >= SwipeThresholds.short - SwipeThresholds.hysteresis ? 1 : 0
        default:
            newTier = magnitude >= SwipeThresholds.long ? 2
                : magnitude >= SwipeThresholds.short ? 1 : 0
        }
        guard newTier != tier else { return }
        if newTier > tier {
            thresholdTick += 1
        } else {
            thresholdTickDown += 1
        }
        tier = newTier
    }

    private func springBack(velocity: CGFloat = 0) {
        withAnimation(SwipeMotion.settle(
            reduceMotion: reduceMotion, velocity: velocity, distance: -offset
        )) {
            offset = 0
        }
    }

    /// Runs the released action. A card the action removes slides out in
    /// the swipe direction on the settle spring, starting at the
    /// finger's speed, and the action commits part-way through the
    /// slide so the height collapse overlaps it instead of following
    /// it; a card that stays springs back as its sheet or the focus
    /// overlay opens. If the action is refused, the card is still here
    /// a moment later and returns to rest.
    private func commit(
        _ action: ResolvedSwipeAction, direction: SwipeDirection, velocity: CGFloat
    ) {
        isCommitting = true
        if action.removesCard {
            let target = direction.sign * 640
            withAnimation(SwipeMotion.settle(
                reduceMotion: reduceMotion, velocity: velocity, distance: target - offset
            )) {
                offset = target
            }
        } else {
            springBack(velocity: velocity)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(160))
            action.perform()
            try? await Task.sleep(for: .milliseconds(600))
            // Still on screen: the action did not remove this card
            // (refused, or it stays), so settle back to rest.
            isCommitting = false
            tier = 0
            springBack()
        }
    }

    // MARK: The one-time peek

    /// The first card nudges left and springs back, once, teaching the
    /// direction where it is used. Reduce Motion / Reduce Animation get
    /// no peek (and it stays armed, so turning animation back on and
    /// revisiting Today still teaches it); Settings → Show Swipe Hint
    /// Again re-arms it.
    private func peekIfNeeded() async {
        guard peekActive, !seenSwipeHint, !reduceMotion, !AppSettings.reduceAnimation,
              offset == 0, !isCommitting else { return }
        try? await Task.sleep(for: .milliseconds(700))
        guard !Task.isCancelled, offset == 0, !isCommitting else { return }
        withAnimation(SwipeMotion.settle(reduceMotion: reduceMotion)) {
            offset = SwipeThresholds.peek
        }
        try? await Task.sleep(for: .milliseconds(550))
        guard !Task.isCancelled else { return }
        springBack()
        seenSwipeHint = true
    }
}

// MARK: - Automatic swipe row (editor / history)
//
// The same contract as the Today four-swipe, for compact ledger rows:
// the row follows the finger 1:1, a soft tint wash deepens behind it
// with ONE light outline icon (no text, no circle, no button shape),
// the icon parallaxes in and pops at the threshold, and releasing
// past `Tuning.swipeShort` runs the action automatically. There is
// nothing revealed to press. Below the threshold it springs back.
// Tap and long-press/VoiceOver carry the same actions, so nothing is
// swipe-only.

struct AutomaticSwipeAction {
    let title: String
    let symbol: String
    let tint: Color
    let perform: () -> Void
}

struct AutomaticSwipeRow<Content: View>: View {
    /// Runs on a rightward swipe (finger left to right).
    var right: AutomaticSwipeAction?
    /// Runs on a leftward swipe (finger right to left).
    var left: AutomaticSwipeAction?
    /// Visible alternative to swiping (picker, toggle). Also in the
    /// long-press menu and VoiceOver actions when titled.
    var tapTitle: String?
    var onTap: (() -> Void)?
    /// What VoiceOver reads for the whole row. Set here and not outside:
    /// there it would make a new element without the actions below.
    let spokenLabel: String
    let identifier: String
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var axisIsHorizontal: Bool?
    @State private var crossed = false
    @State private var thresholdTick = 0

    private var current: AutomaticSwipeAction? {
        offset > 0 ? right : offset < 0 ? left : nil
    }

    var body: some View {
        ZStack {
            if let current {
                let progress = min(1, abs(offset) / Tuning.swipeShort)
                RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                    .fill(current.tint.opacity(0.05 + 0.11 * progress))
                    .overlay(alignment: offset > 0 ? .leading : .trailing) {
                        Image(systemName: current.symbol)
                            .font(TypeScale.icon(.swipe))
                            .foregroundStyle(current.tint)
                            .padding(.horizontal, 14)
                            .scaleEffect(reduceMotion || AppSettings.reduceAnimation
                                ? 1 : 0.8 + 0.2 * progress)
                            .opacity(min(1, progress * 1.4))
                            .offset(x: offset * 0.10)
                    }
                    .accessibilityHidden(true)
            }
            content
                .offset(x: offset)
        }
        .contentShape(Rectangle())
        .gesture(drag)
        .onTapGesture { if !HoldMenu.isOpen { onTap?() } }
        .holdMenu(spokenLabel, radius: Radius.tile, speaks: false) {
            var items: [HoldMenuItem] = []
            if let tapTitle, let onTap { items.append(HoldMenuItem(tapTitle, "hand.tap", action: onTap)) }
            if let right { items.append(HoldMenuItem(right.title, right.symbol, action: right.perform)) }
            if let left { items.append(HoldMenuItem(left.title, left.symbol, action: left.perform)) }
            return items
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap?() }
        .accessibilityActions {
            if let tapTitle, let onTap {
                Button(tapTitle) { onTap() }
            }
            if let right {
                Button(right.title) { right.perform() }
            }
            if let left {
                Button(left.title) { left.perform() }
            }
        }
        .appSensoryFeedback(.selection, trigger: thresholdTick)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: Tuning.swipeMinimumDistance)
            .onChanged { value in
                guard !HoldMenu.isOpen else { return }
                if axisIsHorizontal == nil {
                    axisIsHorizontal =
                        abs(value.translation.width) > abs(value.translation.height) * 1.4
                }
                guard axisIsHorizontal == true else { return }
                offset = SwipeThresholds.cardOffset(for: value.translation.width)
                let nowCrossed = abs(value.translation.width) >= Tuning.swipeShort
                    && current != nil
                if nowCrossed, !crossed { thresholdTick += 1 }
                crossed = nowCrossed
            }
            .onEnded { value in
                defer {
                    axisIsHorizontal = nil
                    crossed = false
                }
                let translation = value.translation.width
                let velocity = SwipeThresholds.velocity(
                    translation: translation,
                    predictedEnd: value.predictedEndTranslation.width
                )
                let projected = SwipeThresholds.projectedEnd(
                    translation: translation,
                    predictedEnd: value.predictedEndTranslation.width
                )
                withAnimation(SwipeMotion.settle(
                    reduceMotion: reduceMotion, velocity: velocity, distance: -offset
                )) {
                    offset = 0
                }
                guard axisIsHorizontal == true,
                      projected * translation > 0,
                      abs(projected) >= Tuning.swipeShort else { return }
                // Automatic on release: nothing revealed to press.
                if translation > 0 { right?.perform() } else { left?.perform() }
            }
    }
}
