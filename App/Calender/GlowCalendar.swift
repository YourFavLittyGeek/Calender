import SwiftUI
import Domain
import Application

/// The calendar of the Glow design: one card with a sunken window that shows
/// this week, or six weeks when its handle is pulled, then the chosen day's
/// name, what is on it, and a line to add something.
struct GlowCalendarRoom: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Owned by `RootView`, whose + adds to it.
    @Binding var selectedDay: LocalDay
    /// A new value scrolls the list to its top: Calendar was tapped in the bar.
    var home = 0
    /// The bar makes room for the keyboard.
    @Binding var isTyping: Bool
    /// The field must not keep the keyboard on another room's page.
    var isActive = true

    /// The first of the six weeks.
    @State private var firstWeek = LocalDay(containing: Date(), in: .current)
    /// 0 shows one week, 1 all six.
    @State private var openness: CGFloat = 0
    @State private var opennessAtTouch: CGFloat?
    /// The way the weeks move when others come in.
    @State private var pageEdge = Edge.trailing
    @State private var windowWidth: CGFloat = 0
    @State private var listHeight: CGFloat = 0
    @State private var text = ""
    @State private var isSaving = false
    @State private var daySheet: DaySheetSelection?
    @State private var captureDay = LocalDay(containing: Date(), in: .current)
    @State private var showsCapture = false
    @State private var daysHeld = 0
    @State private var busy = BusyDays()
    @FocusState private var isWriting: Bool
    private let preferences = AppPreferences()

    private enum Size {
        static let row: CGFloat = 44
        static let inset: CGFloat = 9
        /// Weekday names and handle, below the rows.
        static let foot: CGFloat = 60
        /// Of finger travel to flip to other weeks.
        static let flip: CGFloat = 44
    }

    /// Looked up once per change of the data; the window is drawn again for
    /// every frame of a pull.
    @MainActor
    private final class BusyDays {
        private var revision = -1
        private var known: [LocalDay: DayMarks] = [:]

        func marks(_ day: LocalDay, _ model: AppModel) -> DayMarks {
            if revision != model.revision {
                revision = model.revision
                known = [:]
            }
            if let marks = known[day] { return marks }
            let marks = model.dayMarks(on: day)
            known[day] = marks
            return marks
        }
    }

    private var isShut: Bool { openness < 0.04 }
    private var selectedIndex: Int { selectedDay.daysSinceEpoch - firstWeek.daysSinceEpoch }
    private var selectedRow: Int { min(5, max(0, selectedIndex / 7)) }
    private var settle: Animation? {
        reduceMotion || AppSettings.reduceAnimation ? nil : .spring(response: 0.42, dampingFraction: 0.82)
    }

    var body: some View {
        RoomFrame(title: "Calendar") {
            card
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.s)
                .padding(.bottom, Spacing.xl)
                .frame(maxHeight: .infinity, alignment: .top)
                .aboveKeyboard()
        }
        .onAppear { showWeek(of: selectedDay) }
        .onChange(of: preferences.firstWeekdayRaw) { showWeek(of: selectedDay) }
        .onChange(of: isWriting) { _, writing in
            isTyping = writing
            // The keyboard leaves room for one week.
            if writing { withAnimation(settle) { openness = 0 } }
        }
        .onChange(of: isActive) { _, active in
            if !active { isWriting = false }
        }
        .onDisappear { isTyping = false }
        .appSensoryFeedback(.impact, trigger: daysHeld)
        .appSensoryFeedback(.selection, trigger: selectedDay)
        .sheet(item: $daySheet) { selection in
            DaySheet(day: selection.day)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsCapture) {
            AddItemSheet(initialDay: captureDay)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            window
            dayName
            dateLine
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        list
                        addLine.id("add")
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .scrollsToTop(on: home &+ selectedDay.daysSinceEpoch)
                .onChange(of: isWriting) { _, writing in
                    guard writing else { return }
                    // Once the keyboard is up, the line may have gone behind it.
                    Task {
                        try? await Task.sleep(for: .milliseconds(320))
                        withAnimation(settle) { reader.scrollTo("add", anchor: .bottom) }
                    }
                }
            }
            .frame(maxHeight: listHeight)
        }
        .padding(18)
        .background { GlowRaised(radius: 40) }
    }

    // MARK: The window

    private var window: some View {
        let height = Size.row * (1 + 5 * openness)
        return ZStack(alignment: .top) {
            weeks
                .offset(y: -CGFloat(selectedRow) * Size.row * (1 - openness))
                .padding(.top, Size.inset)
                .frame(height: height + Size.foot, alignment: .top)
                .mask(alignment: .top) {
                    Rectangle()
                        .frame(height: isShut ? height + Size.foot : height + Size.inset)
                        // The light of the first and last weekday reaches beyond the columns.
                        .padding(.horizontal, -8)
                }
            weekdayNames.offset(y: height + (isShut ? 4 : 11))
            handle.frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(.horizontal, 8)
        .frame(height: height + Size.foot)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .background { GlowSunken(radius: 28) }
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width - 16 } action: { windowWidth = $0 }
        // Before the rooms' own swipe; a tap still reaches its day.
        .highPriorityGesture(pull)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var weeks: some View {
        ZStack(alignment: .topLeading) {
            GlowLight()
                .position(
                    x: windowWidth / 7 * (CGFloat(((selectedIndex % 7) + 7) % 7) + 0.5),
                    y: Size.row * (CGFloat(selectedRow) + 0.5)
                )
            VStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { column in
                            dayButton(firstWeek.adding(days: row * 7 + column))
                        }
                    }
                    .frame(height: Size.row)
                    .opacity(isShut && row != selectedRow ? 0 : 1)
                    .allowsHitTesting(!isShut || row == selectedRow)
                    .accessibilityHidden(isShut && row != selectedRow)
                }
            }
            .id(firstWeek)
            .transition(settle == nil ? .opacity : .push(from: pageEdge))
        }
        .frame(height: Size.row * 6)
    }

    /// Every day keeps its number; the dots below it are the areas with something open.
    private func dayButton(_ day: LocalDay) -> some View {
        let isSelected = day == selectedDay
        let isToday = day == model.todayDay
        let marks = busy.marks(day, model)
        let count = marks.count
        return Button { select(day) } label: {
            Text("\(day.day)")
                .font(TypeScale.glow(18.5, .callout, isSelected ? .medium : .regular))
                .foregroundStyle(
                    isSelected ? GlowColor.onLight
                        : isToday ? GlowColor.link : Color.ink
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { DayDots(marks: marks).padding(.bottom, 4) }
                .overlay(alignment: .top) {
                    if day.day == 1, !isShut {
                        Text(day.start(in: .current).formatted(.dateTime.month(.abbreviated)))
                            .font(TypeScale.glow(9.5, .caption2, .regular))
                            .foregroundStyle(Color.ink)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in add(on: day) })
        .accessibilityLabel(dayLabel(day, isToday: isToday, count: count))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("Shows this day below the calendar")
        .accessibilityAction(named: "Add on this day") { add(on: day) }
    }

    private func dayLabel(_ day: LocalDay, isToday: Bool, count: Int) -> String {
        var parts = [day.start(in: .current).formatted(.dateTime.month(.abbreviated).day())]
        if isToday { parts.append("today") }
        if count > 0 { parts.append(count == 1 ? "1 thing" : "\(count) things") }
        return parts.joined(separator: ", ")
    }

    private var weekdayNames: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { column in
                Text(firstWeek.adding(days: column).start(in: .current).formatted(.dateTime.weekday(.abbreviated)))
                    .font(TypeScale.glow(11.5, .caption2, .regular))
                    .foregroundStyle(
                        ((selectedIndex % 7) + 7) % 7 == column
                            ? (isShut ? GlowColor.link : Color.ink) : Color.secondaryText
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var handle: some View {
        let isPulled = opennessAtTouch != nil
        return Capsule()
            .fill(isPulled ? GlowColor.litBottom : GlowColor.dim.opacity(0.8))
            .shadow(color: isPulled ? GlowColor.halo : .clear, radius: 5)
            .frame(width: isPulled ? 46 : 39, height: 4)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.18), value: isPulled)
            .onTapGesture { setOpen(openness < 0.5) }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(openness < 0.5 ? "Show six weeks" : "Show one week")
            .accessibilityIdentifier("calendar-handle")
            .accessibilityAction { setOpen(openness < 0.5) }
    }

    private func setOpen(_ isOpen: Bool) {
        if isOpen { isWriting = false }
        withAnimation(settle) { openness = isOpen ? 1 : 0 }
    }

    /// Up and down opens and closes the window under the finger; sideways
    /// goes to the weeks before or after.
    private var pull: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                let isVertical = abs(value.translation.height) > abs(value.translation.width)
                guard opennessAtTouch != nil || isVertical else { return }
                let start = opennessAtTouch ?? openness
                opennessAtTouch = start
                openness = min(1, max(0, start + value.translation.height / (Size.row * 5)))
            }
            .onEnded { value in
                if let start = opennessAtTouch {
                    opennessAtTouch = nil
                    let end = start + value.predictedEndTranslation.height / (Size.row * 5)
                    setOpen(start < 0.5 ? end > 0.25 : end > 0.75)
                } else if abs(value.translation.width) > Size.flip {
                    flip(value.translation.width < 0 ? 1 : -1)
                }
            }
    }

    /// A week at a time when shut, all six when open. The chosen weekday
    /// moves along.
    private func flip(_ direction: Int) {
        let days = direction * (isShut ? 7 : 42)
        pageEdge = direction > 0 ? .trailing : .leading
        withAnimation(settle) {
            // Shut, the next week may already be one of the six.
            if !isShut || !(0..<42).contains(selectedIndex + days) {
                firstWeek = firstWeek.adding(days: days)
            }
            selectedDay = selectedDay.adding(days: days)
        }
    }

    // MARK: Choosing a day

    /// This week first, as long as the day is within the six.
    private func showWeek(of day: LocalDay) {
        let first = preferences.resolvedFirstWeekday
        let current = model.todayDay.startOfWeek(firstWeekday: first)
        let distance = day.daysSinceEpoch - current.daysSinceEpoch
        firstWeek = (0..<42).contains(distance) ? current : day.startOfWeek(firstWeekday: first)
    }

    private func select(_ day: LocalDay) {
        withAnimation(settle) { selectedDay = day }
    }

    private func goToToday() {
        pageEdge = selectedDay > model.todayDay ? .leading : .trailing
        withAnimation(settle) {
            showWeek(of: model.todayDay)
            selectedDay = model.todayDay
        }
    }

    private func add(on day: LocalDay) {
        guard opennessAtTouch == nil else { return }
        select(day)
        captureDay = day
        daysHeld += 1
        showsCapture = true
    }

    // MARK: The day

    private var dayName: some View {
        Button(action: goToToday) {
            GlowLetters(
                text: selectedDay.start(in: .current).formatted(.dateTime.weekday(.wide)),
                size: min(62, max(44, windowWidth * 0.185))
            )
            .id(selectedDay)
        }
        .buttonStyle(.plain)
        .padding(.top, 12)
        .accessibilityIdentifier("calendar-day-name")
        .accessibilityHint("Goes to today")
        .accessibilityAddTraits(.isHeader)
    }

    private var dateLine: some View {
        HStack(spacing: Spacing.s) {
            Text("\(dateText), \(distanceText)")
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Button { daySheet = DaySheetSelection(day: selectedDay) } label: {
                HStack(spacing: 4) {
                    Text("Open day")
                    Image(systemName: "chevron.right").font(TypeScale.micro)
                }
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("calendar-open-day")
        }
        .padding(.horizontal, 5)
    }

    private var dateText: String {
        let date = selectedDay.start(in: .current)
        let format = Date.FormatStyle.dateTime.month(.wide).day()
        let isFar = abs(selectedDay.daysSinceEpoch - model.todayDay.daysSinceEpoch) > 300
        return date.formatted(isFar ? format.year() : format)
    }

    private var distanceText: String {
        let days = selectedDay.daysSinceEpoch - model.todayDay.daysSinceEpoch
        switch days {
        case 0: return "today"
        case 1: return "tomorrow"
        case -1: return "yesterday"
        default:
            let isWeeks = days % 7 == 0
            let count = abs(isWeeks ? days / 7 : days)
            let unit = (isWeeks ? "week" : "day") + (count == 1 ? "" : "s")
            return days > 0 ? "in \(count) \(unit)" : "\(count) \(unit) ago"
        }
    }

    private var list: some View {
        let items = model.dayItems(on: selectedDay)
        return VStack(alignment: .leading, spacing: 2) {
            if items.isEmpty {
                Text("Still free")
                    .font(TypeScale.bodyMedium)
                    .foregroundStyle(Color.ink)
                    .frame(minHeight: 46)
            } else {
                // What is done goes below what is still open.
                ForEach(items.filter { !$0.isCompleted } + items.filter(\.isCompleted)) { item in
                    DayItemCard(item: item, day: selectedDay)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 5)
        .environment(\.isRowInCard, true)
        .animation(settle, value: items.filter(\.isCompleted).map(\.id))
    }

    /// Understands what is typed like quick capture does; a day typed here wins over the chosen one.
    private var addLine: some View {
        TextField(
            "Add something", text: $text,
            prompt: Text("Add something").foregroundStyle(GlowColor.link)
        )
        .font(TypeScale.bodyMedium)
        .foregroundStyle(Color.ink)
        .submitLabel(.done)
        .focused($isWriting)
        .onSubmit(save)
        .frame(minHeight: 46)
        .padding(.horizontal, 5)
        .accessibilityIdentifier("calendar-add")
    }

    private func save() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !isSaving else { return }
        isSaving = true
        let entry = model.understood(typed, plannedToday: false, plannedDay: selectedDay)
        Task {
            // Not saved: the words stay, and the problem is shown.
            if await model.add(entry) != nil { text = "" }
            isSaving = false
        }
    }
}

/// A word whose letters come in one after the other.
private struct GlowLetters: View {
    let text: String
    let size: CGFloat
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isCalm = reduceMotion || AppSettings.reduceAnimation
        HStack(spacing: -size * 0.045) {
            ForEach(Array(text.enumerated()), id: \.offset) { index, letter in
                Text(String(letter))
                    .font(.custom(TypeScale.GlowWeight.extraLight.rawValue, fixedSize: size))
                    .opacity(isShown || isCalm ? 1 : 0)
                    .blur(radius: isShown || isCalm ? 0 : 4)
                    .offset(x: isShown || isCalm ? 0 : -9, y: isShown || isCalm ? 0 : 4)
                    .animation(.easeOut(duration: 0.4).delay(Double(index) * 0.032), value: isShown)
            }
        }
        .foregroundStyle(Color.ink)
        .fixedSize()
        .contentShape(Rectangle())
        .onAppear { isShown = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}
