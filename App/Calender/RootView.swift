import SwiftUI
import Domain

enum Room: String, CaseIterable, Identifiable {
    case areas = "Areas", today = "Today", calendar = "Calendar", ask = "Ask"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .areas: Glyph.rooms
        case .today: "sun.max"
        case .calendar: "calendar"
        case .ask: "sparkles"
        }
    }
}

/// Four rooms side by side. Swipe, or use the floating labelled bar.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// Settings → General → Start room decides the first room; every change
    /// is remembered for "Last used".
    @State private var room = AppSettings.startRoom.room
    /// One area filter shared by Areas and Today, as in the mockup.
    @State private var selectedCategoryID: UUID?
    @State private var addMenu = AddMenuState()
    @State private var adding: AddChoice?
    /// What Areas shows: its wheel, an area, or an open project.
    @State private var areasAdd = AddChoice.project(area: nil)
    /// The day selected in Calendar, which its + adds to.
    @State private var calendarDay = LocalDay(containing: Date(), in: .current)
    /// Taps on each room's button: back to its top, and in Areas to its
    /// first screen.
    @State private var taps: [Room: Int] = [:]
    @State private var askSession = AskSession()
    @State private var isTypingToAsk = false
    @State private var isTypingInCalendar = false
    /// What the bar shows. The paged TabView flips `room` as the
    /// page crosses halfway under the finger, and the capsule follows
    /// in that same moment — no settle delay (device feedback: the
    /// delayed capsule made room swipe feel slow and disconnected).
    @State private var barRoom = AppSettings.startRoom.room
    @State private var focusMinimized = false
    /// The surface (Search/Inbox/Archive/Trash) the menu opened.
    @State private var surface: Surface?
    @State private var showsMenu = false
    @State private var showsSettings = false
    @State private var showsHistory = false
    @State private var showsWelcome = false
    /// The write-back conflict being asked about, if any. Kept
    /// separate from the manager's queue so swiping the sheet away
    /// defers the question instead of re-presenting it instantly;
    /// it returns on the next sync that still finds the conflict.
    @State private var presentedConflict: WriteBackConflict?
    @Namespace private var barNamespace
    @AppStorage(AppSettings.designKey) private var designRaw = DesignSetting.paper.rawValue

    var body: some View {
        let _ = DesignSetting.use(designRaw)
        switch model.state {
        case .opening:
            ProgressView("Opening your data")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PageBackground())
        case .failed(let text):
            ContentUnavailableView {
                Label("Your data could not be opened", systemImage: "exclamationmark.triangle")
            } description: {
                Text(text)
            } actions: {
                Button("Try Again") { Task { await model.open() } }.buttonStyle(.bordered)
            }
            .background(PageBackground())
        case .ready:
            rooms
        }
    }

    @ViewBuilder
    private var calendarRoom: some View {
        if Look.isGlow {
            GlowCalendarRoom(
                selectedDay: $calendarDay, home: taps[.calendar, default: 0], isTyping: $isTypingInCalendar,
                isActive: room == .calendar
            )
        } else {
            CalendarRoom(selectedDay: $calendarDay, home: taps[.calendar, default: 0])
        }
    }

    private var rooms: some View {
        ZStack {
            TabView(selection: $room) {
                AreasRoom(selectedCategoryID: $selectedCategoryID, home: taps[.areas, default: 0], addChoice: $areasAdd).tag(Room.areas)
                TodayRoom(selectedCategoryID: $selectedCategoryID, isActive: room == .today, home: taps[.today, default: 0]).tag(Room.today)
                calendarRoom.tag(Room.calendar)
                AskRoom(session: askSession, isTyping: $isTypingToAsk, isActive: room == .ask).tag(Room.ask)
            }
            .environment(
                \.settingsSheetPresented,
                showsMenu || showsSettings || surface != nil
            )
            .tabViewStyle(.page(indexDisplayMode: .never))
            // The rooms are drawn anew in the other design; an open Settings stays.
            .id(designRaw)
            .ignoresSafeArea(.container, edges: .top)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // Hidden behind the keyboard while typing, but its place stays: pages that
                // change their size while they are not shown can come back empty.
                let isTyping = isTypingToAsk || isTypingInCalendar
                bottomBar
                    .opacity(isTyping ? 0 : 1)
                    .allowsHitTesting(!isTyping)
                    .accessibilityHidden(isTyping)
            }
            // The room with the text field makes way for the keyboard itself (`aboveKeyboard`).
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .background(PageBackground())

            menuButton

            // Above the floating bar: the undo toast for a swipe action,
            // and the minimized focus pill. The toast springs in, stays
            // six seconds with a countdown bar, and springs out; Undo is
            // a real history undo, not a reversal guessed by the screen.
            VStack(spacing: 10) {
                // An open sheet shows it itself.
                if model.feedbackHosts.count <= 1, let offer = model.undoOffer {
                    undoToast(offer)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
                if let session = model.focusSession, focusMinimized {
                    FocusPill(session: session) {
                        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                            focusMinimized = false
                        }
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 109)
            .padding(.horizontal, Spacing.screenInset)

            AddMenuOverlay(choices: addChoices, menu: $addMenu) { adding = $0 }

            if let session = model.focusSession, !focusMinimized {
                FocusOverlay(session: session) {
                    withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                        focusMinimized = true
                    }
                }
                .zIndex(1)
            }
        }
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: model.undoOffer?.id)
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: model.focusSession?.id)
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: focusMinimized)
        .onChange(of: room) { _, newRoom in
            UserDefaults.standard.set(newRoom.rawValue, forKey: AppSettings.lastRoomKey)
            // The capsule follows during the drag, the moment the
            // page crosses halfway — never after it settles.
            if barRoom != newRoom {
                withAnimation(Motion.snappy(reduceMotion: reduceMotion)) {
                    barRoom = newRoom
                }
            }
        }
        .onChange(of: model.focusSession?.id) { _, newID in
            if newID != nil {
                focusMinimized = false
            }
        }
        // Widget deep links (calender://today, calendar,
        // areas?area=<uuid>, focus — see WidgetLink in
        // App/Shared/WidgetSnapshotShared.swift). Unknown hosts
        // are ignored; a stale area ID opens Areas unfiltered
        // rather than filtering to nothing.
        .onOpenURL { url in
            guard url.scheme == "calender" else { return }
            switch url.host() {
            case "today":
                room = .today
                barRoom = .today
            case "calendar":
                room = .calendar
                barRoom = .calendar
            case "areas":
                let areaID = URLComponents(
                    url: url, resolvingAgainstBaseURL: false
                )?.queryItems?.first { $0.name == "area" }?.value
                    .flatMap(UUID.init(uuidString:))
                selectedCategoryID = model.category(areaID)?.id
                room = .areas
                barRoom = .areas
            case "capture":
                room = .today
                barRoom = .today
                adding = .today(area: listArea)
            case "focus":
                if model.focusSession != nil {
                    focusMinimized = false
                } else {
                    // No session to show: Today is where Focus
                    // starts from a task. The lamp widget's play
                    // button queues the start itself; this link is
                    // the widget body tap.
                    room = .today
                    barRoom = .today
                }
            default:
                break
            }
        }
        .sheet(item: $adding) { AddChoiceSheet(choice: $0) }
        .sheet(item: $surface) { surface in
            SurfaceSheet(
                surface: surface,
                onSelectArea: { categoryID in
                    self.surface = nil
                    selectedCategoryID = categoryID
                    room = .areas
                    barRoom = .areas
                },
                onAddTask: {
                    self.surface = nil
                    // Let the surface sheet finish dismissing before
                    // presenting capture over the rooms.
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        adding = room == .today
                            ? .today(area: listArea)
                            : .quick(area: room == .areas ? listArea : nil)
                    }
                },
                onOpenSettings: {
                    self.surface = nil
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        showsSettings = true
                    }
                }
            )
        }
        .sheet(isPresented: $showsMenu) {
            MenuSheet(
                onSettings: { presentAfterMenu { showsSettings = true } },
                onHistory: { presentAfterMenu { showsHistory = true } },
                onSurface: { item in presentAfterMenu { surface = item } }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .sheet(isPresented: $showsHistory) {
            HistorySheet()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $presentedConflict) { conflict in
            WriteBackConflictSheet(conflict: conflict) { choice in
                Task { await model.resolveWriteBack(conflict, choice) }
            }
        }
        .onChange(of: CalendarWriteBackManager.shared.pendingConflicts) { _, conflicts in
            if presentedConflict == nil, !showsSettings, surface == nil {
                presentedConflict = conflicts.first
            }
        }
        .onChange(of: showsSettings) { _, showing in
            if !showing, presentedConflict == nil {
                presentedConflict =
                    CalendarWriteBackManager.shared.pendingConflicts.first
            }
        }
        .sheet(isPresented: $showsWelcome, onDismiss: { WelcomeGate.markSeen() }) {
            WelcomeSheet()
        }
        .onAppear {
            // Once, on the first launch that reaches the rooms, and
            // never under UI tests (see WelcomeGate).
            if WelcomeGate.shouldShow {
                showsWelcome = true
            }
            consumeUIRequests()
        }
        // Control Center taps open the app and leave a request
        // (PendingUIRequest); returning to the front consumes it.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { consumeUIRequests() }
        }
        .onReceive(NotificationCenter.default.publisher(for: PendingUIRequest.posted)) { _ in
            consumeUIRequests()
        }
        .feedbackHost(showsUndo: false)
    }

    /// A fresh Control Center request: Capture presents quick
    /// capture over Today; Today just lands on the room. Stale
    /// requests are dropped inside consume.
    private func consumeUIRequests() {
        if PendingUIRequest.consume(.capture) {
            room = .today
            barRoom = .today
            adding = .today(area: listArea)
        } else if PendingUIRequest.consume(.today) {
            room = .today
            barRoom = .today
        }
    }

    private func undoToast(_ offer: AppModel.UndoOffer) -> some View {
        UndoToastView(offer: offer) {
            Task { await model.undoLast() }
        } dismiss: {
            model.dismissUndo()
        }
        .id(offer.id)
    }

    /// The one button that is not a room: a single round gear in
    /// the top-trailing corner of every room. Settings, appearance,
    /// Search, Inbox, Archive and Trash all live behind it, in the
    /// menu sheet — no loose icons along the top, and no
    /// room for a place that is only visited. Only its own 44pt
    /// target takes touches, so paging swipes pass elsewhere.
    private var menuButton: some View {
        Group {
            if Look.isGlow {
                Button { showsMenu = true } label: {
                    GlowIcon(.settings).foregroundStyle(Color.ink).frame(width: 48, height: 48)
                }
                .buttonStyle(GlowFlatButtonStyle(radius: 17))
            } else {
                Button {
                    showsMenu = true
                } label: {
                    Image(systemName: Glyph.settings)
                        .font(TypeScale.icon(.row))
                        .foregroundStyle(Color.page)
                        .frame(width: 38, height: 38)
                        .background(Color.ink, in: Circle())
                        .tokenShadow(.lifted)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityLabel("Menu")
        .accessibilityIdentifier("Menu")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        // 38pt circle in its 44pt target, optically on the Didot room
        // title's line (RoomFrame header, Rooms.swift).
        .padding(.trailing, Spacing.m)
        .padding(.top, Spacing.xs)
    }

    /// Menu rows dismiss the menu first, then present their sheet
    /// over the rooms once the dismissal has finished — the same
    /// chaining the surfaces already used to reach Settings, so no
    /// sheet is ever stacked inside another sheet's navigation.
    private func presentAfterMenu(_ present: @escaping () -> Void) {
        showsMenu = false
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            present()
        }
    }

    // MARK: Floating bar

    @ViewBuilder
    private var bottomBar: some View {
        if Look.isGlow { glowBar } else { paperBar }
    }

    /// Five flat buttons in the page itself; the room you are in is buried.
    private var glowBar: some View {
        HStack(spacing: 4) {
            ForEach(Room.allCases) { item in
                let isSelected = barRoom == item
                Button { open(item) } label: {
                    VStack(spacing: 5) {
                        GlowIcon(item)
                        Text(item.rawValue)
                            .font(TypeScale.micro)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(isSelected ? Color.ink : Color.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 70)
                }
                .buttonStyle(GlowFlatButtonStyle(isChosen: isSelected))
                .accessibilityIdentifier("room-\(item.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            addButton.frame(maxWidth: .infinity)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.xs)
        .background(alignment: .bottom) {
            // Lists fade out before they reach the buttons.
            LinearGradient(
                stops: [.init(color: GlowColor.pageDeep.opacity(0), location: 0),
                        .init(color: GlowColor.pageDeep, location: 0.34)],
                startPoint: .top, endPoint: .bottom
            )
            .padding(.top, -34)
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .appSensoryFeedback(.selection, trigger: barRoom)
    }

    private func open(_ item: Room) {
        taps[item, default: 0] += 1
        withAnimation(calmMotion ? .easeOut(duration: 0.15)
                                  : .spring(response: 0.32, dampingFraction: 0.9)) {
            room = item
            barRoom = item
        }
    }

    private var paperBar: some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            roomBar
            addButton
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.xs)
        .padding(.bottom, 6)
    }

    /// Floating glass tab bar. Tapping a tab and swiping the paged
    /// TabView both drive the same `room` selection; the capsule
    /// follows `barRoom` immediately, during the drag.
    private var roomBar: some View {
        HStack(spacing: 2) {
            ForEach(Room.allCases) { item in
                let isSelected = barRoom == item
                Button { open(item) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol)
                            .font(TypeScale.icon(.tab))
                        Text(item.rawValue)
                            // Constant weight: changing it on selection
                            // resized the label during the slide.
                            .font(TypeScale.micro)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    // Unselected is ink at 68%, not system secondary
                    // gray, so it stays warm on glass over the Shelf
                    // spines. 55% measured 3.88:1 on warm paper
                    // (below 4.5:1 for the 11pt label); 68% is 5.92:1
                    // light, higher on AMOLED. Glass blur only helps.
                    .foregroundStyle(isSelected ? Color.page : Color.ink.opacity(0.68))
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.ink)
                                .overlay {
                                    Capsule().strokeBorder(
                                        Color.white.opacity(0.22), lineWidth: 1
                                    )
                                }
                                .tokenShadow(.card)
                                .matchedGeometryEffect(id: "room-selection", in: barNamespace)
                        }
                    }
                    .scaleEffect(isSelected && !calmMotion ? 1.03 : 1)
                    .offset(y: isSelected && !calmMotion ? -2 : 0)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("room-\(item.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(5)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.hairlineStrong, lineWidth: 1) }
        .overlay {
            Capsule()
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                .padding(1)
                .allowsHitTesting(false)
        }
        .tokenShadow(.lifted)
        // Larger text would not fit into four columns. A long press shows it large instead.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: barRoom)
        .appSensoryFeedback(.selection, trigger: barRoom)
    }

    /// Reduce Motion (system or the app setting): no lift on the
    /// selected tab, selection changes crossfade instead.
    private var calmMotion: Bool {
        reduceMotion || AppSettings.reduceAnimation
    }

    private var addButton: some View {
        SmartAddButton(choices: addChoices, menu: $addMenu) { adding = $0 }
    }

    /// The area Areas and Today are showing, if any.
    private var listArea: UUID? { model.category(selectedCategoryID)?.id }

    /// What the + offers in this room, its own action first.
    private var addChoices: [AddChoice] {
        switch barRoom {
        case .areas:
            switch areasAdd {
            case .task(let id):
                // Moved to Trash while its page is still open.
                guard let project = model.project(id) else {
                    return AddChoice.all(first: .project(area: listArea), area: listArea)
                }
                return AddChoice.all(first: areasAdd, area: project.categoryID, project: id)
            case .project(let area):
                return AddChoice.all(first: areasAdd, area: area)
            default:
                return AddChoice.all(first: areasAdd, area: listArea)
            }
        case .today:
            return AddChoice.all(first: .today(area: listArea), area: listArea)
        case .calendar:
            return AddChoice.all(first: .day(calendarDay), day: calendarDay)
        case .ask:
            return AddChoice.all(first: .quick(area: nil))
        }
    }
}


/// The menu behind the one top-corner button: Settings, a quick
/// appearance row, History, and the four places that are not rooms, with
/// real counts. Paper-card rows in the Settings look, a Didot
/// title. Tapping a row hands back to `RootView`, which dismisses
/// this sheet and presents the chosen one over the rooms.
private struct MenuSheet: View {
    var onSettings: () -> Void
    var onHistory: () -> Void
    var onSurface: (Surface) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.appearanceKey)
    private var appearance = AppearanceSetting.system.rawValue

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Menu")
                        .font(TypeScale.roomTitle)
                        .foregroundStyle(Color.ink)

                    VStack(spacing: 0) {
                        menuRow(
                            title: "Settings", systemImage: Glyph.settings,
                            tint: Color.secondaryText, count: nil,
                            identifier: "Settings", action: onSettings
                        )
                        Divider().padding(.leading, 56)
                        appearanceRow
                        Divider().padding(.leading, 56)
                        menuRow(
                            title: "History", systemImage: "arrow.uturn.backward",
                            tint: .indigo, count: nil,
                            identifier: "History", action: onHistory
                        )
                    }
                    .padding(.horizontal, Spacing.l)
                    .cardSurface()

                    VStack(spacing: 0) {
                        ForEach(Array(Surface.allCases.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Divider().padding(.leading, 56)
                            }
                            menuRow(
                                title: item.rawValue, systemImage: item.symbol,
                                tint: tint(item), count: count(item),
                                identifier: "surface-\(item.rawValue)"
                            ) {
                                onSurface(item)
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.l)
                    .cardSurface()
                }
                .padding(Spacing.xxl)
            }
            .background(PageBackground())
            .liveTheme()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// The same appearance setting as Settings → General, within
    /// one tap: System, Warm Paper or AMOLED, applied at once.
    private var appearanceRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsRowLabel(
                title: "Appearance",
                systemImage: "circle.lefthalf.filled", tint: .indigo
            )
            if Look.isGlow {
                GlowSegments(
                    options: [
                        ("System", AppearanceSetting.system.rawValue),
                        ("Light", AppearanceSetting.warmPaper.rawValue),
                        ("Dark", AppearanceSetting.amoled.rawValue)
                    ],
                    selection: $appearance
                )
            } else {
            Picker("Appearance", selection: $appearance) {
                Text("System").tag(AppearanceSetting.system.rawValue)
                Text(Look.isGlow ? "Light" : "Warm Paper").tag(AppearanceSetting.warmPaper.rawValue)
                Text(Look.isGlow ? "Dark" : "AMOLED").tag(AppearanceSetting.amoled.rawValue)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("menu-appearance")
            }
        }
        .padding(.vertical, 14)
    }

    private func menuRow(
        title: String, systemImage: String, tint: Color,
        count: Int?, identifier: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                SettingsRowLabel(title: title, systemImage: systemImage, tint: tint)
                Spacer(minLength: 0)
                if let count {
                    Text("\(count)")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                        .monospacedDigit()
                }
                Image(systemName: "chevron.right")
                    .font(TypeScale.captionSemibold)
                    .foregroundStyle(Color.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
    }

    /// Real counts from the model, the same rows the surfaces show.
    private func count(_ item: Surface) -> Int? {
        switch item {
        case .search: nil
        case .inbox: inboxRows(model).count
        case .archive: model.archivedTasks.count + model.archivedProjects.count
        case .trash: model.trashEntries.count
        }
    }

    private func tint(_ item: Surface) -> Color {
        switch item {
        case .search: .blue
        case .inbox: .orange
        case .archive: .brown
        case .trash: .red
        }
    }
}

/// The undo toast: what happened, Undo, dismiss, and a bar counting
/// down the time Undo stays available (`AppModel.undoOfferSeconds`, the
/// same number the model dismisses on). The haptic matches the action:
/// success for completing, warning for deleting, a tick otherwise.
struct UndoToastView: View {
    let offer: AppModel.UndoOffer
    let undo: () -> Void
    let dismiss: () -> Void
    @State private var remaining: CGFloat = 1

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.m) {
                Text(offer.message)
                    .font(TypeScale.calloutMedium)
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button("Undo", action: undo)
                    .font(TypeScale.calloutSemibold)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(TypeScale.captionBold)
                        .foregroundStyle(Color.secondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            .padding(.leading, Spacing.l)
            .padding(.trailing, 4)
            GeometryReader { geometry in
                Capsule()
                    .fill(Color.ink.opacity(0.55))
                    .frame(width: geometry.size.width * remaining, height: 3)
            }
            .frame(height: 3)
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, 7)
            .accessibilityHidden(true)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(Color.hairline, lineWidth: 1)
        }
        .tokenShadow(.lifted)
        .appSensoryFeedback(feedback, trigger: offer.id)
        .onAppear {
            withAnimation(.linear(duration: AppModel.undoOfferSeconds)) {
                remaining = 0
            }
        }
    }

    private var feedback: SensoryFeedback {
        switch offer.feedback {
        case .success: .success
        case .warning: .warning
        case .selection: .selection
        }
    }
}
