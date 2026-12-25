import SwiftUI
import Domain

/// Settings: every component from docs/settings-design.md, in its order.
/// Working components change real behavior immediately (or on next
/// launch, where the footer says so). Components whose subsystem does
/// not exist yet are presented with `NotBuiltRow` — visible, marked
/// "Not built yet", disabled, storing nothing.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    // General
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
    // Focus
    @AppStorage(AppSettings.focusDefaultMinutesKey) private var focusDefault = 0
    @AppStorage(AppSettings.focusExtendMinutesKey) private var focusExtend = 5
    @AppStorage(AppSettings.focusCompleteOnFinishKey)
    private var focusCompleteOnFinish = false
    // Areas & Projects
    @AppStorage(AppSettings.projectProgressMethodKey)
    private var projectProgress = ProjectProgressMethod.taskCount.rawValue
    // Data & Backup
    @AppStorage(AppSettings.trashKeepDaysKey) private var trashKeepDays = 30
    // General (continued)
    @AppStorage(AppSettings.hapticsKey) private var haptics = true
    @AppStorage(AppSettings.reduceAnimationKey) private var reduceAnimation = false

    @State private var exportURL: URL?
    @State private var confirmsResetSettings = false
    @State private var confirmsResetHints = false
    @State private var hintResetDone = false

    var body: some View {
        NavigationStack {
            List {
                general
                todayAndCapture
                calendarAndScheduling
                focus
                areasAndProjects
                dataAndBackup
                comingLater
                aboutAndAdvanced
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { exportURL = await model.exportFile() }
            // Errors from the manage/backup screens surface here, inside
            // the sheet, not behind it.
            .alert(
                "Problem",
                isPresented: Binding { model.problem != nil } set: {
                    if !$0 { model.problem = nil }
                }
            ) {
                Button("OK") { model.problem = nil }
            } message: {
                Text(model.problem ?? "")
            }
        }
    }

    // MARK: 1 General

    private var general: some View {
        Section {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppearanceSetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            }
            Picker("Start room", selection: $startRoom) {
                ForEach(StartRoomSetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            }
            Picker("Card density", selection: $cardDensity) {
                ForEach(CardDensitySetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            }
            Toggle("Haptics", isOn: $haptics)
            Toggle("Reduce animation", isOn: $reduceAnimation)
        } header: {
            Text("General")
        } footer: {
            Text("Appearance and card density apply at once. The start room applies on next launch. Reduce animation calms the app's own springs and page flips, on top of iOS Reduce Motion. Time and date formats, language, Dynamic Type, VoiceOver, Reduce Motion and Increase Contrast follow iOS, so they are not settings here.")
        }
    }

    // MARK: 2 Today & Capture

    private var todayAndCapture: some View {
        Section {
            NavigationLink("Swipe Actions") { SwipeSettingsView() }
            Picker("Completed section", selection: $completedExpanded) {
                Text("Collapsed").tag(false)
                Text("Expanded").tag(true)
            }
            Picker("Coming up window", selection: $comingUpDays) {
                Text("3 days").tag(3)
                Text("7 days").tag(7)
                Text("14 days").tag(14)
            }
            Picker("Auto-archive completed", selection: $autoArchiveDays) {
                Text("Never").tag(0)
                Text("After 1 day").tag(1)
                Text("After 7 days").tag(7)
                Text("After 30 days").tag(30)
            }
            Picker("Default area for new tasks", selection: $defaultAreaID) {
                Text("None").tag("")
                ForEach(model.categories) { category in
                    Text(category.name).tag(category.id.uuidString)
                }
            }
            Picker("Default task duration", selection: $defaultDuration) {
                Text("None").tag(0)
                Text("15 min").tag(15)
                Text("30 min").tag(30)
                Text("45 min").tag(45)
                Text("60 min").tag(60)
            }
            Toggle("Conflict warnings in quick capture", isOn: $conflictWarnings)
        } header: {
            Text("Today & Capture")
        } footer: {
            Text("The completed section setting applies next time Today opens. Auto-archive runs when the app opens and when you return to it. The default duration and area appear as pills in quick capture; typing a duration or an @Area overrides them. Conflict warnings cover overlaps and times outside working hours; unknown #Project and @Area names always warn, because they change what gets saved. Deleting always goes to Trash with Undo — there is no confirmation setting.")
        }
    }

    // MARK: 3 Calendar & Scheduling

    private var calendarAndScheduling: some View {
        Section {
            NavigationLink("Working Hours") { WorkingHoursEditor() }
            Picker("First day of week", selection: $firstWeekday) {
                ForEach(FirstWeekdaySetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            }
            Picker("Default calendar mode", selection: $calendarMode) {
                ForEach(CalendarModeSetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            }
            Picker("Timeline hours", selection: $timelineHours) {
                ForEach(TimelineHoursSetting.allCases) { setting in
                    Text(setting.title).tag(setting.rawValue)
                }
            }
            Picker("Slot suggestions shown", selection: $suggestionsShown) {
                Text("1").tag(1)
                Text("3").tag(3)
                Text("5").tag(5)
            }
            Picker("Buffer between blocks", selection: $bufferMinutes) {
                Text("None").tag(0)
                Text("5 min").tag(5)
                Text("10 min").tag(10)
                Text("15 min").tag(15)
            }
        } header: {
            Text("Calendar & Scheduling")
        } footer: {
            Text("The default mode applies next time the app opens. A buffer hides suggested slots that would sit closer than that to an existing block or event.")
        }
    }

    // MARK: 4 Focus

    private var focus: some View {
        Section {
            Picker("Default focus length", selection: $focusDefault) {
                Text("Estimate, else 25 min").tag(0)
                Text("15 min").tag(15)
                Text("25 min").tag(25)
                Text("45 min").tag(45)
                Text("60 min").tag(60)
            }
            Picker("Extend step", selection: $focusExtend) {
                Text("5 min").tag(5)
                Text("10 min").tag(10)
                Text("15 min").tag(15)
            }
            Toggle("Complete task when focus finishes", isOn: $focusCompleteOnFinish)
            NotBuiltRow(
                title: "Live Activity",
                detail: "Focus on the Lock Screen and Dynamic Island needs a widget extension, which is not built yet. Focus works in the app."
            )
            NotBuiltRow(
                title: "End-of-focus sound",
                detail: "There is no sound yet; the timer ends silently."
            )
        } header: {
            Text("Focus")
        }
    }

    // MARK: 5 Areas & Projects

    private var areasAndProjects: some View {
        Section {
            NavigationLink("Manage Areas") { ManageAreasScreen() }
            NavigationLink("Manage Projects") { ManageProjectsScreen() }
            Picker("New project progress", selection: $projectProgress) {
                ForEach(
                    [ProjectProgressMethod.taskCount, .milestoneBased, .manual],
                    id: \.self
                ) { method in
                    Text(method.settingsTitle).tag(method.rawValue)
                }
            }
        } header: {
            Text("Areas & Projects")
        } footer: {
            Text("New projects count progress this way; each project can be changed in Manage Projects.")
        }
    }

    // MARK: 6 Data & Backup

    private var dataAndBackup: some View {
        Section {
            LabeledContent("Newest backup", value: model.newestBackup?.text ?? "None yet")
            NavigationLink("Backups and Restore") { BackupRestoreScreen() }
            if let exportURL {
                ShareLink("Export Data (JSON)", item: exportURL)
            } else {
                LabeledContent("Export Data (JSON)") {
                    Text("Preparing…").foregroundStyle(.secondary)
                }
            }
            NotBuiltRow(
                title: "Import Data",
                detail: "Export works; importing an export back in is not built yet. Restoring a backup is the way back today."
            )
            Picker("Keep deleted items in Trash", selection: $trashKeepDays) {
                Text("7 days").tag(7)
                Text("30 days").tag(30)
                Text("90 days").tag(90)
                Text("Never delete").tag(0)
            }
            .onChange(of: trashKeepDays) { _, _ in
                Task { await model.applyTrashRetention() }
            }
            LabeledContent("Storage used", value: model.storageUsedText)
            NotBuiltRow(
                title: "Delete All Data",
                detail: "Not built yet, on purpose: deleting everything needs a careful, complete implementation. Deleting the app removes its data and backups from this iPhone."
            )
        } header: {
            Text("Data & Backup")
        } footer: {
            Text("Backups are made once a day when you use the app and live on this iPhone only. Export contains every record, including archived and deleted ones, but not history. A shorter Trash time applies to new deletions; it never brings an existing removal forward.")
        }
    }

    // MARK: 7 Coming Later (presented, not built)

    private var comingLater: some View {
        Section {
            Text("Notifications")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            NotBuiltRow(title: "Morning planning", value: "Off")
            NotBuiltRow(title: "Evening review", value: "Off")
            NotBuiltRow(title: "Deadline reminder", value: "1 hour before")
            NotBuiltRow(title: "Routine reminders", value: "On")
            NotBuiltRow(title: "Badge", value: "Off")
            Text("Apple Calendar")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            NotBuiltRow(
                title: "Apple Calendar",
                detail: "Showing your iPhone calendars here is not built yet. Events in the calendar today are the app's own records."
            )
            NotBuiltRow(title: "Calendars shown", value: "None")
            NotBuiltRow(title: "Sync direction", value: "Read-only")
        } header: {
            Text("Coming Later")
        } footer: {
            Text("Reminders and Apple Calendar access are not built yet, so nothing here can be changed: the app sends no notifications, and the values shown are the planned defaults. Calender is local-first — no account, no sign-in, no cloud sync — and Apple Calendar access, when built, will start read-only. These move up when built.")
        }
    }

    // MARK: 8 About & Advanced

    private var aboutAndAdvanced: some View {
        Section {
            LabeledContent("Version", value: versionText)
            NavigationLink("Speed Test") { SpeedTestView() }
            NavigationLink("Acknowledgements") { AcknowledgementsView() }
            ShareLink("Export Diagnostics", item: model.diagnosticsText)
            Button("Show Swipe Hint Again") {
                AppSettings.resetHints()
                hintResetDone = true
            }
            if hintResetDone {
                Text("The first card in Today will nudge left once, showing the swipe.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button("Reset Hints", role: .destructive) {
                confirmsResetHints = true
            }
            Button("Reset All Settings", role: .destructive) {
                confirmsResetSettings = true
            }
        } header: {
            Text("About & Advanced")
        } footer: {
            Text("Diagnostics contain counts and versions only, never task titles. Resetting settings returns every preference, swipe actions included, to its default; your data and backups are untouched.")
        }
        .confirmationDialog(
            "Reset all settings?",
            isPresented: $confirmsResetSettings, titleVisibility: .visible
        ) {
            Button("Reset All Settings", role: .destructive) {
                AppSettings.resetAll()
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

private struct SpeedTestView: View {
    @State private var results: [SpeedTest.Result] = []
    @State private var isRunning = false
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                Button(isRunning ? "Measuring…" : "Start") { run() }.disabled(isRunning)
            } footer: {
                Text("Uses 10,000 invented tasks in a separate place and removes them afterwards. Your own tasks are not touched. Takes up to a minute.")
            }
            if !SpeedTest.isOptimized {
                Text("This is a test build. It is much slower than the real app, so the results do not count.").foregroundStyle(.secondary)
            }
            if let problem { Text(problem) }
            if !results.isEmpty {
                Section("Results") {
                    ForEach(results) { result in
                        LabeledContent {
                            Text(value(result)).monospacedDigit()
                        } label: {
                            Text(result.name)
                            if let limit = result.limit {
                                Text(result.isWithinLimit ? "Within the limit of \(Int(limit)) ms" : "Over the limit of \(Int(limit)) ms")
                                    .foregroundStyle(result.isWithinLimit ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.overdue))
                            }
                        }
                    }
                    ShareLink("Share Results", item: report)
                }
            }
        }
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
                Text("GRDB").font(.headline)
                Text(license).font(.footnote).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Acknowledgements")
    }

    private var license: String {
        Bundle.main.url(forResource: "GRDB-license", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}

/// What swiping a Today card does: exactly four actions, a short and a
/// long swipe in each direction, each running automatically on release.
/// There are no revealed buttons to tap. Changes apply immediately —
/// there is no save step.
struct SwipeSettingsView: View {
    @AppStorage(SwipeSettings.leftShortKey)
    private var leftShort = SwipeSettings.defaultLeftShort.rawValue
    @AppStorage(SwipeSettings.leftLongKey)
    private var leftLong = SwipeSettings.defaultLeftLong.rawValue
    @AppStorage(SwipeSettings.rightShortKey)
    private var rightShort = SwipeSettings.defaultRightShort.rawValue
    @AppStorage(SwipeSettings.rightLongKey)
    private var rightLong = SwipeSettings.defaultRightLong.rawValue

    var body: some View {
        List {
            Section {
                Text("Swipe a card in Today and let go: a short swipe does one thing, a longer swipe does another. Nothing is revealed to tap, and letting go early does nothing.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            directionSection(.left, short: $leftShort, long: $leftLong)
            directionSection(.right, short: $rightShort, long: $rightLong)

            if deleteIsOnAShortSwipe {
                Section {
                    Label(
                        "Delete is on a short swipe, which is easy to trigger by accident — including while paging between rooms. It goes to Trash and offers Undo, but a long swipe is the safer place for it.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.subheadline)
                    .foregroundStyle(Color.overdue)
                }
            }

            Section {
                Button("Reset Swipe Actions to Defaults", role: .destructive) {
                    reset()
                }
                .frame(minHeight: 44)
            } footer: {
                Text("A short swipe is about a quarter of the card's width; keep going for the long swipe, and the card shows which action will run — a quick flick counts too, and flicking back cancels. An action that does not apply to a card (Archive on an open task, Focus on a completed one) does nothing on that card; deleting a repeating occurrence skips it instead of deleting the series. Everything a card can do, including Archive and Reschedule…, is always in its long-press menu. Events and work blocks do not swipe. Delete always goes to Trash, and swipe actions offer Undo for a few seconds.")
            }
        }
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
                ? "The working direction: a quick swipe completes, pushing further starts Focus."
                : "A quick swipe pushes the task to tomorrow; only a deliberate long swipe deletes.")
        }
    }

    /// One slot: "Short swipe → Complete", with the action's colour, so
    /// the four slots read as the gesture they configure.
    private func slotRow(
        _ direction: SwipeDirection, _ tier: SwipeTier, selection: Binding<String>
    ) -> some View {
        let kind = SwipeActionKind(rawValue: selection.wrappedValue) ?? .none
        return HStack(spacing: 10) {
            Image(systemName: direction == .left ? "arrow.left" : "arrow.right")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(tier.title)
                .frame(width: 96, alignment: .leading)
            Image(systemName: "arrow.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Picker(tier.title, selection: selection) {
                ForEach(SwipeActionKind.allCases) { option in
                    Label(option.title, systemImage: option.symbol)
                        .tag(option.rawValue)
                }
            }
            .labelsHidden()
            .tint(kind == .none ? .secondary : kind.tint)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        // No combined accessibility element: the picker must stay
        // adjustable by VoiceOver. It speaks as "Short swipe" under
        // the direction header.
    }

    private func reset() {
        leftShort = SwipeSettings.defaultLeftShort.rawValue
        leftLong = SwipeSettings.defaultLeftLong.rawValue
        rightShort = SwipeSettings.defaultRightShort.rawValue
        rightLong = SwipeSettings.defaultRightLong.rawValue
    }
}
