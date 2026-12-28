import SwiftUI
import Domain
import Application

/// Areas flow (flow mockup): the areas as pages on a wheel with
/// equal linear pitch — drag 1:1, rubber-band past the ends, a
/// flick carries pages, snap to the front page. Under it, the
/// front area's recent projects as compact tiles (title top-left,
/// small ring top-right, % centred and nothing else). Pressing
/// the front page opens that area's projects as a list; pressing
/// a project (tile or row) opens its tasks with the usual four
/// automatic swipe actions, and the + then adds to it. The selected area is the same state Today filters by.
struct AreasRoom: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selectedCategoryID: UUID?
    /// A new value closes whatever is open: Areas was tapped in the bar.
    var home = 0
    /// What the + adds here: a project in the area shown, a task in the
    /// open project, or an area on the New page.
    @Binding var addChoice: AddChoice
    @State private var openedRoute: AreasRoute?
    /// The project opened from an area's list.
    @State private var listedProjectID: UUID?
    @State private var showsNewArea = false
    @State private var showsManageAreas = false
    /// The page the wheel came to rest on. Page 0 is All, then the
    /// areas, then New. Mirrors `selectedCategoryID` except on the New
    /// page (selection stays put). Turning is the wheel's own business,
    /// so nothing here is drawn again while it moves.
    @State private var landed = 0
    @State private var openCounts = OpenCounts()

    var body: some View {
        RoomFrame(title: "Areas") {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    if !Look.isGlow {
                        Text("Rotate · tap front page to open")
                            .font(TypeScale.subhead)
                            .foregroundStyle(Color.secondaryText)
                    }
                    AreaWheel(
                        pages: wheelPages, start: wheelIndex(of: selectedCategoryID), landed: $landed,
                        open: openWheelPage,
                        showsManageAreas: $showsManageAreas, showsNewArea: $showsNewArea
                    )
                    .padding(.horizontal, -Spacing.screenInset)
                    // A view of its own: turning the wheel draws it
                    // again only when another page comes to the front.
                    RecentProjects(
                        categoryID: frontPage.categoryID,
                        areaName: frontPage.isNew ? nil : frontPage.name,
                        openedRoute: $openedRoute
                    )
                }
                .padding(.horizontal, Spacing.screenInset)
                .padding(.top, Spacing.s)
                .padding(.bottom, Spacing.section)
            }
            .scrollIndicators(.hidden)
            .scrollsToTop(on: home)
            // Inside RoomFrame's stack, or the destination
            // never registers.
            .navigationDestination(item: $openedRoute) { route in
                switch route {
                case .area(let categoryID):
                    AreaProjectsScreen(categoryID: categoryID, openedProjectID: $listedProjectID)
                case .project(let projectID):
                    ProjectDetailView(projectID: projectID, embedded: true)
                }
            }
        }
        .onChange(of: landed) { _, index in
            // Landing on New selects nothing.
            let page = wheelPage(at: index)
            if !page.isNew { select(page.categoryID) }
        }
        // Changed elsewhere (Today's pills): the wheel follows.
        .onChange(of: selectedCategoryID) { _, area in
            let index = wheelIndex(of: area)
            if index != landed { landed = index }
        }
        .onChange(of: home) { openedRoute = nil }
        .onChange(of: openedRoute) { _, route in
            if route == nil { listedProjectID = nil }
        }
        .onChange(of: currentAddChoice, initial: true) { _, choice in addChoice = choice }
        .sheet(isPresented: $showsNewArea) {
            NewAreaSheet()
                .presentationDetents([.medium, .large])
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

    private var currentAddChoice: AddChoice {
        switch openedRoute {
        case .project(let id): .task(project: id)
        case .area(let area):
            listedProjectID.map { AddChoice.task(project: $0) } ?? AddChoice.project(area: area)
        case nil: frontPage.isNew ? .area : .project(area: frontPage.categoryID)
        }
    }

    // MARK: Recent projects of the front area

    private var frontPage: WheelPage { wheelPage(at: landed) }

    // MARK: Wheel

    /// Open counts per area, worked out once per change of the data.
    @MainActor
    private final class OpenCounts {
        private var revision = -1
        private var counts: [UUID: Int] = [:]

        /// A task counts toward its own area, and its project's area.
        func count(_ categoryID: UUID?, in model: AppModel) -> Int {
            guard let categoryID else { return model.openTasks.count }
            if revision != model.revision {
                revision = model.revision
                counts = [:]
                for row in model.openTasks {
                    let areas = Set([
                        row.task.categoryID, model.project(row.task.projectID)?.categoryID
                    ].compactMap { $0 })
                    for area in areas { counts[area, default: 0] += 1 }
                }
            }
            return counts[categoryID] ?? 0
        }
    }

    private func areaOpenCount(_ categoryID: UUID?) -> Int {
        openCounts.count(categoryID, in: model)
    }

    private var wheelPageCount: Int { model.categories.count + 2 }

    private var wheelPages: [WheelPage] {
        (0..<wheelPageCount).map(wheelPage(at:))
    }

    /// Page 0 is all areas, the last one makes a new area.
    private func wheelPage(at index: Int) -> WheelPage {
        if index == 0 {
            return WheelPage(
                id: "all", categoryID: nil, name: "All areas",
                iconName: Glyph.rooms, colorHex: nil,
                openCount: areaOpenCount(nil), isNew: false
            )
        }
        guard index <= model.categories.count else {
            return WheelPage(
                id: "new", categoryID: nil, name: "New area",
                iconName: "plus", colorHex: nil, openCount: 0, isNew: true
            )
        }
        let category = model.categories[index - 1]
        return WheelPage(
            id: category.id.uuidString, categoryID: category.id,
            name: category.name, iconName: category.iconName,
            colorHex: category.colorHex,
            openCount: areaOpenCount(category.id), isNew: false, category: category
        )
    }

    private func wheelIndex(of categoryID: UUID?) -> Int {
        model.categories.firstIndex { $0.id == categoryID }.map { $0 + 1 } ?? 0
    }

    private func openWheelPage(_ page: WheelPage) {
        if page.isNew {
            showsNewArea = true
        } else {
            // Pressing the front area opens its projects list.
            select(page.categoryID)
            openedRoute = .area(page.categoryID)
        }
    }

    private func select(_ categoryID: UUID?) {
        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
            selectedCategoryID = categoryID
        }
    }
}

/// One page on the wheel: All, an area, or New.
private struct WheelPage: Identifiable, Equatable {
    let id: String
    let categoryID: UUID?
    let name: String
    let iconName: String
    let colorHex: String?
    let openCount: Int
    let isNew: Bool
    /// Nil for All and New.
    var category: Domain.Category?
}

/// The areas as pages that turn past the front. Equal linear pitch (88pt)
/// with 116×148 cards in a 192pt band: each neighbour's exposed strip is
/// the same width on both sides of the front card, at rest and moving.
///
/// It is a scroll view, so the finger, the momentum and catching it while
/// it still turns are the system's. Tilt, size and fade follow from where
/// a card is (`visualEffect`), without drawing any view again. Only when
/// another page comes to the front do the two cards swap their order.
private struct AreaWheel: View {
    let pages: [WheelPage]
    /// Where it stands when it appears.
    let start: Int
    @Binding var landed: Int
    let open: (WheelPage) -> Void
    @Binding var showsManageAreas: Bool
    @Binding var showsNewArea: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition()
    /// The page nearest to the middle, also while turning.
    @State private var front = 0
    @State private var isRunningOut = false
    @State private var place = WheelPlace()
    @State private var hasAppeared = false

    var body: some View {
        turning
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityHint("Swipe up or down to rotate between areas. Double tap to open the front area.")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: landed = clamped(landed + 1)
                case .decrement: landed = clamped(landed - 1)
                @unknown default: break
                }
            }
            .accessibilityAction { openLanded() }
            .accessibilityAction(named: "Open") { openLanded() }
            // One menu for the wheel, about the area in front: a menu in each
            // card would make the wheel heavier to turn.
            .areaMenu(pages[clamped(landed)].category, radius: Look.isGlow ? 30 : 18, spot: Self.frontSpot, extra: [
                HoldMenuItem("New Area…", "plus.square.on.square") { showsNewArea = true },
                HoldMenuItem("Manage Areas", "slider.horizontal.3") { showsManageAreas = true }
            ])
    }

    /// Where the front card stands in the wheel.
    private static let frontSpot = HoldMenuSpot(width: Tuning.wheelCardWidth, height: Tuning.wheelCardHeight, y: -10)

    // In parts, because the compiler gives up on one long expression.
    private var turning: some View {
        GeometryReader { geometry in
            scroller(width: geometry.size.width)
        }
        .frame(height: Tuning.wheelHeight)
        .overlay { tick }
        .appSensoryFeedback(.selection, trigger: front)
        // Just before it stands still, the list below already follows.
        .task(id: WaitsFor(front: front, isRunningOut: isRunningOut)) {
            await followFront()
        }
        .onAppear { stand() }
        .onChange(of: landed) { _, index in
            // Set from outside, not by coming to rest.
            if index != front { turn(to: index) }
        }
    }

    private func scroller(width: CGFloat) -> some View {
        let pitch: CGFloat = Tuning.wheelPitch
        return ScrollView(.horizontal) {
            row(width: width)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(RestsOnPage(pitch: pitch, place: place))
        .scrollPosition($position)
        .onScrollGeometryChange(for: Int.self) { (scroll: ScrollGeometry) -> Int in
            Int((scroll.contentOffset.x / pitch).rounded())
        } action: { (_: Int, index: Int) in
            front = clamped(index)
        }
        .onScrollGeometryChange(for: CGFloat.self) { (scroll: ScrollGeometry) -> CGFloat in
            scroll.contentOffset.x
        } action: { (_: CGFloat, offset: CGFloat) in
            place.offset = offset
        }
        .onScrollPhaseChange { (_: ScrollPhase, phase: ScrollPhase) in
            isRunningOut = phase == .decelerating
            if phase == .idle { landed = clamped(front) }
        }
    }

    private func row(width: CGFloat) -> some View {
        // So page n rests in the middle at n pitches.
        let margin: CGFloat = max(0, (width - Tuning.wheelPitch) / 2)
        return HStack(spacing: 0) {
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                card(page, index: index, width: width)
            }
        }
        .padding(.horizontal, margin)
        .frame(height: Tuning.wheelHeight)
    }

    /// One small tick under the front page, nothing else.
    private var tick: some View {
        let y: CGFloat = Tuning.wheelCardHeight / 2 + Tuning.wheelTickGap + 2
        return Capsule()
            .fill(Look.isGlow ? GlowColor.dim.opacity(0.8) : Color.ink.opacity(0.85))
            .frame(width: Look.isGlow ? 38 : Tuning.wheelTickWidth, height: Tuning.wheelTickHeight)
            .offset(y: y)
            .allowsHitTesting(false)
    }

    private func followFront() async {
        guard isRunningOut, front != landed else { return }
        try? await Task.sleep(for: .milliseconds(140))
        if !Task.isCancelled { landed = clamped(front) }
    }

    /// Not again on the way back from an area: it still stands there.
    private func stand() {
        guard !hasAppeared else { return }
        hasAppeared = true
        front = clamped(start)
        landed = front
        position.scrollTo(x: CGFloat(front) * Tuning.wheelPitch)
    }

    private func openLanded() { open(pages[clamped(landed)]) }

    private struct WaitsFor: Equatable {
        let front: Int
        let isRunningOut: Bool
    }

    private var label: String {
        let page = pages[clamped(landed)]
        return page.isNew ? "Areas wheel, New area" : "Areas wheel, \(page.name), \(page.openCount) open tasks, selected"
    }

    private func clamped(_ index: Int) -> Int { min(max(index, 0), pages.count - 1) }

    private func turn(to index: Int) {
        withAnimation(Motion.page(reduceMotion: reduceMotion)) {
            position.scrollTo(x: CGFloat(clamped(index)) * Tuning.wheelPitch)
        }
    }

    // MARK: Card

    private func card(_ page: WheelPage, index: Int, width: CGFloat) -> some View {
        let pitch: CGFloat = Tuning.wheelPitch
        let degrees: Double = reduceMotion ? 0 : Tuning.wheelTurnDegrees
        return WheelCard(page: page, isFront: index == front)
            .contentShape(RoundedRectangle(cornerRadius: Look.isGlow ? 30 : 18, style: .continuous))
            .onTapGesture {
                guard !HoldMenu.isOpen else { return }
                if index == front { open(page) } else { landed = index }
            }
            .visualEffect { content, geometry in
                let middle: CGFloat = geometry.frame(in: .scrollView(axis: .horizontal)).midX
                let delta = Double((middle - width / 2) / pitch)
                let distance: Double = abs(delta)
                let size = CGFloat(1 - min(distance, 3) * 0.07)
                let tilt: Double = -min(max(delta, -3), 3) * degrees
                let strength: Double = pow(max(0, 1 - distance / 3.4), 1.35)
                return content
                    .scaleEffect(size)
                    .rotation3DEffect(.degrees(tilt), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
                    .opacity(strength)
            }
            .offset(y: -10)
            // Wider than its place: the cards overlap.
            .frame(width: pitch)
            // Two cards swap where both are equally far from the middle.
            .zIndex(-Double(abs(index - front)))
    }
}

/// Where the wheel is now. Not observed, so moving draws nothing again.
private final class WheelPlace {
    var offset: CGFloat = 0
}

/// Comes to rest on a whole page. A flick carries a few pages; a normal
/// scroll view would run through all of them.
private struct RestsOnPage: ScrollTargetBehavior {
    let pitch: CGFloat
    let place: WheelPlace

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        var x = target.rect.origin.x
        // Points per second. The system may give points per millisecond,
        // where even a hard flick stays below 20.
        let given = context.velocity.dx
        let speed = abs(given) < 20 ? abs(given) * 1000 : abs(given)
        if speed > 50 {
            let carry = speed / Tuning.wheelFlickDivisor * pitch
            // The proposed target tells the direction.
            x = place.offset + (x > place.offset ? carry : x < place.offset ? -carry : 0)
        }
        target.rect.origin.x = (x / pitch).rounded() * pitch
    }
}

/// What is on a page. Drawn again only if that changes, not while turning.
private struct WheelCard: View {
    let page: WheelPage
    let isFront: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }
    /// Flat area color, unmodified in both themes so the onFill contrast
    /// maths holds (device fix).
    private var fill: Color { page.colorHex.map { Color.fill(hex: $0) } ?? Color.ink }
    private var onCard: Color {
        page.colorHex.map { Color.onFill(hex: $0) } ?? (page.isNew ? Color.secondaryText : Color.page)
    }

    var body: some View {
        if Look.isGlow { glowCard } else { paperCard }
    }

    /// Raised and smooth; the area's color is on its icon.
    private var glowCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(page.isNew ? "" : "\(page.openCount)")
                .font(TypeScale.subhead)
                .monospacedDigit()
                .foregroundStyle(Color.secondaryText)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Spacer(minLength: 0)
            Image(systemName: page.iconName)
                .font(TypeScale.icon(24))
                .foregroundStyle(page.colorHex.map { Color.fill(hex: $0) } ?? Color.secondaryText)
                .frame(height: 28)
            Text(page.name)
                .font(TypeScale.headlineRegular)
                .foregroundStyle(Color.ink)
                // One long word gets smaller instead of breaking in two.
                .lineLimit(page.name.contains(" ") ? 2 : 1)
                .minimumScaleFactor(0.6)
        }
        .padding(18)
        .frame(width: Tuning.wheelCardWidth, height: Tuning.wheelCardHeight)
        .background { GlowWheelSurface() }
        // The card has a fixed size.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var paperCard: some View {
        content
            .foregroundStyle(onCard)
            .frame(width: Tuning.wheelCardWidth, height: Tuning.wheelCardHeight)
            .background {
                if page.isNew {
                    shape.fill(Color.card.opacity(0.5))
                    shape.strokeBorder(Color.secondaryText, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                } else {
                    // The glow of the front page only changes its strength,
                    // which costs nothing to animate.
                    shape.fill(fill)
                        .shadow(color: fill.opacity(0.32), radius: 18, y: 9)
                        .opacity(isFront ? 1 : 0)
                        .animation(Motion.smooth(reduceMotion: reduceMotion), value: isFront)
                    shape.fill(fill)
                        .shadow(color: .black.opacity(0.10), radius: 9, y: 9)
                    shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if page.isNew {
            VStack(spacing: 6) {
                Image(systemName: page.iconName)
                    .font(TypeScale.icon(22))
                Text(page.name)
                    .font(TypeScale.subhead)
            }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(page.openCount)")
                    .font(TypeScale.microBold)
                    .monospacedDigit()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 2)
                    .background(onCard.opacity(0.24), in: Capsule())
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Spacer(minLength: 0)
                Text(page.name)
                    .font(.system(size: 20, weight: .semibold))
                    .tracking(-0.4)
                    // One long word gets smaller instead of breaking in two.
                    .lineLimit(page.name.contains(" ") ? 2 : 1)
                    .minimumScaleFactor(0.6)
                    .multilineTextAlignment(.leading)
                Image(systemName: page.iconName)
                    .font(TypeScale.icon(20))
            }
            .padding(13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// The front area's four most recent projects as compact tiles.
private struct RecentProjects: View {
    let categoryID: UUID?
    /// Nil on the New page, which has none.
    let areaName: String?
    @Binding var openedRoute: AreasRoute?
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var projects: [Project] {
        guard areaName != nil else { return [] }
        return model.projects
            .filter { categoryID == nil || $0.categoryID == categoryID }
            .map { ($0, projectRecency($0, model: model)) }
            .sorted { $0.1 > $1.1 }
            .prefix(4)
            .map(\.0)
    }

    var body: some View {
        let projects = projects
        if Look.isGlow { glowList(projects) } else { tiles(projects) }
    }

    @ViewBuilder
    private func glowList(_ projects: [Project]) -> some View {
        // The New page has no projects.
        if let areaName {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Recent in \(areaName)", detail: projects.isEmpty ? nil : "\(projects.count)")
                    .accessibilityAddTraits(.isHeader)
                GlowGroup {
                    if projects.isEmpty {
                        GlowQuietRow(text: "No projects here yet")
                    }
                    ForEach(projects) { project in
                        GlowProjectRow(project: project) { openedRoute = .project(project.id) }
                    }
                }
            }
        }
    }

    private func tiles(_ projects: [Project]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(areaName.map { "Recent in \($0)" } ?? "Recent")
                .font(TypeScale.micro)
                .tracking(1.4)
                .textCase(.uppercase)
                .foregroundStyle(Color.secondaryText)
                .accessibilityAddTraits(.isHeader)

            if projects.isEmpty {
                Text("No projects here yet.")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.vertical, 4)
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12)
                    ],
                    spacing: 12
                ) {
                    ForEach(projects) { project in
                        tile(project)
                    }
                }
                .animation(
                    Motion.smooth(reduceMotion: reduceMotion),
                    value: projects.map(\.id)
                )
            }
        }
    }

    private func tile(_ project: Project) -> some View {
        Button {
            if !HoldMenu.isOpen { openedRoute = .project(project.id) }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Text(project.title)
                    .font(.system(size: 17, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                CompactProjectRing(project: project)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 14)
            .frame(height: 64, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardSurface(radius: Radius.card)
        .accessibilityLabel(
            "\(project.title), \(Int((model.progress(of: project) * 100).rounded())) percent"
        )
        .projectMenu(project)
    }
}

/// Where the Areas flow can push: an area's projects list, or
/// one project's tasks.
enum AreasRoute: Hashable {
    case area(UUID?)
    case project(UUID)
}

/// The small ring on recent tiles and list rows: 34pt, the
/// project's own colour, % centred and nothing else.
struct CompactProjectRing: View {
    @Environment(AppModel.self) private var model
    let project: Project

    var body: some View {
        let progress = model.progress(of: project)
        ProgressRing(
            progress: progress,
            color: Color.fill(hex: project.colorHex),
            size: 34, lineWidth: 2.8,
            label: "\(Int((progress * 100).rounded()))%",
            labelSize: 9.5
        )
    }
}

/// When a project last moved: its own update, its tasks', or
/// its events' — whichever is newest. Drives "Recent" order in
/// the tiles and the list, so adding a task or event brings
/// its project back to the front.
@MainActor
func projectRecency(_ project: Project, model: AppModel) -> Date {
    var latest = project.updatedAt
    for row in model.tasks(inProject: project.id) {
        latest = max(latest, row.task.updatedAt)
    }
    for block in model.workBlocks where block.projectID == project.id {
        latest = max(latest, block.updatedAt)
    }
    return latest
}

/// "Just now", "2h ago", "Yesterday", "Mon", "Dec 18".
func recentText(_ date: Date, today: LocalDay) -> String {
    let day = LocalDay(containing: date, in: .current)
    if day == today {
        let hours = Int(Date().timeIntervalSince(date) / 3600)
        if hours < 1 {
            let minutes = Int(Date().timeIntervalSince(date) / 60)
            return minutes < 2 ? "Just now" : "\(minutes)m ago"
        }
        return "\(hours)h ago"
    }
    if day == today.adding(days: -1) { return "Yesterday" }
    if day >= today.adding(days: -6), day < today {
        return date.formatted(.dateTime.weekday(.abbreviated))
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
}

// MARK: - Area projects list

/// Pressing the front area lands here: breadcrumb, area title,
/// every project as a list row (dot, title, next task · open ·
/// recent, ring), New project dashed below. Routines and
/// unfiled open tasks of the area live under the list, so
/// nothing the old Areas screen showed became unreachable.
struct AreaProjectsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let categoryID: UUID?
    @Binding var openedProjectID: UUID?
    @State private var showsNewProject = false
    @State private var showsNewRoutine = false
    @State private var editingRoutine: Routine?

    private var category: Domain.Category? {
        model.category(categoryID)
    }

    private var projects: [Project] {
        model.projects
            .filter { categoryID == nil || $0.categoryID == categoryID }
            .sorted {
                projectRecency($0, model: model)
                    > projectRecency($1, model: model)
            }
    }

    private var routines: [Routine] {
        model.routines.filter {
            categoryID == nil || $0.categoryID == categoryID
        }
    }

    private var unfiledTasks: [TaskRow] {
        model.openTasks.filter { row in
            row.task.projectID == nil
                && (categoryID == nil || row.task.categoryID == categoryID)
        }
    }

    private var openCount: Int {
        projects.reduce(0) { total, project in
            total + model.tasks(inProject: project.id)
                .filter { !$0.task.isCompleted }.count
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                if Look.isGlow {
                    glowContent
                } else {
                    header
                    projectsList
                    routinesSection
                    unfiledSection
                }
            }
            .padding(.horizontal, Spacing.screenInset)
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.section)
        }
        .scrollIndicators(.hidden)
        .background(PageBackground())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $openedProjectID) { projectID in
            ProjectDetailView(projectID: projectID, embedded: true)
        }
        .sheet(isPresented: $showsNewProject) {
            NewProjectSheet(categoryID: categoryID)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsNewRoutine) {
            RepetitionEditorSheet(
                target: .newRoutine(categoryID: categoryID)
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingRoutine) { routine in
            RepetitionEditorSheet(target: .routine(routine))
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .accessibilityIdentifier("area-projects")
    }

    private func edit(_ routine: Routine) {
        if !HoldMenu.isOpen { editingRoutine = routine }
    }

    private func menu(for routine: Routine) -> [HoldMenuItem] {
        [
            HoldMenuItem("Edit Routine…", "pencil") { editingRoutine = routine },
            HoldMenuItem("New Routine…", "plus") { showsNewRoutine = true },
            HoldMenuItem("Delete", "trash", isDestructive: true, kind: .page(
                note: "The whole routine goes to Trash, with all its days.",
                [HoldMenuItem("Delete to Trash", "trash", isDestructive: true) { Task { await model.trashRoutine(routine) } }]
            ))
        ]
    }

    // MARK: In the Glow design

    @ViewBuilder
    private var glowContent: some View {
        GlowBackButton(title: "Areas") { dismiss() }
            .accessibilityLabel("Back to Areas")
        GlowTitle(title: category?.name ?? "All areas", detail: glowCounts)
        glowSection("Projects", count: projects.count) {
            ForEach(projects) { project in
                GlowProjectRow(project: project) { openedProjectID = project.id }
            }
            GlowLinkRow(title: "New project") { showsNewProject = true }
                .accessibilityLabel(category.map { "New project in \($0.name)" } ?? "New project")
        }
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: projects.map(\.id))
        glowSection("Routines", count: routines.count) {
            if routines.isEmpty {
                GlowQuietRow(text: "No routines" + (category.map { " in \($0.name)" } ?? " yet"))
            }
            ForEach(routines) { routine in
                RoutineCardView(routine: routine) { edit(routine) }
                    .holdMenu(routine.title, radius: 20, bleed: 12) { menu(for: routine) }
            }
            GlowLinkRow(title: "New routine") { showsNewRoutine = true }
                .accessibilityIdentifier("new-routine")
        }
        if !unfiledTasks.isEmpty {
            glowSection("No project", count: unfiledTasks.count) {
                ForEach(unfiledTasks) { row in
                    TaskCardView(row: row, showsProject: false, swipeEnabled: true)
                }
            }
        }
    }

    private func glowSection<Rows: View>(
        _ title: String, count: Int, @ViewBuilder rows: () -> Rows
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title, detail: "\(count)")
            GlowGroup(content: rows)
        }
    }

    private var glowCounts: String {
        "\(projects.count) \(projects.count == 1 ? "project" : "projects"), "
            + "\(openCount) open \(openCount == 1 ? "task" : "tasks")"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { dismiss() } label: {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.left")
                        .font(TypeScale.icon(16))
                    Text("Areas")
                        .font(.system(size: 15))
                }
                .foregroundStyle(Color.ink)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Areas")

            HStack(spacing: 5) {
                Text("Areas")
                Image(systemName: "chevron.right")
                    .font(TypeScale.icon(11))
                Text(category?.name ?? "All areas")
                    .foregroundStyle(Color.ink)
                    .fontWeight(.semibold)
            }
            .font(TypeScale.micro)
            .tracking(1.6)
            .textCase(.uppercase)
            .foregroundStyle(Color.secondaryText)
            .accessibilityHidden(true)

            Text(category?.name ?? "All areas")
                .font(.system(size: 34, weight: .bold))
                .tracking(-0.7)
                .foregroundStyle(Color.ink)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Text(
                "\(projects.count) projects · \(openCount) open tasks"
            )
            .font(TypeScale.subhead)
            .foregroundStyle(Color.secondaryText)
            .monospacedDigit()
        }
    }

    private var projectsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "All projects", detail: "\(projects.count)")
            if projects.isEmpty {
                Text("No projects yet.")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .padding(.vertical, 4)
            }
            ForEach(projects) { project in
                Button {
                    if !HoldMenu.isOpen { openedProjectID = project.id }
                } label: {
                    projectRow(project)
                }
                .buttonStyle(.plain)
                .cardSurface(radius: Radius.card)
                .accessibilityLabel(rowAccessibilityLabel(project))
                .projectMenu(project)
            }
            Button {
                showsNewProject = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(TypeScale.icon(16))
                    Text("New project")
                        .font(TypeScale.subhead)
                }
                .foregroundStyle(Color.secondaryText)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .overlay {
                    RoundedRectangle(
                        cornerRadius: 15, style: .continuous
                    )
                    .strokeBorder(
                        Color.secondaryText.opacity(0.6),
                        style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                category.map { "New project in \($0.name)" }
                    ?? "New project"
            )
        }
        .animation(
            Motion.smooth(reduceMotion: reduceMotion),
            value: projects.map(\.id)
        )
    }

    private func projectRow(_ project: Project) -> some View {
        let tasks = model.tasks(inProject: project.id)
        let open = tasks.filter { !$0.task.isCompleted }.count
        let next = tasks.first { !$0.task.isCompleted }
        return HStack(spacing: 12) {
            Circle()
                .fill(
                    Color.fill(hex: project.colorHex)
                )
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title)
                    .font(.system(size: 17, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 4) {
                    if let next {
                        Image(systemName: "arrow.right")
                            .font(TypeScale.icon(12))
                        Text(next.task.title)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        Text("All done")
                    }
                    Text(
                        "· \(open) open · "
                            + recentText(
                                projectRecency(project, model: model),
                                today: model.todayDay
                            )
                    )
                    .lineLimit(1)
                    .fixedSize()
                }
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
                .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CompactProjectRing(project: project)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private func rowAccessibilityLabel(_ project: Project) -> String {
        let tasks = model.tasks(inProject: project.id)
        let open = tasks.filter { !$0.task.isCompleted }.count
        var parts = [
            "\(project.title), \(open) open, "
                + "\(Int((model.progress(of: project) * 100).rounded())) percent"
        ]
        if let next = tasks.first(where: { !$0.task.isCompleted }) {
            parts.append("next: \(next.task.title)")
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var routinesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                SectionHeader(
                    title: "Routines", detail: "\(routines.count)"
                )
                Button {
                    showsNewRoutine = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(TypeScale.captionSemibold)
                        Text("New Routine")
                            .font(TypeScale.captionSemibold)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("new-routine")
            }
            if routines.isEmpty {
                Text("No routines\(category.map { " in \($0.name)" } ?? "").")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            }
            ForEach(routines) { routine in
                RoutineCardView(routine: routine) { edit(routine) }
                    .holdMenu(routine.title) { menu(for: routine) }
            }
        }
    }

    @ViewBuilder
    private var unfiledSection: some View {
        if !unfiledTasks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: "No project", detail: "\(unfiledTasks.count)"
                )
                ForEach(unfiledTasks) { row in
                    TaskCardView(
                        row: row, showsProject: false, swipeEnabled: true
                    )
                }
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

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                            .fill(Color.fill(hex: project.colorHex).opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: Glyph.project)
                            .font(TypeScale.icon(.row))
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
                                .font(TypeScale.bodyMedium)
                                .foregroundStyle(Color.ink)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(.top, 2)
                    } else if project.status != .completed {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.amber)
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
    @Environment(\.isRowInCard) private var isRowInCard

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
    /// color), or amber when it has no area.
    private var ribbonColor: Color {
        model.category(routine.categoryID).map { Color.fill(hex: $0.colorHex) }
            ?? Color.amber
    }

    var body: some View {
        Button {
            action?()
        } label: {
            if isRowInCard { glowRow } else { card }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(routine.title), \(detail), completed \(weekDots.filter { $0 }.count) of the last 7 days"
                + (streak > 0 ? ", \(streak) day streak" : "")
                + ". Tap to edit."
        )
    }

    /// The last seven days are lit where it was done.
    private var glowRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(routine.title)
                    .font(TypeScale.body)
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                Text(detail)
                    .font(TypeScale.caption)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(Array(weekDots.enumerated()), id: \.offset) { _, done in
                        Circle()
                            .fill(done ? GlowColor.litBottom : Color.pill)
                            .frame(width: 7, height: 7)
                    }
                }
                if streak > 0 {
                    GlowRowNote(text: "\(streak) day streak")
                }
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }

    private var card: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                    .fill(Color.pill)
                    .frame(width: 34, height: 34)
                Image(systemName: "repeat")
                    .font(TypeScale.icon(.badge))
                    .foregroundStyle(
                        model.category(routine.categoryID).map { Color.text(hex: $0.colorHex) } ?? Color.ink
                    )
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(routine.title).font(TypeScale.bodyMedium)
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
                            .fill(done ? Color.amber : Color.pill)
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

/// A project's tasks. In the Areas flow it is a pushed screen
/// (breadcrumb, title, open/done, thin progress bar, tasks with
/// the four automatic swipe actions, and its events; the rooms' +
/// adds to it). From Search/Inbox it is still a sheet, opened like
/// a book chapter, with the same + of its own. Links between tasks
/// live behind the small link button at the top right.
struct ProjectDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let projectID: UUID
    /// Pushed inside Areas (no own stack, back instead of Done).
    var embedded = false
    @State private var showsDependencies = false

    private var project: Project? { model.project(projectID) }
    private var tasks: [TaskRow] { model.tasks(inProject: projectID) }
    private var projectDependencies: [TaskDependency] {
        let ids = Set(tasks.map(\.id))
        return model.dependencies.filter { ids.contains($0.taskID) }
    }

    var body: some View {
        Group {
            if embedded {
                content
                    .toolbar(.hidden, for: .navigationBar)
            } else {
                NavigationStack {
                    content
                        .navigationTitle(project?.title ?? "Project")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { dismiss() }
                            }
                            if project != nil {
                                ToolbarItem(placement: .topBarLeading) { dependenciesButton }
                            }
                        }
                }
                .smartAddCorner(AddChoice.all(
                    first: .task(project: projectID),
                    area: project?.categoryID, project: projectID
                ))
            }
        }
        .sheet(isPresented: $showsDependencies) {
            DependenciesSheet(projectID: projectID)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        // Focus opens over the rooms, so make way for it.
        .onChange(of: model.focusSession?.id) { _, started in
            if started != nil { dismiss() }
        }
        .feedbackHost()
    }

    private var content: some View {
        ScrollView {
            if let project {
                VStack(alignment: .leading, spacing: 22) {
                    if Look.isGlow {
                        glowHeader(project)
                    } else if embedded {
                        embeddedHeader(project)
                    } else {
                        header(project)
                    }
                    tasksSection(project)
                    eventsSection
                }
                .padding(.horizontal, Spacing.screenInset)
                .padding(.top, embedded ? Spacing.s : Spacing.screenInset)
                // Clear of the sheet's own + button.
                .padding(.bottom, embedded ? Spacing.section : 88)
            } else {
                ContentUnavailableView(
                    "Project not found", systemImage: "folder",
                    description: Text("It may have been moved to Trash.")
                )
                .padding(.top, 60)
            }
        }
        .scrollIndicators(.hidden)
        .background(PageBackground())
        .accessibilityIdentifier("project-tasks")
    }

    /// Opens the links between this project's tasks.
    private var dependenciesButton: some View {
        Group {
            if Look.isGlow {
                Button { showsDependencies = true } label: {
                    Image(systemName: "link")
                        .font(TypeScale.icon(18))
                        .foregroundStyle(Color.ink)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(GlowFlatButtonStyle(radius: 16))
            } else {
                paperDependenciesButton
            }
        }
        .accessibilityLabel("Dependencies")
        .accessibilityValue(projectDependencies.isEmpty ? "None" : "\(projectDependencies.count)")
        .accessibilityIdentifier("project-dependencies")
    }

    private var paperDependenciesButton: some View {
        Button { showsDependencies = true } label: {
            Image(systemName: "link")
                .font(TypeScale.icon(16))
                .foregroundStyle(Color.ink)
                .frame(width: 34, height: 34)
                .background(Color.pill, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    /// The same as a page and as a sheet; the sheet has its buttons in its own bar.
    private func glowHeader(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            if embedded {
                GlowBackButton(title: model.category(project.categoryID)?.name ?? "Projects") { dismiss() }
                    .accessibilityLabel("Back to projects")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .trailing) {
                        // Left of the rooms' menu button, which floats in the corner.
                        dependenciesButton.padding(.trailing, 46)
                    }
            }
            GlowTitle(title: project.title, detail: projectDetail(project))
            if !tasks.isEmpty {
                GlowProgressLine(progress: model.progress(of: project)).padding(.horizontal, 6)
            }
        }
    }

    private func projectDetail(_ project: Project) -> String {
        let counts = GlowProjectRow.counts(tasks)
        return switch project.status {
        case .onHold: "On hold, \(counts)"
        case .completed: "Completed, \(counts)"
        default: counts
        }
    }

    /// Pushed-screen header: back, breadcrumb, title, open/done,
    /// and the thin progress bar.
    private func embeddedHeader(_ project: Project) -> some View {
        let progress = model.progress(of: project)
        let done = tasks.filter(\.task.isCompleted).count
        let category = model.category(project.categoryID)
        return VStack(alignment: .leading, spacing: 4) {
            Button { dismiss() } label: {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.left")
                        .font(TypeScale.icon(16))
                    Text("Projects")
                        .font(.system(size: 15))
                }
                .foregroundStyle(Color.ink)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to projects")
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) {
                // Left of the rooms' gear, which floats in the corner.
                dependenciesButton.padding(.trailing, 40)
            }

            HStack(spacing: 5) {
                Text(category?.name ?? "No area")
                Image(systemName: "chevron.right")
                    .font(TypeScale.icon(11))
                Text(project.title)
                    .foregroundStyle(Color.ink)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .font(TypeScale.micro)
            .tracking(1.6)
            .textCase(.uppercase)
            .foregroundStyle(Color.secondaryText)
            .accessibilityHidden(true)

            Text(project.title)
                .font(.system(size: 34, weight: .bold))
                .tracking(-0.7)
                .foregroundStyle(Color.ink)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Text("\(tasks.count - done) open · \(done) done")
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
                .monospacedDigit()

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.pill)
                    Capsule()
                        .fill(Color.ink)
                        .frame(
                            width: geometry.size.width
                                * max(0, min(1, progress))
                        )
                }
            }
            .frame(height: 3)
            .padding(.top, 9)
            .animation(
                Motion.number(reduceMotion: reduceMotion),
                value: progress
            )
            .accessibilityHidden(true)
        }
    }

    /// Events created in this project (its work blocks with no
    /// task of their own), soonest first. The same swipe as the
    /// day summary: right short tomorrow, right long Trash.
    @ViewBuilder
    private var eventsSection: some View {
        let events = model.events(inProject: projectID)
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Events", detail: "\(events.count)")
                if Look.isGlow {
                    GlowGroup {
                        ForEach(events) { EventBlockCard(block: $0) }
                    }
                } else {
                    ForEach(events) { block in
                        EventBlockCard(block: block)
                    }
                }
            }
        }
    }

    /// Book-chapter opening: the area's spine color as a band across
    /// the top, the project title set large in Didot, an ornament
    /// rule, then progress as "page x of y" over a thin bar. Tasks
    /// and dependencies follow below, unchanged.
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
                Image(systemName: category?.iconName ?? Glyph.area)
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
                        .font(TypeScale.captionSemibold)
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
        VStack(alignment: .leading, spacing: Spacing.s) {
            SectionHeader(title: "Tasks", detail: "\(tasks.count)")
            if tasks.isEmpty {
                Text("Nothing here yet. Tap + below, or type #\(project.title) in quick capture.")
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
            } else if Look.isGlow {
                GlowGroup {
                    ForEach(tasks) { row in
                        TaskCardView(row: row, showsProject: false, compact: true, swipeEnabled: true)
                    }
                }
            } else {
                ForEach(tasks) { row in
                    // The usual four automatic swipe actions,
                    // soft tint, one light icon.
                    TaskCardView(
                        row: row, showsProject: false,
                        compact: true, swipeEnabled: true
                    )
                }
            }
        }
    }

}

// MARK: - Dependencies

/// Which task waits for which, in one project. Core checks each link and
/// gives the reason when it refuses one.
struct DependenciesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let projectID: UUID
    @State private var sourceTaskID: UUID?
    @State private var targetTaskID: UUID?
    @State private var linkMessage: String?
    @State private var linkIsError = false
    @State private var isLinking = false

    private var tasks: [TaskRow] { model.tasks(inProject: projectID) }
    private var links: [TaskDependency] {
        let ids = Set(tasks.map(\.id))
        return model.dependencies.filter { ids.contains($0.taskID) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    if tasks.count < 2 {
                        Text("Add at least two tasks to this project to link them.")
                            .font(TypeScale.callout)
                            .foregroundStyle(Color.secondaryText)
                    } else {
                        form
                    }
                    if let linkMessage { message(linkMessage) }
                    if !links.isEmpty { linkedList }
                }
                .padding(Spacing.screenInset)
            }
            .background(PageBackground())
            .navigationTitle("Dependencies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .animation(Motion.smooth(reduceMotion: reduceMotion), value: linkMessage)
            .animation(Motion.smooth(reduceMotion: reduceMotion), value: links.map(\.id))
        }
        .feedbackHost()
    }

    private var form: some View {
        VStack(spacing: Spacing.m) {
            VStack(spacing: 0) {
                choiceRow("Task", selection: $sourceTaskID)
                Divider()
                choiceRow("Waits for", selection: $targetTaskID)
            }
            .padding(.horizontal, Spacing.cardPadding)
            .cardSurface()
            Button {
                link()
            } label: {
                HStack {
                    if isLinking { ProgressView() }
                    Text("Link")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryPillButtonStyle())
            .disabled(sourceTaskID == nil || targetTaskID == nil || isLinking)
            .accessibilityIdentifier("dependency-link")
        }
    }

    private func choiceRow(_ name: String, selection: Binding<UUID?>) -> some View {
        HStack {
            Text(name)
                .font(TypeScale.body)
                .foregroundStyle(Color.ink)
            Spacer(minLength: Spacing.m)
            Picker(name, selection: selection) {
                Text("Choose").tag(UUID?.none)
                ForEach(tasks) { row in
                    Text(row.task.title).tag(UUID?.some(row.id))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .tint(Color.secondaryText)
        }
        .frame(minHeight: 50)
    }

    private func message(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: linkIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(linkIsError ? Color.overdue : Color.ink)
            Text(text).font(TypeScale.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity)
    }

    private var linkedList: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            SectionHeader(title: "Linked", detail: "\(links.count)")
            if Look.isGlow {
                GlowGroup { linkRows }
            } else {
                linkRows
            }
        }
    }

    private var linkRows: some View {
        ForEach(links) { dependency in
                HStack(spacing: Spacing.s) {
                    Text("\(title(of: dependency.taskID)) waits for \(title(of: dependency.dependsOnTaskID))")
                        .font(TypeScale.callout)
                        .foregroundStyle(Color.ink)
                    Spacer(minLength: 0)
                    Button {
                        Task { await model.removeDependency(dependency) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(TypeScale.icon(.row))
                            .foregroundStyle(Color.secondaryText)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove link from \(title(of: dependency.taskID))")
                }
                .padding(.leading, Look.isGlow ? 0 : Spacing.cardPadding)
                .cardSurface()
        }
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
            linkIsError = problem != nil
            linkMessage = problem
                ?? "\(title(of: sourceTaskID)) now waits for \(title(of: targetTaskID))."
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
    static var choices: [(name: String, hex: String)] {
        [
            ("Blue", "#2563EB"), ("Violet", "#7C3AED"), ("Green", "#10B981"),
            ("Teal", "#0891B2"), ("Amber", "#D97706"), ("Orange", "#EA580C"),
            ("Pink", "#EC4899"), ("Slate", "#64748B")
        ]
    }

    var body: some View {
        HStack(spacing: Look.isGlow ? 0 : 10) {
            ForEach(Self.choices, id: \.hex) { choice in
                Button {
                    selectedHex = choice.hex
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.fill(hex: choice.hex))
                            .frame(width: 30, height: 30)
                        if selectedHex == choice.hex {
                            Image(systemName: "checkmark")
                                .font(TypeScale.captionBold)
                                .foregroundStyle(Color.onFill(hex: choice.hex))
                        }
                    }
                    .frame(minWidth: Look.isGlow ? 34 : 44, maxWidth: Look.isGlow ? .infinity : nil, minHeight: 44)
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
    @State private var confirmsDiscard = false
    @FocusState private var isFocused: Bool

    init(categoryID: UUID?) {
        _categoryID = State(initialValue: categoryID)
    }

    private var hasUnsavedText: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            PageForm {
                Section {
                    TextField("Project name", text: $title)
                        .focused($isFocused)
                        .accessibilityIdentifier("project-title")
                }
                Section("Area") {
                    RowPicker("Area", selection: $categoryID) {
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
            .background(PageBackground())
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedText { confirmsDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                }
            }
        }
        .onAppear { isFocused = true }
        .confirmationDialog(
            "Discard what you typed?", isPresented: $confirmsDiscard,
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
        .interactiveDismissDisabled(hasUnsavedText || isSaving)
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
    @State private var confirmsDiscard = false
    @FocusState private var isFocused: Bool

    private let icons = ["tag", "briefcase", "person", "house", "book", "heart", "star", "leaf"]

    private var hasUnsavedText: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            PageForm {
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
                    HStack(spacing: Look.isGlow ? 0 : 8) {
                        ForEach(icons, id: \.self) { icon in
                            Button {
                                iconName = icon
                            } label: {
                                iconChoice(icon)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(icon)
                            .accessibilityAddTraits(iconName == icon ? .isSelected : [])
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PageBackground())
            .navigationTitle("New Area")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasUnsavedText { confirmsDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                }
            }
        }
        .onAppear { isFocused = true }
        .confirmationDialog(
            "Discard what you typed?", isPresented: $confirmsDiscard,
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep Editing", role: .cancel) {}
        }
        .interactiveDismissDisabled(hasUnsavedText || isSaving)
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

    @ViewBuilder
    private func iconChoice(_ icon: String) -> some View {
        let isChosen = iconName == icon
        if Look.isGlow {
            Image(systemName: icon)
                .font(TypeScale.icon(.row))
                .foregroundStyle(isChosen ? Color.text(hex: colorHex) : Color.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background { GlowBuried(radius: 14).opacity(isChosen ? 1 : 0) }
                .contentShape(Rectangle())
        } else {
            Image(systemName: icon)
                .font(TypeScale.icon(.row))
                .frame(minWidth: 44, minHeight: 44)
                .background(Color.pill, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                .overlay {
                    if isChosen {
                        RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                            .strokeBorder(Color.ink, lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle())
        }
    }
}
