import SwiftUI
@preconcurrency import EventKit
import Domain

// MARK: - Apple Calendar write-back (one-way mirror)
//
// Calender stays the source of truth. When the user turns this on in
// Settings (the only place permission is asked), Calender creates one
// dedicated EventKit calendar titled "Calender" and mirrors a chosen
// scope of its own records into it. Existing Apple calendars are
// never written to, and the mirror calendar is excluded from the
// read-only display so nothing appears twice.
//
// Only title + time leave Calender: no notes, areas, projects or
// streaks are written to the event.
//
// Identity lives at the app layer, not in the core schema: a link
// table in UserDefaults maps each synced record (work block, task
// deadline, planned day, routine/task occurrence) to its EventKit
// event identifier, with the last-synced title/time as a snapshot.
// A core-schema field was rejected for now: the mirror is an app
// integration, exports/backups should not carry EventKit identifiers
// to another device where they mean nothing, and losing the link
// table only costs a fresh mirror calendar. EventKit identifiers can
// change (e.g. an event moved between calendars), so lookup falls
// back to the external identifier before treating an event as
// deleted in Apple Calendar.
//
// Reconciliation runs from AppModel.read, like notifications: the
// desired set is recomputed from exactly what the screens show, so
// completing, trashing, archiving, editing and undoing all flow
// through this one path. An Apple-side edit or deletion is detected
// against the snapshot and becomes a conflict — never a silent
// overwrite — unless the user turned "Ask on conflict" off, in
// which case Calender wins, as that setting says.

/// What write-back mirrors. Timed is the default.
enum WriteBackScope: String, CaseIterable, Identifiable, Sendable {
    case timed, planned, everything
    var id: Self { self }
    var title: String {
        switch self {
        case .timed: "Timed"
        case .planned: "+ Planned"
        case .everything: "Everything"
        }
    }
    var note: String {
        switch self {
        case .timed: "Timed work blocks & deadlines only"
        case .planned: "Timed + planned days (all-day)"
        case .everything: "Everything open, incl. routines"
        }
    }
}

/// One record Calender wants mirrored, as title + time only.
struct WriteBackDesired: Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case block, deadline, planned, routineOccurrence, taskOccurrence
    }
    /// Stable identity of the source record, e.g. "block:<uuid>".
    let key: String
    let kind: Kind
    let ownerID: UUID
    /// Occurrences only: the original day, which moving never changes.
    let originalDay: LocalDay?
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool

    var id: String { key }

    func matches(title: String, start: Date, end: Date, isAllDay: Bool) -> Bool {
        self.title == title && self.isAllDay == isAllDay
            && abs(self.start.timeIntervalSince(start)) < 1
            && abs(self.end.timeIntervalSince(end)) < 1
    }
}

/// The app-layer link from a Calender record to its mirrored event,
/// with the snapshot both sides agreed on at the last sync.
private struct WriteBackLink: Codable, Equatable {
    var key: String
    var eventID: String
    var externalID: String?
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    /// "Keep both" / Apple-side deletion kept: the Apple copy is the
    /// user's now and this record stops syncing until it changes.
    var suppressed: Bool

    func matches(_ desired: WriteBackDesired) -> Bool {
        desired.matches(title: title, start: start, end: end, isAllDay: isAllDay)
    }
}

/// An Apple-side change Calender will not silently overwrite.
struct WriteBackConflict: Identifiable, Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        /// Edited in Apple Calendar (title and/or time differ).
        case edited
        /// Deleted in Apple Calendar while Calender still wants it.
        case deleted
        /// No longer wanted by Calender (completed/trashed/out of
        /// scope) but edited in Apple Calendar since the last sync,
        /// so deleting it would destroy that edit.
        case removedButEdited
    }
    let desired: WriteBackDesired
    let reason: Reason
    /// The Apple side as found; nil title when deleted there.
    let appleTitle: String?
    let appleStart: Date?
    let appleEnd: Date?
    let appleIsAllDay: Bool

    var id: String { desired.key }
}

enum WriteBackChoice: Equatable, Sendable {
    case keepCalender, keepApple, keepBoth
}

@MainActor @Observable
final class CalendarWriteBackManager {
    static let shared = CalendarWriteBackManager()

    /// Conflicts waiting for the user's pick, oldest first. The
    /// conflict sheet presents the first; nothing changes until
    /// they choose.
    private(set) var pendingConflicts: [WriteBackConflict] = []
    private(set) var lastSyncedAt: Date? =
        UserDefaults.standard.object(forKey: AppSettings.writeBackLastSyncedKey) as? Date
    private(set) var lastEventCount = 0
    /// A readable problem from the last sync, for Settings.
    private(set) var lastError: String?
    /// Set when EventKit says something changed elsewhere, so the
    /// next model read re-checks the Apple side even if Calender's
    /// desired set is unchanged.
    private(set) var needsSync = true

    private var lastFingerprint: String?
    private var isSyncing = false

    private init() {
        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: AppleCalendarManager.shared.store, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.needsSync = true }
        }
    }

    private var store: EKEventStore { AppleCalendarManager.shared.store }

    var isEnabled: Bool { AppSettings.writeBackEnabled }

    /// The mirror calendar, if it exists on this iPhone.
    var mirrorCalendar: EKCalendar? {
        guard let id = AppSettings.writeBackCalendarID else { return nil }
        return store.calendar(withIdentifier: id)
    }

    var destinationText: String {
        if let calendar = mirrorCalendar {
            return "\(calendar.title) · \(calendar.source.title)"
        }
        return isEnabled ? "Calender · will be created" : "Calender · created when turned on"
    }

    var lastSyncedText: String {
        guard isEnabled else { return "Off" }
        guard let lastSyncedAt else { return "Not yet" }
        let time = lastSyncedAt.formatted(date: .omitted, time: .shortened)
        let conflicts = pendingConflicts.count
        return "\(time) · \(lastEventCount) events · \(conflicts) conflicts"
    }

    // MARK: Reconcile

    /// Mirror `desired` into the Calender calendar. No-op when
    /// write-back is off, permission is missing, or nothing on
    /// either side changed since the last pass.
    func sync(desired: [WriteBackDesired], force: Bool = false) {
        guard isEnabled, !isSyncing else { return }
        guard AppleCalendarManager.shared.isAuthorized else {
            lastError = "Apple Calendar access is not allowed, so write-back is paused. Allow full access in Settings → Apple Calendar."
            return
        }
        let fingerprint = Self.fingerprint(desired)
        guard force || needsSync || fingerprint != lastFingerprint else { return }
        isSyncing = true
        defer { isSyncing = false }
        lastError = nil

        guard let calendar = ensureMirrorCalendar() else { return }
        var links = loadLinks()
        let desiredByKey = Dictionary(desired.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var conflicts: [WriteBackConflict] = []
        let ask = AppSettings.writeBackAskOnConflict
        // Events that ended more than a week ago age out of the
        // mirror window: drop the link, keep the Apple history.
        let ageCutoff = Date().addingTimeInterval(-7 * 86_400)

        for item in desired {
            guard var link = links[item.key] else {
                if let created = create(item, in: calendar) {
                    links[item.key] = created
                }
                continue
            }
            if link.suppressed {
                if link.matches(item) { continue }
                // The record changed since "keep both": syncing
                // resumes with a fresh event; the old Apple copy
                // stays unlinked, as the user left it.
                links[item.key] = nil
                if let created = create(item, in: calendar) {
                    links[item.key] = created
                }
                continue
            }
            guard let event = findEvent(link) else {
                if ask {
                    conflicts.append(WriteBackConflict(
                        desired: item, reason: .deleted,
                        appleTitle: nil, appleStart: nil, appleEnd: nil,
                        appleIsAllDay: item.isAllDay
                    ))
                } else if let created = create(item, in: calendar) {
                    links[item.key] = created
                }
                continue
            }
            let appleChanged = !link.matches(WriteBackDesired(
                key: item.key, kind: item.kind, ownerID: item.ownerID,
                originalDay: item.originalDay,
                title: event.title ?? "", start: event.startDate,
                end: event.endDate, isAllDay: event.isAllDay
            ))
            if appleChanged && ask {
                conflicts.append(WriteBackConflict(
                    desired: item, reason: .edited,
                    appleTitle: event.title, appleStart: event.startDate,
                    appleEnd: event.endDate, appleIsAllDay: event.isAllDay
                ))
            } else if appleChanged || !link.matches(item) {
                // Calender changed, or the user said not to ask:
                // Calender is the source of truth.
                if apply(item, to: event) {
                    link = snapshot(of: item, event: event)
                    links[item.key] = link
                }
            }
        }

        // Links Calender no longer wants: completed (when complete
        // removes), trashed, archived, or out of scope.
        for (key, link) in links where desiredByKey[key] == nil {
            if link.suppressed || link.end < ageCutoff {
                // A suppressed Apple copy is the user's; an aged-out
                // event is history. Neither is deleted.
                links[key] = nil
                continue
            }
            guard let event = findEvent(link) else {
                links[key] = nil
                continue
            }
            let appleChanged = !(event.title ?? "" == link.title
                && event.isAllDay == link.isAllDay
                && abs(event.startDate.timeIntervalSince(link.start)) < 1
                && abs(event.endDate.timeIntervalSince(link.end)) < 1)
            if appleChanged && ask {
                conflicts.append(WriteBackConflict(
                    desired: WriteBackDesired(
                        key: key, kind: .block, ownerID: UUID(),
                        originalDay: nil, title: link.title,
                        start: link.start, end: link.end,
                        isAllDay: link.isAllDay
                    ),
                    reason: .removedButEdited,
                    appleTitle: event.title, appleStart: event.startDate,
                    appleEnd: event.endDate, appleIsAllDay: event.isAllDay
                ))
            } else {
                remove(event)
                links[key] = nil
            }
        }

        saveLinks(links)
        pendingConflicts = conflicts
        lastEventCount = links.values.filter { !$0.suppressed }.count
        lastSyncedAt = Date()
        UserDefaults.standard.set(lastSyncedAt, forKey: AppSettings.writeBackLastSyncedKey)
        lastFingerprint = fingerprint
        needsSync = false
    }

    // MARK: Conflict resolution (manager half; AppModel applies
    // "keep Apple" to the Calender record itself)

    /// Keep Calender: overwrite/recreate the event, or delete it
    /// when Calender no longer wants it.
    func resolveKeepCalender(_ conflict: WriteBackConflict) {
        guard let calendar = ensureMirrorCalendar() else { return }
        var links = loadLinks()
        if conflict.reason == .removedButEdited {
            if let link = links[conflict.id], let event = findEvent(link) {
                remove(event)
            }
            links[conflict.id] = nil
        } else if let link = links[conflict.id], let event = findEvent(link) {
            if apply(conflict.desired, to: event) {
                links[conflict.id] = snapshot(of: conflict.desired, event: event)
            }
        } else if let created = create(conflict.desired, in: calendar) {
            links[conflict.id] = created
        }
        saveLinks(links)
        drop(conflict)
        needsSync = true
    }

    /// Keep both, or keep an Apple-side deletion: the Apple copy
    /// (or its absence) stands and this record stops syncing until
    /// it changes in Calender.
    func resolveSuppress(_ conflict: WriteBackConflict) {
        var links = loadLinks()
        if var link = links[conflict.id] {
            link.suppressed = true
            link.title = conflict.desired.title
            link.start = conflict.desired.start
            link.end = conflict.desired.end
            link.isAllDay = conflict.desired.isAllDay
            links[conflict.id] = link
        }
        saveLinks(links)
        drop(conflict)
        needsSync = true
    }

    /// After AppModel moved the Calender record to the Apple side:
    /// the snapshot becomes the Apple fields, so the next pass sees
    /// agreement instead of a fresh conflict.
    func finishKeepApple(_ conflict: WriteBackConflict) {
        var links = loadLinks()
        if var link = links[conflict.id],
           let title = conflict.appleTitle,
           let start = conflict.appleStart, let end = conflict.appleEnd {
            link.title = title
            link.start = start
            link.end = end
            link.isAllDay = conflict.appleIsAllDay
            link.suppressed = false
            links[conflict.id] = link
        }
        saveLinks(links)
        drop(conflict)
        needsSync = true
    }

    private func drop(_ conflict: WriteBackConflict) {
        pendingConflicts.removeAll { $0.id == conflict.id }
        lastFingerprint = nil
    }

    // MARK: Turn off / remove

    /// Deletes only the mirror calendar and everything in it.
    /// Calender's records and the read-only display are untouched.
    @discardableResult
    func removeWriteBack() -> Bool {
        if let calendar = mirrorCalendar {
            do {
                try store.removeCalendar(calendar, commit: true)
            } catch {
                lastError = "The Calender calendar could not be deleted: \(error.localizedDescription)"
                return false
            }
        }
        AppSettings.setWriteBackEnabled(false)
        AppSettings.setWriteBackCalendarID(nil)
        saveLinks([:])
        pendingConflicts = []
        lastEventCount = 0
        lastFingerprint = nil
        needsSync = true
        return true
    }

    // MARK: EventKit plumbing

    /// The dedicated mirror calendar, created on first use. If the
    /// user deleted it in Apple Calendar while write-back is on, a
    /// fresh one is created and the stale links are dropped rather
    /// than reported as hundreds of deletions.
    private func ensureMirrorCalendar() -> EKCalendar? {
        if let calendar = mirrorCalendar { return calendar }
        if AppSettings.writeBackCalendarID != nil {
            saveLinks([:])
            AppSettings.setWriteBackCalendarID(nil)
        }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = "Calender"
        calendar.cgColor = CGColor(red: 0.23, green: 0.36, blue: 0.86, alpha: 1)
        calendar.source = store.defaultCalendarForNewEvents?.source
            ?? store.sources.first { $0.sourceType == .local }
            ?? store.sources.first
        guard calendar.source != nil else {
            lastError = "No calendar account on this iPhone can hold the Calender calendar."
            return nil
        }
        do {
            try store.saveCalendar(calendar, commit: true)
        } catch {
            lastError = "The Calender calendar could not be created: \(error.localizedDescription)"
            return nil
        }
        AppSettings.setWriteBackCalendarID(calendar.calendarIdentifier)
        // The mirror must never also be a shown read-only calendar.
        AppSettings.setAppleCalendarShown(false, calendarID: calendar.calendarIdentifier)
        return calendar
    }

    private func create(_ item: WriteBackDesired, in calendar: EKCalendar) -> WriteBackLink? {
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        guard apply(item, to: event) else { return nil }
        return snapshot(of: item, event: event)
    }

    /// Title + time only. Nothing else is ever written.
    @discardableResult
    private func apply(_ item: WriteBackDesired, to event: EKEvent) -> Bool {
        event.title = item.title
        event.startDate = item.start
        event.endDate = item.end
        event.isAllDay = item.isAllDay
        event.notes = nil
        event.location = nil
        event.url = nil
        do {
            try store.save(event, span: .thisEvent, commit: true)
            return true
        } catch {
            lastError = "An event could not be written: \(error.localizedDescription)"
            return false
        }
    }

    private func remove(_ event: EKEvent) {
        do {
            try store.remove(event, span: .thisEvent, commit: true)
        } catch {
            lastError = "An event could not be removed: \(error.localizedDescription)"
        }
    }

    /// By identifier, then by external identifier inside the mirror
    /// calendar (identifiers can change when an event moves).
    private func findEvent(_ link: WriteBackLink) -> EKEvent? {
        if let event = store.event(withIdentifier: link.eventID) {
            return event
        }
        guard let externalID = link.externalID,
              let calendar = mirrorCalendar else { return nil }
        let windowStart = link.start.addingTimeInterval(-86_400)
        let windowEnd = link.end.addingTimeInterval(86_400)
        let predicate = store.predicateForEvents(
            withStart: windowStart, end: windowEnd, calendars: [calendar]
        )
        return store.events(matching: predicate)
            .first { $0.calendarItemExternalIdentifier == externalID }
    }

    private func snapshot(of item: WriteBackDesired, event: EKEvent) -> WriteBackLink {
        WriteBackLink(
            key: item.key,
            eventID: event.eventIdentifier ?? "",
            externalID: event.calendarItemExternalIdentifier,
            title: item.title, start: item.start, end: item.end,
            isAllDay: item.isAllDay, suppressed: false
        )
    }

    // MARK: Link table (app layer)

    private func loadLinks() -> [String: WriteBackLink] {
        guard let data = UserDefaults.standard.data(
            forKey: AppSettings.writeBackLinksKey
        ), let links = try? JSONDecoder().decode([String: WriteBackLink].self, from: data)
        else { return [:] }
        return links
    }

    private func saveLinks(_ links: [String: WriteBackLink]) {
        if let data = try? JSONEncoder().encode(links) {
            UserDefaults.standard.set(data, forKey: AppSettings.writeBackLinksKey)
        }
    }

    private static func fingerprint(_ desired: [WriteBackDesired]) -> String {
        desired.map {
            "\($0.key)|\($0.title)|\($0.start.timeIntervalSinceReferenceDate)|\($0.end.timeIntervalSinceReferenceDate)|\($0.isAllDay)"
        }.joined(separator: ";")
    }
}

// MARK: - Conflict sheet

/// One sheet, three icon choices in fixed positions — the same
/// trio discipline as notifications and Focus. Nothing changes
/// until the user picks.
struct WriteBackConflictSheet: View {
    let conflict: WriteBackConflict
    let onChoice: (WriteBackChoice) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: Spacing.l) {
            Text(conflict.reason == .deleted ? "DELETED IN APPLE" : "CHANGED IN BOTH")
                .font(TypeScale.micro).tracking(1.4)
                .foregroundStyle(Color.overdue)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .overlay {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.overdue, lineWidth: 1.5)
                }
                .rotationEffect(.degrees(-2))
                .accessibilityLabel(
                    conflict.reason == .deleted
                        ? "Deleted in Apple Calendar" : "Changed in both places"
                )

            HStack(alignment: .top, spacing: Spacing.m) {
                side(
                    heading: "CALENDER",
                    title: conflict.desired.title,
                    when: whenText(
                        start: conflict.desired.start,
                        end: conflict.desired.end,
                        isAllDay: conflict.desired.isAllDay
                    )
                )
                Text("vs")
                    .font(TypeScale.title)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.top, Spacing.xl)
                side(
                    heading: "APPLE CALENDAR",
                    title: conflict.appleTitle ?? "Deleted",
                    when: conflict.appleStart.map {
                        whenText(
                            start: $0, end: conflict.appleEnd ?? $0,
                            isAllDay: conflict.appleIsAllDay
                        )
                    } ?? "Gone from the Calender calendar"
                )
            }

            HStack(spacing: Spacing.xl) {
                choice(
                    .keepCalender, symbol: "calendar.badge.checkmark",
                    label: "CALENDER", identifier: "writeback-keep-calender"
                )
                choice(
                    .keepApple, symbol: "mappin.and.ellipse",
                    label: "APPLE", identifier: "writeback-keep-apple"
                )
                choice(
                    .keepBoth, symbol: "square.on.square",
                    label: "BOTH", identifier: "writeback-keep-both"
                )
            }
            Text("PICK ONE · NOTHING CHANGES UNTIL YOU DO")
                .font(TypeScale.micro).tracking(1.2)
                .foregroundStyle(Color.secondaryText)
        }
        .padding(Spacing.screenInset)
        .background(Color.page)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func side(heading: String, title: String, when: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading)
                .font(TypeScale.micro).tracking(1.2)
                .foregroundStyle(Color.secondaryText)
            Text(title).font(TypeScale.headline).foregroundStyle(Color.ink)
            Text(when).font(TypeScale.caption).foregroundStyle(Color.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.m)
        .background(Color.card, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card)
                .strokeBorder(Color.hairline, lineWidth: 1)
        }
    }

    private func choice(
        _ choice: WriteBackChoice, symbol: String,
        label: String, identifier: String
    ) -> some View {
        VStack(spacing: 6) {
            Button {
                onChoice(choice)
                dismiss()
            } label: {
                Image(systemName: symbol)
                    .font(.system(size: 23, weight: .light))
                    .foregroundStyle(Color.ink)
                    .frame(width: 56, height: 56)
                    .background(Color.card, in: Circle())
                    .overlay { Circle().strokeBorder(Color.hairlineStrong, lineWidth: 1) }
            }
            .accessibilityLabel("Keep \(label.lowercased())")
            .accessibilityIdentifier(identifier)
            Text(label)
                .font(TypeScale.micro).tracking(1.2)
                .foregroundStyle(Color.secondaryText)
        }
    }

    private func whenText(start: Date, end: Date, isAllDay: Bool) -> String {
        let day = start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if isAllDay { return "\(day) · all day" }
        let from = start.formatted(date: .omitted, time: .shortened)
        let to = end.formatted(date: .omitted, time: .shortened)
        return "\(day) · \(from)–\(to)"
    }
}
