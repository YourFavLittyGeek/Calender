import SwiftUI
import UniformTypeIdentifiers

// MARK: - Import data

/// Settings → Data & Backup → Import Data. Reads a Calender export
/// (the JSON Export Data makes), validates every record and shows
/// the counts before anything happens, then merges: new records
/// are added as one undoable change, records already here
/// unchanged are skipped, and a record already here with different
/// content refuses the whole import. Replace is not offered — the
/// core import is merge-only, and deleting everything first would
/// lose the present data if the file then failed. The screen says
/// exactly that, rather than pretending a choice exists.
struct ImportDataScreen: View {
    @Environment(AppModel.self) private var model
    @State private var showsPicker = false
    @State private var fileName: String?
    @State private var data: Data?
    @State private var preview: AppModel.ImportPreview?
    @State private var problem: String?
    @State private var result: String?
    @State private var isWorking = false

    var body: some View {
        PageList {
            Section {
                Button {
                    showsPicker = true
                } label: {
                    SettingsRowLabel(
                        title: fileName ?? "Choose Export File…",
                        systemImage: "square.and.arrow.down", tint: .green
                    )
                }
                .disabled(isWorking)
                .accessibilityIdentifier("import-choose-file")
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.overdue)
                }
                if let result {
                    Label(result, systemImage: "checkmark.circle.fill")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.ink)
                }
            } footer: {
                Text("Import merges an export into what is here. It never overwrites: a record that is already here with different content refuses the whole import, and nothing changes. Replacing everything is not offered, because deleting first would lose your present data if the file then failed — Delete All Data, then import, is the deliberate way to do that.")
            }

            if let preview {
                Section("In This File") {
                    ForEach(preview.counts, id: \.label) { entry in
                        LabeledContent {
                            Text("\(entry.count)")
                                .foregroundStyle(Color.secondaryText)
                                .monospacedDigit()
                        } label: {
                            Text(entry.label).foregroundStyle(Color.ink)
                        }
                    }
                    LabeledContent {
                        Text("\(preview.total)")
                            .foregroundStyle(Color.secondaryText)
                            .monospacedDigit()
                    } label: {
                        Text("Total records").foregroundStyle(Color.ink)
                    }
                }
                Section {
                    LabeledContent {
                        Text("\(preview.newRecords)")
                            .foregroundStyle(Color.secondaryText)
                            .monospacedDigit()
                    } label: {
                        Text("New records to add").foregroundStyle(Color.ink)
                    }
                    LabeledContent {
                        Text("\(preview.alreadyHere)")
                            .foregroundStyle(Color.secondaryText)
                            .monospacedDigit()
                    } label: {
                        Text("Already here, unchanged (skipped)")
                            .foregroundStyle(Color.ink)
                    }
                    if preview.conflicting > 0 {
                        Label(
                            "\(preview.conflicting) \(preview.conflicting == 1 ? "record is" : "records are") already here with different content. Importing would be refused and nothing would change.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.overdue)
                    }
                    Button {
                        confirmImport()
                    } label: {
                        SettingsRowLabel(
                            title: isWorking ? "Importing…" : "Import \(preview.newRecords) New Records",
                            systemImage: "checkmark.circle", tint: .green
                        )
                    }
                    .disabled(
                        isWorking || preview.conflicting > 0
                            || preview.newRecords == 0
                    )
                    .accessibilityIdentifier("import-confirm")
                } footer: {
                    Text("The import is one change, all or nothing, with Undo offered right after. History and proposals are not in an export, so they are not imported; backups hold those.")
                }
            }
        }
        .settingsPaperList()
        .navigationTitle("Import Data")
        .fileImporter(
            isPresented: $showsPicker,
            allowedContentTypes: [.json, .plainText, .data]
        ) { outcome in
            switch outcome {
            case .success(let url):
                load(url)
            case .failure(let error):
                problem = "That file could not be opened. (\(error.localizedDescription))"
            }
        }
    }

    private func load(_ url: URL) {
        problem = nil
        result = nil
        preview = nil
        data = nil
        fileName = url.lastPathComponent
        isWorking = true
        Task {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let loaded = try Data(contentsOf: url)
                let checked = try await model.importPreview(of: loaded)
                data = loaded
                preview = checked
            } catch {
                problem = AppModel.text(for: error)
            }
            isWorking = false
        }
    }

    private func confirmImport() {
        guard let data, !isWorking else { return }
        isWorking = true
        problem = nil
        result = nil
        Task {
            switch await model.importData(data) {
            case .done(let text): result = text
            case .failed(let text): problem = text
            }
            // The counts have changed; check the same file again so
            // what is on screen stays true.
            preview = try? await model.importPreview(of: data)
            isWorking = false
        }
    }
}

// MARK: - Delete all data

/// Settings → Data & Backup → Delete All Data. Typed confirmation,
/// a plain account of what goes (database, history, backups —
/// everything), and the export-first warning, before the real
/// wipe in `AppModel.deleteAllData()`.
struct DeleteAllDataScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var problem: String?
    @State private var isWorking = false
    @State private var confirms = false

    private var canDelete: Bool {
        typed == "DELETE" && !isWorking
    }

    var body: some View {
        PageList {
            Section {
                Label(
                    "This deletes everything Calender holds on this iPhone: tasks, areas, projects, routines, work blocks, focus sessions, Trash, the change history, and every backup. There is no undo and no copy left here to restore from.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(TypeScale.subhead)
                .foregroundStyle(Color.overdue)
                LabeledContent {
                    Text(model.storageUsedText)
                        .foregroundStyle(Color.secondaryText)
                        .monospacedDigit()
                } label: {
                    SettingsRowLabel(
                        title: "Storage used",
                        systemImage: "internaldrive", tint: .indigo
                    )
                }
                LabeledContent {
                    Text(model.newestBackup?.text ?? "None yet")
                        .foregroundStyle(Color.secondaryText)
                        .monospacedDigit()
                } label: {
                    SettingsRowLabel(
                        title: "Newest backup (also deleted)",
                        systemImage: "clock.arrow.circlepath", tint: .blue
                    )
                }
            } footer: {
                Text("If you might want this data again, go back and Export Data first, and keep the file somewhere else. An export can be imported back; a backup cannot survive this, because backups live in the app.")
            }

            Section {
                TextField("Type DELETE to confirm", text: $typed)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("delete-all-typed")
                Button(role: .destructive) {
                    confirms = true
                } label: {
                    SettingsRowLabel(
                        title: isWorking ? "Deleting…" : "Delete All Data",
                        systemImage: "trash", tint: .red
                    )
                }
                .disabled(!canDelete)
                .accessibilityIdentifier("delete-all-confirm")
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.overdue)
                }
            } footer: {
                Text("Afterwards the app starts as it did on first launch, with the built-in areas. Your settings are kept; pending reminders and any Live Activity end with the data they belonged to. Apple Calendar events are the iPhone's own and are not touched.")
            }
        }
        .settingsPaperList()
        .navigationTitle("Delete All Data")
        .confirmationDialog(
            "Delete all data?", isPresented: $confirms,
            titleVisibility: .visible
        ) {
            Button("Delete Everything", role: .destructive) {
                deleteAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Tasks, areas, projects, routines, history and every backup on this iPhone will be deleted. This cannot be undone.")
        }
    }

    private func deleteAll() {
        guard canDelete else { return }
        isWorking = true
        problem = nil
        Task {
            let failure = await model.deleteAllData()
            isWorking = false
            if let failure {
                problem = failure
            } else {
                dismiss()
            }
        }
    }
}
