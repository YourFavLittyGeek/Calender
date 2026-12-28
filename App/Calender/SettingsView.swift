import SwiftUI
import Domain

// MARK: - Settings look
//
// Paper-card sections: warm paper page behind inset grouped cards
// (white in the light, near-black on AMOLED), hairline separators.
// Rows lead with a light-outline SF icon in a tinted rounded square,
// matching the day-tile language elsewhere in the app.

/// Light-outline icon in a tinted rounded square.
struct SettingsIconBadge: View {
    let systemImage: String
    var tint: Color = Color.secondaryText

    var body: some View {
        if Look.isGlow {
            Image(systemName: systemImage)
                .font(TypeScale.icon(18))
                .foregroundStyle(tint)
                .frame(width: 26, height: 30)
                .accessibilityHidden(true)
        } else {
            badge
        }
    }

    private var badge: some View {
        Image(systemName: systemImage)
            .font(TypeScale.icon(.badge))
            .foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(tint.opacity(0.22), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }
}

/// A settings row's label: icon badge plus the row's title, unchanged.
struct SettingsRowLabel: View {
    let title: String
    let systemImage: String
    var tint: Color = Color.secondaryText

    var body: some View {
        HStack(spacing: Spacing.m) {
            SettingsIconBadge(systemImage: systemImage, tint: Look.isGlow ? Color.secondaryText : tint)
            Text(title)
                .font(TypeScale.body)
                .foregroundStyle(Color.ink)
        }
    }
}

extension View {
    /// Inset grouped cards on the warm paper page (true black in the
    /// dark), card-colored rows, hairline separators.
    func settingsPaperList() -> some View {
        self
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(PageBackground())
            .listRowBackground(Color.card)
            .listRowSeparatorTint(Color.hairline)
            .listRowInsets(EdgeInsets(top: 6, leading: Spacing.l, bottom: 6, trailing: Spacing.l))
    }
}

/// Settings: every component from docs/settings-design.md, in its order.
/// Working components change real behavior immediately (or on next
/// launch, where the footer says so). Every component is built,
/// including Apple Calendar write-back; nothing is presented as
/// "Not built yet" any more.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    // General
    @AppStorage(AppSettings.designKey) private var design = DesignSetting.paper.rawValue
    @AppStorage(AppSettings.appearanceKey)
    private var appearance = AppearanceSetting.system.rawValue
    @AppStorage(AppSettings.startRoomKey)
    private var startRoom = StartRoomSetting.today.rawValue
    @AppStorage(AppSettings.firstWeekdayKey)
    private var firstWeekday = FirstWeekdaySetting.monday.rawValue
    @AppStorage(AppSettings.cardDensityKey)
    private var cardDensity = CardDensitySetting.comfortable.rawValue
    // Today & Capture
    @AppStorage(AppSettings.completedExpandedKey) private var completedExpanded = false
    @AppStorage(AppSettings.comingUpDaysKey) private var comingUpDays = 7
    @AppStorage(AppSettings.autoArchiveDaysKey) private var autoArchiveDays = 0
    @AppStorage(AppSettings.defaultDurationMinutesKey) private var defaultDuration = 0
    @AppStorage(AppSettings.defaultAreaIDKey) private var defaultAreaID = ""
    // Calendar & Scheduling
    @AppStorage(AppSettings.calendarModeKey)
    private var calendarMode = CalendarModeSetting.month.rawValue
    @AppStorage(AppSettings.timelineHoursKey)
    private var timelineHours = TimelineHoursSetting.working.rawValue
    @AppStorage(AppSettings.suggestionsShownKey) private var suggestionsShown = 3
    @AppStorage(AppSettings.bufferMinutesKey) private var bufferMinutes = 0
    @AppStorage(AppSettings.conflictWarningsKey) private var conflictWarnings = true
    // Notifications
    @AppStorage(AppSettings.notificationsEnabledKey)
    private var notificationsEnabled = false
    @AppStorage(AppSettings.morningPlanningKey) private var morningPlanning = false
    @AppStorage(AppSettings.morningPlanningMinutesKey)
    private var morningMinutes = 8 * 60
    @AppStorage(AppSettings.eveningReviewKey) private var eveningReview = false
    @AppStorage(AppSettings.eveningReviewMinutesKey)
    private var eveningMinutes = 20 * 60
    @AppStorage(AppSettings.deadlineLeadMinutesKey) private var deadlineLead = 60
    @AppStorage(AppSettings.routineRemindersKey) private var routineReminders = true
    @AppStorage(AppSettings.badgeModeKey)
    private var badgeMode = BadgeModeSetting.off.rawValue
    @AppStorage(AppSettings.notificationSoundKey)
    private var notificationSound = NotificationSoundSetting.default.rawValue
    @AppStorage(AppSettings.quietHoursKey) private var quietHours = false
    @AppStorage(AppSettings.hideNotificationTitlesKey)
    private var hideNotificationTitles = false
    // Focus
    @AppStorage(AppSettings.focusDefaultMinutesKey) private var focusDefault = 0
    @AppStorage(AppSettings.focusExtendMinutesKey) private var focusExtend = 5
    @AppStorage(AppSettings.focusCompleteOnFinishKey)
    private var focusCompleteOnFinish = false
    @AppStorage(AppSettings.focusLiveActivityKey)
    private var focusLiveActivity = true
    @AppStorage(AppSettings.focusEndSoundKey)
    private var focusEndSound = FocusEndSoundSetting.none.rawValue
    // Areas & Projects
    @AppStorage(AppSettings.projectProgressMethodKey)
    private var projectProgress = ProjectProgressMethod.taskCount.rawValue
    // Data & Backup
    @AppStorage(AppSettings.trashKeepDaysKey) private var trashKeepDays = 30
    // General (continued)
    @AppStorage(AppSettings.hapticsKey) private var haptics = true
    @AppStorage(AppSettings.reduceAnimationKey) private var reduceAnimation = false

    @State private var export: ExportFile?
    @State private var isExporting = false
    @State private var confirmsResetSettings = false
    @State private var confirmsResetHints = false
    @State private var showsNotificationPriming = false
    @State private var hintResetDone = false

    var body: some View {
        NavigationStack {
            let _ = DesignSetting.use(design)
            PageList(top: AnyView(glowDesigns)) {
                if !Look.isGlow { designs }
                general
                todayAndCapture
                calendarAndScheduling
                notifications
                focus
                areasAndProjects
                dataAndBackup
                appleCalendar
                shortcuts
                aboutAndAdvanced
            }
            // Drawn anew in the other design; the sheet itself stays open.
            .id(design)
            .tint(Color.controlTint)
            .settingsPaperList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(item: $export, onDismiss: { model.removeExportFile() }) { export in
            ShareSheet(url: export.url)
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
        // Problems and Undo from the manage and backup screens show here,
        // inside the sheet, not behind it.
        .feedbackHost()
        .sheet(isPresented: $showsNotificationPriming) {
            NotificationPrimingSheet {
                notificationsEnabled = true
                model.refreshNotifications()
            }
        }
        .liveTheme()
        .task { await NotificationManager.shared.refreshAuthorization() }
        .onAppear {
            // Milestones left the UI; a stored milestone-based
            // progress choice now counts by tasks.
            if projectProgress == ProjectProgressMethod.milestoneBased.rawValue {
                projectProgress = ProjectProgressMethod.taskCount.rawValue
            }
        }
    }

    // MARK: Design

    private static let designNote = "Glow has a blue light in dark and a red light in light. Your data stays the same."

    private var glowDesigns: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Design")
            DesignPicker(design: $design)
            Text(Self.designNote)
                .font(TypeScale.caption)
                .foregroundStyle(Color.secondaryText)
                .padding(.horizontal, 6)
        }
    }

    private var designs: some View {
        Section {
            DesignPicker(design: $design)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
        } header: {
            SettingsHeader(title: "Design")
        } footer: {
            Text(Self.designNote)
        }
    }

    // MARK: 1 General

    private var general: some View {
        Section {
            RowPicker(selection: $appearance) {
                ForEach(AppearanceSetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            } label: {
                SettingsRowLabel(title: "Appearance", systemImage: "circle.lefthalf.filled", tint: .indigo)
            }
            RowPicker(selection: $startRoom) {
                ForEach(StartRoomSetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            } label: {
                SettingsRowLabel(title: "Start room", systemImage: Glyph.rooms, tint: .blue)
            }
            RowPicker(selection: $cardDensity) {
                ForEach(CardDensitySetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            } label: {
                SettingsRowLabel(title: "Card density", systemImage: "rectangle.compress.vertical", tint: .teal)
            }
            Toggle(isOn: $haptics) { SettingsRowLabel(title: "Haptics", systemImage: "waveform", tint: .pink) }
            Toggle(isOn: $reduceAnimation) { SettingsRowLabel(title: "Reduce animation", systemImage: "tortoise", tint: .green) }
        } header: {
            SettingsHeader(title: "General")
        } footer: {
            Text("Appearance and card density apply at once. The start room applies on next launch. Reduce animation calms the app's own springs and page flips, on top of iOS Reduce Motion. Time and date formats, language, Dynamic Type, VoiceOver, Reduce Motion and Increase Contrast follow iOS, so they are not settings here.")
        }
    }

    // MARK: 2 Today & Capture

    private var todayAndCapture: some View {
        Section {
            RowLink { SwipeSettingsView() } label: {
                SettingsRowLabel(title: "Swipe Actions", systemImage: "hand.draw", tint: .orange)
            }
            RowPicker(selection: $completedExpanded) {
                Text("Collapsed").tag(false)
                Text("Expanded").tag(true)
            } label: {
                SettingsRowLabel(title: "Completed section", systemImage: "checkmark.circle", tint: .green)
            }
            RowPicker(selection: $comingUpDays) {
                Text("3 days").tag(3)
                Text("7 days").tag(7)
                Text("14 days").tag(14)
            } label: {
                SettingsRowLabel(title: "Coming up window", systemImage: "calendar.badge.clock", tint: .blue)
            }
            RowPicker(selection: $autoArchiveDays) {
                Text("Never").tag(0)
                Text("After 1 day").tag(1)
                Text("After 7 days").tag(7)
                Text("After 30 days").tag(30)
            } label: {
                SettingsRowLabel(title: "Auto-archive completed", systemImage: "archivebox", tint: .brown)
            }
            RowPicker(selection: $defaultAreaID) {
                Text("None").tag("")
                ForEach(model.categories) { category in
                    Text(category.name).tag(category.id.uuidString)
                }
            } label: {
                SettingsRowLabel(title: "Default area for new tasks", systemImage: Glyph.area, tint: .purple)
            }
            RowPicker(selection: $defaultDuration) {
                Text("None").tag(0)
                Text("15 min").tag(15)
                Text("30 min").tag(30)
                Text("45 min").tag(45)
                Text("60 min").tag(60)
            } label: {
                SettingsRowLabel(title: "Default task duration", systemImage: "clock", tint: .teal)
            }
            Toggle(isOn: $conflictWarnings) { SettingsRowLabel(title: "Conflict warnings in quick capture", systemImage: "exclamationmark.triangle", tint: .orange) }
        } header: {
            SettingsHeader(title: "Today & Capture")
        } footer: {
            Text("The completed section setting applies next time Today opens. Auto-archive runs when the app opens and when you return to it. The default duration and area appear as pills in quick capture; typing a duration or an @Area overrides them. Conflict warnings cover overlaps and times outside working hours; unknown #Project and @Area names always warn, because they change what gets saved. Deleting always goes to Trash with Undo — there is no confirmation setting.")
        }
    }

    // MARK: 3 Calendar & Scheduling

    private var calendarAndScheduling: some View {
        Section {
            RowLink { WorkingHoursEditor() } label: {
                SettingsRowLabel(title: "Working Hours", systemImage: "briefcase", tint: .brown)
            }
            RowPicker(selection: $firstWeekday) {
                ForEach(FirstWeekdaySetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            } label: {
                SettingsRowLabel(title: "First day of week", systemImage: "calendar", tint: .red)
            }
            RowPicker(selection: $calendarMode) {
                ForEach(CalendarModeSetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            } label: {
                SettingsRowLabel(title: "Default calendar mode", systemImage: "calendar.day.timeline.left", tint: .indigo)
            }
            RowPicker(selection: $timelineHours) {
                ForEach(TimelineHoursSetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            } label: {
                SettingsRowLabel(title: "Timeline hours", systemImage: "clock.badge", tint: .purple)
            }
            RowPicker(selection: $suggestionsShown) {
                Text("1").tag(1)
                Text("3").tag(3)
                Text("5").tag(5)
            } label: {
                SettingsRowLabel(title: "Slot suggestions shown", systemImage: "sparkles", tint: .purple)
            }
            RowPicker(selection: $bufferMinutes) {
                Text("None").tag(0)
                Text("5 min").tag(5)
                Text("10 min").tag(10)
                Text("15 min").tag(15)
            } label: {
                SettingsRowLabel(title: "Buffer between blocks", systemImage: "arrow.left.and.right", tint: .teal)
            }
        } header: {
            SettingsHeader(title: "Calendar & Scheduling")
        } footer: {
            Text("The default mode applies next time the app opens. A buffer hides suggested slots that would sit closer than that to an existing block or event.")
        }
    }

    // MARK: 4 Notifications

    /// Enabling goes through the priming slip, then the iOS prompt —
    /// never straight to the system dialog, and never on launch. If
    /// permission was already granted, the toggle just works; if it
    /// was denied, the slip explains and links to iOS Settings.
    private var notificationsEnabledBinding: Binding<Bool> {
        Binding(
            get: { notificationsEnabled },
            set: { on in
                if on {
                    if NotificationManager.shared.isAuthorized {
                        notificationsEnabled = true
                        model.refreshNotifications()
                    } else {
                        showsNotificationPriming = true
                    }
                } else {
                    notificationsEnabled = false
                    model.refreshNotifications()
                }
            }
        )
    }

    /// Any preference change rebuilds the schedule at once.
    private var notificationSignature: String {
        [
            "\(notificationsEnabled)", "\(morningPlanning)", "\(morningMinutes)",
            "\(eveningReview)", "\(eveningMinutes)", "\(deadlineLead)",
            "\(routineReminders)", badgeMode, notificationSound,
            "\(quietHours)", "\(hideNotificationTitles)"
        ].joined(separator: "|")
    }

    private func minutesBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: minutes.wrappedValue / 60,
                    minute: minutes.wrappedValue % 60, second: 0, of: Date()
                ) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents(
                    [.hour, .minute], from: date
                )
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }

    private var notifications: some View {
        Section {
            Toggle(isOn: notificationsEnabledBinding) {
                SettingsRowLabel(title: "Notifications", systemImage: "bell", tint: .red)
            }
            .accessibilityIdentifier("settings-notifications-enable")
            if NotificationManager.shared.authorizationStatus == .denied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    SettingsRowLabel(
                        title: "Turn on in iOS Settings",
                        systemImage: Glyph.settings, tint: .orange
                    )
                }
                .accessibilityIdentifier("settings-notifications-open-ios-settings")
            }
            Group {
                Toggle(isOn: $morningPlanning) {
                    SettingsRowLabel(title: "Morning planning", systemImage: "sunrise", tint: .orange)
                }
                if morningPlanning {
                    LabeledContent {
                        DatePicker(
                            "Morning planning time",
                            selection: minutesBinding($morningMinutes),
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                    } label: {
                        SettingsRowLabel(title: "Morning time", systemImage: "clock", tint: .orange)
                    }
                }
                Toggle(isOn: $eveningReview) {
                    SettingsRowLabel(title: "Evening review", systemImage: "sunset", tint: .indigo)
                }
                if eveningReview {
                    LabeledContent {
                        DatePicker(
                            "Evening review time",
                            selection: minutesBinding($eveningMinutes),
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                    } label: {
                        SettingsRowLabel(title: "Evening time", systemImage: "clock", tint: .indigo)
                    }
                }
                RowPicker(selection: $deadlineLead) {
                    Text("Off").tag(-1)
                    Text("At deadline").tag(0)
                    Text("15 min before").tag(15)
                    Text("1 hour before").tag(60)
                    Text("3 hours before").tag(180)
                    Text("1 day before").tag(1440)
                } label: {
                    SettingsRowLabel(title: "Deadline reminder", systemImage: "bell.badge", tint: .red)
                }
                Toggle(isOn: $routineReminders) {
                    SettingsRowLabel(title: "Routine reminders", systemImage: "repeat", tint: .green)
                }
                RowPicker(selection: $badgeMode) {
                    ForEach(BadgeModeSetting.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                } label: {
                    SettingsRowLabel(title: "Badge", systemImage: "app.badge", tint: .blue)
                }
                RowPicker(selection: $notificationSound) {
                    ForEach(NotificationSoundSetting.allCases) { sound in
                        Text(sound.title).tag(sound.rawValue)
                    }
                } label: {
                    SettingsRowLabel(title: "Sound", systemImage: "speaker.wave.2", tint: .purple)
                }
                Toggle(isOn: $quietHours) {
                    SettingsRowLabel(title: "Quiet hours", systemImage: "moon.zzz", tint: .indigo)
                }
                Toggle(isOn: $hideNotificationTitles) {
                    SettingsRowLabel(title: "Hide task titles", systemImage: "eye.slash", tint: Color.secondaryText)
                }
            }
            .disabled(!notificationsEnabled)
        } header: {
            SettingsHeader(title: "Notifications")
        } footer: {
            Text("Sent by this iPhone only — no account, no server. Turning Notifications on first shows a preview slip, then iOS asks. Deadline and routine reminders carry Complete, Tomorrow, Focus, Snooze and Skip as iOS text buttons, running the same commands as swipe. All-day deadlines remind at the morning time. Routine reminders include repeating tasks. Quiet hours follow your Working Hours: a routine reminder before work waits until work starts, one after work (or on a non-working day) is dropped; morning, evening and deadline reminders keep their chosen times, and with no Working Hours set quiet hours do nothing. Hide task titles keeps titles out of banners, widgets and the Live Activity. The badge also needs badges allowed in iOS Settings.")
        }
        .onChange(of: notificationSignature) { _, _ in
            model.refreshNotifications()
        }
        .onChange(of: hideNotificationTitles) { _, _ in
            // Also what already shows a title outside the app.
            model.refreshLiveActivity()
            WidgetSnapshotWriter.shared.write(from: model)
        }
    }

    // MARK: 5 Focus

    private var focus: some View {
        Section {
            RowPicker(selection: $focusDefault) {
                Text("Estimate, else 25 min").tag(0)
                Text("15 min").tag(15)
                Text("25 min").tag(25)
                Text("45 min").tag(45)
                Text("60 min").tag(60)
            } label: {
                SettingsRowLabel(title: "Default focus length", systemImage: "timer", tint: .pink)
            }
            RowPicker(selection: $focusExtend) {
                Text("5 min").tag(5)
                Text("10 min").tag(10)
                Text("15 min").tag(15)
            } label: {
                SettingsRowLabel(title: "Extend step", systemImage: "plus.circle", tint: .green)
            }
            Toggle(isOn: $focusCompleteOnFinish) { SettingsRowLabel(title: "Complete task when focus finishes", systemImage: "checkmark.circle", tint: .teal) }
            Toggle(isOn: $focusLiveActivity) { SettingsRowLabel(title: "Live Activity", systemImage: "rectangle.on.rectangle", tint: .indigo) }
            RowPicker(selection: $focusEndSound) {
                ForEach(FocusEndSoundSetting.allCases) { sound in
                    Text(sound.title).tag(sound.rawValue)
                }
            } label: {
                SettingsRowLabel(title: "End-of-focus sound", systemImage: "speaker.wave.2", tint: .orange)
            }
            .accessibilityIdentifier("settings-focus-end-sound")
        } header: {
            SettingsHeader(title: "Focus")
        } footer: {
            Text("Live Activity puts the focus lamp on the Lock Screen, in the Dynamic Island and in StandBy, with icon-only pause/play, extend and finish buttons. iOS can also turn Live Activities off for Calender in its own Settings; then Focus simply stays in the app. A button tapped while Calender is closed takes effect on the Lock Screen at once and is recorded at the tap time when the app next opens. The end-of-focus sound is a quiet chime when the planned time is done, while the app is in front; it respects the silent switch, and finishing early does not play it.")
        }
        .onChange(of: focusLiveActivity) { _, _ in
            model.refreshLiveActivity()
        }
        .onChange(of: focusExtend) { _, _ in
            // The activity's extend button mirrors this step.
            model.refreshLiveActivity()
        }
    }

    // MARK: 6 Areas & Projects

    private var areasAndProjects: some View {
        Section {
            RowLink { ManageAreasScreen() } label: {
                SettingsRowLabel(title: "Manage Areas", systemImage: Glyph.area, tint: .purple)
            }
            RowLink { ManageProjectsScreen() } label: {
                SettingsRowLabel(title: "Manage Projects", systemImage: Glyph.project, tint: .blue)
            }
            RowPicker(selection: $projectProgress) {
                ForEach(
                    [ProjectProgressMethod.taskCount, .manual],
                    id: \.self
                ) { method in
                    Text(method.settingsTitle).tag(method.rawValue)
                }
            } label: {
                SettingsRowLabel(title: "New project progress", systemImage: "chart.bar", tint: .teal)
            }
        } header: {
            SettingsHeader(title: "Areas & Projects")
        } footer: {
            Text("New projects count progress this way; each project can be changed in Manage Projects.")
        }
    }

    // MARK: 7 Data & Backup

    private var dataAndBackup: some View {
        Section {
            LabeledContent {
                Text(model.newestBackup?.text ?? "None yet").font(TypeScale.subhead).foregroundStyle(Color.secondaryText).monospacedDigit()
            } label: {
                SettingsRowLabel(title: "Newest backup", systemImage: "clock.arrow.circlepath", tint: .blue)
            }
            RowLink { BackupRestoreScreen() } label: {
                SettingsRowLabel(title: "Backups and Restore", systemImage: "arrow.counterclockwise.circle", tint: .blue)
            }
            // The file holds everything and is not encrypted, so it is
            // written only when asked for, and removed after sharing.
            Button {
                isExporting = true
                Task {
                    export = await model.exportFile().map(ExportFile.init)
                    isExporting = false
                }
            } label: {
                SettingsRowLabel(
                    title: isExporting ? "Preparing…" : "Export Data (JSON)",
                    systemImage: "square.and.arrow.up", tint: .green
                )
            }
            .disabled(isExporting)
            RowLink { ImportDataScreen() } label: {
                SettingsRowLabel(
                    title: "Import Data",
                    systemImage: "square.and.arrow.down", tint: .green
                )
            }
            .accessibilityIdentifier("settings-import-data")
            RowPicker(selection: $trashKeepDays) {
                Text("7 days").tag(7)
                Text("30 days").tag(30)
                Text("90 days").tag(90)
                Text("Never delete").tag(0)
            } label: {
                SettingsRowLabel(title: "Keep deleted items in Trash", systemImage: "trash", tint: Color.secondaryText)
            }
            .onChange(of: trashKeepDays) { _, _ in
                Task { await model.applyTrashRetention() }
            }
            LabeledContent {
                Text(model.storageUsedText).font(TypeScale.subhead).foregroundStyle(Color.secondaryText).monospacedDigit()
            } label: {
                SettingsRowLabel(title: "Storage used", systemImage: "internaldrive", tint: .indigo)
            }
            RowLink { DeleteAllDataScreen() } label: {
                SettingsRowLabel(
                    title: "Delete All Data",
                    systemImage: "trash", tint: .red
                )
            }
            .accessibilityIdentifier("settings-delete-all-data")
        } header: {
            SettingsHeader(title: "Data & Backup")
        } footer: {
            Text("Backups are made once a day when you use the app and live on this iPhone only. Export contains every record, including archived and deleted ones, but not history. Import merges an export back in — it never overwrites, and a conflicting record refuses the whole import. Delete All Data removes the database, history and every backup, after a typed confirmation. A shorter Trash time applies to new deletions; it never brings an existing removal forward.")
        }
    }

    // MARK: 8 Apple Calendar (read + write-back, built)

    private var appleCalendar: some View {
        Section {
            RowLink { AppleCalendarSettingsScreen() } label: {
                SettingsRowLabel(
                    title: "Apple Calendar",
                    systemImage: "calendar", tint: .red
                )
            }
            .accessibilityIdentifier("settings-apple-calendar")
            LabeledContent {
                Text(appleCalendarsShownText)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } label: {
                SettingsRowLabel(
                    title: "Calendars shown",
                    systemImage: "eye", tint: Color.secondaryText
                )
            }
            LabeledContent {
                Text(AppSettings.writeBackEnabled ? "Read + write-back" : "Read-only")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } label: {
                SettingsRowLabel(
                    title: "Sync direction",
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: Color.secondaryText
                )
            }
            LabeledContent {
                Text(writeBackSummaryText)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } label: {
                SettingsRowLabel(
                    title: "Write back to Apple Calendar",
                    systemImage: "square.and.pencil", tint: .blue
                )
            }
        } header: {
            SettingsHeader(title: "Apple Calendar")
        } footer: {
            Text("Events from the iPhone calendars you choose appear in the Calendar room, read fresh each time and never copied into Calender's data. Write-back mirrors your blocks and deadlines into one dedicated Calender calendar — never your existing calendars. Permission is asked only in Apple Calendar settings, never on launch. Calender is local-first — no account, no sign-in, no cloud sync.")
        }
    }

    private var writeBackSummaryText: String {
        guard AppSettings.writeBackEnabled else { return "Off" }
        let conflicts = CalendarWriteBackManager.shared.pendingConflicts.count
        return conflicts > 0
            ? "\(AppSettings.writeBackScope.title) · \(conflicts) conflicts"
            : AppSettings.writeBackScope.title
    }

    private var appleCalendarsShownText: String {
        let manager = AppleCalendarManager.shared
        guard manager.isAuthorized else { return "None" }
        let shown = manager.calendars.filter { manager.isShown($0.id) }
        return shown.isEmpty ? "None" : "\(shown.count) shown"
    }

    // MARK: 9 Shortcuts, Control Center & Share

    private var shortcuts: some View {
        Section {
            shortcutRow(
                "Add a task in Calender", "plus.circle", .green,
                "shortcut-add"
            )
            shortcutRow(
                "Complete next task in Calender", "checkmark.circle",
                .green, "shortcut-complete-next"
            )
            shortcutRow(
                "Schedule next task tomorrow in Calender", "sunrise",
                .indigo, "shortcut-schedule-next"
            )
            shortcutRow(
                "Start Focus in Calender", "scope", .orange,
                "shortcut-start-focus"
            )
            shortcutRow(
                "What's left today in Calender", "sun.max", .orange,
                "shortcut-whats-left"
            )
            LabeledContent {
                Text("Capture · Today · Focus")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } label: {
                SettingsRowLabel(
                    title: "Control Center",
                    systemImage: "switch.2", tint: .indigo
                )
            }
            .accessibilityIdentifier("settings-control-center")
            LabeledContent {
                Text("Text and links")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } label: {
                SettingsRowLabel(
                    title: "Share to Calender",
                    systemImage: "square.and.arrow.up", tint: .blue
                )
            }
            .accessibilityIdentifier("settings-share")
            LabeledContent {
                Text("Next · Desk · Shelf")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } label: {
                SettingsRowLabel(
                    title: "Watch",
                    systemImage: "applewatch", tint: .orange
                )
            }
            .accessibilityIdentifier("settings-watch")
        } header: {
            SettingsHeader(title: "Shortcuts")
        } footer: {
            Text("Say a phrase to Siri, or use the same actions in the Shortcuts app. Add Task understands quick-capture text (@Area, #Project, dates); Complete and Schedule act on today's next task, the one the widget shows first, and Undo is in History. What's Left respects Hide task titles. Control Center tiles tap to run — add Capture, Today and Focus from Control Center's edit mode. Sharing text or a link to Calender queues it as a task, link in the notes, created when Calender next opens. On Apple Watch, swipe the next task right to complete or left for tomorrow, dictate a capture, and tap the ring, Focus or Capture complications to open the matching page.")
        }
    }

    private func shortcutRow(
        _ phrase: String, _ symbol: String, _ tint: Color, _ id: String
    ) -> some View {
        SettingsRowLabel(title: "\u{201C}\(phrase)\u{201D}",
                         systemImage: symbol, tint: tint)
            .accessibilityIdentifier(id)
    }

    // MARK: 10 About & Advanced

    private var aboutAndAdvanced: some View {
        Section {
            LabeledContent {
                Text(versionText).font(TypeScale.subhead).foregroundStyle(Color.secondaryText).monospacedDigit()
            } label: {
                SettingsRowLabel(title: "Version", systemImage: "info.circle", tint: Color.secondaryText)
            }
            RowLink { SpeedTestView() } label: {
                SettingsRowLabel(title: "Speed Test", systemImage: "gauge", tint: .orange)
            }
            RowLink { AcknowledgementsView() } label: {
                SettingsRowLabel(title: "Acknowledgements", systemImage: "doc.text", tint: .brown)
            }
            ShareLink(item: model.diagnosticsText) { SettingsRowLabel(title: "Export Diagnostics", systemImage: "wrench.and.screwdriver", tint: .indigo) }
            Button {
                AppSettings.resetHints()
                hintResetDone = true
            } label: {
                SettingsRowLabel(title: "Show Swipe Hint Again", systemImage: "hand.draw", tint: .orange)
            }
            if hintResetDone {
                Text("The first card in Today will nudge left once, showing the swipe.")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
            }
            Button(role: .destructive) {
                confirmsResetHints = true
            } label: {
                SettingsRowLabel(title: "Reset Hints", systemImage: "arrow.counterclockwise", tint: .red)
            }
            Button(role: .destructive) {
                confirmsResetSettings = true
            } label: {
                SettingsRowLabel(title: "Reset All Settings", systemImage: "arrow.counterclockwise.circle", tint: .red)
            }
        } header: {
            SettingsHeader(title: "About & Advanced")
        } footer: {
            Text("Diagnostics contain counts and versions only, never task titles. Resetting settings returns every preference, swipe actions included, to its default; your data and backups are untouched.")
        }
        .confirmationDialog(
            "Reset all settings?",
            isPresented: $confirmsResetSettings, titleVisibility: .visible
        ) {
            Button("Reset All Settings", role: .destructive) {
                AppSettings.resetAll()
                // Notification preferences reset too, so cancel the
                // schedule and clear the badge to match. iOS permission
                // itself is not revoked — only iOS Settings can do that.
                model.refreshNotifications()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every preference returns to its default, including swipe actions. Tasks, areas, projects and backups are not changed.")
        }
        .confirmationDialog(
            "Reset hints?",
            isPresented: $confirmsResetHints, titleVisibility: .visible
        ) {
            Button("Reset Hints", role: .destructive) {
                AppSettings.resetHints()
                hintResetDone = true
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("One-time hints, like the swipe peek on Today, will show again.")
        }
    }

    private var versionText: String {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }
}

private struct ExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system's share sheet for a file that exists only after a tap.
/// `ShareLink` would need the file before.
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct SpeedTestView: View {
    @State private var results: [SpeedTest.Result] = []
    @State private var isRunning = false
    @State private var problem: String?

    var body: some View {
        PageList {
            Section {
                Button { run() } label: {
                    SettingsRowLabel(
                        title: isRunning ? "Measuring…" : "Start",
                        systemImage: "play", tint: .green
                    )
                }
                .disabled(isRunning)
            } footer: {
                Text("Uses 10,000 invented tasks in a separate place and removes them afterwards. Your own tasks are not touched. Takes up to a minute.")
            }
            if !SpeedTest.isOptimized {
                Text("This is a test build. It is much slower than the real app, so the results do not count.").font(TypeScale.subhead).foregroundStyle(Color.secondaryText)
            }
            if let problem { Text(problem) }
            if !results.isEmpty {
                Section("Results") {
                    ForEach(results) { result in
                        LabeledContent {
                            Text(value(result)).font(TypeScale.subhead).foregroundStyle(Color.secondaryText).monospacedDigit()
                        } label: {
                            Text(result.name).font(TypeScale.body).foregroundStyle(Color.ink)
                            if let limit = result.limit {
                                Text(result.isWithinLimit ? "Within the limit of \(Int(limit)) ms" : "Over the limit of \(Int(limit)) ms")
                                    .foregroundStyle(result.isWithinLimit ? AnyShapeStyle(Color.secondaryText) : AnyShapeStyle(Color.overdue))
                            }
                        }
                    }
                    ShareLink("Share Results", item: report)
                }
            }
        }
        .settingsPaperList()
        .navigationTitle("Speed Test")
    }

    private func value(_ result: SpeedTest.Result) -> String {
        result.milliseconds.formatted(.number.precision(.fractionLength(1))) + " ms"
    }

    private var report: String {
        let device = "\(UIDevice.current.model), iOS \(UIDevice.current.systemVersion), \(SpeedTest.isOptimized ? "real" : "test") build"
        return ([device] + results.map { "\($0.name): \(value($0))" }).joined(separator: "\n")
    }

    private func run() {
        (isRunning, results, problem) = (true, [], nil)
        Task {
            do {
                results = try await Task.detached(priority: .userInitiated) { try await SpeedTest.run() }.value
            } catch {
                problem = "The test did not finish. (\(error))"
            }
            isRunning = false
        }
    }
}

private struct AcknowledgementsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("GRDB").font(TypeScale.headline).foregroundStyle(Color.ink)
                Text(license("GRDB-license")).font(TypeScale.subhead).foregroundStyle(Color.ink).textSelection(.enabled)
                Text("Outfit").font(TypeScale.headline).foregroundStyle(Color.ink).padding(.top)
                Text(license("Outfit-license")).font(TypeScale.subhead).foregroundStyle(Color.ink).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Acknowledgements")
    }

    private func license(_ name: String) -> String {
        Bundle.main.url(forResource: name, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}

/// What swiping a Today card does: exactly four actions, a short and a
/// long swipe in each direction, each running automatically on release.
/// There are no revealed buttons to tap. Changes apply immediately —
/// there is no save step.
struct SwipeSettingsView: View {
    @AppStorage(SwipeSettings.leftShortKey)
    private var leftShort = SwipeSettings.defaultAction.rawValue
    @AppStorage(SwipeSettings.leftLongKey)
    private var leftLong = SwipeSettings.defaultAction.rawValue
    @AppStorage(SwipeSettings.rightShortKey)
    private var rightShort = SwipeSettings.defaultAction.rawValue
    @AppStorage(SwipeSettings.rightLongKey)
    private var rightLong = SwipeSettings.defaultAction.rawValue

    var body: some View {
        PageList {
            Section {
                Text("With “What fits”, each card has its own swipes: a task, an event and a repeating item differ, and so do things with and without a day. Left gets it done; right moves it to another day, or to Trash if you keep going. Choose a fixed action here only if you want the same one everywhere it applies.")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            }

            directionSection(.left, short: $leftShort, long: $leftLong)
            directionSection(.right, short: $rightShort, long: $rightLong)

            if deleteIsOnAShortSwipe {
                Section {
                    Label(
                        "Delete is on a short swipe, which is easy to trigger by accident — including while paging between rooms. It goes to Trash and offers Undo, but a long swipe is the safer place for it.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.overdue)
                }
            }

            Section {
                Button(role: .destructive) {
                    reset()
                } label: {
                SettingsRowLabel(title: "Reset Swipe Actions to Defaults", systemImage: "arrow.counterclockwise", tint: .red)
            }
                .frame(minHeight: 44)
            } footer: {
                Text("A short swipe is about a quarter of the card's width; keep going for the long swipe, and the card shows which action will run — a quick flick counts too, and flicking back cancels. Where a fixed action does not apply, the card uses its own. Everything a card can do is also in its long-press menu. Events from other calendars do not swipe. Delete always goes to Trash, and swipe actions offer Undo for a few seconds.")
            }
        }
        .settingsPaperList()
        .navigationTitle("Swipe Actions")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var deleteIsOnAShortSwipe: Bool {
        SwipeActionKind(rawValue: leftShort) == .delete
            || SwipeActionKind(rawValue: rightShort) == .delete
    }

    @ViewBuilder
    private func directionSection(
        _ direction: SwipeDirection, short: Binding<String>, long: Binding<String>
    ) -> some View {
        Section {
            slotRow(direction, .short, selection: short)
            slotRow(direction, .long, selection: long)
        } header: {
            Text(direction.title)
        } footer: {
            Text(direction == .left
                ? "Short: complete a task, reopen a finished one, edit an event. Long: start Focus, or delete an event."
                : "Short: to today, or from today to tomorrow; an event goes to its next day. Long: choose a day, choose a project for a task that has nothing yet, skip one repetition, or delete what is finished.")
        }
    }

    /// One slot: "Short swipe → Complete", with the action's colour, so
    /// the four slots read as the gesture they configure.
    private func slotRow(
        _ direction: SwipeDirection, _ tier: SwipeTier, selection: Binding<String>
    ) -> some View {
        let kind = SwipeActionKind(rawValue: selection.wrappedValue) ?? .none
        return HStack(spacing: 10) {
            SettingsIconBadge(
                systemImage: direction == .left ? "arrow.left" : "arrow.right",
                tint: Color.secondaryText
            )
            Text(tier.title)
                .font(TypeScale.body)
                .foregroundStyle(Color.ink)
                .frame(width: 96, alignment: .leading)
            Image(systemName: "arrow.right")
                .font(TypeScale.captionSemibold)
                .foregroundStyle(Color.secondaryText)
                .accessibilityHidden(true)
            Picker(tier.title, selection: selection) {
                ForEach(SwipeActionKind.allCases) { option in
                    Label(option.title, systemImage: option.symbol)
                        .tag(option.rawValue)
                }
            }
            .labelsHidden()
            .glowMenu()
            .tint(kind == .none ? Color.secondaryText : kind.tint)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        // No combined accessibility element: the picker must stay
        // adjustable by VoiceOver. It speaks as "Short swipe" under
        // the direction header.
    }

    private func reset() {
        leftShort = SwipeSettings.defaultAction.rawValue
        leftLong = SwipeSettings.defaultAction.rawValue
        rightShort = SwipeSettings.defaultAction.rawValue
        rightLong = SwipeSettings.defaultAction.rawValue
    }
}
