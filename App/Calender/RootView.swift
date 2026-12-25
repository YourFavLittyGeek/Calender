import SwiftUI

enum Room: String, CaseIterable, Identifiable {
    case areas = "Areas", today = "Today", calendar = "Calendar"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .areas: "square.grid.2x2"
        case .today: "checklist"
        case .calendar: "calendar"
        }
    }
}

/// What opens above the rooms.
enum Panel: Identifiable, Hashable {
    case add(plansToday: Bool)
    case inbox, search, archive, trash, settings

    var id: Self { self }
}

extension EnvironmentValues {
    @Entry var openPanel: @MainActor (Panel) -> Void = { _ in }
}

/// Three rooms side by side. Swipe, or use the bar.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var room = Room.today
    @State private var panel: Panel?

    var body: some View {
        switch model.state {
        case .opening:
            ProgressView("Opening your data")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onPage()
        case .failed(let text):
            ContentUnavailableView {
                Label("Your data could not be opened", systemImage: "exclamationmark.triangle")
            } description: {
                Text(text)
            } actions: {
                Button("Try Again") { Task { await model.open() } }.buttonStyle(.bordered)
            }
            .onPage()
        case .ready:
            rooms
        }
    }

    private var rooms: some View {
        TabView(selection: $room) {
            AreasRoom().tag(Room.areas)
            TodayRoom().tag(Room.today)
            CalendarRoom().tag(Room.calendar)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea(.container, edges: .top)
        .messages(isInFront: panel == nil)
        .safeAreaInset(edge: .bottom, spacing: 0) { RoomBar(room: $room) }
        .onPage()
        .environment(\.openPanel) { panel = $0 }
        .sheet(item: $panel) { PanelView(panel: $0).tint(.primary) }
    }
}

private struct PanelView: View {
    let panel: Panel

    var body: some View {
        Group {
            switch panel {
            case .add(let plansToday): AddTaskSheet(plansToday: plansToday)
            case .inbox: InboxView()
            case .search: SearchView()
            case .archive: ArchiveView()
            case .trash: TrashView()
            case .settings: SettingsView()
            }
        }
        .messages(isInFront: true)
    }
}

// MARK: - Messages

private extension View {
    /// Undo for the last change, and problems. Only what is in front can show them.
    func messages(isInFront: Bool) -> some View { modifier(Messages(isInFront: isInFront)) }
}

private struct Messages: ViewModifier {
    let isInFront: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isInFront, let change = model.lastChange { undoBar(change) }
            }
            .animation(.default, value: model.lastChange)
            .alert("Problem", isPresented: Binding { isInFront && model.problem != nil } set: { if !$0 { model.problem = nil } }) {
                Button("OK") {}
            } message: {
                Text(model.problem ?? "")
            }
    }

    private func undoBar(_ change: AppModel.Change) -> some View {
        HStack {
            Text(change.text).lineLimit(2)
            Spacer()
            Button("Undo") { Task { await model.undo() } }
                .fontWeight(.semibold)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, 16)
        .background(Color.card, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .task(id: change) {
            try? await Task.sleep(for: .seconds(hasVoiceOver ? 30 : 8))
            if !Task.isCancelled { model.forget(change) }
        }
    }
}

// MARK: - Bar

private struct RoomBar: View {
    @Binding var room: Room

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Room.allCases) { item in
                Button {
                    withAnimation { room = item }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.symbol).font(.body)
                        Text(item.rawValue).font(.caption2.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(room == item ? .primary : .secondary)
                .accessibilityIdentifier("room-\(item.rawValue)")
                .accessibilityAddTraits(room == item ? .isSelected : [])
            }
        }
        // Larger text would not fit into three columns. A long press shows it large instead.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(.bar)
    }
}
