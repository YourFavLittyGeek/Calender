import SwiftUI

// Shows one page of the watch app with invented tasks, for a picture.
// Never part of the app: only make.sh compiles it, in place of
// CalenderWatchApp.swift.
@main
struct PictureApp: App {
    @State private var store = WatchStore()
    private let page = ProcessInfo.processInfo.environment["PAGE"] ?? "shelf"
    private let large = ProcessInfo.processInfo.environment["LARGE"] == "1"

    init() { WatchLocalStore.snapshot = Self.sample }

    var body: some Scene {
        WindowGroup {
            Group {
                switch page {
                case "next": NextPage(capturing: .constant(false))
                case "desk": DeskPage()
                default: ShelfPage()
                }
            }
            .dynamicTypeSize(large ? .xxLarge : .large)
            .environment(store)
            .task { store.start() }
        }
    }

    private static var sample: WatchSnapshot {
        func area(_ name: String, _ hex: String, _ icon: String, _ count: Int) -> WatchArea {
            WatchArea(id: name, name: name, colorHex: hex, iconName: icon, openCount: count)
        }
        return WatchSnapshot(
            generatedAt: Date(), dayStart: Calendar.current.startOfDay(for: Date()), hideTitles: false,
            doneCount: 3, totalCount: 8, overdueCount: 1,
            items: [WatchItem(
                id: "1", kind: .task, recordID: "1", title: "Prepare the review slides", timeText: "09:00",
                colorHex: "#2563EB", iconName: "briefcase", isOverdue: false, areaID: "Professional"
            )],
            areas: [
                area("Professional", "#2563EB", "briefcase", 4),
                area("Administrative", "#64748B", "folder", 3),
                area("Research", "#7C3AED", "magnifyingglass", 2),
                area("Personal", "#10B981", "person", 1),
                area("Travel", "#0891B2", "airplane", 0),
                area("Financial", "#059669", "dollarsign.circle", 0),
            ],
            focus: WatchFocus(
                isActive: false, isPaused: false, pausedRemaining: 0, nextTaskID: "1",
                nextTaskTitle: "Prepare the review slides", startMinutes: 25
            )
        )
    }
}
