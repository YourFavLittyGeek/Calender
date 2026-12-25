import SwiftUI
import Domain
import Application

/// Whether this room's Settings sheet is covering it. Today uses it so
/// the one-time swipe peek plays after Settings closes, not behind it.
private struct SettingsSheetPresentedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var settingsSheetPresented: Bool {
        get { self[SettingsSheetPresentedKey.self] }
        set { self[SettingsSheetPresentedKey.self] = newValue }
    }
}

/// The frame that all rooms share: its own navigation stack, the page
/// color, and Settings in the top corner. Adding a task lives on the
/// floating + button in `RootView`, so it is reachable from every room
/// without reaching for the top of the screen.
struct RoomFrame<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @State private var showsSettings = false

    var body: some View {
        NavigationStack {
            content
                .environment(\.settingsSheetPresented, showsSettings)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.page.ignoresSafeArea())
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Settings", systemImage: "gearshape") { showsSettings = true }
                            .accessibilityLabel("Settings")
                    }
                }
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
    }
}

// MARK: - Shared text

extension Deadline {
    var text: String {
        switch due {
        case .moment(let date): date.formatted(date: .abbreviated, time: .shortened)
        case .day(let day): day.text
        }
    }

    /// The local day this deadline falls on.
    var day: LocalDay {
        switch due {
        case .moment(let date): LocalDay(containing: date, in: .current)
        case .day(let day): day
        }
    }
}

extension LocalDay {
    /// "25 Dec 2026" in the user's format.
    var text: String { start(in: .current).formatted(date: .abbreviated, time: .omitted) }

    /// "Thu 25 Dec".
    var shortText: String {
        start(in: .current).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// "December 2026".
    var monthText: String {
        start(in: .current).formatted(.dateTime.month(.wide).year())
    }

    /// The Monday of this day's week.
    var mondayOfWeek: LocalDay {
        startOfWeek(firstWeekday: .monday)
    }

    /// The first day of this day's week, for the Settings first weekday.
    func startOfWeek(firstWeekday: Weekday) -> LocalDay {
        adding(days: -((weekday.rawValue - firstWeekday.rawValue + 7) % 7))
    }

    /// The first day of this day's month.
    var firstOfMonth: LocalDay {
        // Safe: the first of a real month is always a real day.
        try! LocalDay(year: year, month: month, day: 1)
    }

    func addingMonths(_ months: Int) -> LocalDay {
        let total = (year * 12 + (month - 1)) + months
        let newYear = total / 12
        let newMonth = total % 12 + 1
        let newDay = min(day, LocalDay.daysInMonth(newMonth, year: newYear))
        // Safe: clamped to a real day of that month.
        return try! LocalDay(year: newYear, month: newMonth, day: newDay)
    }
}

extension Date {
    var timeText: String { formatted(date: .omitted, time: .shortened) }

    func rangeText(to end: Date) -> String {
        (min(self, end)..<max(self, end)).formatted(date: .omitted, time: .shortened)
    }
}

/// "45m", "1h", "1h 30m".
func durationText(_ seconds: TimeInterval) -> String {
    let minutes = Int((seconds / 60).rounded())
    if minutes < 60 { return "\(minutes)m" }
    let hours = minutes / 60, rest = minutes % 60
    return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
}

extension Priority {
    var label: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .urgent: "Urgent"
        }
    }
}
