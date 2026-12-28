import SwiftUI
import WatchKit

// MARK: - Watch pages
//
// Three pages, vertical swipe between them (the watch's own page
// gesture), everything compact on one screen, no scrolling:
//
// - Next: the next task. Swipe right completes, swipe left
//   schedules tomorrow — automatic on release, soft tint wash,
//   one light outline icon, nothing revealed to press, exactly
//   the phone's four-swipe look at wrist scale (44pt threshold).
//   Tap opens the same actions as a menu (the visible
//   alternative); VoiceOver carries them too. Below, one quiet
//   row (design B): scope + minutes (start, or pause/resume with
//   the real timer) beside a mic capture button — buttons, so
//   they tap. The count/status line sits above that row.
// - Desk: FRI / 25 / DEC like the desk page and notification B,
//   progress ring below with % centred inside it. Date is always
//   today's; counts only when the snapshot is fresh.
// - Shelf: mini spines, height by open count, count pill, full
//   vertical name (HEALTH fits), icon at the foot, shelf line.
//
// Stale or absent snapshot: honest empty states, no yesterday
// counts, no swipe on a task that may already be done.

enum WatchPage: Hashable {
    case next, desk, shelf
    /// Only in the Glow design, while Focus runs.
    case focus
}

struct WatchRootView: View {
    @Environment(WatchStore.self) private var store
    @State private var page: WatchPage = .next
    @State private var capturing = false

    private var isGlow: Bool { store.snapshot?.isGlow == true }
    private var showsFocus: Bool {
        isGlow && store.isFresh && store.snapshot?.focus.isActive == true
    }

    var body: some View {
        TabView(selection: $page) {
            if isGlow {
                if showsFocus {
                    GlowFocusPage().tag(WatchPage.focus)
                }
                GlowNextPage(capturing: $capturing, page: $page).tag(WatchPage.next)
                GlowDeskPage().tag(WatchPage.desk)
                GlowShelfPage().tag(WatchPage.shelf)
            } else {
                NextPage(capturing: $capturing)
                    .tag(WatchPage.next)
                DeskPage()
                    .tag(WatchPage.desk)
                ShelfPage()
                    .tag(WatchPage.shelf)
            }
        }
        .onChange(of: showsFocus, initial: true) { _, shows in
            if shows { page = .focus } else if page == .focus { page = .next }
        }
        .tabViewStyle(.verticalPage)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .sheet(isPresented: $capturing) {
            if isGlow { GlowCaptureSheet() } else { CaptureSheet() }
        }
        .onOpenURL { url in
            switch url.host {
            case "desk": page = .desk
            case "focus": page = showsFocus ? .focus : .next
            case "capture":
                page = .next
                capturing = true
            default: page = .next
            }
        }
    }
}

// MARK: Shared bits

extension Color {
    /// Stored area colour on the wrist; neutral gray when absent
    /// or unparseable (the shared fill's secondary-ink fallback is
    /// a phone-paper colour, too dark on the watch face).
    init(watchHex hex: String?) {
        if let hex, RGB(hex: hex) != nil {
            self = Color.fill(hex: hex)
        } else {
            self.init(white: 0.55)
        }
    }

    /// Text on a stored-colour fill: the shared contrast rule.
    static func ink(on hex: String?) -> Color { Color.onFill(hex: hex) }
    // Wrist palette (watchRed/Green/Indigo/Amber) is shared:
    // DesignTokensShared.swift, also compiled into complications.
}

/// Tracked caps centred on their axis: tracking adds trailing
/// space, so shift by half of it (the phone's alignment rule).
struct TrackedCaps: View {
    let text: String
    var size: CGFloat = 11
    var tracking: CGFloat = 2.2
    var color: Color = .watchRed
    var mono = false

    var body: some View {
        Text(text)
            .watchFont(size, mono ? .medium : .semibold, design: mono ? .monospaced : .default)
            .tracking(tracking)
            .foregroundStyle(color)
            .offset(x: tracking / 2)
            .lineLimit(1)
    }
}

/// Progress ring with the % centred inside its own frame — never
/// positioned against anything larger (the widget lesson).
struct WatchRing: View {
    var fraction: Double
    var label: String
    var size: CGFloat = 44
    var tint: Color = .watchGreen

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.18), lineWidth: 4)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(
                    tint,
                    style: StrokeStyle(lineWidth: 4, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            Text(label)
                .font(.system(size: size * 0.30, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label == "✓" ? "All done" : "\(label) done")
    }
}

/// Text that grows with the text size chosen on the watch. Each page
/// fits one screen without scrolling, so `WatchRootView` limits how far.
private struct WatchFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .caption2)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

extension View {
    func watchFont(
        _ size: CGFloat, _ weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(WatchFont(size: size, weight: weight, design: design))
    }

    /// The wrist mono token: TypeScale.mono's design, but scaled
    /// by the watch's text size like every other watch font.
    func watchMono(
        _ size: CGFloat, _ weight: Font.Weight = .regular
    ) -> some View {
        watchFont(size, weight, design: .monospaced)
    }
}

struct StaleNote: View {
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "iphone")
                .font(TypeScale.icon(18))
                .foregroundStyle(.secondary)
            Text("Open Calender\non iPhone")
                .watchFont(13, .medium)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: Next

struct NextPage: View {
    @Environment(WatchStore.self) private var store
    @Binding var capturing: Bool

    var body: some View {
        VStack(spacing: 6) {
            if store.isFresh, let snapshot = store.snapshot {
                if let item = snapshot.nextItem {
                    SwipeTaskCard(item: item)
                } else {
                    doneCard(snapshot)
                }
            } else {
                Spacer(minLength: 0)
                StaleNote()
                Spacer(minLength: 0)
            }
            // Count/status above the one quiet bottom row (B):
            // scope + minutes beside the mic, nothing else.
            HStack(spacing: 8) {
                if let status = store.status {
                    Text(status)
                        .watchFont(11)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else if store.isFresh, let snapshot = store.snapshot {
                    Text("\(snapshot.openCount) left")
                        .watchMono(11)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if store.isFresh, let snapshot = store.snapshot {
                    focusRow(snapshot)
                }
                Button {
                    capturing = true
                } label: {
                    Image(systemName: "mic")
                        .font(TypeScale.icon(15))
                        .frame(width: 36, height: 32)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Capture a task")
                .accessibilityIdentifier("watch-capture")
            }
        }
        .padding(.horizontal, 4)
    }

    private func doneCard(_ snapshot: WatchSnapshot) -> some View {
        VStack(spacing: 4) {
            WatchRing(fraction: 1, label: "✓", size: 40)
            Text(snapshot.totalCount == 0
                ? "Nothing planned" : "All done")
                .watchFont(15, .semibold)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 92)
    }

    @ViewBuilder
    private func focusRow(_ snapshot: WatchSnapshot) -> some View {
        let focus = snapshot.focus
        if focus.isActive {
            Button {
                store.toggleFocus()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: focus.isPaused ? "play" : "pause")
                        .font(TypeScale.icon(13))
                        .foregroundStyle(Color.watchAmber)
                    if focus.isPaused {
                        Text(durationText(focus.pausedRemaining))
                            .monospacedDigit()
                    } else if let end = focus.endDate {
                        Text(timerInterval: Date()...end, countsDown: true)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                .watchFont(14, .medium)
                .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(focus.isPaused
                ? "Resume Focus" : "Pause Focus")
            .accessibilityIdentifier("watch-focus-toggle")
        } else if focus.nextTaskID != nil {
            Button {
                store.startFocus()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "scope")
                        .font(TypeScale.icon(13))
                        .foregroundStyle(Color.watchAmber)
                    Text("\(focus.startMinutes)m")
                        .monospacedDigit()
                    Spacer(minLength: 0)
                }
                .watchFont(14, .medium)
                .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Start Focus")
            .accessibilityIdentifier("watch-focus-start")
        }
    }

    private func durationText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The next task as a swipe card: right completes, left schedules
/// tomorrow, automatic on release past 44pt. Soft tint wash and
/// one light outline icon behind the card, parallaxing and
/// popping at the threshold — the phone's swipe, wrist scale.
struct SwipeTaskCard: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: WatchItem
    /// Glow says in words what letting go would do.
    var letGo: Binding<String?> = .constant(nil)

    private var isGlow: Bool { store.snapshot?.isGlow == true }
    @State private var offset: CGFloat = 0
    @State private var axisIsHorizontal: Bool?
    @State private var crossed = false
    @State private var menuShown = false

    private static let threshold: CGFloat = 44

    private var action: (symbol: String, tint: Color)? {
        if offset > 0 { return ("checkmark", isGlow ? GlowColor.link : .watchGreen) }
        if offset < 0 { return ("sunrise", isGlow ? GlowColor.link : .watchIndigo) }
        return nil
    }

    var body: some View {
        ZStack {
            if let action {
                let progress = min(1, abs(offset) / Self.threshold)
                hollow(action.tint, progress)
                    .overlay(
                        alignment: offset > 0 ? .leading : .trailing
                    ) {
                        Image(systemName: action.symbol)
                            .font(TypeScale.icon(20))
                            .foregroundStyle(action.tint)
                            .padding(.horizontal, 12)
                            .scaleEffect(reduceMotion
                                ? 1 : 0.8 + 0.2 * progress)
                            .opacity(min(1, progress * 1.4))
                            .offset(x: offset * 0.10)
                    }
                    .accessibilityHidden(true)
            }
            card.offset(x: offset)
        }
        .contentShape(Rectangle())
        .gesture(drag)
        .onTapGesture { menuShown = true }
        .confirmationDialog(
            item.title ?? "Task", isPresented: $menuShown,
            titleVisibility: .visible
        ) {
            Button("Complete") { store.complete(item) }
            Button("Tomorrow") { store.scheduleTomorrow(item) }
            Button("Cancel", role: .cancel) {}
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(
            "Swipe right to complete, left for tomorrow. Tap for options."
        )
        .accessibilityActions {
            Button("Complete") { store.complete(item) }
            Button("Tomorrow") { store.scheduleTomorrow(item) }
        }
        .accessibilityIdentifier("watch-next-task")
    }

    /// Area name for the meta line; nil when titles are hidden
    /// (then the area icon stands in, as on the shelf).
    private var areaName: String? {
        guard let areaID = item.areaID else { return nil }
        return store.snapshot?.areas.first { $0.id == areaID }?.name
    }

    private var accessibilityText: String {
        var text = item.title ?? "Next task"
        if let time = item.timeText { text += ", \(time)" }
        if item.isOverdue { text += ", overdue" }
        return text
    }

    @ViewBuilder
    private func hollow(_ tint: Color, _ progress: CGFloat) -> some View {
        if isGlow {
            GlowSunken(radius: 24)
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.05 + 0.11 * progress))
        }
    }

    @ViewBuilder
    private var card: some View {
        if isGlow { glowCard } else { paperCard }
    }

    private var glowCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color(watchHex: item.colorHex))
                    .frame(width: 9, height: 9)
                Text([item.timeText, areaName].compactMap { $0 }.joined(separator: ", "))
                    .font(.outfit(13, relativeTo: .caption2))
                    .foregroundStyle(item.isOverdue ? Color.overdue : GlowColor.quiet)
                    .lineLimit(1)
            }
            Text(item.title ?? "Task")
                .font(.outfit(20, relativeTo: .title3))
                .foregroundStyle(GlowColor.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
        .background { GlowRaised(radius: 24, depth: .flat) }
    }

    private var paperCard: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color(watchHex: item.colorHex))
                    .frame(width: 7, height: 7)
                if let time = item.timeText {
                    Text(time)
                        .watchMono(11, .medium)
                        .foregroundStyle(item.isOverdue
                            ? Color.watchRed : .secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                if let areaName {
                    Text("· \(areaName)")
                        .watchMono(11)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if areaName == nil {
                    Image(systemName: item.iconName)
                        .font(TypeScale.icon(12))
                        .foregroundStyle(.secondary)
                }
            }
            Text(item.title ?? "Task")
                .watchFont(17, .semibold)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .background(
            Color.white.opacity(0.10),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if axisIsHorizontal == nil {
                    axisIsHorizontal = abs(value.translation.width)
                        > abs(value.translation.height) * 1.4
                }
                guard axisIsHorizontal == true else { return }
                offset = Self.cardOffset(value.translation.width)
                let nowCrossed =
                    abs(value.translation.width) >= Self.threshold
                if nowCrossed, !crossed {
                    WKInterfaceDevice.current().play(.click)
                }
                crossed = nowCrossed
                let words = !nowCrossed ? nil
                    : value.translation.width > 0 ? "Let go to complete" : "Let go for tomorrow"
                if letGo.wrappedValue != words { letGo.wrappedValue = words }
            }
            .onEnded { value in
                defer {
                    axisIsHorizontal = nil
                    crossed = false
                    letGo.wrappedValue = nil
                }
                let translation = value.translation.width
                let projected = translation
                    + (value.predictedEndTranslation.width - translation)
                    * 0.35
                withAnimation(reduceMotion
                    ? .easeOut(duration: 0.18)
                    : .spring(response: 0.32, dampingFraction: 0.82)) {
                    offset = 0
                }
                guard axisIsHorizontal == true,
                      projected * translation > 0,
                      abs(projected) >= Self.threshold
                else { return }
                // Automatic on release: nothing revealed to press.
                if translation > 0 {
                    WKInterfaceDevice.current().play(.success)
                    store.complete(item)
                } else {
                    WKInterfaceDevice.current().play(.directionUp)
                    store.scheduleTomorrow(item)
                }
            }
    }

    /// 1:1, then rubber-band past 80pt so the card never leaves
    /// the screen edge behind.
    private static func cardOffset(_ translation: CGFloat) -> CGFloat {
        let limit: CGFloat = 80
        let magnitude = abs(translation)
        guard magnitude > limit else { return translation }
        return (translation > 0 ? 1 : -1)
            * (limit + (magnitude - limit) * 0.35)
    }
}

// MARK: Desk

struct DeskPage: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        let now = Date()
        VStack(spacing: 2) {
            TrackedCaps(
                text: now.formatted(.dateTime.weekday(.abbreviated))
                    .uppercased()
            )
            Text(now.formatted(.dateTime.day()))
                .font(TypeScale.displayBold(54))
                .monospacedDigit()
                .lineLimit(1)
                .frame(height: 58)
            TrackedCaps(
                text: now.formatted(.dateTime.month(.abbreviated))
                    .uppercased(),
                size: 12, tracking: 3.4,
                color: .secondary, mono: true
            )
            if store.isFresh, let snapshot = store.snapshot {
                WatchRing(
                    fraction: snapshot.doneFraction,
                    label: snapshot.openCount == 0
                        && snapshot.totalCount > 0
                        ? "✓"
                        : "\(Int((snapshot.doneFraction * 100).rounded()))%",
                    size: 44
                )
                .padding(.top, 6)
                Text("\(snapshot.openCount) left")
                    .watchMono(11)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                WatchRing(fraction: 0, label: "—", size: 44, tint: .gray)
                    .padding(.top, 6)
                Text("Open iPhone app")
                    .watchFont(11)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("watch-desk")
    }
}

// MARK: Shelf

struct ShelfPage: View {
    @Environment(WatchStore.self) private var store

    /// Top five by open count; the rest are counted, not hidden.
    private var shown: [WatchArea] {
        guard let areas = store.snapshot?.areas else { return [] }
        return Array(
            areas.sorted { $0.openCount > $1.openCount }.prefix(5)
        )
    }

    var body: some View {
        VStack(spacing: 5) {
            if store.isFresh, !shown.isEmpty {
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(shown) { area in
                        Spine(area: area)
                    }
                }
                Rectangle()
                    .fill(Color.white.opacity(0.85))
                    .frame(height: 2)
                if let total = store.snapshot?.areas.count,
                   total > shown.count {
                    Text("+\(total - shown.count) areas")
                        .watchMono(11)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else if let snapshot = store.snapshot {
                    Text("\(snapshot.openCount) left today")
                        .watchMono(11)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } else {
                Spacer(minLength: 0)
                StaleNote()
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .accessibilityIdentifier("watch-shelf")
    }
}

/// One mini spine: count pill, full vertical name, icon at the
/// foot. Height by open count, clamped so the name always fits.
struct Spine: View {
    let area: WatchArea

    private var height: CGFloat {
        min(134, max(112, 112 + CGFloat(area.openCount) * 5))
    }

    /// Without the padding, the count, the icon and the gaps.
    private var nameLength: CGFloat { height - 12 - 17 - 15 - 6 }

    private var ink: Color { .ink(on: area.colorHex) }

    var body: some View {
        VStack(spacing: 3) {
            Text("\(area.openCount)")
                .watchFont(11, .semibold)
                .monospacedDigit()
                .foregroundStyle(ink)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(ink.opacity(0.22), in: Capsule())
            Spacer(minLength: 0)
            if let name = area.name {
                // As long as the room between count and icon. A name
                // that does not fit gets a little smaller, then "…".
                Text(name.uppercased())
                    .watchFont(11, .semibold)
                    .tracking(0.5)
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(width: nameLength)
                    .rotationEffect(.degrees(-90))
                    .frame(width: 14, height: nameLength)
            }
            Spacer(minLength: 0)
            Image(systemName: area.iconName)
                .font(TypeScale.icon(11))
                .foregroundStyle(ink)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(
            Color(watchHex: area.colorHex),
            in: UnevenRoundedRectangle(
                topLeadingRadius: 7, bottomLeadingRadius: 2,
                bottomTrailingRadius: 2, topTrailingRadius: 7,
                style: .continuous
            )
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(area.name ?? "Area"), \(area.openCount) open"
        )
    }
}

// MARK: Capture

/// Dictate (or scribble/type) a task. The text field brings the
/// watch's dictation; Add queues it for the phone's parser.
struct CaptureSheet: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(spacing: 8) {
            TextField("New task", text: $text)
                .accessibilityIdentifier("watch-capture-text")
            Button {
                store.capture(text)
                dismiss()
            } label: {
                Label("Add", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .disabled(text.trimmingCharacters(
                in: .whitespacesAndNewlines
            ).isEmpty)
            .accessibilityIdentifier("watch-capture-add")
            Text("Understood like quick capture")
                .watchFont(11)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 4)
    }
}
