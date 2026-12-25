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
        @Bindable var model = model
        return ZStack {
            TabView(selection: $room) {
                AreasRoom(selectedCategoryID: $selectedCategoryID).tag(Room.areas)
                TodayRoom(selectedCategoryID: $selectedCategoryID, isActive: room == .today).tag(Room.today)
                CalendarRoom().tag(Room.calendar)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea(.container, edges: .top)
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            .background(Color.page.ignoresSafeArea())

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
                if let offer = model.undoOffer {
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
            AddTaskSheet(plansToday: room == .today)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("Problem", isPresented: Binding { model.problem != nil } set: { if !$0 { model.problem = nil } }) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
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

/// The undo toast: what happened, Undo, dismiss, and a bar counting
/// down the time Undo stays available (`AppModel.undoOfferSeconds`, the
/// same number the model dismisses on). The haptic matches the action:
/// success for completing, warning for deleting, a tick otherwise.
private struct UndoToastView: View {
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
