import SwiftUI
import Domain

// MARK: - Central settings store
//
// Every preference key lives here, so Settings, the rooms and AppModel
// all read the same names. Views bind with @AppStorage(AppSettings.…Key);
// non-view code reads the static accessors. Swipe-action keys keep their
// original names (see SwipeSettings) so existing choices survive.
//
// Every component in Settings is built, so every preference has a
// real key here and changes real behavior. Notifications
// (Notifications.swift), the
// Focus Live Activity (FocusLiveActivity.swift), the end-of-focus
// sound and read-only Apple Calendar access (AppleCalendar.swift)
// are built, so their keys live below like any other's. Apple
// Calendar write-back (CalendarWriteBack.swift) is built too; its
// keys are below, except that Reset All Settings deliberately does
// not touch them — resetting preferences must not silently orphan
// or delete the mirror calendar. Turning write-back off in
// Settings → Apple Calendar is the clean exit.

enum AppSettings {
    // General
    static let designKey = "settings.design"
    static let appearanceKey = "settings.appearance"
    static let startRoomKey = "settings.startRoom"
    static let lastRoomKey = "settings.lastRoom"
    static let firstWeekdayKey = "settings.firstWeekday"
    static let cardDensityKey = "settings.cardDensity"
    // Today and tasks
    static let completedExpandedKey = "settings.completedExpanded"
    static let comingUpDaysKey = "settings.comingUpDays"
    static let autoArchiveDaysKey = "settings.autoArchiveDays"
    static let defaultDurationMinutesKey = "settings.defaultDurationMinutes"
    static let defaultAreaIDKey = "settings.defaultAreaID"
    // Calendar and scheduling
    static let calendarModeKey = "settings.calendarMode"
    static let lastCalendarModeKey = "settings.lastCalendarMode"
    static let timelineHoursKey = "settings.timelineHours"
    static let suggestionsShownKey = "settings.suggestionsShown"
    static let bufferMinutesKey = "settings.bufferMinutes"
    static let conflictWarningsKey = "settings.conflictWarnings"
    // Focus
    static let focusDefaultMinutesKey = "settings.focusDefaultMinutes"
    static let focusExtendMinutesKey = "settings.focusExtendMinutes"
    static let focusCompleteOnFinishKey = "settings.focusCompleteOnFinish"
    /// Focus on the Lock Screen / Dynamic Island. Default on (the
    /// planned default); iOS can still disable Live Activities for
    /// Calender in its own Settings, which the app respects quietly.
    static let focusLiveActivityKey = "settings.focusLiveActivity"
    /// End-of-focus sound. Default none, as before it existed: the
    /// timer ends silently unless the user asks for the sound.
    static let focusEndSoundKey = "settings.focusEndSound"
    // Notifications. The master switch defaults off: nothing is asked
    // of iOS until the user turns it on in Settings (priming sheet
    // first, then the system prompt). Sub-defaults are the planned
    // ones from docs/settings-design.md: digests off, deadline 1 hour
    // before, routines on, badge off.
    static let notificationsEnabledKey = "settings.notifications.enabled"
    static let morningPlanningKey = "settings.notifications.morningPlanning"
    /// Minutes from local midnight.
    static let morningPlanningMinutesKey = "settings.notifications.morningMinutes"
    static let eveningReviewKey = "settings.notifications.eveningReview"
    /// Minutes from local midnight.
    static let eveningReviewMinutesKey = "settings.notifications.eveningMinutes"
    /// Minutes before the deadline; -1 = off, 0 = at the deadline.
    static let deadlineLeadMinutesKey = "settings.notifications.deadlineLeadMinutes"
    static let routineRemindersKey = "settings.notifications.routineReminders"
    static let badgeModeKey = "settings.notifications.badgeMode"
    static let notificationSoundKey = "settings.notifications.sound"
    /// Outside Working Hours, routine reminders wait for the working
    /// day to start (or are dropped after it ends). Digests and
    /// deadlines are exempt: their times were chosen explicitly.
    static let quietHoursKey = "settings.notifications.quietHours"
    /// Privacy: notification text never carries a task or routine title.
    static let hideNotificationTitlesKey = "settings.notifications.hideTitles"
    // Apple Calendar (read-only). Which calendars show, by EventKit
    // calendar identifier, comma-joined. Empty (the planned
    // default) shows none until the user picks some; permission
    // itself is iOS's, asked only from Settings.
    static let appleCalendarShownIDsKey = "settings.appleCalendar.shownIDs"
    // Apple Calendar write-back: a one-way mirror into a dedicated
    // "Calender" calendar. Off by default; permission is asked only
    // in Settings when it is turned on. The link table (record ->
    // EventKit event identifier + last-synced snapshot) is app-layer
    // storage, not core data: identifiers mean nothing on another
    // device, so they stay out of exports and backups.
    static let writeBackEnabledKey = "settings.appleCalendar.writeBackEnabled"
    static let writeBackScopeKey = "settings.appleCalendar.writeBackScope"
    static let writeBackCompleteRemovesKey = "settings.appleCalendar.writeBackCompleteRemoves"
    static let writeBackAskOnConflictKey = "settings.appleCalendar.writeBackAskOnConflict"
    static let writeBackCalendarIDKey = "settings.appleCalendar.writeBackCalendarID"
    static let writeBackLinksKey = "settings.appleCalendar.writeBackLinks"
    static let writeBackLastSyncedKey = "settings.appleCalendar.writeBackLastSynced"
    // Areas and projects
    static let projectProgressMethodKey = "settings.projectProgressMethod"
    // Data and backup
    /// 0 means never delete from Trash.
    static let trashKeepDaysKey = "settings.trashKeepDays"
    // Interaction
    static let hapticsKey = "settings.haptics"
    static let reduceAnimationKey = "settings.reduceAnimation"
    /// The one-time Today swipe peek. A hint, not a setting: reset
    /// separately from Reset All Settings.
    static let seenSwipeHintKey = "seenTodaySwipeHint"

    static let allKeys: [String] = [
        designKey, appearanceKey, startRoomKey, lastRoomKey, firstWeekdayKey, cardDensityKey,
        completedExpandedKey, comingUpDaysKey, autoArchiveDaysKey,
        defaultDurationMinutesKey, defaultAreaIDKey,
        calendarModeKey, lastCalendarModeKey, timelineHoursKey,
        suggestionsShownKey, bufferMinutesKey, conflictWarningsKey,
        focusDefaultMinutesKey, focusExtendMinutesKey, focusCompleteOnFinishKey,
        focusLiveActivityKey, focusEndSoundKey,
        appleCalendarShownIDsKey,
        notificationsEnabledKey, morningPlanningKey, morningPlanningMinutesKey,
        eveningReviewKey, eveningReviewMinutesKey, deadlineLeadMinutesKey,
        routineRemindersKey, badgeModeKey, notificationSoundKey,
        quietHoursKey, hideNotificationTitlesKey,
        projectProgressMethodKey, trashKeepDaysKey, hapticsKey, reduceAnimationKey
    ] + SwipeSettings.allKeys + SwipeSettings.legacyKeys

    /// Back to every default, swipe actions included. Data, backups and
    /// hints are untouched.
    static func resetAll() {
        for key in allKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static func resetHints() {
        UserDefaults.standard.removeObject(forKey: seenSwipeHintKey)
    }

    // MARK: Static reads for non-view code

    private static func string(_ key: String, default fallback: String) -> String {
        UserDefaults.standard.string(forKey: key) ?? fallback
    }

    private static func int(_ key: String, default fallback: Int) -> Int {
        UserDefaults.standard.object(forKey: key) == nil
            ? fallback
            : UserDefaults.standard.integer(forKey: key)
    }

    private static func bool(_ key: String, default fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil
            ? fallback
            : UserDefaults.standard.bool(forKey: key)
    }

    static var design: DesignSetting {
        DesignSetting(rawValue: string(designKey, default: DesignSetting.paper.rawValue)) ?? .paper
    }

    static var appearance: AppearanceSetting {
        AppearanceSetting(rawValue: string(appearanceKey, default: AppearanceSetting.system.rawValue)) ?? .system
    }

    static var startRoom: StartRoomSetting {
        StartRoomSetting(rawValue: string(startRoomKey, default: StartRoomSetting.today.rawValue)) ?? .today
    }

    static var lastRoomRaw: String {
        string(lastRoomKey, default: Room.today.rawValue)
    }

    static var firstWeekday: FirstWeekdaySetting {
        FirstWeekdaySetting(rawValue: string(firstWeekdayKey, default: FirstWeekdaySetting.monday.rawValue)) ?? .monday
    }

    /// The weekday weeks actually start on, resolving "System".
    static var resolvedFirstWeekday: Weekday {
        switch firstWeekday {
        case .monday: .monday
        case .sunday: .sunday
        case .system: Weekday(rawValue: Calendar.current.firstWeekday) ?? .monday
        }
    }

    static var cardDensity: CardDensitySetting {
        CardDensitySetting(rawValue: string(cardDensityKey, default: CardDensitySetting.comfortable.rawValue)) ?? .comfortable
    }

    static var completedExpanded: Bool { bool(completedExpandedKey, default: false) }
    static var comingUpDays: Int { int(comingUpDaysKey, default: 7) }
    /// 0 = never.
    static var autoArchiveDays: Int { int(autoArchiveDaysKey, default: 0) }
    /// 0 = no default estimate.
    static var defaultDurationMinutes: Int { int(defaultDurationMinutesKey, default: 0) }

    static var defaultAreaID: UUID? {
        UserDefaults.standard.string(forKey: defaultAreaIDKey).flatMap(UUID.init(uuidString:))
    }

    static var calendarMode: CalendarModeSetting {
        CalendarModeSetting(rawValue: string(calendarModeKey, default: CalendarModeSetting.month.rawValue)) ?? .month
    }

    static var lastCalendarModeRaw: String {
        string(lastCalendarModeKey, default: CalendarRoom.Mode.month.rawValue)
    }

    static var timelineHours: TimelineHoursSetting {
        TimelineHoursSetting(rawValue: string(timelineHoursKey, default: TimelineHoursSetting.working.rawValue)) ?? .working
    }

    static var suggestionsShown: Int { int(suggestionsShownKey, default: 3) }
    static var bufferMinutes: Int { int(bufferMinutesKey, default: 0) }
    static var conflictWarnings: Bool { bool(conflictWarningsKey, default: true) }

    /// 0 = the task's estimate, else 25 minutes.
    static var focusDefaultMinutes: Int { int(focusDefaultMinutesKey, default: 0) }
    static var focusExtendMinutes: Int { int(focusExtendMinutesKey, default: 5) }
    static var focusCompleteOnFinish: Bool { bool(focusCompleteOnFinishKey, default: false) }
    static var focusLiveActivity: Bool { bool(focusLiveActivityKey, default: true) }

    static var focusEndSound: FocusEndSoundSetting {
        FocusEndSoundSetting(
            rawValue: string(focusEndSoundKey, default: FocusEndSoundSetting.none.rawValue)
        ) ?? .none
    }

    /// EventKit calendar identifiers the user chose to show.
    static var appleCalendarShownIDs: Set<String> {
        Set(string(appleCalendarShownIDsKey, default: "")
            .split(separator: ",").map(String.init))
    }

    static func setAppleCalendarShown(_ shown: Bool, calendarID: String) {
        var ids = appleCalendarShownIDs
        if shown { ids.insert(calendarID) } else { ids.remove(calendarID) }
        UserDefaults.standard.set(
            ids.sorted().joined(separator: ","), forKey: appleCalendarShownIDsKey
        )
    }

    // MARK: Apple Calendar write-back

    static var writeBackEnabled: Bool { bool(writeBackEnabledKey, default: false) }

    static func setWriteBackEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: writeBackEnabledKey)
    }

    static var writeBackScope: WriteBackScope {
        WriteBackScope(
            rawValue: string(writeBackScopeKey, default: WriteBackScope.timed.rawValue)
        ) ?? .timed
    }

    /// Completing a task removes its mirrored event. Default on.
    static var writeBackCompleteRemoves: Bool {
        bool(writeBackCompleteRemovesKey, default: true)
    }

    /// Ask before overwriting an Apple-side edit. Default on; off
    /// means Calender wins without asking, as the setting says.
    static var writeBackAskOnConflict: Bool {
        bool(writeBackAskOnConflictKey, default: true)
    }

    /// The dedicated mirror calendar's EventKit identifier.
    static var writeBackCalendarID: String? {
        UserDefaults.standard.string(forKey: writeBackCalendarIDKey)
    }

    static func setWriteBackCalendarID(_ id: String?) {
        if let id {
            UserDefaults.standard.set(id, forKey: writeBackCalendarIDKey)
        } else {
            UserDefaults.standard.removeObject(forKey: writeBackCalendarIDKey)
        }
    }

    /// Minutes a new focus session runs: the fixed setting, or the task's
    /// estimate (at least 5), or 25.
    static func focusMinutes(estimate: TimeInterval?) -> Int {
        if focusDefaultMinutes > 0 { return focusDefaultMinutes }
        return estimate.map { max(5, Int($0 / 60)) } ?? 25
    }

    static var projectProgressMethod: ProjectProgressMethod {
        let method = ProjectProgressMethod(
            rawValue: string(projectProgressMethodKey, default: ProjectProgressMethod.taskCount.rawValue)
        ) ?? .taskCount
        // Milestones are no longer shown in the UI; a stored
        // milestone-based choice counts progress by tasks instead.
        return method == .milestoneBased ? .taskCount : method
    }

    /// Days deleted items stay in Trash. Nil = never delete.
    static var trashKeepDays: Int? {
        let days = int(trashKeepDaysKey, default: 30)
        return days == 0 ? nil : days
    }

    static var haptics: Bool { bool(hapticsKey, default: true) }
    static var reduceAnimation: Bool { bool(reduceAnimationKey, default: false) }

    // MARK: Notifications (one snapshot for the scheduler)

    static var notificationsEnabled: Bool { bool(notificationsEnabledKey, default: false) }

    /// Every notification preference at once, so one recompute pass
    /// reads a consistent set even if Settings changes mid-pass.
    static var notificationPreferences: NotificationPreferences {
        NotificationPreferences(
            enabled: notificationsEnabled,
            morningPlanning: bool(morningPlanningKey, default: false),
            morningMinutes: int(morningPlanningMinutesKey, default: 8 * 60),
            eveningReview: bool(eveningReviewKey, default: false),
            eveningMinutes: int(eveningReviewMinutesKey, default: 20 * 60),
            deadlineLeadMinutes: int(deadlineLeadMinutesKey, default: 60),
            routineReminders: bool(routineRemindersKey, default: true),
            badgeMode: BadgeModeSetting(
                rawValue: string(badgeModeKey, default: BadgeModeSetting.off.rawValue)
            ) ?? .off,
            sound: NotificationSoundSetting(
                rawValue: string(notificationSoundKey, default: NotificationSoundSetting.default.rawValue)
            ) ?? .default,
            quietHours: bool(quietHoursKey, default: false),
            hideTitles: bool(hideNotificationTitlesKey, default: false)
        )
    }
}

/// The notification preferences, as values. Built by
/// `AppSettings.notificationPreferences`; `Notifications.swift` is the
/// only consumer besides Settings itself.
struct NotificationPreferences: Equatable, Sendable {
    var enabled: Bool
    var morningPlanning: Bool
    var morningMinutes: Int
    var eveningReview: Bool
    var eveningMinutes: Int
    /// -1 = off, 0 = at the deadline, otherwise minutes before.
    var deadlineLeadMinutes: Int
    var routineReminders: Bool
    var badgeMode: BadgeModeSetting
    var sound: NotificationSoundSetting
    var quietHours: Bool
    var hideTitles: Bool
}

enum FocusEndSoundSetting: String, CaseIterable, Identifiable, Sendable {
    case none, system
    var id: Self { self }
    var title: String {
        switch self {
        case .none: "None"
        case .system: "System sound"
        }
    }
}

enum BadgeModeSetting: String, CaseIterable, Identifiable, Sendable {
    case off, today, overdue
    var id: Self { self }
    var title: String {
        switch self {
        case .off: "Off"
        case .today: "Today count"
        case .overdue: "Overdue count"
        }
    }
}

enum NotificationSoundSetting: String, CaseIterable, Identifiable, Sendable {
    case `default`, none
    var id: Self { self }
    var title: String {
        switch self {
        case .default: "Default"
        case .none: "None"
        }
    }
}

// MARK: - Setting values

/// How the whole app looks; Appearance then chooses its light or dark side.
enum DesignSetting: String, CaseIterable, Identifiable {
    case paper, glow
    var id: Self { self }
    var title: String {
        switch self {
        case .paper: "Paper"
        case .glow: "Glow"
        }
    }

    /// Tells the design tokens, before anything is drawn with them.
    @discardableResult
    static func use(_ raw: String) -> DesignSetting {
        let design = DesignSetting(rawValue: raw) ?? .paper
        Look.isGlow = design == .glow
        return design
    }
}

enum AppearanceSetting: String, CaseIterable, Identifiable {
    case system, amoled, warmPaper
    var id: Self { self }
    var title: String {
        switch self {
        case .system: Look.isGlow ? "Same as iPhone" : "System"
        case .amoled: Look.isGlow ? "Dark" : "AMOLED Black"
        case .warmPaper: Look.isGlow ? "Light" : "Warm Paper"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .amoled: .dark
        case .warmPaper: .light
        }
    }
}

enum StartRoomSetting: String, CaseIterable, Identifiable {
    case today, areas, calendar, lastUsed
    var id: Self { self }
    var title: String {
        switch self {
        case .today: "Today"
        case .areas: "Areas"
        case .calendar: "Calendar"
        case .lastUsed: "Last used"
        }
    }
    var room: Room {
        switch self {
        case .today: .today
        case .areas: .areas
        case .calendar: .calendar
        case .lastUsed: Room(rawValue: AppSettings.lastRoomRaw) ?? .today
        }
    }
}

enum FirstWeekdaySetting: String, CaseIterable, Identifiable {
    case monday, sunday, system
    var id: Self { self }
    var title: String {
        switch self {
        case .monday: "Monday"
        case .sunday: "Sunday"
        case .system: "System"
        }
    }
}

enum CardDensitySetting: String, CaseIterable, Identifiable {
    case comfortable, compact
    var id: Self { self }
    var title: String {
        switch self {
        case .comfortable: "Comfortable"
        case .compact: "Compact"
        }
    }
    /// Vertical padding inside a task/occurrence card.
    var cardVerticalPadding: CGFloat { self == .compact ? 5 : 10 }
    var cardHorizontalPadding: CGFloat { self == .compact ? 6 : 8 }
}

enum CalendarModeSetting: String, CaseIterable, Identifiable {
    case month, week, lastUsed
    var id: Self { self }
    var title: String {
        switch self {
        case .month: "Month"
        case .week: "Week"
        case .lastUsed: "Last used"
        }
    }
    var mode: CalendarRoom.Mode {
        switch self {
        case .month: .month
        case .week: .week
        case .lastUsed: CalendarRoom.Mode(rawValue: AppSettings.lastCalendarModeRaw) ?? .month
        }
    }
}

enum TimelineHoursSetting: String, CaseIterable, Identifiable {
    case working, allDay
    var id: Self { self }
    var title: String {
        switch self {
        case .working: "Working hours"
        case .allDay: "All day"
        }
    }
}

extension ProjectProgressMethod {
    var settingsTitle: String {
        switch self {
        case .taskCount: "By tasks"
        case .milestoneBased: "By tasks"
        case .manual: "Manual"
        case .priorityWeighted: "By priority"
        case .durationWeighted: "By duration"
        }
    }
}

// MARK: - Reading settings in a view

/// The stored preferences, as a dynamic property so a screen re-renders
/// the moment Settings changes one. Settings itself binds the individual
/// @AppStorage values; this is for reading.
struct AppPreferences: DynamicProperty {
    @AppStorage(AppSettings.appearanceKey) var appearanceRaw = AppearanceSetting.system.rawValue
    @AppStorage(AppSettings.firstWeekdayKey) var firstWeekdayRaw = FirstWeekdaySetting.monday.rawValue
    @AppStorage(AppSettings.cardDensityKey) var cardDensityRaw = CardDensitySetting.comfortable.rawValue
    @AppStorage(AppSettings.comingUpDaysKey) var comingUpDays = 7
    @AppStorage(AppSettings.timelineHoursKey) var timelineHoursRaw = TimelineHoursSetting.working.rawValue
    @AppStorage(AppSettings.suggestionsShownKey) var suggestionsShown = 3
    @AppStorage(AppSettings.focusExtendMinutesKey) var focusExtendMinutes = 5
    @AppStorage(AppSettings.hapticsKey) var haptics = true
    @AppStorage(AppSettings.reduceAnimationKey) var reduceAnimation = false

    var appearance: AppearanceSetting { AppearanceSetting(rawValue: appearanceRaw) ?? .system }
    var firstWeekday: FirstWeekdaySetting { FirstWeekdaySetting(rawValue: firstWeekdayRaw) ?? .monday }
    var resolvedFirstWeekday: Weekday {
        switch firstWeekday {
        case .monday: .monday
        case .sunday: .sunday
        case .system: Weekday(rawValue: Calendar.current.firstWeekday) ?? .monday
        }
    }
    var cardDensity: CardDensitySetting { CardDensitySetting(rawValue: cardDensityRaw) ?? .comfortable }
    var timelineHours: TimelineHoursSetting { TimelineHoursSetting(rawValue: timelineHoursRaw) ?? .working }
}
