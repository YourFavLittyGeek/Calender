import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Newest backup", value: model.newestBackup?.text ?? "None yet")
                } footer: {
                    Text("Made once a day, when you use the app. Backups are on this iPhone only. Deleting the app deletes them too.")
                }
                Section {
                    NavigationLink("Speed Test") { SpeedTestView() }
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
