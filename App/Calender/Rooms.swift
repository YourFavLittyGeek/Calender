import SwiftUI
import Domain
import Application

/// Whether a sheet from the one menu button is covering the rooms.
/// Today uses it so the one-time swipe peek plays after the sheet
/// closes, not behind it. Set by `RootView`, which owns the button.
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
/// color, and the room title in Didot 34, left-aligned — no stock
/// large title (Phase 2). The navigation bar itself is hidden; the
/// rooms push nothing (detail is sheets with their own stacks), so
/// nothing loses a back button, and `navigationTitle` still names the
/// room for accessibility. No top-corner icons of its own — Settings,
/// appearance and the surfaces live behind the single round menu
/// button in `RootView`, and adding a task lives on the floating +
/// button there, so both are reachable from every room.
struct RoomFrame<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(TypeScale.roomTitle)
                    .tracking(Look.isGlow ? -1.9 : 0)
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("room-title")
                    .padding(.leading, Spacing.screenInset)
                    // Clear of the 38pt menu button in its 44pt target
                    // at the top-trailing corner (RootView).
                    .padding(.trailing, 64)
                    .padding(.top, Spacing.s)
                    .padding(.bottom, Spacing.xs)
                    .frame(maxWidth: .infinity, alignment: .leading)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(PageBackground())
            .navigationTitle(title)
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

// MARK: - Keyboard

/// Ends the view where the keyboard begins. If it already ends above it, nothing changes.
private struct AboveKeyboard: ViewModifier {
    @State private var end: CGFloat = 0
    @State private var keyboard = CGFloat.infinity

    func body(content: Content) -> some View {
        content
            .padding(.bottom, max(0, end - keyboard))
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { end = $0 }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                move(to: frame.minY)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                move(to: .infinity)
            }
    }

    private func move(to top: CGFloat) {
        withAnimation(.easeOut(duration: 0.25)) { keyboard = top }
    }
}

extension View {
    func aboveKeyboard() -> some View { modifier(AboveKeyboard()) }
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

extension ScheduledWorkBlock {
    /// An all-day event stored as a work block: local midnight to
    /// local midnight. The block is the honest core record for an
    /// event the user creates here (external event snapshots belong
    /// to their provider), so all-day is a span, not a flag.
    var isAllDaySpan: Bool {
        startDate == LocalDay(containing: startDate, in: .current).start(in: .current)
            && endDate == LocalDay(containing: endDate, in: .current).start(in: .current)
            && endDate > startDate
    }

    /// Every local day this block touches. A timed block ending at
    /// midnight belongs to the day it started; an all-day span's
    /// end day is excluded, as calendars store it.
    func covers(_ day: LocalDay) -> Bool {
        let first = LocalDay(containing: startDate, in: .current)
        if isAllDaySpan {
            let last = LocalDay(containing: endDate, in: .current)
            return day >= first && day < last
        }
        let last = LocalDay(
            containing: endDate.addingTimeInterval(-1), in: .current
        )
        return day >= first && day <= last
    }

    /// "9:00–10:00 AM", or "All day" / "Dec 26 – Dec 28 · All day".
    var detailText: String {
        if isAllDaySpan {
            let first = LocalDay(containing: startDate, in: .current)
            let last = LocalDay(containing: endDate, in: .current).adding(days: -1)
            if first == last { return "All day" }
            let format = Date.FormatStyle.dateTime.month(.abbreviated).day()
            return "\(first.start(in: .current).formatted(format)) – "
                + "\(last.start(in: .current).formatted(format)) · All day"
        }
        return startDate.rangeText(to: endDate)
    }
}
