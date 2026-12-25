import SwiftUI

enum Room: String, CaseIterable, Identifiable {
    case areas = "Areas", today = "Today", calendar = "Calendar"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .areas: "square.stack.3d.up"
        case .today: "sun.max"
        case .calendar: "calendar"
        }
    }
}

/// Three rooms side by side. Swipe, or use the floating labelled bar.
/// The spatial dots and the whisper label only supplement the labels;
/// they never replace them.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Settings → General → Start room decides the first room; every change
    /// is remembered for "Last used".
    @State private var room = AppSettings.startRoom.room
    /// One area filter shared by Areas and Today, as in the mockup.
    @State private var selectedCategoryID: UUID?
    @State private var isAdding = false
    @State private var whisper: Room?
    @State private var whisperTask: Task<Void, Never>?
    /// What the bar/dots show. During a swipe the paged TabView flips
    /// `room` as soon as the page crosses halfway, while the page is
    /// still travelling; animating the capsule then made the bar fight
    /// the paging. The bar therefore follows on a short delay (the
    /// page has settled), while a tap updates it immediately.
    @State private var barRoom = AppSettings.startRoom.room
    @State private var barTask: Task<Void, Never>?
    @State private var focusMinimized = false
    /// The surface (Search/Inbox/Archive/Trash) the menu opened.
    @State private var surface: Surface?
    @State private var showsMenu = false
    @State private var showsSettings = false
    @State private var showsWelcome = false
    @Namespace private var barNamespace

    var body: some View {
        switch model.state {
        case .opening:
            ProgressView("Opening your data")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.page)
        case .failed(let text):
            ContentUnavailableView {
                Label("Your data could not be opened", systemImage: "exclamationmark.triangle")
            } description: {
                Text(text)
            } actions: {
                Button("Try Again") { Task { await model.open() } }.buttonStyle(.bordered)
            }
            .background(Color.page)
        case .ready:
            rooms
        }
    }

    private var rooms: some View {
        ZStack {
            TabView(selection: $room) {
                AreasRoom(selectedCategoryID: $selectedCategoryID).tag(Room.areas)
                TodayRoom(selectedCategoryID: $selectedCategoryID, isActive: room == .today).tag(Room.today)
                CalendarRoom().tag(Room.calendar)
            }
            .environment(
                \.settingsSheetPresented,
                showsMenu || showsSettings || surface != nil
            )
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea(.container, edges: .top)
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            .background(Color.page.ignoresSafeArea())

            menuButton

            if let whisper {
                Text(whisper.rawValue.uppercased())
                    .font(.caption.monospaced().weight(.semibold))
                    .tracking(2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(Color.hairline, lineWidth: 1) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 54)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            // Above the floating bar: the undo toast for a swipe action,
            // and the minimized focus pill. The toast springs in, stays
            // six seconds with a countdown bar, and springs out; Undo is
            // a real history undo, not a reversal guessed by the screen.
            VStack(spacing: 10) {
                // An open sheet shows it itself.
                if model.feedbackHosts.count <= 1, let offer = model.undoOffer {
                    undoToast(offer)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if let session = model.focusSession, focusMinimized {
                    FocusPill(session: session) {
                        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                            focusMinimized = false
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 122)
            .padding(.horizontal, 20)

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
            showWhisper(newRoom)
            // Let the page finish travelling before the capsule slides.
            // A tap already set barRoom, so this is then a no-op.
            barTask?.cancel()
            barTask = Task {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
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
        .sheet(isPresented: $isAdding) {
            // Filed under the area the list shows, or it would vanish from it.
            AddTaskSheet(
                plansToday: room == .today,
                categoryID: room == .calendar ? nil : model.category(selectedCategoryID)?.id
            )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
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
                        isAdding = true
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
                onSurface: { item in presentAfterMenu { surface = item } }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .sheet(isPresented: $showsWelcome, onDismiss: { WelcomeGate.markSeen() }) {
            WelcomeSheet()
        }
        .onAppear {
            // Once, on the first launch that reaches the rooms, and
            // never under UI tests (see WelcomeGate).
            if WelcomeGate.shouldShow {
                showsWelcome = true
            }
        }
        .feedbackHost(showsUndo: false)
    }

    private func undoToast(_ offer: AppModel.UndoOffer) -> some View {
        UndoToastView(offer: offer) {
            Task { await model.undoLast() }
        } dismiss: {
            model.dismissUndo()
        }
        .id(offer.id)
    }

    private func showWhisper(_ room: Room) {
        whisperTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            whisper = room
        }
        whisperTask = Task {
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                whisper = nil
            }
        }
    }

    /// The one button that is not a room: a single round gear in
    /// the top-trailing corner of every room. Settings, appearance,
    /// Search, Inbox, Archive and Trash all live behind it, in the
    /// menu sheet — no loose icons along the top, and no fourth
    /// room for a place that is only visited. Only its own 44pt
    /// target takes touches, so paging swipes pass elsewhere.
    private var menuButton: some View {
        Button {
            showsMenu = true
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 17, weight: .light))
                .foregroundStyle(Color.page)
                .frame(width: 38, height: 38)
                .background(Color.primary, in: Circle())
                .shadow(color: .black.opacity(0.20), radius: 10, y: 4)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Menu")
        .accessibilityIdentifier("Menu")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.trailing, 12)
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

    private var bottomBar: some View {
        VStack(spacing: 7) {
            spatialDots
            HStack(alignment: .center, spacing: 12) {
                roomBar
                addButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    /// Where you are among the three rooms, at a glance. Supplement only:
    /// the labelled bar below is the navigation.
    private var spatialDots: some View {
        HStack(spacing: 5) {
            ForEach(Room.allCases) { item in
                Capsule()
                    .fill(item == barRoom ? Color.primary : Color.hairlineStrong)
                    .frame(width: item == barRoom ? 16 : 6, height: 6)
            }
        }
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: barRoom)
        .accessibilityHidden(true)
    }

    /// Floating glass tab bar. Tapping a tab and swiping the paged
    /// TabView both drive the same `room` selection; the capsule and
    /// dots follow `barRoom`, which a tap sets immediately and a
    /// swipe sets once the page has settled, so the bar animation
    /// never fights the paging scroll.
    private var roomBar: some View {
        HStack(spacing: 2) {
            ForEach(Room.allCases) { item in
                let isSelected = barRoom == item
                Button {
                    barTask?.cancel()
                    withAnimation(calmMotion ? .easeOut(duration: 0.18)
                                              : .spring(response: 0.45, dampingFraction: 0.9)) {
                        room = item
                        barRoom = item
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 19, weight: .light))
                        Text(item.rawValue)
                            // Constant weight: changing it on selection
                            // resized the label during the slide.
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(isSelected ? Color.page : Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.primary)
                                .overlay {
                                    Capsule().strokeBorder(
                                        Color.white.opacity(0.22), lineWidth: 1
                                    )
                                }
                                .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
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
        .shadow(color: .black.opacity(0.20), radius: 20, x: 0, y: 8)
        .shadow(color: .black.opacity(0.08), radius: 4, x: 0, y: 2)
        // Larger text would not fit into three columns. A long press shows it large instead.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: barRoom)
        .appSensoryFeedback(.selection, trigger: barRoom)
    }

    /// Reduce Motion (system or the app setting): no lift on the
    /// selected tab, selection changes crossfade instead.
    private var calmMotion: Bool {
        reduceMotion || AppSettings.reduceAnimation
    }

    private var addButton: some View {
        Button {
            isAdding = true
        } label: {
            Image(systemName: "plus")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.page)
                .frame(width: 56, height: 56)
                .background(Color.primary, in: Circle())
                .shadow(color: .black.opacity(0.22), radius: 14, x: 0, y: 6)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add Task")
    }
}


/// The menu behind the one top-corner button: Settings, a quick
/// appearance row, and the four places that are not rooms, with
/// real counts. Paper-card rows in the Settings look, a Didot
/// title. Tapping a row hands back to `RootView`, which dismisses
/// this sheet and presents the chosen one over the rooms.
private struct MenuSheet: View {
    var onSettings: () -> Void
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
                        .font(.custom("Didot", size: 34, relativeTo: .largeTitle))

                    VStack(spacing: 0) {
                        menuRow(
                            title: "Settings", systemImage: "gearshape",
                            tint: .secondary, count: nil,
                            identifier: "Settings", action: onSettings
                        )
                        Divider().padding(.leading, 56)
                        appearanceRow
                    }
                    .padding(.horizontal, 16)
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
                    .padding(.horizontal, 16)
                    .cardSurface()
                }
                .padding(24)
            }
            .background(Color.page.ignoresSafeArea())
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
            Picker("Appearance", selection: $appearance) {
                Text("System").tag(AppearanceSetting.system.rawValue)
                Text("Warm Paper").tag(AppearanceSetting.warmPaper.rawValue)
                Text("AMOLED").tag(AppearanceSetting.amoled.rawValue)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("menu-appearance")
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
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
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
            HStack(spacing: 12) {
                Text(offer.message)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button("Undo", action: undo)
                    .font(.subheadline.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            GeometryReader { geometry in
                Capsule()
                    .fill(Color.primary.opacity(0.55))
                    .frame(width: geometry.size.width * remaining, height: 3)
            }
            .frame(height: 3)
            .padding(.horizontal, 16)
            .padding(.bottom, 7)
            .accessibilityHidden(true)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.hairline, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.18), radius: 16, x: 0, y: 6)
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
