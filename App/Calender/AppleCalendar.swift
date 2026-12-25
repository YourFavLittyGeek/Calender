import SwiftUI
import EventKit
import Domain

// MARK: - Apple Calendar (EventKit), read-only
//
// The iPhone's own calendars, shown in the Calendar room and never
// written to. Permission is asked only from Settings, never on
// launch. Which calendars show is the user's choice (none by
// default, as planned); events are read fresh from EventKit for
// the window the calendar can show and are not copied into
// Calender's database, so they cannot go stale or be edited here
// by accident. Write-back is not built and is presented as such
// in Settings — sync direction has no setting to store, because
// read-only is the only direction there is.

/// One Apple Calendar event, as the screens need it.
struct AppleCalendarEvent: Identifiable, Equatable, Sendable {
    /// EventKit's identifier plus the occurrence start: a repeating
    /// event shares one identifier across occurrences.
    let id: String
    let calendarID: String
    let calendarTitle: String
    /// The calendar's color as EventKit gives it, for its dot/tile.
    let colorHex: String?
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let location: String?

    /// The local days it touches, both included.
    func days(in timeZone: TimeZone = .current) -> [LocalDay] {
        let first = LocalDay(containing: start, in: timeZone)
        var last = LocalDay(containing: end, in: timeZone)
        // An end exactly at a day's start does not touch that day,
        // as calendars commonly store all-day and timed ends.
        if last > first, last.start(in: timeZone) == end {
            last = last.adding(days: -1)
        }
        guard last >= first else { return [first] }
        return (0...min(last.daysSinceEpoch - first.daysSinceEpoch, 366))
            .map { first.adding(days: $0) }
    }
}

/// One of the iPhone's calendars, for the shown toggles.
struct AppleCalendarInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let sourceTitle: String
    let colorHex: String?
    let allowsContentModifications: Bool
}

@MainActor @Observable
final class AppleCalendarManager {
    static let shared = AppleCalendarManager()

    private let store = EKEventStore()
    private(set) var authorization: EKAuthorizationStatus =
        EKEventStore.authorizationStatus(for: .event)
    /// Bumped when shown calendars change, so Settings re-renders
    /// and the model re-reads events.
    private(set) var shownRevision = 0

    private init() {
        // The iPhone calendars changed elsewhere: re-read status;
        // the model re-reads events on its next refresh/return.
        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshAuthorization() }
        }
    }

    var isAuthorized: Bool { authorization == .fullAccess }

    func refreshAuthorization() {
        authorization = EKEventStore.authorizationStatus(for: .event)
    }

    /// The system prompt. Called only from Settings, after the
    /// screen has explained what read-only access means. Full
    /// access is what reading events requires on iOS 17+; Calender
    /// never creates or edits an event.
    @discardableResult
    func requestAccess() async -> Bool {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        refreshAuthorization()
        return granted && isAuthorized
    }

    /// Every event calendar on the iPhone, grouped by source in
    /// the order EventKit gives them. Empty without permission.
    var calendars: [AppleCalendarInfo] {
        guard isAuthorized else { return [] }
        return store.calendars(for: .event).map { calendar in
            AppleCalendarInfo(
                id: calendar.calendarIdentifier,
                title: calendar.title,
                sourceTitle: calendar.source.title,
                colorHex: Self.hex(calendar.cgColor),
                allowsContentModifications: calendar.allowsContentModifications
            )
        }
    }

    func isShown(_ calendarID: String) -> Bool {
        AppSettings.appleCalendarShownIDs.contains(calendarID)
    }

    func setShown(_ shown: Bool, calendarID: String) {
        AppSettings.setAppleCalendarShown(shown, calendarID: calendarID)
        shownRevision += 1
    }

    /// Events from the shown calendars in the window, oldest
    /// first. Empty without permission or with none shown — the
    /// calendar room then shows only Calender's own records, as
    /// before this existed.
    func events(from start: Date, to end: Date) -> [AppleCalendarEvent] {
        refreshAuthorization()
        guard isAuthorized else { return [] }
        let shownIDs = AppSettings.appleCalendarShownIDs
        guard !shownIDs.isEmpty else { return [] }
        let chosen = store.calendars(for: .event)
            .filter { shownIDs.contains($0.calendarIdentifier) }
        guard !chosen.isEmpty else { return [] }
        let predicate = store.predicateForEvents(
            withStart: start, end: end, calendars: chosen
        )
        return store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                AppleCalendarEvent(
                    id: "\(event.eventIdentifier ?? UUID().uuidString)"
                        + "-\(event.startDate.timeIntervalSinceReferenceDate)",
                    calendarID: event.calendar.calendarIdentifier,
                    calendarTitle: event.calendar.title,
                    colorHex: Self.hex(event.calendar.cgColor),
                    title: event.title ?? "Untitled event",
                    start: event.startDate,
                    end: event.endDate,
                    isAllDay: event.isAllDay,
                    location: event.location
                )
            }
    }

    private static func hex(_ cgColor: CGColor?) -> String? {
        guard let components = cgColor?.components, components.count >= 3
        else { return nil }
        func byte(_ value: CGFloat) -> Int {
            Int((min(max(value, 0), 1) * 255).rounded())
        }
        return String(
            format: "#%02X%02X%02X",
            byte(components[0]), byte(components[1]), byte(components[2])
        )
    }
}

// MARK: - Settings screen

/// Settings → Apple Calendar: permission, which calendars show,
/// and the sync direction presented honestly — read-only is
/// built; writing back to Apple Calendar is not, and says so.
struct AppleCalendarSettingsScreen: View {
    @Environment(AppModel.self) private var model
    private var manager: AppleCalendarManager { .shared }
    @State private var isAsking = false

    var body: some View {
        List {
            Section {
                switch manager.authorization {
                case .fullAccess:
                    LabeledContent {
                        Text("Allowed").foregroundStyle(Color.secondaryText)
                    } label: {
                        SettingsRowLabel(
                            title: "Apple Calendar access",
                            systemImage: "calendar", tint: .red
                        )
                    }
                case .denied, .restricted:
                    Button {
                        if let url = URL(
                            string: UIApplication.openSettingsURLString
                        ) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        SettingsRowLabel(
                            title: "Turn on in iOS Settings",
                            systemImage: "gear", tint: .orange
                        )
                    }
                    .accessibilityIdentifier("apple-calendar-open-ios-settings")
                case .writeOnly:
                    Text("Calender can write to your calendars but not read them, so nothing can be shown. Allow full access in iOS Settings to show events here.")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                    Button {
                        if let url = URL(
                            string: UIApplication.openSettingsURLString
                        ) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        SettingsRowLabel(
                            title: "Change in iOS Settings",
                            systemImage: "gear", tint: .orange
                        )
                    }
                default:
                    Button {
                        isAsking = true
                        Task {
                            await manager.requestAccess()
                            model.refreshAppleEvents()
                            isAsking = false
                        }
                    } label: {
                        SettingsRowLabel(
                            title: isAsking
                                ? "Asking iOS…" : "Allow Apple Calendar Access",
                            systemImage: "calendar", tint: .red
                        )
                    }
                    .disabled(isAsking)
                    .accessibilityIdentifier("apple-calendar-allow")
                }
            } footer: {
                Text("Read-only: events from the calendars you choose below appear in the Calendar room, next to your tasks. Calender never creates, edits or deletes an Apple Calendar event, and events are read from the iPhone each time — they are not copied into Calender's data, exports or backups. iOS asks for full calendar access because that is what reading events requires.")
            }

            if manager.isAuthorized {
                Section {
                    if manager.calendars.isEmpty {
                        Text("No calendars on this iPhone.")
                            .foregroundStyle(Color.secondaryText)
                    }
                    ForEach(manager.calendars) { calendar in
                        Toggle(isOn: Binding(
                            get: { manager.isShown(calendar.id) },
                            set: { shown in
                                manager.setShown(shown, calendarID: calendar.id)
                                model.refreshAppleEvents()
                            }
                        )) {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(
                                        calendar.colorHex.map(Color.fill(hex:))
                                            ?? Color.secondaryText
                                    )
                                    .frame(width: 10, height: 10)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(calendar.title)
                                        .font(TypeScale.body)
                                        .foregroundStyle(Color.ink)
                                    Text(calendar.sourceTitle)
                                        .font(TypeScale.caption)
                                        .foregroundStyle(Color.secondaryText)
                                }
                            }
                        }
                        .accessibilityIdentifier(
                            "apple-calendar-shown-\(calendar.title)"
                        )
                    }
                } header: {
                    Text("Calendars Shown")
                } footer: {
                    Text("None are shown until you choose. Shown events appear on the month pad, in Upcoming, and on the week timeline, marked with their calendar's color.")
                }
            }

            Section {
                LabeledContent {
                    Text("Read-only").foregroundStyle(Color.secondaryText)
                } label: {
                    SettingsRowLabel(
                        title: "Sync direction",
                        systemImage: "arrow.triangle.2.circlepath",
                        tint: Color.secondaryText
                    )
                }
                NotBuiltRow(
                    title: "Write back to Apple Calendar",
                    systemImage: "square.and.pencil",
                    tint: Color.secondaryText,
                    detail: "Tasks and work blocks are not written to your calendars. Two-way sync is only worth building if it can be proven safe against duplicates and conflicts."
                )
            } footer: {
                Text("Calender is local-first — no account, no sign-in, no cloud sync. Apple Calendar access does not change that.")
            }
        }
        .settingsPaperList()
        .navigationTitle("Apple Calendar")
        .task {
            manager.refreshAuthorization()
            model.refreshAppleEvents()
        }
    }
}
