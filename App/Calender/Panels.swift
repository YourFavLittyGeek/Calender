import SwiftUI
import Domain
import Application

/// The frame of everything the menu opens.
struct PanelFrame<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content
                .onPage()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - Inbox

struct InboxView: View {
    @Environment(AppModel.self) private var model
    @State private var rows: [TaskRow]?

    var body: some View {
        PanelFrame(title: "Inbox") {
            List {
                ForEach(rows ?? []) { TaskRowView(task: $0.task) }.listRowBackground(Color.card)
            }
            .overlay {
                if rows?.isEmpty == true {
                    ContentUnavailableView(
                        "Inbox is empty", systemImage: "tray", description: Text("Tasks without an area, project or day are collected here.")
                    )
                }
            }
        }
        .task(id: model.revision) { rows = await model.inbox() }
    }
}

// MARK: - Search

struct SearchView: View {
    private struct Question: Equatable {
        let text: String, place: Place, revision: Int
    }

    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var place = Place.current
    @State private var results: SearchResults?

    var body: some View {
        PanelFrame(title: "Search") {
            List {
                Section {
                    TextField("Search titles and notes", text: $text)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("search-text")
                    Picker("Where", selection: $place) {
                        Text("Current").tag(Place.current)
                        Text("Archive").tag(Place.archive)
                        Text("Trash").tag(Place.trash)
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(Color.card)
                if let results {
                    ForEach(results.groups, id: \.kind) { group in
                        Section {
                            ForEach(group.hits) { row($0) }
                            if group.total > group.hits.count {
                                Text("\(group.total - group.hits.count) more. Type more to narrow it down.").foregroundStyle(.secondary)
                            }
                        } header: {
                            Text(name(group.kind))
                        }
                        .listRowBackground(Color.card)
                    }
                    Section {
                        if results.groups.isEmpty { Text("No results for “\(text)”.").foregroundStyle(.secondary) }
                        if results.inArchive > 0 { Button("\(results.inArchive) in Archive") { place = .archive } }
                        if results.inTrash > 0 { Button("\(results.inTrash) in Trash") { place = .trash } }
                    }
                    .listRowBackground(Color.card)
                }
            }
        }
        .task(id: Question(text: text, place: place, revision: model.revision)) {
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                results = nil
                return
            }
            // Not for every letter.
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return }
            let found = await model.search(text, in: place)
            if !Task.isCancelled { results = found }
        }
    }

    @ViewBuilder
    private func row(_ hit: SearchResults.Hit) -> some View {
        if case .task(let task) = hit.record, place != .trash {
            TaskRowView(task: task, title: marked(hit))
        } else {
            Text(marked(hit)).frame(minHeight: 44)
        }
    }

    private func marked(_ hit: SearchResults.Hit) -> AttributedString {
        var title = AttributedString(hit.title)
        for match in hit.matches {
            if let range = Range(match, in: title) { title[range].inlinePresentationIntent = .stronglyEmphasized }
        }
        return title
    }

    private func name(_ kind: Record.Kind) -> String {
        switch kind {
        case .project: "Projects"
        case .routine: "Routines"
        case .event: "Events"
        default: "Tasks"
        }
    }
}

// MARK: - Archive

struct ArchiveView: View {
    private struct Month: Identifiable {
        let id: String
        var tasks: [TaskItem]
    }

    @Environment(AppModel.self) private var model
    @State private var tasks: [TaskItem]?

    var body: some View {
        PanelFrame(title: "Archive") {
            List {
                ForEach(months) { month in
                    Section(month.id) { ForEach(month.tasks) { TaskRowView(task: $0) } }.listRowBackground(Color.card)
                }
                if tasks?.isEmpty == false {
                    Text("Completed tasks move here after 7 days.").font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
            }
            .overlay {
                if tasks?.isEmpty == true {
                    ContentUnavailableView(
                        "Archive is empty", systemImage: "archivebox", description: Text("Completed tasks move here after 7 days.")
                    )
                }
            }
        }
        .task(id: model.revision) { tasks = await model.archivedTasks() }
    }

    /// By completion, latest first, as `tasks` is.
    private var months: [Month] {
        var months: [Month] = []
        for task in tasks ?? [] {
            let name = task.completedAt?.formatted(.dateTime.month(.wide).year()) ?? "Not completed"
            if months.last?.id == name { months[months.count - 1].tasks.append(task) } else { months.append(Month(id: name, tasks: [task])) }
        }
        return months
    }
}

// MARK: - Trash

struct TrashView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [AppModel.TrashItem]?
    /// Belongs to something that is in Trash too.
    @State private var undecided: AppModel.TrashItem?

    var body: some View {
        PanelFrame(title: "Trash") {
            List {
                ForEach(items ?? []) { row($0) }.listRowBackground(Color.card)
            }
            .overlay {
                if items?.isEmpty == true {
                    ContentUnavailableView(
                        "Trash is empty", systemImage: "trash", description: Text("Deleted things stay here for 30 days.")
                    )
                }
            }
            .confirmationDialog(
                "What this belongs to is in Trash too.", isPresented: Binding { undecided != nil } set: { if !$0 { undecided = nil } },
                titleVisibility: .visible, presenting: undecided
            ) { item in
                Button("Restore Both") { Task { _ = await model.restore(item, place: .withContainers) } }
                Button("Restore on Its Own") { Task { _ = await model.restore(item, place: .inbox) } }
            }
        }
        .task(id: model.revision) { items = await model.trash() }
    }

    private func row(_ item: AppModel.TrashItem) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.titles.isEmpty ? "Without a title" : item.titles.formatted())
                Text(details(item)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Restore") {
                Task { if await !model.restore(item) { undecided = item } }
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Restore \(item.titles.formatted())")
        }
    }

    private func details(_ item: AppModel.TrashItem) -> String {
        let end = item.entry.keepUntil.map { "Removed on \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Kept until you restore it"
        return item.othersCount == 0 ? end : "With \(item.othersCount) more. \(end)"
    }
}
