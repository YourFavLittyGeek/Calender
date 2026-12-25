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

/// Three rooms side by side. Swipe, or use the bar.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var room = Room.today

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
                Button("Try Again") { Task { await model.open() } }.buttonStyle(.borderedProminent)
            }
            .background(Color.page)
        case .ready:
            rooms
        }
    }

    private var rooms: some View {
        @Bindable var model = model
        return TabView(selection: $room) {
            AreasRoom().tag(Room.areas)
            TodayRoom().tag(Room.today)
            CalendarRoom().tag(Room.calendar)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea(.container, edges: .top)
        .safeAreaInset(edge: .bottom, spacing: 0) { RoomBar(room: $room) }
        .background(Color.page.ignoresSafeArea())
        .alert("Problem", isPresented: Binding { model.problem != nil } set: { if !$0 { model.problem = nil } }) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
    }
}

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
