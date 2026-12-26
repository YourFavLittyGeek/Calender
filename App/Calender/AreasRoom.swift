import SwiftUI
import Domain
import Application

/// Areas: the real categories as pages on a rotating wheel (drag to
/// spin, snaps to the front page, full name always readable),
/// projects as a grid of cards led by their next task,
/// routines as last-seven-days dots, and every open task grouped by
/// project with the same four swipe actions as Today. Projects and
/// areas are created here, as real records. The selected area is the
/// same state Today filters by.
struct AreasRoom: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selectedCategoryID: UUID?
    @State private var selectedProject: Project?
    @State private var showsNewProject = false
    @State private var showsNewArea = false
    @State private var showsManageAreas = false
    @State private var showsNewRoutine = false
    @State private var editingRoutine: Routine?
    /// Project groups the user folded in "All open tasks" (by group id);
    /// groups start expanded.
    @State private var collapsedGroups: Set<String> = []
    /// Wheel position in page units (continuous while dragging,
    /// snapped to a whole page on release). Page 0 is All, then the
    /// areas, then New. Mirrors `selectedCategoryID` except while
    /// the New page is frontmost (selection stays put).
    @State private var wheelPosition: Double = 0
    @State private var wheelDragStart: (position: Double, angle: Double)?

    private var selectedCategory: Domain.Category? { model.category(selectedCategoryID) }

    private var visibleProjects: [Project] {
        model.projects.filter { selectedCategoryID == nil || $0.categoryID == selectedCategoryID }
    }

    private var visibleRoutines: [Routine] {
        model.routines.filter { selectedCategoryID == nil || $0.categoryID == selectedCategoryID }
    }

    private var visibleTasks: [TaskRow] {
        model.openTasks.filter { row in
            selectedCategoryID == nil || row.task.categoryID == selectedCategoryID
                || model.project(row.task.projectID)?.categoryID == selectedCategoryID
        }
    }

    var body: some View {
        RoomFrame(title: "Areas") {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xxl) {
                    header
                    areaWheel
                    projectsSection
                    routinesSection
                    tasksSection
                }
                .padding(.horizontal, Spacing.screenInset)
                .padding(.top, Spacing.s)
                .padding(.bottom, Spacing.section)
            }
            .scrollIndicators(.hidden)
        }
        .sheet(item: $selectedProject) { project in
            ProjectDetailView(projectID: project.id)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsNewProject) {
            NewProjectSheet(categoryID: selectedCategoryID)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsNewArea) {
            NewAreaSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsNewRoutine) {
            RepetitionEditorSheet(
                target: .newRoutine(categoryID: selectedCategoryID)
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingRoutine) { routine in
            RepetitionEditorSheet(target: .routine(routine))
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsManageAreas) {
            NavigationStack {
                ManageAreasScreen()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsManageAreas = false }
                        }
                    }
            }
            .feedbackHost()
            .presentationDragIndicator(.visible)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(model.categories.count) areas · \(model.projects.count) projects · \(model.openTasks.count) open tasks")
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(Motion.number(reduceMotion: reduceMotion), value: model.openTasks.count)
            Text("Where your work lives.")
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
        }
    }

    // MARK: Area rail

    /// Open/done counts for one area (nil = all). A task counts toward
    /// its own area, or its project's area when it has none of its own —
    /// the same rule the task list below filters by.
    private func areaStats(_ categoryID: UUID?) -> (open: Int, progress: Double) {
        let rows = model.allTasks.filter { row in
            categoryID == nil || row.task.categoryID == categoryID
                || model.project(row.task.projectID)?.categoryID == categoryID
        }
        let done = rows.filter(\.task.isCompleted).count
        return (
            open: rows.count - done,
            progress: rows.isEmpty ? 0 : Double(done) / Double(rows.count)
        )
    }

    /// One page on the wheel: All, an area, or New.
    private struct WheelPage: Identifiable {
        let id: String
        let categoryID: UUID?
        let name: String
        let iconName: String
        let colorHex: String?
        let openCount: Int
        let isNew: Bool
    }

    private var wheelPages: [WheelPage] {
        var pages = [WheelPage(
            id: "all", categoryID: nil, name: "All areas",
            iconName: "square.stack.3d.up", colorHex: nil,
            openCount: areaStats(nil).open, isNew: false
        )]
        pages += model.categories.map { category in
            WheelPage(
                id: category.id.uuidString, categoryID: category.id,
                name: category.name, iconName: category.iconName,
                colorHex: category.colorHex,
                openCount: areaStats(category.id).open, isNew: false
            )
        }
        pages.append(WheelPage(
            id: "new", categoryID: nil, name: "New area",
            iconName: "plus", colorHex: nil, openCount: 0, isNew: true
        ))
        return pages
    }

    private var wheelFrontIndex: Int {
        min(max(Int(wheelPosition.rounded()), 0), wheelPages.count - 1)
    }

    private func wheelIndex(of categoryID: UUID?) -> Int {
        wheelPages.firstIndex { !$0.isNew && $0.categoryID == categoryID } ?? 0
    }

    /// The wheel (design A1, chosen 2026-12-26 after shelf names
    /// truncated on device; dashed ring removed same day — it
    /// read as dots): area pages only, soft shadows, one small
    /// tick under the front page. Drag rotates by finger angle,
    /// momentum + snap to the front page. The front card carries
    /// the full name, count and icon; side pages tilt and fade
    /// away. Rotating to New opens the new-area sheet and the
    /// wheel settles back on the selected area.
    private var areaWheel: some View {
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2,
                                 y: geo.size.height / 2 + Tuning.wheelCenterDrop)
            ZStack {
                ForEach(Array(wheelPages.enumerated()), id: \.element.id) { index, page in
                    wheelCard(page, index: index)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2 - 8)
                }
                // Front indicator: a quiet tick, nothing else.
                Capsule()
                    .fill(Color.ink.opacity(0.85))
                    .frame(width: Tuning.wheelTickWidth,
                           height: Tuning.wheelTickHeight)
                    .position(x: geo.size.width / 2,
                              y: geo.size.height / 2 - 8
                                  + Tuning.wheelCardHeight / 2
                                  + Tuning.wheelTickGap)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(wheelDrag(center: center))
        }
        .frame(height: Tuning.wheelHeight)
        .clipped()
        .appSensoryFeedback(.selection, trigger: wheelFrontIndex)
        .onAppear { wheelPosition = Double(wheelIndex(of: selectedCategoryID)) }
        .onChange(of: selectedCategoryID) { _, newValue in
            // Selection changed elsewhere (Today pills): follow,
            // unless the wheel itself just caused it.
            let target = Double(wheelIndex(of: newValue))
            if wheelDragStart == nil, abs(wheelPosition - target) > 0.01 {
                withAnimation(Motion.page(reduceMotion: reduceMotion)) {
                    wheelPosition = target
                }
            }
        }
        .onChange(of: model.categories.count) { _, _ in
            wheelPosition = min(wheelPosition, Double(wheelPages.count - 1))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(wheelAccessibilityLabel)
        .accessibilityHint("Swipe up or down to rotate between areas")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: rotateWheel(to: wheelFrontIndex + 1)
            case .decrement: rotateWheel(to: wheelFrontIndex - 1)
            @unknown default: break
            }
        }
        .accessibilityAction(named: "Manage Areas") { showsManageAreas = true }
        .accessibilityAction(named: "New Area") { showsNewArea = true }
    }

    private var wheelAccessibilityLabel: String {
        let page = wheelPages[wheelFrontIndex]
        if page.isNew { return "Areas wheel, New area" }
        return "Areas wheel, \(page.name), \(page.openCount) open tasks, selected"
    }

    @ViewBuilder
    private func wheelCard(_ page: WheelPage, index: Int) -> some View {
        let delta = Double(index) - wheelPosition
        let ad = abs(delta)
        if ad <= 2.6 {
            let step = Tuning.wheelStepDegrees * Double.pi / 180
            let x = sin(delta * step) * Tuning.wheelRadiusX
            let y = (1 - cos(delta * step)) * Tuning.wheelArcDrop
            let onCard: Color = page.colorHex.map(Color.onFill(hex:))
                ?? (page.isNew ? Color.secondaryText : Color.page)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if page.isNew {
                        Image(systemName: "plus")
                            .font(TypeScale.icon(20))
                    } else {
                        Text("\(page.openCount)")
                            .font(TypeScale.micro.weight(.bold))
                            .monospacedDigit()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(onCard.opacity(0.18), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    Image(systemName: page.iconName)
                        .font(TypeScale.icon(18))
                }
                Spacer(minLength: 0)
                Text(page.name)
                    .font(TypeScale.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Text(page.isNew ? "Tap to create" : "\(page.openCount) open")
                    .font(TypeScale.caption)
                    .monospacedDigit()
                    .opacity(0.85)
            }
            .foregroundStyle(onCard)
            .padding(12)
            .frame(width: Tuning.wheelCardWidth, height: Tuning.wheelCardHeight)
            .background {
                if page.isNew {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .fill(Color.card.opacity(0.5))
                } else if let hex = page.colorHex {
                    // Flat area color, unmodified in both themes so
                    // the onFill contrast maths holds (device fix).
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .fill(Color.fill(hex: hex))
                } else {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .fill(Color.ink)
                }
            }
            .overlay {
                if page.isNew {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(Color.hairlineStrong,
                                      style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                } else if index == wheelFrontIndex && reduceMotion {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(Color.ink, lineWidth: 2)
                } else {
                    // Clean edge: hairline highlight, no ring art.
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                }
            }
            .shadow(
                color: index == wheelFrontIndex && !page.isNew
                    ? (page.colorHex.map { Color.fill(hex: $0) } ?? Color.ink).opacity(0.32)
                    : .black.opacity(0.10),
                radius: index == wheelFrontIndex ? 18 : 9, y: 9
            )
            .scaleEffect(reduceMotion ? 1 - ad * 0.04 : 1 - ad * 0.12)
            .rotationEffect(.degrees(reduceMotion ? 0 : delta * Tuning.wheelTiltDegrees))
            .offset(x: x, y: y)
            .opacity(pow(max(0, 1 - ad / 3.4), 1.35))
            .zIndex(-ad)
            .onTapGesture { tapWheelPage(page, index: index) }
            .contextMenu { areaMenu }
        }
    }

    private func tapWheelPage(_ page: WheelPage, index: Int) {
        if index != wheelFrontIndex {
            rotateWheel(to: index)
        } else if page.isNew {
            showsNewArea = true
        } else if page.categoryID != nil {
            // Tapping the front area again clears back to All,
            // as the shelf did.
            rotateWheel(to: 0)
        }
    }

    /// Rotate to a page and select it. Landing on New opens the
    /// sheet instead and settles back on the current selection.
    private func rotateWheel(to index: Int) {
        let clamped = min(max(index, 0), wheelPages.count - 1)
        let page = wheelPages[clamped]
        withAnimation(Motion.page(reduceMotion: reduceMotion)) {
            wheelPosition = Double(clamped)
        }
        if page.isNew {
            showsNewArea = true
            withAnimation(Motion.page(reduceMotion: reduceMotion)) {
                wheelPosition = Double(wheelIndex(of: selectedCategoryID))
            }
        } else {
            select(page.categoryID)
        }
    }

    private func wheelDrag(center: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                // Vertical drags belong to the room's scroll view.
                if wheelDragStart == nil,
                   abs(value.translation.height) > abs(value.translation.width) * 1.4 {
                    return
                }
                let angle = atan2(value.location.x - center.x,
                                  center.y - value.location.y)
                if wheelDragStart == nil {
                    wheelDragStart = (wheelPosition, angle)
                }
                guard let start = wheelDragStart else { return }
                var delta = angle - start.angle
                // Unwrap across the ±π seam.
                if delta > .pi { delta -= 2 * .pi }
                if delta < -.pi { delta += 2 * .pi }
                let step = Tuning.wheelStepDegrees * Double.pi / 180
                // Finger clockwise (right at the top) brings the
                // previous page to the front.
                var position = start.position - delta / step
                let limit = Double(wheelPages.count - 1)
                if position < 0 { position *= Tuning.wheelRubberBand }
                if position > limit {
                    position = limit + (position - limit) * Tuning.wheelRubberBand
                }
                wheelPosition = position
            }
            .onEnded { value in
                guard wheelDragStart != nil else { return }
                wheelDragStart = nil
                // Momentum: a flick carries pages with it.
                let carry = reduceMotion ? 0
                    : -Double(value.velocity.width) / Tuning.wheelFlickDivisor
                rotateWheel(to: Int((wheelPosition + carry).rounded()))
            }
    }

    @ViewBuilder
    private var areaMenu: some View {
        Button("Manage Areas", systemImage: "slider.horizontal.3") {
            showsManageAreas = true
        }
        Button("New Area", systemImage: "plus") {
            showsNewArea = true
        }
    }

    private func select(_ categoryID: UUID?) {
        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
            selectedCategoryID = categoryID
        }
    }

    // MARK: Projects

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SectionHeader(
                    title: selectedCategory.map { "\($0.name) projects" } ?? "All projects",
                    detail: "\(visibleProjects.count)"
                )
                if selectedCategoryID != nil {
                    Button("Show all") { select(nil) }
                        .font(TypeScale.caption.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                        .accessibilityLabel("Show projects in all areas")
                }
            }

            if visibleProjects.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(TypeScale.icon(28))
                        .foregroundStyle(Color.secondaryText)
                    Text(model.projects.isEmpty ? "No projects yet"
                         : "No projects in \(selectedCategory?.name ?? "this area")")
                        .font(TypeScale.headline)
                    Text("A project gathers tasks, milestones and progress in one place.")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                        .multilineTextAlignment(.center)
                    Button("Create Project") { showsNewProject = true }
                        .buttonStyle(PrimaryPillButtonStyle())
                        .frame(minHeight: 44)
                    if selectedCategoryID != nil {
                        Button("Show all projects") { select(nil) }
                            .buttonStyle(.bordered)
                            .frame(minHeight: 44)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 158), spacing: 12)],
                    spacing: 12
                ) {
                    ForEach(Array(visibleProjects.enumerated()), id: \.element.id) { index, project in
                        ProjectCardView(project: project) {
                            selectedProject = project
                        }
                        .staggeredAppear(index: index)
                        .transition(reduceMotion ? AnyTransition.opacity
                                    : .opacity.combined(with: .scale(scale: 0.96)))
                    }
                    // Creating a project lives in the grid, where the
                    // eye already is, not in a button row above it.
                    Button {
                        showsNewProject = true
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "plus")
                                .font(TypeScale.icon(22))
                            Text(selectedCategory.map { "New Project in \($0.name)" } ?? "New Project")
                                .font(TypeScale.subhead.weight(.medium))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                        .foregroundStyle(Color.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 132)
                        .background(
                            Color.card.opacity(0.5),
                            in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                                .strokeBorder(
                                    Color.hairlineStrong,
                                    style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                                )
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New Project")
                }
                // Rebuild the grid per selection: a lazy grid reusing
                // card identities across a filter change can keep
                // showing the previous area's cards.
                .id(selectedCategoryID)
                .animation(Motion.smooth(reduceMotion: reduceMotion), value: visibleProjects.map(\.id))
            }
        }
    }

    // MARK: Routines

    private var routinesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SectionHeader(title: "Routines", detail: "\(visibleRoutines.count)")
                Button {
                    showsNewRoutine = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(TypeScale.caption.weight(.semibold))
                        Text("New Routine")
                            .font(TypeScale.caption.weight(.semibold))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("new-routine")
                .accessibilityLabel(
                    selectedCategory.map { "New routine in \($0.name)" }
                        ?? "New routine"
                )
            }
            if visibleRoutines.isEmpty {
                Text("No routines\(selectedCategory.map { " in \($0.name)" } ?? "").")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.vertical, 4)
                Button("Create Routine") { showsNewRoutine = true }
                    .buttonStyle(PrimaryPillButtonStyle())
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("create-routine-empty")
            }
            ForEach(visibleRoutines) { routine in
                RoutineCardView(routine: routine) {
                    editingRoutine = routine
                }
                .contextMenu {
                    Button("Edit Routine", systemImage: "repeat") {
                        editingRoutine = routine
                    }
                    Button("New Routine", systemImage: "plus") {
                        showsNewRoutine = true
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: visibleRoutines.map(\.id))
    }

    // MARK: All open tasks

    /// Open tasks grouped under their project, in project order, with
    /// unfiled tasks last. Order inside a group is the list's own.
    private struct TaskGroup: Identifiable {
        let id: String
        let title: String
        let rows: [TaskRow]
    }

    private var taskGroups: [TaskGroup] {
        var groups: [TaskGroup] = []
        for project in model.projects {
            let rows = visibleTasks.filter { $0.task.projectID == project.id }
            if !rows.isEmpty {
                groups.append(TaskGroup(id: project.id.uuidString, title: project.title, rows: rows))
            }
        }
        let filed = Set(groups.flatMap { $0.rows.map(\.id) })
        let unfiled = visibleTasks.filter { !filed.contains($0.id) }
        if !unfiled.isEmpty {
            groups.append(TaskGroup(id: "no-project", title: "No project", rows: unfiled))
        }
        return groups
    }

    private var tasksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: selectedCategory.map { "Open tasks in \($0.name)" } ?? "All open tasks",
                detail: "\(visibleTasks.count)"
            )
            if visibleTasks.isEmpty {
                Text("No open tasks\(selectedCategoryID == nil ? "" : " in this area"). Tap + to add one.")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.vertical, 8)
            } else {
                ForEach(taskGroups) { group in
                    taskGroup(group)
                }
            }
        }
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: visibleTasks.map(\.id))
    }

    @ViewBuilder
    private func taskGroup(_ group: TaskGroup) -> some View {
        let isCollapsed = collapsedGroups.contains(group.id)
        Button {
            withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                if isCollapsed {
                    collapsedGroups.remove(group.id)
                } else {
                    collapsedGroups.insert(group.id)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(TypeScale.caption.weight(.light))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                Text(group.title)
                    .font(TypeScale.subhead.weight(.semibold))
                    .lineLimit(1)
                Text("\(group.rows.count)")
                    .font(TypeScale.caption)
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.ink)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isCollapsed ? "Show \(group.title) tasks" : "Hide \(group.title) tasks"
        )
        if !isCollapsed {
            ForEach(group.rows) { row in
                // The same four swipe actions as Today, same settings
                // and undo; the group header is the project context,
                // so the card drops its project tag.
                TaskCardView(row: row, showsProject: false, swipeEnabled: true)
                    .transition(.opacity)
            }
        }
    }
}

// MARK: - Project card

struct ProjectCardView: View {
    @Environment(AppModel.self) private var model
    let project: Project
    let action: () -> Void

    private var tasks: [TaskRow] { model.tasks(inProject: project.id) }
    private var doneCount: Int { tasks.filter(\.task.isCompleted).count }
    private var progress: Double { model.progress(of: project) }
    private var nextMilestone: Milestone? {
        model.milestones(inProject: project.id)
            .filter { !$0.isCompleted }
            .sorted { ($0.targetDay?.daysSinceEpoch ?? .max) < ($1.targetDay?.daysSinceEpoch ?? .max) }
            .first
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                            .fill(Color.fill(hex: project.colorHex).opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: "folder")
                            .font(TypeScale.icon(16))
                            .foregroundStyle(Color.text(hex: project.colorHex))
                    }
                    Spacer()
                    ProgressRing(
                        progress: progress,
                        color: Color.fill(hex: project.colorHex),
                        size: 42, lineWidth: 3,
                        label: "\(Int((progress * 100).rounded()))%"
                    )
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(project.title)
                        .font(TypeScale.headline)
                        .foregroundStyle(Color.ink)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    Text(subtitle)
                        .font(TypeScale.caption)
                        .foregroundStyle(Color.secondaryText)
                        .monospacedDigit()
                    // The next task leads: it is what the project needs
                    // from you. No next task on an unfinished project
                    // is a stalled project, and says so in amber.
                    if let next = tasks.first(where: { !$0.task.isCompleted }) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Image(systemName: "arrow.right")
                                .font(TypeScale.caption.weight(.light))
                                .foregroundStyle(Color.text(hex: project.colorHex))
                            Text(next.task.title)
                                .font(TypeScale.body.weight(.medium))
                                .foregroundStyle(Color.ink)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(.top, 2)
                    } else if project.status != .completed {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.milestone)
                                .frame(width: 7, height: 7)
                            Text("No next task")
                                .font(TypeScale.subhead)
                                .foregroundStyle(Color.secondaryText)
                        }
                        .padding(.top, 2)
                    }
                    if model.dependencies.contains(where: { dependency in
                        tasks.contains { $0.id == dependency.taskID }
                    }) {
                        TagPill(text: "Deps", systemImage: "link")
                    }
                    if let milestone = nextMilestone {
                        HStack(spacing: 4) {
                            Image(systemName: "diamond")
                                .font(TypeScale.micro.weight(.light))
                            Text(milestone.title).lineLimit(1)
                            if let day = milestone.targetDay {
                                Text("· \(day.shortText)").monospacedDigit()
                            }
                        }
                        .font(TypeScale.caption.weight(.medium))
                        .foregroundStyle(Color.milestone)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.milestone.opacity(0.12), in: Capsule())
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(Spacing.cardPadding)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardSurface(radius: Radius.card)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = ["\(project.title), \(doneCount) of \(tasks.count) tasks done"]
        if let next = tasks.first(where: { !$0.task.isCompleted }) {
            parts.append("next: \(next.task.title)")
        } else if project.status != .completed {
            parts.append("no next task")
        }
        if let milestone = nextMilestone {
            parts.append("next milestone: \(milestone.title)")
        }
        return parts.joined(separator: ", ")
    }

    private var subtitle: String {
        var parts: [String] = []
        if let category = model.category(project.categoryID) {
            parts.append(category.name)
        }
        parts.append("\(doneCount)/\(tasks.count) tasks")
        if project.status != .active {
            parts.append(project.status == .onHold ? "On hold" : "Completed")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Routine card

struct RoutineCardView: View {
    @Environment(AppModel.self) private var model
    let routine: Routine
    /// Opens the repetition editor for this routine.
    var action: (() -> Void)? = nil

    private var streak: Int { model.routineStreaks[routine.id] ?? 0 }
    private var nextOccurrence: CalendarOccurrence? {
        model.occurrenceRows.first {
            $0.owner.kind == .routine && $0.owner.id == routine.id
                && $0.effectiveDate >= Date() && !$0.isCompleted
        }
    }

    /// The last seven days, today rightmost: filled when an occurrence
    /// of this routine was completed that day. Counted from the same
    /// loaded occurrences the streak uses (effective day, so a moved
    /// occurrence counts where it landed), so the dots and the streak
    /// can never disagree about the data — only about what they show.
    private var weekDots: [Bool] {
        let completedDays = Set(
            model.occurrenceRows
                .filter {
                    $0.owner.kind == .routine && $0.owner.id == routine.id && $0.isCompleted
                }
                .map { LocalDay(containing: $0.effectiveDate, in: .current) }
        )
        return (0..<7).map { offset in
            completedDays.contains(model.todayDay.adding(days: offset - 6))
        }
    }

    /// The bookmark ribbon's color: the routine's area (its spine
    /// color), or the milestone amber when it has no area.
    private var ribbonColor: Color {
        model.category(routine.categoryID).map { Color.fill(hex: $0.colorHex) }
            ?? Color.milestone
    }

    var body: some View {
        Button {
            action?()
        } label: {
            card
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(routine.title), \(detail), completed \(weekDots.filter { $0 }.count) of the last 7 days"
                + (streak > 0 ? ", \(streak) day streak" : "")
                + ". Tap to edit."
        )
    }

    private var card: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                    .fill(Color.pill)
                    .frame(width: 34, height: 34)
                Image(systemName: "repeat")
                    .font(TypeScale.icon(15))
                    .foregroundStyle(
                        model.category(routine.categoryID).map { Color.text(hex: $0.colorHex) } ?? Color.ink
                    )
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(routine.title).font(TypeScale.body.weight(.medium))
                Text(detail)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 4) {
                    ForEach(Array(weekDots.enumerated()), id: \.offset) { _, done in
                        Circle()
                            .fill(done ? Color.milestone : Color.pill)
                            .frame(width: 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
                if streak > 0 {
                    Text("\(streak) day streak")
                        .font(TypeScale.caption)
                        .foregroundStyle(Color.secondaryText)
                        .monospacedDigit()
                }
            }
        }
        // Extra leading room is the bookmark's margin: the ribbon
        // hangs there, clear of the icon and title.
        .padding(.leading, 40)
        .padding(.trailing, Spacing.cardPadding)
        .padding(.vertical, Spacing.cardPadding)
        .cardSurface(radius: Radius.card)
        .overlay(alignment: .topLeading) {
            BookmarkRibbon()
                .fill(ribbonColor)
                .frame(width: 18, height: 30)
                .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
                .padding(.leading, 13)
                .accessibilityHidden(true)
        }
        .accessibilityHidden(true)
    }

    private var detail: String {
        var parts = [scheduleText]
        if let next = nextOccurrence {
            let day = LocalDay(containing: next.effectiveDate, in: .current)
            parts.append(day == model.todayDay
                ? "Today \(next.effectiveDate.timeText)"
                : "\(day.shortText), \(next.effectiveDate.timeText)")
        }
        if let estimate = routine.estimatedDuration {
            parts.append(durationText(estimate))
        }
        return parts.joined(separator: " · ")
    }

    private var scheduleText: String {
        // The editor's own summary, so the card and the editor can
        // never describe the same rule differently. The current
        // version's rule is the one in effect.
        let plan = routine.schedule?.version(on: model.todayDay)?.plan
            ?? routine.schedule?.versions.last?.plan
        guard let plan else { return "Stopped" }
        return RepetitionDraft.summary(of: plan.rule, start: plan.start)
    }

}

/// A bookmark ribbon: a strip hanging from the card's top edge,
/// ending in the classic V notch. Decorative — the routine's area
/// is already named in its accessibility label's detail.
private struct BookmarkRibbon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 7))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Project detail

/// A project up close, opened like a book chapter: spine-color band,
/// Didot title, "page x of y" progress, its tasks (completable here),
/// milestones as chapter marks, and the dependency-link panel with
/// real validation.
struct ProjectDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let projectID: UUID
    @State private var showsAddTask = false
    @State private var newMilestoneTitle = ""
    @State private var milestoneHasDay = false
    @State private var milestoneDay = Date()
    @State private var sourceTaskID: UUID?
    @State private var targetTaskID: UUID?
    @State private var linkMessage: String?
    @State private var linkIsError = false
    @State private var isLinking = false

    private var project: Project? { model.project(projectID) }
    private var tasks: [TaskRow] { model.tasks(inProject: projectID) }
    private var milestones: [Milestone] { model.milestones(inProject: projectID) }
    private var projectDependencies: [TaskDependency] {
        let ids = Set(tasks.map(\.id))
        return model.dependencies.filter { ids.contains($0.taskID) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let project {
                    VStack(alignment: .leading, spacing: 22) {
                        header(project)
                        tasksSection(project)
                        milestonesSection
                        dependencyPanel
                    }
                    .padding(Spacing.screenInset)
                    .padding(.bottom, Spacing.screenInset)
                } else {
                    ContentUnavailableView(
                        "Project not found", systemImage: "folder",
                        description: Text("It may have been moved to Trash.")
                    )
                    .padding(.top, 60)
                }
            }
            .background(Color.page.ignoresSafeArea())
            .navigationTitle(project?.title ?? "Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showsAddTask) {
            AddTaskSheet(plansToday: false, projectID: projectID, categoryID: project?.categoryID)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        // Focus opens over the rooms, so make way for it.
        .onChange(of: model.focusSession?.id) { _, started in
            if started != nil { dismiss() }
        }
        .feedbackHost()
    }

    /// Book-chapter opening: the area's spine color as a band across
    /// the top, the project title set large in Didot, an ornament
    /// rule, then progress as "page x of y" over a thin bar. Tasks,
    /// milestones and dependencies follow below, unchanged.
    private func header(_ project: Project) -> some View {
        let progress = model.progress(of: project)
        let done = tasks.filter(\.task.isCompleted).count
        let category = model.category(project.categoryID)
        // Spine color: the area's, falling back to the project's own.
        let spineHex = category?.colorHex ?? project.colorHex
        let spineColor = Color.fill(hex: spineHex)
        return VStack(spacing: 0) {
            // The spine-color band: area name in tracked caps, status
            // (when not active) at the trailing end.
            HStack(spacing: 7) {
                Image(systemName: category?.iconName ?? "folder")
                    .font(TypeScale.caption.weight(.light))
                Text((category?.name ?? "No area").uppercased())
                    .font(TypeScale.micro)
                    .tracking(1.8)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if project.status != .active {
                    Text((project.status == .onHold ? "On hold" : "Completed").uppercased())
                        .font(TypeScale.micro)
                        .tracking(1.8)
                        .lineLimit(1)
                } else {
                    Image(systemName: "diamond")
                        .font(TypeScale.micro.weight(.light))
                }
            }
            .foregroundStyle(Color.onFill(hex: spineHex))
            .padding(.horizontal, 18)
            .frame(minHeight: 36)
            .background(
                spineColor,
                in: UnevenRoundedRectangle(
                    topLeadingRadius: Radius.card, bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0, topTrailingRadius: Radius.card,
                    style: .continuous
                )
            )
            .accessibilityElement(children: .combine)

            VStack(spacing: 10) {
                // Didot ships with iOS; if unavailable the system font
                // substitutes (same convention as Today's desk page).
                Text(project.title)
                    .font(TypeScale.roomTitle)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                if !project.summary.isEmpty {
                    Text(project.summary)
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                        .multilineTextAlignment(.center)
                }
                // Ornament rule: hairline, diamond, hairline.
                HStack(spacing: 8) {
                    Capsule().fill(Color.hairlineStrong).frame(height: 1)
                    Image(systemName: "diamond.fill")
                        .font(TypeScale.icon(7))
                        .foregroundStyle(spineColor)
                    Capsule().fill(Color.hairlineStrong).frame(height: 1)
                }
                .frame(maxWidth: 180)
                .accessibilityHidden(true)

                if tasks.isEmpty {
                    Text("No tasks yet")
                        .font(TypeScale.micro)
                        .tracking(1.4)
                        .foregroundStyle(Color.secondaryText)
                } else {
                    Text("Page \(done) of \(tasks.count) · \(Int((progress * 100).rounded()))%")
                        .font(TypeScale.caption.weight(.semibold))
                        .tracking(1.2)
                        .foregroundStyle(Color.secondaryText)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(Motion.number(reduceMotion: reduceMotion), value: done)
                        .accessibilityLabel(
                            "\(done) of \(tasks.count) tasks done, \(Int((progress * 100).rounded())) percent"
                        )
                    // Thin progress bar in the spine color.
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.pill)
                            Capsule()
                                .fill(spineColor)
                                .frame(width: geometry.size.width * max(0, min(1, progress)))
                        }
                    }
                    .frame(height: 3)
                    .animation(Motion.number(reduceMotion: reduceMotion), value: progress)
                    .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Spacing.screenInset)
            .padding(.top, 22)
            .padding(.bottom, 20)
        }
        .cardSurface(radius: Radius.card)
    }

    private func tasksSection(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(title: "Tasks", detail: "\(tasks.count)")
                Button {
                    showsAddTask = true
                } label: {
                    Label("Add Task", systemImage: "plus")
                        .font(TypeScale.subhead.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if tasks.isEmpty {
                Text("No tasks in this project yet. Add the first one, or type #\(project.title) in quick capture.")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } else {
                ForEach(tasks) { row in
                    TaskCardView(row: row, showsProject: false)
                }
            }
        }
    }

    private var milestonesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Milestones", detail: "\(milestones.filter(\.isCompleted).count)/\(milestones.count)")
            ForEach(Array(milestones.enumerated()), id: \.element.id) { index, milestone in
                HStack(spacing: 4) {
                    Button {
                        Task { await model.setMilestoneCompleted(milestone, !milestone.isCompleted) }
                    } label: {
                        AnimatedCheckbox(isDone: milestone.isCompleted, color: Color.milestone)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        milestone.isCompleted ? "Reopen \(milestone.title)" : "Complete \(milestone.title)"
                    )
                    // Chapter mark: diamond over its roman numeral,
                    // filled once the chapter is reached (completed).
                    VStack(spacing: 2) {
                        Image(systemName: milestone.isCompleted ? "diamond.fill" : "diamond")
                            .font(TypeScale.caption.weight(.light))
                            .foregroundStyle(Color.milestone)
                        Text(romanNumeral(index + 1))
                            .font(TypeScale.display(14))
                            .tracking(1)
                            .foregroundStyle(
                                milestone.isCompleted ? Color.secondaryText : Color.milestone
                            )
                    }
                    .frame(minWidth: 36)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(milestone.title)
                            .font(TypeScale.body.weight(.medium))
                            .strikethrough(milestone.isCompleted)
                            .foregroundStyle(milestone.isCompleted ? Color.secondaryText : Color.ink)
                        if let day = milestone.targetDay {
                            Text(day.text)
                                .font(TypeScale.caption)
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .cardSurface(radius: Radius.card)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    TextField("New milestone", text: $newMilestoneTitle)
                        .textFieldStyle(.roundedBorder)
                        .frame(minHeight: 44)
                    Button("Add") {
                        let title = newMilestoneTitle.trimmingCharacters(in: .whitespaces)
                        guard !title.isEmpty else { return }
                        let day = milestoneHasDay
                            ? LocalDay(containing: milestoneDay, in: .current) : nil
                        newMilestoneTitle = ""
                        Task {
                            _ = await model.createMilestone(
                                projectID: projectID, title: title, targetDay: day
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(newMilestoneTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    .frame(minHeight: 44)
                }
                Toggle("Target day", isOn: $milestoneHasDay)
                    .font(TypeScale.subhead)
                if milestoneHasDay {
                    DatePicker("Target day", selection: $milestoneDay, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                }
            }
            .padding(Spacing.cardPadding)
            .cardSurface(radius: Radius.card)
        }
    }

    /// Roman numeral for a milestone's chapter mark (I, II, III…).
    private func romanNumeral(_ value: Int) -> String {
        let table: [(Int, String)] = [
            (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"),
            (100, "C"), (90, "XC"), (50, "L"), (40, "XL"),
            (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")
        ]
        var remaining = max(1, value)
        var result = ""
        for (amount, symbol) in table {
            while remaining >= amount {
                result += symbol
                remaining -= amount
            }
        }
        return result
    }

    // MARK: Dependency panel

    private var dependencyPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Dependencies")
            Text("Link a task to one it waits for. Circles, duplicates and links to its own subtasks are refused, with the reason shown here.")
                .font(TypeScale.callout)
                .foregroundStyle(Color.secondaryText)

            if tasks.count < 2 {
                Text("Add at least two tasks to this project to link them.")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } else {
                Picker("Task", selection: $sourceTaskID) {
                    Text("Choose a task").tag(UUID?.none)
                    ForEach(tasks) { row in
                        Text(row.task.title).tag(UUID?.some(row.id))
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down")
                        .foregroundStyle(Color.secondaryText)
                    Text("waits for")
                        .font(TypeScale.subhead)
                        .foregroundStyle(Color.secondaryText)
                }
                Picker("Waits for", selection: $targetTaskID) {
                    Text("Choose a task").tag(UUID?.none)
                    ForEach(tasks) { row in
                        Text(row.task.title).tag(UUID?.some(row.id))
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)

                Button {
                    link()
                } label: {
                    HStack {
                        if isLinking { ProgressView() }
                        Text("Validate and Link")
                            .font(TypeScale.body.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PrimaryPillButtonStyle())
                .disabled(sourceTaskID == nil || targetTaskID == nil || isLinking)
            }

            if let linkMessage {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: linkIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(linkIsError ? Color.overdue : Color.ink)
                    Text(linkMessage).font(TypeScale.callout)
                    Spacer(minLength: 0)
                }
                .padding(Spacing.cardPadding)
                .background(Color.card, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(linkIsError ? Color.overdue.opacity(0.5) : Color.hairline, lineWidth: 1)
                }
                .transition(reduceMotion ? AnyTransition.opacity
                                : .opacity.combined(with: .move(edge: .top)))
            }

            ForEach(projectDependencies) { dependency in
                HStack(spacing: 8) {
                    Image(systemName: "link").foregroundStyle(Color.secondaryText)
                    Text("\(title(of: dependency.taskID)) waits for \(title(of: dependency.dependsOnTaskID))")
                        .font(TypeScale.subhead)
                    Spacer(minLength: 0)
                    Button {
                        Task { await model.removeDependency(dependency) }
                    } label: {
                        Image(systemName: "trash")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.overdue)
                    .accessibilityLabel("Remove link from \(title(of: dependency.taskID))")
                }
                .padding(.horizontal, 12)
                .cardSurface(radius: Radius.card)
            }
        }
        .padding(Spacing.cardPadding)
        .cardSurface(radius: Radius.card)
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: linkMessage)
    }

    private func title(of taskID: UUID) -> String {
        model.taskRow(taskID)?.task.title ?? "A task"
    }

    private func link() {
        guard let sourceTaskID, let targetTaskID, !isLinking else { return }
        isLinking = true
        Task {
            let problem = await model.addDependency(of: sourceTaskID, on: targetTaskID)
            isLinking = false
            withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                linkIsError = problem != nil
                linkMessage = problem
                    ?? "\(title(of: sourceTaskID)) now waits for \(title(of: targetTaskID))."
            }
            if problem == nil {
                self.sourceTaskID = nil
                self.targetTaskID = nil
            }
        }
    }
}

// MARK: - Creating projects and areas

struct ColorChoiceRow: View {
    @Binding var selectedHex: String

    /// Colors offered for a new project or area. The stored value is the
    /// hex; text in that color gets its contrast partner from the design
    /// system.
    private var choices: [(name: String, hex: String)] {
        [
            ("Blue", "#2563EB"), ("Violet", "#7C3AED"), ("Green", "#10B981"),
            ("Teal", "#0891B2"), ("Amber", "#D97706"), ("Orange", "#EA580C"),
            ("Pink", "#EC4899"), ("Slate", "#64748B")
        ]
    }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(choices, id: \.hex) { choice in
                Button {
                    selectedHex = choice.hex
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.fill(hex: choice.hex))
                            .frame(width: 30, height: 30)
                        if selectedHex == choice.hex {
                            Image(systemName: "checkmark")
                                .font(TypeScale.caption.weight(.bold))
                                .foregroundStyle(Color.onFill(hex: choice.hex))
                        }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.name)
                .accessibilityAddTraits(selectedHex == choice.hex ? .isSelected : [])
            }
        }
    }
}

struct NewProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var categoryID: UUID?
    @State private var colorHex = "#2563EB"
    @State private var isSaving = false
    @FocusState private var isFocused: Bool

    init(categoryID: UUID?) {
        _categoryID = State(initialValue: categoryID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Project name", text: $title)
                        .focused($isFocused)
                        .accessibilityIdentifier("project-title")
                }
                Section("Area") {
                    Picker("Area", selection: $categoryID) {
                        Text("No area").tag(UUID?.none)
                        ForEach(model.categories) { category in
                            Text(category.name).tag(UUID?.some(category.id))
                        }
                    }
                    .pickerStyle(.menu)
                }
                Section("Color") {
                    ColorChoiceRow(selectedHex: $colorHex)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.page.ignoresSafeArea())
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                }
            }
        }
        .onAppear { isFocused = true }
        .feedbackHost()
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            let saved = await model.createProject(
                title: title.trimmingCharacters(in: .whitespaces),
                categoryID: categoryID, colorHex: colorHex
            )
            isSaving = false
            if saved { dismiss() }
        }
    }
}

struct NewAreaSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var colorHex = "#10B981"
    @State private var iconName = "tag"
    @State private var isSaving = false
    @FocusState private var isFocused: Bool

    private let icons = ["tag", "briefcase", "person", "house", "book", "heart", "star", "leaf"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Area name", text: $name)
                        .focused($isFocused)
                        .accessibilityIdentifier("area-name")
                } footer: {
                    Text("Areas are the categories tasks, projects and routines are filed under. Type @\(name.isEmpty ? "Name" : name) in quick capture to use it.")
                }
                Section("Color") {
                    ColorChoiceRow(selectedHex: $colorHex)
                }
                Section("Icon") {
                    HStack(spacing: 8) {
                        ForEach(icons, id: \.self) { icon in
                            Button {
                                iconName = icon
                            } label: {
                                Image(systemName: icon)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .background(
                                        Color.pill,
                                        in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                                    )
                                    .overlay {
                                        if iconName == icon {
                                            RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                                                .strokeBorder(Color.ink, lineWidth: 1.5)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(icon)
                            .accessibilityAddTraits(iconName == icon ? .isSelected : [])
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.page.ignoresSafeArea())
            .navigationTitle("New Area")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                }
            }
        }
        .onAppear { isFocused = true }
        .feedbackHost()
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            let saved = await model.createCategory(
                name: name.trimmingCharacters(in: .whitespaces),
                colorHex: colorHex, iconName: iconName
            )
            isSaving = false
            if saved { dismiss() }
        }
    }
}
