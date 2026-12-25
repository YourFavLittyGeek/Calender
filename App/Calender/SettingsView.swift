import SwiftUI
import Domain

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("theme") private var theme = Theme.system

    var body: some View {
        PanelFrame(title: "Settings") {
            List {
                Section {
                    Picker("Theme", selection: $theme) { ForEach(Theme.allCases) { Text($0.rawValue).tag($0) } }
                    NavigationLink("Working Hours") { WorkingHoursView(saved: model.workingHours) }
                }
                .listRowBackground(Color.card)
                Section {
                    LabeledContent("Newest backup", value: model.newestBackup?.text ?? "None yet")
                } footer: {
                    Text("Made once a day, when you use the app. Backups are on this iPhone only. Deleting the app deletes them too.")
                }
                .listRowBackground(Color.card)
                Section {
                    NavigationLink("Speed Test") { SpeedTestView() }
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                }
                .listRowBackground(Color.card)
            }
        }
    }
}

/// One period for each weekday. Saved together.
private struct WorkingHoursView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var rules: [WorkingHoursRule]
    private let areNew: Bool

    init(saved: [WorkingHoursRule]) {
        areNew = saved.isEmpty
        let first = Calendar.current.firstWeekday
        _rules = State(initialValue: (saved.isEmpty ? WorkingHoursRule.defaultMondayToFriday : saved)
            .sorted { ($0.weekday.rawValue - first + 7) % 7 < ($1.weekday.rawValue - first + 7) % 7 })
    }

    var body: some View {
        List {
            if areNew {
                Text("You have not set working hours yet. This is a suggestion until you save it.")
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.card)
            }
            ForEach($rules) { $rule in
                Section {
                    Toggle(Calendar.current.weekdaySymbols[rule.weekday.rawValue - 1], isOn: $rule.isWorkingDay).tint(Color(Tone.sage))
                    if rule.isWorkingDay {
                        DatePicker("From", selection: time($rule.startMinutes, isEnd: false), displayedComponents: .hourAndMinute)
                        DatePicker("Until", selection: time($rule.endMinutes, isEnd: true), displayedComponents: .hourAndMinute)
                    }
                }
                .listRowBackground(Color.card)
            }
        }
        // Minutes of a day are the same everywhere. Without this, a day on which the clocks change would shift them.
        .environment(\.timeZone, .gmt)
        .onPage()
        .navigationTitle("Working Hours")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { if await model.save(rules) { dismiss() } } }
            }
        }
    }

    /// Midnight at the end of the day is minute 1440.
    private func time(_ minutes: Binding<Int>, isEnd: Bool) -> Binding<Date> {
        Binding {
            Date(timeIntervalSinceReferenceDate: Double(minutes.wrappedValue % 1_440) * 60)
        } set: { date in
            let chosen = Int(date.timeIntervalSinceReferenceDate / 60) % 1_440
            minutes.wrappedValue = isEnd && chosen == 0 ? 1_440 : (chosen + 1_440) % 1_440
        }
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
        .onPage()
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
        .onPage()
        .navigationTitle("Acknowledgements")
    }

    private var license: String {
        Bundle.main.url(forResource: "GRDB-license", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
