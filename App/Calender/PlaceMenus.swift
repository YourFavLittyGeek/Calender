import SwiftUI
import Domain
import Application

// MARK: - The long-press menus of projects and areas
//
// The same wherever a project or an area is shown: on the wheel, in the lists
// of Areas and in Settings.

extension View {
    func projectMenu(_ project: Project, radius: CGFloat = Radius.card, bleed: CGFloat = 0) -> some View {
        modifier(ProjectMenu(project: project, radius: radius, bleed: bleed))
    }

    /// - Parameter extra: Rows for the place it is in, such as "Manage Areas" on the wheel.
    func areaMenu(
        _ area: Domain.Category?, radius: CGFloat = Radius.card, spot: HoldMenuSpot? = nil, extra: [HoldMenuItem] = []
    ) -> some View {
        modifier(AreaMenu(area: area, radius: radius, spot: spot, extra: extra))
    }
}

private struct ProjectMenu: ViewModifier {
    let project: Project
    let radius: CGFloat
    let bleed: CGFloat
    @Environment(AppModel.self) private var model
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case addTask, rename, edit
        var id: String { rawValue }
    }

    func body(content: Content) -> some View {
        content
            .holdMenu(project.title, radius: radius, bleed: bleed) { items }
            .sheet(item: $sheet) { sheet in
                Group {
                    switch sheet {
                    case .addTask:
                        AddChoiceSheet(choice: .task(project: project.id))
                    case .rename:
                        RenameSheet(title: "Rename Project", prompt: "Project name", name: project.title) {
                            await model.changeProject(project, "Renamed to “\($0)”", title: $0)
                        }
                    case .edit:
                        PlaceEditSheet { EditProjectScreen(project: project) }
                    }
                }
                .environment(\.isRowInCard, false)
            }
    }

    private var items: [HoldMenuItem] {
        [
            HoldMenuItem("Add Task…", "plus") { sheet = .addTask },
            HoldMenuItem("Rename…", "character.cursor.ibeam") { sheet = .rename },
            HoldMenuItem("Change Color", "paintpalette", colorHex: project.colorHex, kind: .colors(chosen: project.colorHex) { hex in
                Task { await model.changeProject(project, "Changed the color of “\(project.title)”", colorHex: hex) }
            }),
            HoldMenuItem("Move to Area", Glyph.area, kind: .page(note: nil, areas)),
            HoldMenuItem("Edit…", "pencil") { sheet = .edit },
            HoldMenuItem("Archive", "archivebox") { Task { await model.archiveProject(project) } },
            HoldMenuItem("Delete", "trash", isDestructive: true, kind: .page(
                note: "The project and its tasks go to Trash together.",
                [HoldMenuItem("Delete to Trash", "trash", isDestructive: true) { Task { await model.trashProject(project) } }]
            ))
        ]
    }

    private var areas: [HoldMenuItem] {
        let project = project, model = model
        var items = model.categories.map { area in
            HoldMenuItem(area.name, area.iconName, isChosen: area.id == project.categoryID, colorHex: area.colorHex) {
                Task { await model.moveProject(project, to: area) }
            }
        }
        items.append(HoldMenuItem("No area", "tray", isChosen: project.categoryID == nil) {
            Task { await model.moveProject(project, to: nil) }
        })
        return items
    }
}

private struct AreaMenu: ViewModifier {
    /// Nil for "All areas" and "New area", which have only the extra rows.
    let area: Domain.Category?
    let radius: CGFloat
    let spot: HoldMenuSpot?
    let extra: [HoldMenuItem]
    @Environment(AppModel.self) private var model
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case addProject, rename, edit
        var id: String { rawValue }
    }

    func body(content: Content) -> some View {
        content
            .holdMenu(area?.name ?? "Areas", radius: radius, spot: spot) { items }
            .sheet(item: $sheet) { sheet in
                if let area {
                    switch sheet {
                    case .addProject:
                        AddChoiceSheet(choice: .project(area: area.id))
                    case .rename:
                        RenameSheet(title: "Rename Area", prompt: "Area name", name: area.name) {
                            await model.updateCategory(area, name: $0, colorHex: area.colorHex, iconName: area.iconName)
                        }
                    case .edit:
                        PlaceEditSheet { EditAreaScreen(category: area) }
                    }
                }
            }
    }

    private var items: [HoldMenuItem] {
        guard let area else { return extra }
        var items = [
            HoldMenuItem("New Project…", "plus") { sheet = .addProject },
            HoldMenuItem("Rename…", "character.cursor.ibeam") { sheet = .rename },
            HoldMenuItem("Change Color", "paintpalette", colorHex: area.colorHex, kind: .colors(chosen: area.colorHex) { hex in
                Task { await model.updateCategory(area, name: area.name, colorHex: hex, iconName: area.iconName) }
            }),
            HoldMenuItem("Edit…", "pencil") { sheet = .edit }
        ]
        items += extra
        items.append(HoldMenuItem("Delete", "trash", isDestructive: true, kind: .page(
            note: "Its tasks, projects and routines stay, without an area.",
            [HoldMenuItem("Delete to Trash", "trash", isDestructive: true) { Task { await model.trashCategory(area) } }]
        )))
        return items
    }
}

/// An edit page of Settings, as a sheet.
private struct PlaceEditSheet<Page: View>: View {
    @ViewBuilder let page: Page
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            page
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        .feedbackHost()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

private struct RenameSheet: View {
    let title: String
    let prompt: String
    @State var name: String
    /// Returns whether it is saved.
    let save: @MainActor (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @FocusState private var isFocused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    TextField(prompt, text: $name)
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit(submit)
                        .accessibilityIdentifier("rename-field")
                }
            }
            .scrollContentBackground(.hidden)
            .background(PageBackground())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: submit).disabled(trimmed.isEmpty || isSaving)
                }
            }
        }
        .onAppear { isFocused = true }
        .feedbackHost()
        .presentationDetents([.height(210), .medium])
        .presentationDragIndicator(.visible)
    }

    private func submit() {
        guard !trimmed.isEmpty, !isSaving else { return }
        isSaving = true
        Task {
            if await save(trimmed) { dismiss() }
            isSaving = false
        }
    }
}
