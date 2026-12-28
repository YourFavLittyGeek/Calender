import SwiftUI
import Domain
import Application

// MARK: - The one + button
//
// A tap adds what the screen is about: a project in Areas, a task for
// today in Today, a task on the selected day in Calendar, a task in the
// open project. The badge shows which, before the tap. Holding blurs the
// page and raises every choice above the button: slide to one and let
// go, or let go first and tap one.

/// One thing the + can add, with everything its sheet needs.
enum AddChoice: Hashable, Identifiable {
    case today(area: UUID?)
    case day(LocalDay)
    case task(project: UUID)
    case quick(area: UUID?)
    case event(day: LocalDay?, project: UUID?)
    case project(area: UUID?)
    case area

    var id: Self { self }

    /// What a tap does comes first, nearest the thumb; the others follow.
    static func all(
        first: AddChoice, area: UUID? = nil, day: LocalDay? = nil, project: UUID? = nil
    ) -> [AddChoice] {
        let others: [AddChoice] = [
            .today(area: area), .quick(area: area),
            .event(day: day, project: project), .project(area: area), .area
        ]
        let isOnToday = first == .day(LocalDay(containing: Date(), in: .current))
        return [first] + others.filter { $0 != first && !(isOnToday && $0 == .today(area: area)) }
    }

    var title: String {
        switch self {
        case .today: "Task for today"
        case .day(let day): "Task on \(day.start(in: .current).formatted(.dateTime.month(.abbreviated).day()))"
        case .task: "Task in this project"
        case .quick: "Quick task"
        case .event: "Event"
        case .project: "New project"
        case .area: "New area"
        }
    }

    var symbol: String {
        switch self {
        case .today: "sun.max"
        case .day: "calendar.badge.plus"
        case .task: "checkmark.circle"
        case .quick: "bolt"
        case .event: "calendar"
        case .project: Glyph.project
        case .area: Glyph.area
        }
    }

    @MainActor
    func detail(_ model: AppModel) -> String? {
        switch self {
        case .today(let area): model.category(area)?.name
        case .day: nil
        case .task(let project): model.project(project)?.title
        case .quick: "No date"
        case .event(let day, let project):
            model.project(project)?.title ?? day?.shortText ?? "With start and end"
        case .project(let area): model.category(area).map { "In \($0.name)" }
        case .area: nil
        }
    }

    /// The area whose color the badge takes, if it has one.
    @MainActor
    fileprivate func colorHex(_ model: AppModel) -> String? {
        switch self {
        case .project(let area):
            model.category(area)?.colorHex
        case .task(let id):
            model.project(id).map { model.category($0.categoryID)?.colorHex ?? $0.colorHex }
        default: nil
        }
    }
}

/// The sheet behind each choice.
struct AddChoiceSheet: View {
    let choice: AddChoice

    var body: some View {
        content
            .presentationDetents(isFullHeight ? [.large] : [.medium, .large])
            .presentationDragIndicator(.visible)
    }

    private var isFullHeight: Bool {
        switch choice {
        case .day, .task, .event: true
        case .today, .quick, .project, .area: false
        }
    }

    @ViewBuilder
    private var content: some View {
        switch choice {
        // Filed under the area the list shows, or it would vanish from it.
        case .today(let area): AddTaskSheet(plansToday: true, categoryID: area)
        case .quick(let area): AddTaskSheet(plansToday: false, categoryID: area)
        case .day(let day): AddItemSheet(initialDay: day)
        case .task(let project): AddItemSheet(projectID: project)
        case .event(let day, let project):
            AddItemSheet(projectID: project, initialDay: day, startsAsEvent: true)
        case .project(let area): NewProjectSheet(categoryID: area)
        case .area: NewAreaSheet()
        }
    }
}

/// The hold menu: open or not, what the finger is over, and where the
/// button is, so the choices rise from it.
struct AddMenuState: Equatable {
    var isOpen = false
    var highlighted: AddChoice?
    var button: CGRect = .zero

    static let rowPitch: CGFloat = 60
    /// From the button's middle to the first choice's middle.
    static let firstRow: CGFloat = 72

    func rowY(_ index: Int) -> CGFloat {
        button.midY - Self.firstRow - CGFloat(index) * Self.rowPitch
    }

    /// The choice at the finger's height; none on the button itself, or
    /// past the last one.
    func choice(at point: CGPoint, in choices: [AddChoice]) -> AddChoice? {
        let row = (button.midY - Self.firstRow - point.y) / Self.rowPitch
        let index = Int(row.rounded())
        return choices.indices.contains(index) ? choices[index] : nil
    }
}

struct SmartAddButton: View {
    /// The first one is what a tap does.
    let choices: [AddChoice]
    @Binding var menu: AddMenuState
    let perform: (AddChoice) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A real button for the tap: a tap gesture that has to wait for the
        // hold to fail never fired.
        Button {
            // Let go on the button after holding it: the menu stays.
            if !menu.isOpen { performFirst() }
        } label: {
            if Look.isGlow {
                GlowIcon(.plus, size: 31)
                    .foregroundStyle(Color.ink)
                    .frame(minWidth: 60, maxWidth: .infinity, minHeight: 70, maxHeight: 70)
            } else {
                Image(systemName: "plus")
                    .font(TypeScale.icon(22))
                    .foregroundStyle(Color.page)
                    .frame(width: 56, height: 56)
                    .background(Color.ink, in: Circle())
                    .tokenShadow(.lifted)
                    .overlay(alignment: .topTrailing) { badge.offset(x: 5, y: -5) }
                    .contentShape(Circle())
            }
        }
        .buttonStyle(AddButtonStyle())
        .simultaneousGesture(holdAndSlide)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { menu.button = $0 }
        .appSensoryFeedback(.impact, trigger: menu.isOpen)
        .appSensoryFeedback(.selection, trigger: menu.highlighted)
        .accessibilityLabel("Add: \(choices.first?.title ?? "")")
        .accessibilityValue(choices.first?.detail(model) ?? "")
        .accessibilityHint("Touch and hold for more to add")
        .accessibilityIdentifier("smart-add")
        .accessibilityActions {
            ForEach(choices.dropFirst()) { choice in
                Button(choice.title) { perform(choice) }
            }
        }
    }

    private func performFirst() {
        if let first = choices.first { perform(first) }
    }

    private var holdAndSlide: some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                if !menu.isOpen {
                    withAnimation(Motion.smooth(reduceMotion: reduceMotion)) { menu.isOpen = true }
                }
                let over = drag.flatMap { menu.choice(at: $0.location, in: choices) }
                if over != menu.highlighted {
                    withAnimation(Motion.snappy(reduceMotion: reduceMotion)) { menu.highlighted = over }
                }
            }
            .onEnded { _ in
                // Let go away from every choice: the menu stays, to tap.
                guard let choice = menu.highlighted else { return }
                withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
                    menu.isOpen = false
                    menu.highlighted = nil
                }
                perform(choice)
            }
    }

    /// What a tap adds, in the color of where it goes.
    @ViewBuilder
    private var badge: some View {
        if let first = choices.first {
            let hex = first.colorHex(model)
            Group {
                if case .day(let day) = first {
                    Text("\(day.day)")
                        .font(.system(size: 11, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                } else {
                    Image(systemName: first.symbol)
                        .font(.system(size: 10, weight: .bold))
                        .contentTransition(.opacity)
                }
            }
            .foregroundStyle(hex.map { Color.onFill(hex: $0) } ?? Color.page)
            .frame(width: 20, height: 20)
            .background(hex.map { Color.fill(hex: $0) } ?? Color.overdue, in: Circle())
            .padding(2)
            .background(Color.page, in: Circle())
            .animation(Motion.snappy(reduceMotion: reduceMotion), value: first)
            .allowsHitTesting(false)
        }
    }
}

/// Flat, and buried while pushed, in the Glow design; a filled circle in Paper.
private struct AddButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        if Look.isGlow {
            GlowFlatButtonStyle().makeBody(configuration: configuration)
        } else {
            configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
        }
    }
}

/// The blurred page with the choices above the button. Lies over the
/// whole screen (or sheet) that holds the button.
struct AddMenuOverlay: View {
    let choices: [AddChoice]
    @Binding var menu: AddMenuState
    let perform: (AddChoice) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let frame = geometry.frame(in: .global)
            ZStack(alignment: .topLeading) {
                if menu.isOpen {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay(Color.page.opacity(0.45))
                        .contentShape(Rectangle())
                        .onTapGesture(perform: close)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                    ForEach(Array(choices.enumerated()), id: \.element) { index, choice in
                        row(choice, index: index)
                            .frame(
                                width: max(0, menu.button.midX - frame.minX + 24),
                                height: AddMenuState.rowPitch, alignment: .trailing
                            )
                            .offset(y: menu.rowY(index) - frame.minY - AddMenuState.rowPitch / 2)
                            .transition(rowTransition(index))
                    }
                    closeButton
                        .position(x: menu.button.midX - frame.minX, y: menu.button.midY - frame.minY)
                        .transition(.opacity)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .allowsHitTesting(menu.isOpen)
        // The rows keep their distance from each other; larger text would overlap.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(menu.isOpen ? .isModal : [])
        .accessibilityAction(.escape, close)
        .accessibilityHidden(!menu.isOpen)
    }

    private func rowTransition(_ index: Int) -> AnyTransition {
        reduceMotion || AppSettings.reduceAnimation
            ? .opacity
            : .opacity.combined(with: .offset(y: 26 + CGFloat(index) * 12))
    }

    private func close() {
        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) {
            menu.isOpen = false
            menu.highlighted = nil
        }
    }

    private func row(_ choice: AddChoice, index: Int) -> some View {
        let isChosen = menu.highlighted == choice || (menu.highlighted == nil && index == 0)
        return Button {
            close()
            perform(choice)
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(choice.title)
                        .font(TypeScale.bodySemibold)
                        .foregroundStyle(Color.ink)
                    if let detail = choice.detail(model) {
                        Text(detail)
                            .font(TypeScale.caption)
                            .foregroundStyle(Color.secondaryText)
                    }
                }
                .lineLimit(1)
                Image(systemName: choice.symbol)
                    .font(TypeScale.icon(20))
                    .foregroundStyle(Look.isGlow
                        ? (isChosen ? GlowColor.link : Color.ink)
                        : (isChosen ? Color.page : Color.ink))
                    .frame(width: 48, height: 48)
                    .background {
                        if Look.isGlow {
                            GlowRaised(radius: 17, depth: .button).opacity(isChosen ? 0 : 1)
                            GlowBuried(radius: 17).opacity(isChosen ? 1 : 0)
                        } else {
                            Circle().fill(isChosen ? Color.ink : Color.elevated)
                            Circle().strokeBorder(Color.hairlineStrong, lineWidth: 1)
                        }
                    }
                    .scaleEffect(menu.highlighted == choice ? 1.12 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("add-choice-\(index)")
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(TypeScale.icon(20))
                .foregroundStyle(Color.ink)
                .frame(width: 56, height: 56)
                .background {
                    if Look.isGlow {
                        GlowBuried(radius: 20)
                    } else {
                        Circle().fill(Color.elevated)
                        Circle().strokeBorder(Color.hairlineStrong, lineWidth: 1)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("add-menu-close")
    }
}

/// The same + for a sheet that covers the rooms' own: in the same corner,
/// with its menu and its sheets.
private struct SmartAddCorner: ViewModifier {
    let choices: [AddChoice]
    @State private var menu = AddMenuState()
    @State private var presented: AddChoice?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                SmartAddButton(choices: choices, menu: $menu) { presented = $0 }
                    .padding(.trailing, Spacing.l)
                    .padding(.bottom, Spacing.s)
            }
            .overlay { AddMenuOverlay(choices: choices, menu: $menu) { presented = $0 } }
            .sheet(item: $presented) { AddChoiceSheet(choice: $0) }
    }
}

extension View {
    func smartAddCorner(_ choices: [AddChoice]) -> some View {
        modifier(SmartAddCorner(choices: choices))
    }
}
