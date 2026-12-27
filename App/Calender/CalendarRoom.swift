import SwiftUI
import Domain
import Application

/// The calendar, styled after the reference: a quiet centered hero
/// number, a spiral-bound pad whose page peels up over the rings to the
/// next month, icon tiles on days that have something on them, and an
/// Upcoming list below. Week mode keeps the hourly timeline.
struct CalendarRoom: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Mode: String, CaseIterable {
        case month = "Month"
        case week = "Week"
    }

    enum UpcomingSort: String {
        case byDate = "By date"
        case byArea = "By area"
    }

    /// Page-peel constants, named so the feel can be tuned in one place.
    private enum Peel {
        static let duration: Double = Tuning.peelDuration
        /// Release past this share of the page height completes the flip.
        static let commitFraction: CGFloat = Tuning.peelCommitFraction
        static let curlHeight: CGFloat = Tuning.peelCurlHeight
    }

    /// Settings → Default calendar mode; changes are remembered for
    /// "Last used".
    @State private var mode = AppSettings.calendarMode.mode
    private let preferences = AppPreferences()
    @State private var visibleMonth = LocalDay(containing: Date(), in: .current).firstOfMonth
    /// Owned by `RootView`, whose + adds to it.
    @Binding var selectedDay: LocalDay
    /// A new value scrolls to the top: Calendar was tapped in the bar.
    var home = 0
    @State private var upcomingSort = UpcomingSort.byDate
    /// Page peel: 0 = page flat, 1 = page fully peeled away.
    @State private var peelProgress: CGFloat = 0
    @State private var peelDirection = 1
    @State private var peelActive = false
    /// Invalidates a scheduled peel completion when the flip is reversed
    /// or interrupted by a mode switch.
    @State private var peelGeneration = 0
    @State private var padHeight: CGFloat = 400
    @State private var padWidth: CGFloat = 340
    /// Year jump: nil = month page showing; a year = the 12-month grid
    /// for that year replaces the page inside the pad.
    @State private var yearJumpYear: Int?
    /// Crossfade for far month jumps from the year grid.
    @State private var padOpacity: Double = 1
    /// Add-on-day capture, pre-dated to `captureDay`.
    @State private var captureDay = LocalDay(containing: Date(), in: .current)
    @State private var showsCapture = false
    /// Tapping a day opens its desk-page day screen.
    @State private var daySheet: DaySheetSelection?
    @Namespace private var segmentNamespace
    @State private var cache = CalendarCache()

    /// What the pages show, worked out once per change of the data. The
    /// room is drawn again for every frame of a page turn.
    @MainActor
    private final class CalendarCache {
        private var revision = -1
        var tiles: [LocalDay: DayTile?] = [:]
        var items: [LocalDay: [DayItem]] = [:]
        var counts: [String: Int] = [:]
        var suggestions: [UUID: [DateInterval]] = [:]
        private var suggestedAt = Date.distantPast
        private var buffer = -1
        /// Dates never change, so these stay.
        var names: [LocalDay: String] = [:]

        func upTo(_ current: Int) -> CalendarCache {
            if revision != current {
                revision = current
                tiles = [:]
                items = [:]
                counts = [:]
                suggestions = [:]
            }
            return self
        }

        /// Suggestions also depend on the clock and on the buffer setting.
        func freshSuggestions(_ current: Int) -> CalendarCache {
            _ = upTo(current)
            if buffer != AppSettings.bufferMinutes || Date().timeIntervalSince(suggestedAt) > 60 {
                buffer = AppSettings.bufferMinutes
                suggestedAt = Date()
                suggestions = [:]
            }
            return self
        }
    }

    /// "Dec 25".
    private func shortName(_ day: LocalDay) -> String {
        if let name = cache.names[day] { return name }
        let name = day.start(in: .current).formatted(.dateTime.month(.abbreviated).day())
        cache.names[day] = name
        return name
    }

    private var reduceAnimation: Bool { reduceMotion || AppSettings.reduceAnimation }

    var body: some View {
        RoomFrame(title: "Calendar") {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.l) {
                    hero
                    pad
                        .opacity(padOpacity)
                    if mode == .month {
                        upcoming
                    } else {
                        dayList
                    }
                    unscheduledTray
                }
                .padding(.horizontal, Spacing.screenInset)
                .padding(.top, Spacing.xs)
                .padding(.bottom, Spacing.section)
            }
            .scrollIndicators(.hidden)
            .scrollsToTop(on: home)
            // While a page peel is under the finger the room must not
            // scroll away with it (vertical page turn, device feedback).
            .scrollDisabled(peelActive)
        }
        .sheet(item: $daySheet) { selection in
            DaySheet(day: selection.day)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsCapture) {
            // The Event|Task sheet, pre-dated to the chosen day.
            AddItemSheet(initialDay: captureDay)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .onChange(of: mode) { _, newMode in
            yearJumpYear = nil
            UserDefaults.standard.set(newMode.rawValue, forKey: AppSettings.lastCalendarModeKey)
        }
    }

    // MARK: Hero
    //
    // Centered and quiet, as in the reference: one huge number, a gray
    // subtitle, nothing else competing. Today and the Month/Week switch
    // sit small at the top corners.

    private var periodRange: (start: LocalDay, end: LocalDay) {
        switch mode {
        case .month:
            return (visibleMonth, visibleMonth.addingMonths(1).adding(days: -1))
        case .week:
            let start = selectedDay.startOfWeek(firstWeekday: preferences.resolvedFirstWeekday)
            return (start, start.adding(days: 6))
        }
    }

    /// Open tasks dated in the visible period. In the current month only
    /// today onward counts — "remaining", as in the reference.
    private var heroCount: Int {
        let range = periodRange
        let floor = visibleMonth == model.todayDay.firstOfMonth && mode == .month
            ? model.todayDay : range.start
        return openTaskCount(from: floor, to: range.end)
    }

    /// Open tasks planned, due or booked at a time in these days, each
    /// counted once.
    private func openTaskCount(from first: LocalDay, to last: LocalDay) -> Int {
        let cache = cache.upTo(model.revision)
        let key = "\(first.daysSinceEpoch)-\(last.daysSinceEpoch)"
        if let known = cache.counts[key] { return known }
        let count = countOpenTasks(from: first, to: last)
        cache.counts[key] = count
        return count
    }

    private func countOpenTasks(from first: LocalDay, to last: LocalDay) -> Int {
        var ids = Set<UUID>()
        for row in model.allTasks where !row.task.isCompleted {
            for day in [row.task.plannedDay, row.task.deadline?.day].compactMap({ $0 })
            where day >= first && day <= last {
                ids.insert(row.task.id)
            }
        }
        let start = first.start(in: .current)
        let end = last.adding(days: 1).start(in: .current)
        for block in model.workBlocks where block.startDate < end && block.endDate > start {
            if let row = model.taskRow(block.taskID), !row.task.isCompleted {
                ids.insert(row.task.id)
            }
        }
        return ids.count
    }

    private var heroSubtitle: String {
        switch mode {
        case .week:
            return "Due this week"
        case .month:
            if visibleMonth == model.todayDay.firstOfMonth {
                return "Remaining this month"
            }
            let name = visibleMonth.start(in: .current)
                .formatted(.dateTime.month(.wide))
            return visibleMonth > model.todayDay.firstOfMonth
                ? "Due in \(name)" : "Open in \(name)"
        }
    }

    private var hero: some View {
        VStack(spacing: 2) {
            HStack {
                Button("Today") { goToToday() }
                    .accessibilityLabel("Go to today")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                Spacer(minLength: 0)
                segmentedControl
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                OdometerNumber(value: Double(heroCount))
                    .font(TypeScale.display(64))
                    .foregroundStyle(Color.ink)
                    .fixedSize()
                Text(heroSubtitle)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(heroCount) \(heroCount == 1 ? "task" : "tasks"), \(heroSubtitle)")
            // No .clipped(): Didot's line height cropped the hero
            // digit top/bottom on device (0 showed as a U).
            .frame(maxWidth: .infinity, minHeight: 96)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: heroSubtitle)
    }

    private var periodLabel: String {
        "\(periodRange.start.shortText) – \(periodRange.end.shortText)"
    }

    /// Small and gray, so the pad stays the picture.
    private var segmentedControl: some View {
        HStack(spacing: 2) {
            ForEach(Mode.allCases, id: \.self) { item in
                Button {
                    finishPeelInstantly()
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                        mode = item
                        if item == .month {
                            visibleMonth = selectedDay.firstOfMonth
                        }
                    }
                } label: {
                    Text(item.rawValue)
                        .font(TypeScale.caption.weight(mode == item ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(mode == item ? Color.ink : Color.secondaryText)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 28)
                        .background {
                            if mode == item {
                                Capsule()
                                    .fill(Color.elevated)
                                    .shadow(color: .black.opacity(0.10), radius: 4, y: 1)
                                    .matchedGeometryEffect(id: "calendar-mode", in: segmentNamespace)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == item ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.pill, in: Capsule())
    }

    // MARK: The pad

    private var pad: some View {
        ZStack(alignment: .top) {
            // Two stacked page edges under the pad, slightly inset, as
            // in the reference — paper depth, not a drop-shadow cartoon.
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(Color.paperBottom)
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(Color.paperBorder, lineWidth: 1)
                }
                .offset(y: 9)
                .scaleEffect(x: 0.972, y: 1)
                .opacity(0.65)
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(Color.paperBottom)
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(Color.paperBorder, lineWidth: 1)
                }
                .offset(y: 5)
                .scaleEffect(x: 0.986, y: 1)
                .opacity(0.9)

            if mode == .month, let yearJumpYear {
                yearPad(year: yearJumpYear)
                    .transition(reduceAnimation ? AnyTransition.opacity
                                : .opacity.combined(with: .scale(scale: 0.98)))
            } else if mode == .month {
                monthPad
                    .transition(.opacity)
            } else {
                weekPad
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    /// The month pad with the page peel: the next month's page sits
    /// underneath, the current page is clipped from the bottom as the
    /// fold rises, and a blank page-back curl rides the fold line.
    private var monthPad: some View {
        ZStack(alignment: .top) {
            // Through-paper clips (STEP 5): back legs behind
            // every page (peel page included), front legs over.
            spiralRings(.behindPaper)
            if peelActive {
                padPage(month: peelDirection > 0 ? visibleMonth.addingMonths(1) : visibleMonth,
                        interactive: false)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            padPage(month: peelDirection > 0 || !peelActive
                        ? visibleMonth : visibleMonth.addingMonths(-1),
                    interactive: !peelActive)
                .mask { Rectangle().padding(.bottom, clipBottom) }
                .allowsHitTesting(!peelActive)
            if peelActive, peelProgress > 0.01, peelProgress < 0.99 {
                curl
            }
            spiralRings(.overPaper)
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { padHeight = proxy.size.height; padWidth = proxy.size.width }
                    .onChange(of: proxy.size.height) { _, height in padHeight = height }
                    .onChange(of: proxy.size.width) { _, width in padWidth = width }
            }
        }
        // High priority so dragging the pad UP turns the page over
        // the spiral instead of scrolling the room or paging rooms;
        // room swipe still works from anywhere else / the tab bar.
        .highPriorityGesture(pageDrag)
        // 7-column grid of 28pt tiles: cap text growth inside the
        // pad; day labels speak full dates to VoiceOver regardless.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityHint("Drag up to turn to next month, down for previous. Tap a day to open it.")
    }

    private var clipBottom: CGFloat {
        guard peelActive else { return 0 }
        return (peelDirection > 0 ? peelProgress : 1 - peelProgress) * padHeight
    }

    /// The blank back of the turning page: a soft white cylinder with a
    /// shadow under it. Theme colors, so dark mode peels dark paper.
    private var curl: some View {
        let foldY = padHeight - clipBottom
        return RoundedRectangle(cornerRadius: Peel.curlHeight / 2, style: .continuous)
            .fill(LinearGradient(
                colors: [
                    Color.ink.opacity(0.08),
                    Color.paperTop,
                    Color.paperBottom,
                    Color.ink.opacity(0.13),
                ],
                startPoint: .top, endPoint: .bottom
            ))
            .frame(height: Peel.curlHeight)
            .padding(.horizontal, 2)
            .scaleEffect(y: 0.55 + 0.45 * sin(peelProgress * .pi), anchor: .center)
            .shadow(color: .black.opacity(0.16), radius: 14, y: 12)
            .offset(y: foldY - Peel.curlHeight / 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var weekPad: some View {
        ZStack(alignment: .top) {
            spiralRings(.behindPaper)
            VStack(spacing: 10) {
                padHeader(month: nil)
                weekdayHeader
                weekStrip
                timeline
            }
            .clipped()
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 16)
            .modifier(PaperSurface())
            spiralRings(.overPaper)
        }
        .accessibilityHint("Drag the pad header up or down to flip the page")
    }

    /// Paper surface: vertical gradient, warm 1pt border, top inner
    /// highlight, pad shadow token (light only).
    private struct PaperSurface: ViewModifier {
        func body(content: Content) -> some View {
            content
                .background {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color.paperTop, Color.paperBottom],
                        startPoint: .top, endPoint: .bottom
                    ))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(Color.paperBorder, lineWidth: 1)
                }
                .overlay(alignment: .top) {
                // Inner highlight where light catches the top edge.
                LinearGradient(
                    colors: [Color.white.opacity(0.55), Color.white.opacity(0)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 14)
                .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .allowsHitTesting(false)
            }
                .tokenShadow(.pad)
        }
    }

    /// One month page of the pad.
    private func padPage(month: LocalDay, interactive: Bool) -> some View {
        VStack(spacing: 8) {
            padHeader(month: month, interactive: interactive)
            weekdayHeader
            monthGrid(month: month)
        }
        .clipped()
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .modifier(PaperSurface())
    }

    /// Eleven clips through the pad page (shared `SpiralClips`,
    /// STEP 5; count and geometry unchanged). Called twice per
    /// pad: behind the paper and over it, so the back leg is
    /// hidden by the page and the front leg enters its hole.
    private func spiralRings(
        _ layer: SpiralClips.Layer
    ) -> some View {
        SpiralClips(count: 11, layer: layer)
    }

    private func padHeader(month: LocalDay?, interactive: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let month {
                let date = month.start(in: .current)
                Button {
                    finishPeelInstantly()
                    withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                        yearJumpYear = month.year
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(date.formatted(.dateTime.month(.wide)))
                            .font(TypeScale.headline)
                            .foregroundStyle(Color.overdue)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .minimumScaleFactor(0.7)
                            .layoutPriority(1)
                        Text(date.formatted(.dateTime.year()))
                            .font(TypeScale.headlineRegular)
                            .monospacedDigit()
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.down")
                            .font(TypeScale.micro)
                            .foregroundStyle(Color.secondaryText)
                    }
                    .frame(minHeight: 38)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!interactive)
                .accessibilityIdentifier("Year jump")
                .accessibilityLabel("\(month.monthText), jump to a month")
                Spacer(minLength: 0)
            } else {
                Text(periodLabel)
                    .font(TypeScale.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.7)
                    .layoutPriority(1)
                Spacer(minLength: 0)
            }
            Button {
                flip(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(TypeScale.calloutSemibold)
                    .foregroundStyle(Color.secondaryText)
                    .frame(width: 34, height: 38)
                    .alignmentGuide(.firstTextBaseline) { dimensions in
                        dimensions[VerticalAlignment.center] + 6
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!interactive)
            .accessibilityLabel(mode == .month ? "Previous month" : "Previous week")

            Button {
                flip(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(TypeScale.calloutSemibold)
                    .foregroundStyle(Color.secondaryText)
                    .frame(width: 34, height: 38)
                    .alignmentGuide(.firstTextBaseline) { dimensions in
                        dimensions[VerticalAlignment.center] + 6
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!interactive)
            .accessibilityLabel(mode == .month ? "Next month" : "Next week")
        }
        .frame(maxWidth: .infinity)
        .frame(height: 38)
        .clipped()
        .accessibilityElement(children: .contain)
        // Week mode flips from the header only, so the timeline scrolls.
        .gesture(pageDrag, including: month == nil ? .all : .none)
    }

    /// Swiping the pad peels the page with the finger, like turning
    /// a page: LEFT is next month, RIGHT is previous (horizontal is
    /// primary, device feedback); vertical drag (up next, down
    /// previous) still works. Progress follows the finger 1:1 on
    /// the dominant axis. Release past the commit share (or flick)
    /// completes it; anything else springs back.
    private var pageDrag: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard mode == .month, !reduceAnimation else { return }
                // Vertical is primary (turn the page UP over the
                // spiral, like the reference); horizontal only wins
                // when it is clearly the dominant axis.
                let horizontal = abs(value.translation.width)
                    > abs(value.translation.height) * 1.6
                let direction = horizontal
                    ? (value.translation.width < 0 ? 1 : -1)
                    : (value.translation.height < 0 ? 1 : -1)
                if !peelActive || direction != peelDirection {
                    peelGeneration += 1
                    peelDirection = direction
                    peelActive = true
                }
                peelProgress = min(1, horizontal
                    ? abs(value.translation.width) / max(padWidth, 1)
                    : abs(value.translation.height) / max(padHeight, 1))
            }
            .onEnded { value in
                if mode == .week {
                    let predicted = value.predictedEndTranslation
                    if abs(predicted.width) >= abs(predicted.height) {
                        if predicted.width < -70 { flip(1) }
                        else if predicted.width > 70 { flip(-1) }
                    } else if predicted.height < -70 { flip(1) }
                    else if predicted.height > 70 { flip(-1) }
                    return
                }
                guard peelActive else { return }
                let predicted = max(
                    abs(value.predictedEndTranslation.width) / max(padWidth, 1),
                    abs(value.predictedEndTranslation.height) / max(padHeight, 1)
                )
                if peelProgress >= Peel.commitFraction || predicted >= 0.55 {
                    animatePeel(to: 1, commit: true)
                } else {
                    animatePeel(to: 0, commit: false)
                }
            }
    }

    private func flip(_ direction: Int) {
        if mode == .week {
            withAnimation(Motion.page(reduceMotion: reduceMotion)) {
                selectedDay = selectedDay.adding(days: 7 * direction)
                visibleMonth = selectedDay.firstOfMonth
            }
            return
        }
        if reduceAnimation {
            peelGeneration += 1
            peelActive = false
            peelProgress = 0
            withAnimation(.easeInOut(duration: 0.2)) { applyMonth(direction) }
            return
        }
        if peelActive {
            // Tapping back mid-peel reverses it; tapping on is ignored.
            if direction != peelDirection {
                animatePeel(to: 0, commit: false)
            }
            return
        }
        peelDirection = direction
        peelActive = true
        peelProgress = 0
        animatePeel(to: 1, commit: true)
    }

    private func animatePeel(to target: CGFloat, commit: Bool) {
        peelGeneration += 1
        let generation = peelGeneration
        let direction = peelDirection
        let distance = abs(target - peelProgress)
        withAnimation(.easeInOut(duration: Peel.duration * Double(max(distance, 0.15)))) {
            peelProgress = target
        }
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Peel.duration * Double(max(distance, 0.15)) + 0.03
        ) {
            guard generation == peelGeneration else { return }
            if commit { applyMonth(direction) }
            peelActive = false
            peelProgress = 0
        }
    }

    /// A mode switch mid-peel lands the flip first, instantly.
    private func finishPeelInstantly() {
        guard peelActive else { return }
        peelGeneration += 1
        if peelProgress >= Peel.commitFraction {
            applyMonth(peelDirection)
        }
        peelActive = false
        peelProgress = 0
    }

    private func applyMonth(_ direction: Int) {
        visibleMonth = visibleMonth.addingMonths(direction)
        if selectedDay.firstOfMonth != visibleMonth {
            selectedDay = model.todayDay.firstOfMonth == visibleMonth
                ? model.todayDay
                : visibleMonth
        }
    }

    private func goToToday() {
        finishPeelInstantly()
        yearJumpYear = nil
        withAnimation(Motion.page(reduceMotion: reduceMotion)) {
            selectedDay = model.todayDay
            visibleMonth = model.todayDay.firstOfMonth
        }
    }

    // MARK: Year jump
    //
    // Tapping the month name swaps the page inside the pad for twelve
    // mini months, so a far month is one tap instead of many peels.

    /// Open tasks dated in a month, counted exactly as the hero counts
    /// the visible month (current month: today onward).
    private func openTaskCount(inMonthStarting month: LocalDay) -> Int {
        let end = month.addingMonths(1).adding(days: -1)
        let floor = month == model.todayDay.firstOfMonth ? model.todayDay : month
        return openTaskCount(from: floor, to: end)
    }

    private func yearPad(year: Int) -> some View {
        ZStack(alignment: .top) {
            spiralRings(.behindPaper)
            VStack(spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Button {
                        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                            yearJumpYear = nil
                        }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(String(year))
                                .font(TypeScale.headline)
                                .monospacedDigit()
                                .foregroundStyle(Color.ink)
                                .lineLimit(1)
                            Image(systemName: "chevron.up")
                                .font(TypeScale.micro)
                                .foregroundStyle(Color.secondaryText)
                        }
                        .frame(minHeight: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("Year jump")
                    .accessibilityLabel("\(String(year)), back to \(visibleMonth.monthText)")
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                            yearJumpYear = year - 1
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(TypeScale.calloutSemibold)
                            .foregroundStyle(Color.secondaryText)
                            .frame(width: 34, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Previous year")
                    Button {
                        withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                            yearJumpYear = year + 1
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(TypeScale.calloutSemibold)
                            .foregroundStyle(Color.secondaryText)
                            .frame(width: 34, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Next year")
                }
                .frame(height: 38)
                .clipped()

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 8), count: 3),
                    spacing: 8
                ) {
                    ForEach(1...12, id: \.self) { monthNumber in
                        // Safe: month 1...12, day 1 is always a real day.
                        let month = try! LocalDay(year: year, month: monthNumber, day: 1)
                        yearMonthCard(month)
                    }
                }
            }
            .clipped()
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 16)
            .modifier(PaperSurface())
            spiralRings(.overPaper)
        }
    }

    private func yearMonthCard(_ month: LocalDay) -> some View {
        let isDisplayed = month == visibleMonth
        let isTodayMonth = month == model.todayDay.firstOfMonth
        let count = openTaskCount(inMonthStarting: month)
        let date = month.start(in: .current)
        let fullName = date.formatted(.dateTime.month(.wide))
        return Button {
            jump(toMonth: month)
        } label: {
            VStack(spacing: 3) {
                Text(date.formatted(.dateTime.month(.abbreviated)))
                    .font(TypeScale.callout.weight(isDisplayed ? .bold : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(count == 1 ? "1 task" : "\(count) tasks")
                    .font(TypeScale.caption)
                    .monospacedDigit()
                    .foregroundStyle(isDisplayed ? Color.page.opacity(0.75) : Color.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                // Today-month dot; space reserved on every card so the
                // grid rows never shift.
                Circle()
                    .fill(isTodayMonth
                        ? (isDisplayed ? Color.page : Color.overdue)
                        : Color.clear)
                    .frame(width: 5, height: 5)
            }
            .foregroundStyle(isDisplayed ? Color.page : Color.ink)
            .frame(minWidth: 0, maxWidth: .infinity)
            .frame(minHeight: 58)
            .padding(.vertical, 6)
            .background(
                isDisplayed ? Color.ink : Color.pill.opacity(0.55),
                in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
            )
            .overlay {
                if isTodayMonth, !isDisplayed {
                    RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                        .strokeBorder(Color.ink.opacity(0.35), lineWidth: 1)
                }
            }
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(fullName)
        .accessibilityLabel(
            "\(fullName) \(String(month.year)), \(count) open \(count == 1 ? "task" : "tasks")\(isTodayMonth ? ", current month" : "")"
        )
        .accessibilityAddTraits(isDisplayed ? .isSelected : [])
    }

    private func jump(toMonth target: LocalDay) {
        let diff = (target.year - visibleMonth.year) * 12
            + (target.month - visibleMonth.month)
        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
            yearJumpYear = nil
        }
        guard diff != 0 else { return }
        if abs(diff) == 1 {
            // Adjacent: let the month page return, then peel as usual.
            DispatchQueue.main.asyncAfter(deadline: .now() + (reduceAnimation ? 0.05 : 0.28)) {
                flip(diff)
            }
            return
        }
        // Far jump: crossfade the pad to the target month.
        let land = {
            visibleMonth = target
            selectedDay = model.todayDay.firstOfMonth == target
                ? model.todayDay
                : target
        }
        if reduceAnimation {
            land()
            return
        }
        withAnimation(.easeInOut(duration: 0.16)) { padOpacity = 0.15 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) {
            land()
            withAnimation(.easeInOut(duration: 0.22)) { padOpacity = 1 }
        }
    }

    private var weekdayHeader: some View {
        // Monday-first names, rotated to the Settings first weekday.
        let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let offset = (preferences.resolvedFirstWeekday.rawValue + 5) % 7
        let ordered = Array(names[offset...] + names[..<offset])
        return HStack(spacing: 2) {
            ForEach(ordered, id: \.self) { name in
                Text(name)
                    .font(TypeScale.micro)
                    .tracking(0.4)
                    .foregroundStyle(name == "Sat" || name == "Sun" ? Color.weekend : Color.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 14)
                    .multilineTextAlignment(.center)
                    .clipped()
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Month grid

    private func monthDays(of month: LocalDay) -> [LocalDay] {
        let first = month.startOfWeek(firstWeekday: preferences.resolvedFirstWeekday)
        return (0..<42).map { first.adding(days: $0) }
    }

    private func monthGrid(month: LocalDay) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 2), count: 7),
            spacing: 2
        ) {
            ForEach(monthDays(of: month), id: \.self) { day in
                dayCell(day, inMonth: day.month == month.month)
            }
        }
    }

    private var weekStrip: some View {
        HStack(spacing: 2) {
            ForEach(0..<7, id: \.self) { offset in
                dayCell(
                    selectedDay.startOfWeek(firstWeekday: preferences.resolvedFirstWeekday)
                        .adding(days: offset),
                    inMonth: true,
                    inWeekStrip: true
                )
            }
        }
    }

    /// What a day's tile shows: the area with the most on that day.
    /// One tile only, as in the reference.
    private struct DayTile {
        let iconName: String
        let colorHex: String?
        let count: Int
    }

    private func tile(on day: LocalDay) -> DayTile? {
        let cache = cache.upTo(model.revision)
        if let known = cache.tiles[day] { return known }
        let tile = makeTile(on: day)
        cache.tiles.updateValue(tile, forKey: day)
        return tile
    }

    private func makeTile(on day: LocalDay) -> DayTile? {
        var counts: [String: (icon: String, hex: String?, count: Int)] = [:]
        func add(icon: String, hex: String?) {
            let key = hex ?? icon
            counts[key] = (icon, hex, (counts[key]?.count ?? 0) + 1)
        }
        for row in model.allTasks where !row.task.isCompleted
            && (row.task.plannedDay == day || row.task.deadline?.day == day) {
            if let category = model.category(row.task.categoryID) {
                add(icon: category.iconName, hex: category.colorHex)
            } else if let project = model.project(row.task.projectID) {
                add(icon: "folder", hex: project.colorHex)
            } else {
                add(icon: "checkmark.circle", hex: nil)
            }
        }
        for block in model.workBlocks where block.covers(day)
            && !(model.taskRow(block.taskID)?.task.isCompleted ?? false) {
            if let category = model.category(model.taskRow(block.taskID)?.task.categoryID) {
                add(icon: category.iconName, hex: category.colorHex)
            } else if let project = model.project(block.projectID) {
                add(icon: "folder", hex: project.colorHex)
            } else {
                add(icon: "clock", hex: nil)
            }
        }
        for occurrence in model.occurrences(on: day) where !occurrence.isCompleted {
            if let hex = colorHex(for: occurrence) {
                add(icon: areaIcon(for: occurrence), hex: hex)
            } else {
                add(icon: "repeat", hex: nil)
            }
        }
        for event in model.events {
            switch event.timing {
            case .timed(let start, _):
                if LocalDay(containing: start, in: .current) == day {
                    add(icon: "calendar", hex: nil)
                }
            case .allDay(let first, let last):
                if day >= first, day <= last { add(icon: "calendar", hex: nil) }
            }
        }
        // Apple Calendar, read-only: shown calendars only, in their
        // own colors. Never stored, never edited here.
        for event in model.appleEvents(on: day) {
            add(icon: "calendar", hex: event.colorHex)
        }
        guard let best = counts.values.max(by: { $0.count < $1.count }) else { return nil }
        return DayTile(iconName: best.icon, colorHex: best.hex,
                       count: itemCount(on: day))
    }

    private func itemCount(on day: LocalDay) -> Int {
        items(on: day).count
    }

    private func areaIcon(for occurrence: CalendarOccurrence) -> String {
        switch occurrence.owner.kind {
        case .routine:
            let routine = model.routines.first { $0.id == occurrence.owner.id }
            return model.category(routine?.categoryID)?.iconName ?? "repeat"
        case .task:
            let row = model.taskRow(occurrence.owner.id)
            return model.category(row?.task.categoryID)?.iconName ?? "checkmark.circle"
        default:
            return "repeat"
        }
    }

    /// One realistic tile: muted color, top inner highlight, soft
    /// small shadow, light icon. Shared by day cells and Upcoming.
    private func iconTile(iconName: String, color: Color, size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
            .fill(color.opacity(0.88))
            .frame(width: size, height: size)
            .overlay {
                RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Color.white.opacity(0.25), Color.white.opacity(0)],
                        startPoint: .top, endPoint: .center
                    ))
            }
            .overlay {
                Image(systemName: iconName)
                    .font(TypeScale.icon(size * 0.46))
                    .foregroundStyle(.white)
            }
            .shadow(color: .black.opacity(0.14), radius: 2.5, y: 1.5)
    }

    private func tileView(_ tile: DayTile, day: LocalDay, size: CGFloat = 28) -> some View {
        ZStack(alignment: .bottomTrailing) {
            iconTile(
                iconName: tile.iconName,
                color: tile.colorHex.map { Color.fill(hex: $0) } ?? Color.secondaryText,
                size: size
            )
            Text("\(day.day)")
                .font(.system(size: 9, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Color.secondaryText)
                .padding(.horizontal, 3)
                .padding(.vertical, 0.5)
                .background(Color.paperTop, in: Capsule())
                .shadow(color: .black.opacity(0.10), radius: 1.5, y: 1)
                .offset(x: 3, y: 3)
        }
        .frame(width: size + 6, height: size + 6)
    }

    private func numberColor(_ day: LocalDay, inMonth: Bool) -> Color {
        let weekday = day.weekday
        let isWeekend = weekday == .saturday || weekday == .sunday
        if inMonth { return isWeekend ? .weekend : .ink }
        return (isWeekend ? Color.weekend : .secondaryText).opacity(0.5)
    }

    private func dayCell(_ day: LocalDay, inMonth: Bool, inWeekStrip: Bool = false) -> some View {
        let isSelected = day == selectedDay
        let isToday = day == model.todayDay
        let dayTile = inMonth ? tile(on: day) : nil
        return Button {
            withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                selectedDay = day
                if day.firstOfMonth != visibleMonth, mode == .month {
                    visibleMonth = day.firstOfMonth
                }
            }
            daySheet = DaySheetSelection(day: day)
        } label: {
            // Fixed 44pt rows; the caption line is reserved on every
            // cell so TODAY never shifts the grid, and every number
            // shares the same baseline.
            VStack(spacing: 0) {
                ZStack {
                    if isSelected, !isToday {
                        Circle()
                            .fill(inWeekStrip ? Color.ink.opacity(0.12) : Color.pill)
                            .frame(width: 32, height: 32)
                    }
                    if let dayTile {
                        tileView(dayTile, day: day)
                            .overlay {
                                if isToday {
                                    RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                                        .strokeBorder(Color.ink, lineWidth: 1.8)
                                        .frame(width: 33, height: 33)
                                }
                            }
                    } else if isToday {
                        // Today: filled black circle (white on dark
                        // paper), white tabular number, soft shadow.
                        Text("\(day.day)")
                            .font(TypeScale.bodyMedium)
                            .monospacedDigit()
                            .foregroundStyle(Color.page)
                            .frame(width: 32, height: 32)
                            .background(Color.ink, in: Circle())
                            .shadow(color: .black.opacity(0.22), radius: 3, y: 1.5)
                    } else {
                        Text("\(day.day)")
                            .font(TypeScale.bodyMedium)
                            .monospacedDigit()
                            .foregroundStyle(numberColor(day, inMonth: inMonth))
                    }
                }
                .overlay {
                    if inWeekStrip, isSelected {
                        if dayTile != nil {
                            RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                                .strokeBorder(
                                    isToday ? Color.overdue : Color.ink,
                                    lineWidth: 1.6
                                )
                                .frame(width: 36, height: 36)
                        } else {
                            Circle()
                                .strokeBorder(
                                    isToday ? Color.overdue : Color.ink,
                                    lineWidth: 1.6
                                )
                                .frame(width: 36, height: 36)
                        }
                    }
                }
                .frame(height: 35)
                Text(isToday ? "TODAY" : " ")
                    .font(TypeScale.micro)
                    .tracking(0.8)
                    .foregroundStyle(
                        inWeekStrip && isToday
                            ? AnyShapeStyle(Color.overdue)
                            : AnyShapeStyle(Color.secondaryText)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .frame(height: 9)
                    .clipped()
                    .accessibilityHidden(true)
            }
            .frame(minWidth: 0, maxWidth: .infinity)
            .frame(height: 44)
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dayAccessibilityLabel(day, tile: dayTile))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        // Long-press: add straight onto this day. A menu, not a drag,
        // so it never fights the pad peel or tap-to-select.
        .contextMenu {
            Button {
                selectedDay = day
                if day.firstOfMonth != visibleMonth, mode == .month {
                    visibleMonth = day.firstOfMonth
                }
                captureDay = day
                showsCapture = true
            } label: {
                Label("Add task on \(shortName(day))",
                      systemImage: "plus")
            }
            if day != model.todayDay {
                Button {
                    goToToday()
                } label: {
                    Label("Go to today", systemImage: "calendar")
                }
            }
        }
    }

    private func dayAccessibilityLabel(_ day: LocalDay, tile: DayTile?) -> String {
        var parts = [shortName(day)]
        if day == model.todayDay { parts.append("today") }
        if let tile {
            parts.append(tile.count == 1 ? "1 task" : "\(tile.count) tasks")
        }
        return parts.joined(separator: ", ")
    }

    private func colorHex(for occurrence: CalendarOccurrence) -> String? {
        switch occurrence.owner.kind {
        case .routine:
            let routine = model.routines.first { $0.id == occurrence.owner.id }
            return model.category(routine?.categoryID)?.colorHex
        case .task:
            let row = model.taskRow(occurrence.owner.id)
            return model.category(row?.task.categoryID)?.colorHex
                ?? model.project(row?.task.projectID)?.colorHex
        default:
            return nil
        }
    }

    // MARK: Upcoming
    //
    // The reference's list under the pad: tile, title, gray date, and a
    // right-aligned figure — here the estimate or start time.

    private struct UpcomingItem: Identifiable {
        let id: String
        let day: LocalDay
        let title: String
        let iconName: String
        let colorHex: String?
        let areaName: String
        let trailing: String
    }

    private var upcomingAnchor: LocalDay {
        selectedDay.firstOfMonth == visibleMonth ? selectedDay : visibleMonth
    }

    private var upcomingItems: [UpcomingItem] {
        let range = (start: visibleMonth, end: visibleMonth.addingMonths(1).adding(days: -1))
        var items: [UpcomingItem] = []
        for row in model.allTasks where !row.task.isCompleted {
            let days = [row.task.plannedDay, row.task.deadline?.day]
                .compactMap { $0 }
                .filter { $0 >= upcomingAnchor && $0 <= range.end }
            guard let day = days.min() else { continue }
            let category = model.category(row.task.categoryID)
            let project = model.project(row.task.projectID)
            items.append(UpcomingItem(
                id: "task-\(row.id)", day: day, title: row.task.title,
                iconName: category?.iconName ?? (project == nil ? "checkmark.circle" : "folder"),
                colorHex: category?.colorHex ?? project?.colorHex,
                areaName: category?.name ?? project?.title ?? "",
                trailing: row.task.estimatedDuration.map(durationText) ?? ""
            ))
        }
        var monthDays: [LocalDay] = []
        var next = upcomingAnchor
        while next <= range.end {
            monthDays.append(next)
            next = next.adding(days: 1)
        }
        for day in monthDays {
            for occurrence in model.occurrences(on: day) where !occurrence.isCompleted {
                items.append(UpcomingItem(
                    id: "occurrence-\(occurrence.id)", day: day, title: occurrence.title,
                    iconName: areaIcon(for: occurrence),
                    colorHex: colorHex(for: occurrence),
                    areaName: "",
                    trailing: occurrence.effectiveDate.timeText
                ))
            }
        }
        // One that spans several days is listed on the first of them.
        var listed = Set<String>()
        for (day, event) in monthDays.flatMap({ day in model.appleEvents(on: day).map { (day, $0) } })
        where listed.insert(event.id).inserted {
            items.append(UpcomingItem(
                id: "apple-\(event.id)-\(day)", day: day, title: event.title,
                iconName: "calendar", colorHex: event.colorHex,
                areaName: event.calendarTitle,
                trailing: event.isAllDay ? "All day" : event.start.timeText
            ))
        }
        switch upcomingSort {
        case .byDate:
            return items.sorted { ($0.day, $0.title) < ($1.day, $1.title) }
        case .byArea:
            return items.sorted { ($0.areaName, $0.day, $0.title) < ($1.areaName, $1.day, $1.title) }
        }
    }

    private var upcoming: some View {
        let upcomingItems = upcomingItems
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Upcoming")
                    .font(TypeScale.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Menu {
                    Button("By date") { upcomingSort = .byDate }
                    Button("By area") { upcomingSort = .byArea }
                } label: {
                    HStack(spacing: 4) {
                        Text(upcomingSort.rawValue)
                        Image(systemName: "chevron.down")
                            .font(TypeScale.micro)
                    }
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 30)
                    .background(Color.pill, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Sort upcoming, currently \(upcomingSort.rawValue)")
            }
            if upcomingItems.isEmpty {
                Text("Nothing upcoming in \(visibleMonth.start(in: .current).formatted(.dateTime.month(.wide))).")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.vertical, 8)
            } else {
                ForEach(Array(upcomingItems.prefix(20))) { item in
                    upcomingRow(item)
                }
                if upcomingItems.count > 20 {
                    Text("And \(upcomingItems.count - 20) more this month.")
                        .font(TypeScale.caption)
                        .foregroundStyle(Color.secondaryText)
                        .padding(.top, Spacing.xs)
                }
            }
        }
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: selectedDay)
    }

    private func upcomingRow(_ item: UpcomingItem) -> some View {
        Button {
            withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                selectedDay = item.day
            }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                iconTile(
                    iconName: item.iconName,
                    color: item.colorHex.map { Color.fill(hex: $0) } ?? Color.secondaryText,
                    size: 34
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(TypeScale.bodyMedium)
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(upcomingSubtitle(item.day))
                        .font(TypeScale.caption)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.85)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
                Text(item.trailing)
                    .font(TypeScale.subhead)
                    .monospacedDigit()
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 52, alignment: .trailing)
            }
            .frame(minHeight: 52)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title), \(upcomingSubtitle(item.day))\(item.trailing.isEmpty ? "" : ", \(item.trailing)")")
    }

    /// "Tomorrow, Dec 18" — relative first, as in the reference.
    private func upcomingSubtitle(_ day: LocalDay) -> String {
        let date = day.start(in: .current)
        let short = date.formatted(.dateTime.month(.abbreviated).day())
        if day == model.todayDay { return "Today, \(short)" }
        if day == model.todayDay.adding(days: 1) { return "Tomorrow, \(short)" }
        return "\(date.formatted(.dateTime.weekday(.wide))), \(short)"
    }

    // MARK: Week timeline

    private struct TimelineItem: Identifiable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let colorHex: String?
        let isDone: Bool
    }

    private var timelineItems: [TimelineItem] {
        var items: [TimelineItem] = []
        for block in model.workBlocks
        where block.covers(selectedDay) && !block.isAllDaySpan {
            let dayStart = selectedDay.start(in: .current)
            items.append(TimelineItem(
                id: "block-\(block.id)", title: block.title,
                start: max(block.startDate, dayStart),
                end: max(block.endDate, max(block.startDate, dayStart)),
                colorHex: model.project(block.projectID)?.colorHex
                    ?? model.category(model.taskRow(block.taskID)?.task.categoryID)?.colorHex,
                isDone: model.taskRow(block.taskID)?.task.isCompleted ?? false
            ))
        }
        for event in model.events {
            if case .timed(let start, let end) = event.timing,
               LocalDay(containing: start, in: .current) == selectedDay {
                items.append(TimelineItem(
                    id: "event-\(event.id)", title: event.title,
                    start: start, end: end, colorHex: nil, isDone: false
                ))
            }
        }
        for event in model.appleEvents
        where !event.isAllDay && event.days().contains(selectedDay) {
            let dayStart = selectedDay.start(in: .current)
            items.append(TimelineItem(
                id: "apple-\(event.id)", title: event.title,
                start: max(event.start, dayStart),
                end: max(event.end, max(event.start, dayStart)),
                colorHex: event.colorHex, isDone: false
            ))
        }
        for occurrence in model.occurrenceRows
        where LocalDay(containing: occurrence.effectiveDate, in: .current) == selectedDay {
            items.append(TimelineItem(
                id: "occurrence-\(occurrence.id)", title: occurrence.title,
                start: occurrence.effectiveDate,
                end: occurrence.effectiveDate.addingTimeInterval(occurrence.estimatedDuration ?? 1800),
                colorHex: colorHex(for: occurrence),
                isDone: occurrence.isCompleted
            ))
        }
        return items.sorted { $0.start < $1.start }
    }

    private var timeline: some View {
        let items = timelineItems
        let working = model.workingWindow(on: selectedDay)
        let dayStart = selectedDay.start(in: .current)
        func minutes(_ date: Date) -> Int { Int(date.timeIntervalSince(dayStart) / 60) }
        // Settings → Timeline hours: all day shows the whole day;
        // working hours starts at the working window (8–18 until set)
        // and stretches to fit items outside it.
        let allDay = preferences.timelineHours == .allDay
        var startMinutes = allDay ? 0 : (working.map { minutes($0.start) } ?? 8 * 60)
        var endMinutes = allDay ? 24 * 60 : (working.map { minutes($0.end) } ?? 18 * 60)
        for item in items {
            startMinutes = min(startMinutes, minutes(item.start))
            endMinutes = max(endMinutes, minutes(item.end))
        }
        let startHour = max(0, startMinutes / 60)
        let endHour = min(24, max(startHour + 4, (endMinutes + 59) / 60))
        let hourHeight: CGFloat = 54
        let ghosts = ghostSuggestions

        return VStack(alignment: .leading, spacing: 8) {
            if working == nil {
                Text(model.workingHours.isEmpty
                    ? "No working hours set, so the whole day is hatched."
                    : "Not a working day.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
            }
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(startHour..<endHour, id: \.self) { hour in
                        HStack(alignment: .top, spacing: 8) {
                            Text(hourLabel(hour))
                                .font(TypeScale.caption)
                                .foregroundStyle(Color.secondaryText)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(width: 44, alignment: .trailing)
                                .clipped()
                            ZStack(alignment: .topLeading) {
                                if !isWorkingHour(hour, working: working, dayStart: dayStart) {
                                    // Softer than the shared pattern:
                                    // off-hours recede behind blocks.
                                    HatchPattern().opacity(0.5)
                                }
                                Rectangle()
                                    .fill(Color.hairline)
                                    .frame(height: 1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .frame(height: hourHeight, alignment: .top)
                    }
                }

                ForEach(items) { item in
                    timelineBlock(
                        item,
                        conflicts: items.contains {
                            $0.id != item.id && $0.start < item.end && item.start < $0.end
                        }
                    )
                    .padding(.leading, 56)
                    .offset(y: CGFloat(minutes(item.start) - startHour * 60) / 60 * hourHeight)
                    .frame(height: max(30, CGFloat(minutes(item.end) - minutes(item.start)) / 60 * hourHeight - 3))
                }

                ForEach(ghosts) { ghost in
                    Button {
                        Task { await model.acceptSuggestion(ghost.interval, for: ghost.task) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles").font(TypeScale.caption)
                            Text("Suggested: \(ghost.task.title), \(ghost.interval.start.timeText)")
                                .font(TypeScale.caption)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        }
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .background(Color.card.opacity(0.45), in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                                .strokeBorder(Color.secondaryText.opacity(0.55), style: StrokeStyle(lineWidth: 1.1, dash: [4, 4]))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Schedule \(ghost.task.title) at \(ghost.interval.start.timeText)")
                    .padding(.leading, 56)
                    .offset(y: CGFloat(minutes(ghost.interval.start) - startHour * 60) / 60 * hourHeight)
                }

                if selectedDay == model.todayDay {
                    let now = Date()
                    let nowMinutes = minutes(now)
                    if nowMinutes >= startHour * 60, nowMinutes < endHour * 60 {
                        HStack(spacing: 5) {
                            Text(now.formatted(date: .omitted, time: .shortened))
                                .font(TypeScale.micro)
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.overdue, in: Capsule())
                            Rectangle().fill(Color.overdue).frame(height: 1.5)
                        }
                        .padding(.leading, 1)
                        // Center the pill on the line's minute.
                        .offset(y: CGFloat(nowMinutes - startHour * 60) / 60 * hourHeight - 8)
                        .accessibilityHidden(true)
                    }
                }
            }
        }
    }

    private func isWorkingHour(_ hour: Int, working: DateInterval?, dayStart: Date) -> Bool {
        guard let working else { return false }
        let hourStart = dayStart.addingTimeInterval(TimeInterval(hour * 3600))
        return hourStart >= working.start && hourStart < working.end
    }

    private func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour % 24, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func timelineBlock(_ item: TimelineItem, conflicts: Bool) -> some View {
        let color = item.colorHex.map { Color.fill(hex: $0) } ?? .gray
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(TypeScale.subhead)
                    .strikethrough(item.isDone)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(item.start.rangeText(to: item.end))
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            if conflicts {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.overdue)
                    .accessibilityLabel("Overlaps something else")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            conflicts ? Color.overdue.opacity(0.10) : color.opacity(0.16),
            in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                .strokeBorder(
                    conflicts ? Color.overdue : Color.hairline,
                    style: StrokeStyle(lineWidth: conflicts ? 1.4 : 1, dash: conflicts ? [5, 4] : [])
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// Suggested slots for the first unscheduled task that land on the
    /// selected day, drawn as dashed ghosts. Tapping books one.
    private struct Ghost: Identifiable {
        let task: TaskItem
        let interval: DateInterval
        var id: Date { interval.start }
    }

    private var ghostSuggestions: [Ghost] {
        guard let first = model.unscheduledTasks.first else { return [] }
        return model.suggestions(for: first.task)
            .filter { LocalDay(containing: $0.start, in: .current) == selectedDay }
            .prefix(preferences.suggestionsShown)
            .map { Ghost(task: first.task, interval: $0) }
    }

    // MARK: Selected day / whole month

    private enum DayItem: Identifiable {
        case task(TaskRow)
        /// A task at its booked time: completable like any task.
        case timedTask(TaskRow, ScheduledWorkBlock)
        case block(ScheduledWorkBlock)
        case event(CalendarEventSnapshot)
        case occurrence(CalendarOccurrence)
        case appleEvent(AppleCalendarEvent)

        var id: String {
            switch self {
            case .task(let row): "task-\(row.id)"
            case .timedTask(_, let block), .block(let block): "block-\(block.id)"
            case .event(let event): "event-\(event.id)"
            case .occurrence(let occurrence): "occurrence-\(occurrence.id)"
            case .appleEvent(let event): "apple-\(event.id)"
            }
        }
    }

    private func items(on day: LocalDay) -> [DayItem] {
        let cache = cache.upTo(model.revision)
        if let known = cache.items[day] { return known }
        let items = makeItems(on: day)
        cache.items[day] = items
        return items
    }

    private func makeItems(on day: LocalDay) -> [DayItem] {
        var timed: [(Date, DayItem)] = []
        var untimed: [DayItem] = []
        // A task with a booked time this day is shown once, at that time.
        let blockedTaskIDs = Set(
            model.workBlocks
                .filter { $0.covers(day) }
                .compactMap(\.taskID)
        )
        for row in model.allTasks where row.task.plannedDay == day || row.task.deadline?.day == day {
            if blockedTaskIDs.contains(row.id) { continue }
            untimed.append(.task(row))
        }
        for block in model.workBlocks where block.covers(day) {
            // A repeating task is completed by its occurrence, not here.
            let item: DayItem = if let row = model.taskRow(block.taskID), row.task.schedule == nil {
                .timedTask(row, block)
            } else {
                .block(block)
            }
            if block.isAllDaySpan {
                untimed.append(item)
            } else {
                timed.append((
                    max(block.startDate, day.start(in: .current)),
                    item
                ))
            }
        }
        for event in model.events {
            switch event.timing {
            case .timed(let start, _):
                if LocalDay(containing: start, in: .current) == day {
                    timed.append((start, .event(event)))
                }
            case .allDay(let first, let last):
                if day >= first, day <= last {
                    untimed.append(.event(event))
                }
            }
        }
        for occurrence in model.occurrences(on: day) {
            timed.append((occurrence.effectiveDate, .occurrence(occurrence)))
        }
        for event in model.appleEvents(on: day) {
            if event.isAllDay {
                untimed.append(.appleEvent(event))
            } else {
                timed.append((
                    max(event.start, day.start(in: .current)),
                    .appleEvent(event)
                ))
            }
        }
        return timed.sorted { $0.0 < $1.0 }.map(\.1) + untimed
    }

    @ViewBuilder
    private var dayList: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: selectedDay == model.todayDay ? "Today" : selectedDay.shortText,
                detail: "\(items(on: selectedDay).count)"
            )
            if items(on: selectedDay).isEmpty {
                Text("Nothing on this day.")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.vertical, 6)
            } else {
                ForEach(items(on: selectedDay)) { item in
                    dayItemView(item)
                }
            }
        }
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: selectedDay)
    }

    @ViewBuilder
    private func dayItemView(_ item: DayItem) -> some View {
        switch item {
        case .task(let row):
            TaskCardView(row: row)
        case .timedTask(let row, let block):
            TaskCardView(row: row, block: block)
        case .occurrence(let occurrence):
            OccurrenceCardView(occurrence: occurrence)
        case .block(let block):
            EventBlockCard(block: block)
        case .event(let event):
            plainDayCard(
                title: event.title,
                detail: eventDetail(event),
                symbol: "calendar",
                colorHex: nil
            )
        case .appleEvent(let event):
            plainDayCard(
                title: event.title,
                detail: "Apple Calendar · \(event.calendarTitle) · "
                    + (event.isAllDay
                        ? "All day" : event.start.rangeText(to: event.end)),
                symbol: "calendar",
                colorHex: event.colorHex
            )
        }
    }

    private func eventDetail(_ event: CalendarEventSnapshot) -> String {
        if case .timed(let start, let end) = event.timing {
            return start.rangeText(to: end)
        }
        return "All day"
    }

    private func plainDayCard(
        title: String, detail: String, symbol: String,
        colorHex: String?, isDone: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(TypeScale.icon(.row))
                .foregroundStyle(
                    colorHex.map(Color.text(hex:)) ?? Color.secondaryText
                )
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(TypeScale.bodyMedium)
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? Color.secondaryText : Color.ink)
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text(detail)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.85)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.cardPadding)
        .padding(.vertical, Spacing.m)
        .cardSurface(radius: Radius.card)
        .accessibilityElement(children: .combine)
    }

    // MARK: Unscheduled tray

    private var unscheduledTray: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Unscheduled", detail: "\(model.unscheduledTasks.count)")
            if model.unscheduledTasks.isEmpty {
                Text("Everything open has a time. ")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } else if model.workingHours.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Suggestions need your working hours, so slots land inside them and clear of everything else.")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                    Button("Use Monday–Friday, 9–5") {
                        Task { await model.useDefaultWorkingHours() }
                    }
                    .buttonStyle(PrimaryPillButtonStyle())
                    .frame(minHeight: 44)
                }
                .padding(Spacing.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface(radius: Radius.card)
            }
            ForEach(Array(model.unscheduledTasks.prefix(5))) { row in
                trayRow(row)
            }
            if model.unscheduledTasks.count > 5 {
                Text("And \(model.unscheduledTasks.count - 5) more in Areas.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
            }
        }
    }

    private func suggestions(for task: TaskItem) -> [DateInterval] {
        let cache = cache.freshSuggestions(model.revision)
        if let known = cache.suggestions[task.id] { return known }
        let found = model.suggestions(for: task)
        cache.suggestions[task.id] = found
        return found
    }

    private func trayRow(_ row: TaskRow) -> some View {
        let suggestions = model.workingHours.isEmpty ? [] : suggestions(for: row.task)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(row.task.title)
                    .font(TypeScale.bodyMedium)
                    .lineLimit(1)
                if let estimate = row.task.estimatedDuration {
                    TagPill(text: durationText(estimate), systemImage: "clock")
                }
                Spacer(minLength: 0)
            }
            if model.workingHours.isEmpty {
                EmptyView()
            } else if suggestions.isEmpty {
                Text("No free slot in working hours before its deadline, or in the next week.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(suggestions.prefix(preferences.suggestionsShown).enumerated()), id: \.offset) { _, slot in
                            Button {
                                Task { await model.acceptSuggestion(slot, for: row.task) }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "sparkles").font(TypeScale.caption)
                                    Text(slotLabel(slot))
                                        .font(TypeScale.subhead)
                                        .monospacedDigit()
                                }
                                .padding(.horizontal, 12)
                                .frame(minHeight: 38)
                                .background(Color.pill, in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(
                                        Color.ink.opacity(0.45),
                                        style: StrokeStyle(lineWidth: 1.1, dash: [5, 4])
                                    )
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Schedule \(row.task.title) \(slotLabel(slot))")
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(radius: Radius.card)
    }

    private func slotLabel(_ slot: DateInterval) -> String {
        let day = LocalDay(containing: slot.start, in: .current)
        let dayText = day == model.todayDay ? "Today" : day.shortText
        return "\(dayText) \(slot.start.timeText)"
    }
}
