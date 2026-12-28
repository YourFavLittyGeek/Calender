import SwiftUI
import UIKit

// MARK: - The menu under a long press
//
// The app's own, because the system's can only be gray glass. In Glow it is a
// raised card whose rows are buried while pushed; in Paper a sheet of paper
// with hairlines. The page behind it blurs as it does under the +, and the
// card that was held stays clear. A row can open a second page: areas to move
// to, colors, or a question before something is deleted.
//
// It lies in a window of its own, so that it is above sheets too and its
// place does not depend on the screen it was opened from.

struct HoldMenuItem: Identifiable {
    enum Kind {
        case action(() -> Void)
        /// Another page of the menu, with a line of explanation above its rows.
        case page(note: String?, [HoldMenuItem])
        case colors(chosen: String, (String) -> Void)
    }

    let title: String
    let symbol: String
    var isDestructive = false
    /// The one of several that is set now.
    var isChosen = false
    /// The color of the symbol, such as an area's.
    var colorHex: String?
    let kind: Kind

    var id: String { title }

    init(
        _ title: String, _ symbol: String, isDestructive: Bool = false, isChosen: Bool = false, colorHex: String? = nil,
        action: @escaping () -> Void
    ) {
        self.init(title, symbol, isDestructive: isDestructive, isChosen: isChosen, colorHex: colorHex, kind: .action(action))
    }

    init(
        _ title: String, _ symbol: String, isDestructive: Bool = false, isChosen: Bool = false, colorHex: String? = nil,
        kind: Kind
    ) {
        self.title = title
        self.symbol = symbol
        self.isDestructive = isDestructive
        self.isChosen = isChosen
        self.colorHex = colorHex
        self.kind = kind
    }
}

/// The part of a view that stays clear, if not all of it: a size, and how far it is from the middle.
struct HoldMenuSpot {
    let width: CGFloat
    let height: CGFloat
    var y: CGFloat = 0
}

extension View {
    /// - Parameters:
    ///   - bleed: How far the clear part reaches beyond the view, for a row inside a card.
    ///   - speaks: Whether VoiceOver gets the same actions. False where the view has its own.
    ///   - items: Read when the menu opens. Without any, nothing opens.
    func holdMenu(
        _ title: String, radius: CGFloat = Radius.card, bleed: CGFloat = 0, spot: HoldMenuSpot? = nil, speaks: Bool = true,
        items: @escaping () -> [HoldMenuItem]
    ) -> some View {
        modifier(HoldMenuModifier(title: title, radius: radius, bleed: bleed, spot: spot, speaks: speaks, items: items))
    }
}

private struct HoldMenuModifier: ViewModifier {
    let title: String
    let radius: CGFloat
    let bleed: CGFloat
    let spot: HoldMenuSpot?
    let speaks: Bool
    let items: () -> [HoldMenuItem]
    @Environment(\.colorScheme) private var scheme
    @State private var place = HoldMenuPlace()
    @State private var opened = 0

    func body(content: Content) -> some View {
        content
            .background {
                HoldMenuAnchor(place: place)
                    .frame(width: spot?.width, height: spot?.height)
                    .offset(y: spot?.y ?? 0)
                    .accessibilityHidden(true)
            }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.38).onEnded { _ in open() })
            .appSensoryFeedback(.impact, trigger: opened)
            .accessibilityActions {
                if speaks {
                    ForEach(items()) { item in
                        Button(item.title) {
                            if case .action(let perform) = item.kind { perform() } else { open(at: item) }
                        }
                    }
                }
            }
    }

    private func open(at page: HoldMenuItem? = nil) {
        let items = items()
        guard !items.isEmpty, !HoldMenu.isOpen, let view = place.view else { return }
        if HoldMenu.open(title, items, page: page, from: view, radius: radius, bleed: bleed, isDark: scheme == .dark) {
            opened += 1
        }
    }
}

/// Where the held view is. Asked only when the menu opens, so scrolling costs nothing.
@MainActor
private final class HoldMenuPlace {
    weak var view: UIView?
}

private struct HoldMenuAnchor: UIViewRepresentable {
    let place: HoldMenuPlace

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        place.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { place.view = view }
}

// MARK: - Opening and closing

@MainActor
enum HoldMenu {
    private static var window: UIWindow?
    private static var state: HoldMenuState?

    /// A tap that ends a long press must not also do what a tap does.
    static var isOpen: Bool { state?.isShown == true }

    fileprivate static func open(
        _ title: String, _ items: [HoldMenuItem], page: HoldMenuItem?, from view: UIView,
        radius: CGFloat, bleed: CGFloat, isDark: Bool
    ) -> Bool {
        guard let source = view.window, let scene = source.windowScene else { return false }
        let held = view.convert(view.bounds, to: nil).insetBy(dx: -bleed, dy: 0).intersection(source.bounds)
        guard !held.isNull else { return false }
        let state = HoldMenuState(
            title: title, items: items, held: held, radius: radius, size: source.bounds.size, safeArea: source.safeAreaInsets
        )
        state.page = page
        let host = UIHostingController(rootView: HoldMenuView(state: state))
        host.view.backgroundColor = .clear
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.overrideUserInterfaceStyle = isDark ? .dark : .light
        window.rootViewController = host
        window.accessibilityViewIsModal = true
        window.isHidden = false
        self.window = window
        self.state = state
        cancelTouches(under: view)
        return true
    }

    /// The finger is still down: without this the page would scroll, or a button run, under the menu.
    private static func cancelTouches(under view: UIView) {
        DispatchQueue.main.async {
            var next: UIView? = view
            while let current = next {
                for gesture in current.gestureRecognizers ?? [] where gesture.isEnabled {
                    gesture.isEnabled = false
                    gesture.isEnabled = true
                }
                next = current.superview
            }
        }
    }

    static func close() {
        guard let closing = window, let state, state.isShown else { return }
        state.isShown = false
        closing.isUserInteractionEnabled = false
        UIAccessibility.post(notification: .screenChanged, argument: nil)
        Task {
            try? await Task.sleep(for: .milliseconds(240))
            closing.isHidden = true
            if window === closing { (window, self.state) = (nil, nil) }
        }
    }
}

@MainActor @Observable
private final class HoldMenuState {
    let title: String
    let items: [HoldMenuItem]
    let held: CGRect
    let radius: CGFloat
    let size: CGSize
    let safeArea: UIEdgeInsets
    var isShown = true
    /// The row whose page is open.
    var page: HoldMenuItem?

    init(title: String, items: [HoldMenuItem], held: CGRect, radius: CGFloat, size: CGSize, safeArea: UIEdgeInsets) {
        self.title = title
        self.items = items
        self.held = held
        self.radius = radius
        self.size = size
        self.safeArea = safeArea
    }
}

// MARK: - What it looks like

private struct HoldMenuView: View {
    let state: HoldMenuState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 48
    @State private var isVisible = false

    private static let width: CGFloat = 268, gap: CGFloat = 12, margin: CGFloat = 16

    var body: some View {
        ZStack(alignment: .topLeading) {
            backdrop
            placed
        }
        .frame(width: state.size.width, height: state.size.height, alignment: .topLeading)
        .ignoresSafeArea()
        .onAppear { withAnimation(Motion.smooth(reduceMotion: reduceMotion)) { isVisible = true } }
        .onChange(of: state.isShown) { _, isShown in
            if !isShown { withAnimation(.easeOut(duration: 0.18)) { isVisible = false } }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { HoldMenu.close() }
        }
        .accessibilityAction(.escape) { HoldMenu.close() }
    }

    private var backdrop: some View {
        let shape = AroundHeldView(held: state.held, radius: state.radius)
        let style = FillStyle(eoFill: true)
        return ZStack {
            shape.fill(.ultraThinMaterial, style: style)
            shape.fill(Color.page.opacity(0.45), style: style)
        }
        .contentShape(Rectangle())
        .onTapGesture { HoldMenu.close() }
        .opacity(isVisible ? 1 : 0)
        .accessibilityHidden(true)
    }

    // MARK: Its place: below what was held, or above, or over it if neither has room

    private var top: CGFloat { state.safeArea.top + 8 }
    private var bottom: CGFloat { state.size.height - max(state.safeArea.bottom, 8) - 8 }
    private var needed: CGFloat { CGFloat(state.items.count) * rowHeight + 64 }

    private enum Side { case below, above, over }

    private var side: Side {
        if state.held.maxY + Self.gap + needed <= bottom { return .below }
        return state.held.minY - Self.gap - needed >= top ? .above : .over
    }

    private var placed: some View {
        let isLeading = state.held.midX <= state.size.width / 2 + 1
        let from: CGFloat = side == .below ? state.held.maxY + Self.gap : top
        let to: CGFloat = side == .above ? state.held.minY - Self.gap : bottom
        let edge: Alignment = side == .below ? .top : .bottom
        let origin = UnitPoint(x: isLeading ? 0.15 : 0.85, y: side == .below ? 0 : 1)
        let start = max(Self.margin, min(
            isLeading ? state.held.minX : state.held.maxX - Self.width, state.size.width - Self.width - Self.margin
        ))
        let isStill = reduceMotion || AppSettings.reduceAnimation
        return panel
            .frame(width: Self.width)
            .scaleEffect(isVisible || isStill ? 1 : 0.86, anchor: origin)
            .opacity(isVisible ? 1 : 0)
            .frame(height: max(0, to - from), alignment: edge)
            .offset(x: start, y: from)
    }

    private var panel: some View {
        ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }.scrollIndicators(.hidden)
        }
        .background { surface }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("hold-menu")
    }

    @ViewBuilder
    private var surface: some View {
        if Look.isGlow {
            GlowRaised(radius: 28, depth: .card)
        } else {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            shape.fill(Color.elevated).tokenShadow(.lifted)
            shape.strokeBorder(Color.hairlineStrong, lineWidth: 1)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if let page = state.page {
                switch page.kind {
                case .page(let note, let items):
                    if let note { explanation(note) }
                    list(items)
                case .colors(let chosen, let choose):
                    HoldMenuColors(chosen: chosen) { hex in
                        HoldMenu.close()
                        choose(hex)
                    }
                case .action:
                    EmptyView()
                }
            } else {
                list(state.items)
            }
        }
        .padding(8)
        .frame(width: Self.width, alignment: .leading)
    }

    @ViewBuilder
    private var header: some View {
        if let page = state.page {
            Button { turn(to: nil) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.left").font(TypeScale.icon(13)).frame(width: 24)
                    Text(page.title.replacingOccurrences(of: "…", with: ""))
                    Spacer(minLength: 0)
                }
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(HoldMenuRowStyle())
            .accessibilityLabel("Back")
        } else {
            Text(state.title)
                .font(TypeScale.subhead)
                .foregroundStyle(Color.secondaryText)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.top, 9)
                .padding(.bottom, 7)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func explanation(_ text: String) -> some View {
        Text(text)
            .font(TypeScale.subhead)
            .foregroundStyle(Color.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 10)
    }

    private func list(_ items: [HoldMenuItem]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
            if !Look.isGlow, index > 0 {
                Rectangle().fill(Color.hairline).frame(height: 1).padding(.leading, 44)
            }
            row(item)
        }
    }

    private func row(_ item: HoldMenuItem) -> some View {
        let color: Color = item.isDestructive ? Color.overdue : Color.ink
        return Button { choose(item) } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .font(TypeScale.icon(17))
                    .foregroundStyle(item.colorHex.map { Color.text(hex: $0) } ?? color)
                    .frame(width: 24)
                Text(item.title)
                    .font(TypeScale.body)
                    .foregroundStyle(color)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                mark(item)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoldMenuRowStyle(isChosen: item.isChosen))
        .accessibilityAddTraits(item.isChosen ? .isSelected : [])
    }

    @ViewBuilder
    private func mark(_ item: HoldMenuItem) -> some View {
        if item.isChosen {
            Image(systemName: "checkmark")
                .font(TypeScale.icon(14))
                .foregroundStyle(Look.isGlow ? GlowColor.link : Color.ink)
        } else if case .action = item.kind {
            EmptyView()
        } else {
            Image(systemName: "chevron.right")
                .font(TypeScale.icon(12))
                .foregroundStyle(Color.secondaryText)
                .accessibilityHidden(true)
        }
    }

    private func choose(_ item: HoldMenuItem) {
        guard case .action(let perform) = item.kind else { return turn(to: item) }
        HoldMenu.close()
        perform()
    }

    private func turn(to page: HoldMenuItem?) {
        withAnimation(Motion.smooth(reduceMotion: reduceMotion)) { state.page = page }
    }
}

/// Everything but the view that was held.
private struct AroundHeldView: Shape {
    let held: CGRect
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRoundedRect(in: held, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        return path
    }
}

/// Buried while pushed or chosen in Glow; a pill of paper otherwise.
private struct HoldMenuRowStyle: ButtonStyle {
    var isChosen = false

    func makeBody(configuration: Configuration) -> some View {
        let isIn = isChosen || configuration.isPressed
        configuration.label
            .background {
                if Look.isGlow {
                    GlowBuried(radius: 18).opacity(isIn ? 1 : 0)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.pill).opacity(isIn ? 1 : 0)
                }
            }
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

/// Two rows of four.
private struct HoldMenuColors: View {
    let chosen: String
    let choose: (String) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
            ForEach(ColorChoiceRow.choices, id: \.hex) { choice in
                let isChosen = choice.hex.caseInsensitiveCompare(chosen) == .orderedSame
                Button { choose(choice.hex) } label: {
                    ZStack {
                        Circle().fill(Color.fill(hex: choice.hex)).frame(width: 32, height: 32)
                        if isChosen {
                            Image(systemName: "checkmark")
                                .font(TypeScale.captionBold)
                                .foregroundStyle(Color.onFill(hex: choice.hex))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoldMenuRowStyle(isChosen: isChosen))
                .accessibilityLabel(choice.name)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(.bottom, 2)
    }
}
