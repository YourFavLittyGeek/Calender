import SwiftUI

// MARK: - The Glow design (Settings → Design)
//
// Cards are raised and smooth. Buttons lie flat, and are buried while pushed
// or chosen. What is written in or ticked is sunken. Only what matters is lit:
// blue in the dark, red in the light.

/// The page behind everything, in either design.
struct PageBackground: View {
    var body: some View {
        Group {
            if Look.isGlow {
                EllipticalGradient(
                    colors: [GlowColor.pageLit, GlowColor.pageDeep],
                    center: UnitPoint(x: 0.38, y: 0.26), startRadiusFraction: 0, endRadiusFraction: 0.75
                )
            } else {
                Color.page
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Icons

/// The thin icons of the bar and of the menu button, on a 24-point grid.
struct GlowIcon: View {
    enum Name { case areas, today, calendar, ask, plus, settings, close }
    let name: Name
    var size: CGFloat = 24

    init(_ name: Name, size: CGFloat = 24) {
        self.name = name
        self.size = size
    }

    init(_ room: Room, size: CGFloat = 24) {
        let name: Name = switch room {
        case .areas: .areas
        case .today: .today
        case .calendar: .calendar
        case .ask: .ask
        }
        self.init(name, size: size)
    }

    var body: some View {
        Lines(name: name)
            .stroke(style: StrokeStyle(lineWidth: 1.5 * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private struct Lines: Shape {
        let name: Name

        func path(in rect: CGRect) -> Path {
            var path = Path()
            func line(_ points: [(CGFloat, CGFloat)], closed: Bool = false) {
                path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                if closed { path.closeSubpath() }
            }
            func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
                path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
            }
            switch name {
            case .areas:
                line([(12, 4), (21, 8.5), (12, 13), (3, 8.5)], closed: true)
                line([(3, 13), (12, 17.5), (21, 13)])
            case .today:
                circle(12, 12, 4)
                line([(12, 3), (12, 5)])
                line([(12, 19), (12, 21)])
                line([(3, 12), (5, 12)])
                line([(19, 12), (21, 12)])
                line([(5.6, 5.6), (7, 7)])
                line([(17, 17), (18.4, 18.4)])
                line([(5.6, 18.4), (7, 17)])
                line([(17, 7), (18.4, 5.6)])
            case .calendar:
                path.addRoundedRect(
                    in: CGRect(x: 4, y: 5, width: 16, height: 15), cornerSize: CGSize(width: 3, height: 3)
                )
                line([(4, 10), (20, 10)])
                line([(8, 3), (8, 6)])
                line([(16, 3), (16, 6)])
            case .ask:
                func curve(_ x: CGFloat, _ y: CGFloat, _ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat)) {
                    path.addCurve(
                        to: CGPoint(x: x, y: y),
                        control1: CGPoint(x: a.0, y: a.1), control2: CGPoint(x: b.0, y: b.1)
                    )
                }
                path.move(to: CGPoint(x: 12, y: 4))
                curve(20, 12, (12.8, 9), (15, 11.2))
                curve(12, 20, (15, 12.8), (12.8, 15))
                curve(4, 12, (11.2, 15), (9, 12.8))
                curve(12, 4, (9, 11.2), (11.2, 9))
                path.closeSubpath()
            case .plus:
                line([(12, 5), (12, 19)])
                line([(5, 12), (19, 12)])
            case .settings:
                line([(4, 8), (13, 8)])
                line([(17, 8), (20, 8)])
                line([(4, 16), (7, 16)])
                line([(11, 16), (20, 16)])
                circle(15, 8, 2)
                circle(9, 16, 2)
            case .close:
                line([(7, 7), (17, 17)])
                line([(17, 7), (7, 17)])
            }
            return path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
        }
    }
}

// MARK: - Rows in a card

private struct RowInCardKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Task and event cards then lie directly in the card around them, without a surface of their own.
    var isRowInCard: Bool {
        get { self[RowInCardKey.self] }
        set { self[RowInCardKey.self] = newValue }
    }
}

// MARK: - Choosing the design

/// Two small previews, each split into its light and dark side.
struct DesignPicker: View {
    @Binding var design: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 14) {
            ForEach(DesignSetting.allCases) { item in
                let isChosen = design == item.rawValue
                Button { design = item.rawValue } label: {
                    VStack(spacing: 10) {
                        HStack(spacing: 0) {
                            preview(item, isDark: false)
                            preview(item, isDark: true)
                        }
                        .frame(height: 112)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        HStack(spacing: 5) {
                            Text(item.title).font(TypeScale.calloutSemibold)
                            if isChosen { Image(systemName: "checkmark").font(TypeScale.captionBold) }
                        }
                        .foregroundStyle(Color.ink)
                    }
                    .padding(11)
                    .background { cardShape(isChosen: isChosen) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.title) design")
                .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("design-\(item.rawValue)")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .appSensoryFeedback(.selection, trigger: design)
    }

    /// In Glow the chosen one is buried, like every button.
    @ViewBuilder
    private func cardShape(isChosen: Bool) -> some View {
        if Look.isGlow {
            GlowBuried(radius: 23).opacity(isChosen ? 1 : 0)
        } else {
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .fill(Color.elevated)
                .strokeBorder(isChosen ? Color.ink : Color.hairlineStrong, lineWidth: isChosen ? 2 : 1)
        }
    }

    /// Fixed colors: each preview shows its own design, whichever is in use.
    @ViewBuilder
    private func preview(_ item: DesignSetting, isDark: Bool) -> some View {
        switch item {
        case .paper:
            ZStack {
                color(isDark ? 0x000000 : 0xF7F5F0)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(
                        colors: isDark ? [color(0x1A1A20), color(0x0C0C10)] : [.white, color(0xF3EFE6)],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
                    .overlay {
                        Text("28")
                            .font(.custom("Didot", fixedSize: 27))
                            .foregroundStyle(isDark ? color(0xF5F2EA) : color(0x1A1712))
                    }
                    .overlay(alignment: .top) {
                        HStack(spacing: 6) {
                            ForEach(0..<4, id: \.self) { _ in
                                Capsule().fill(color(0x8E9096)).frame(width: 2.5, height: 9)
                            }
                        }
                        .offset(y: -4)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 17)
            }
        case .glow:
            ZStack {
                color(isDark ? 0x121316 : 0xE6E8ED)
                VStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            color(isDark ? 0x15161B : 0xD5D9E0)
                                .shadow(.inner(color: .black.opacity(isDark ? 0.7 : 0.25), radius: 3, y: 3))
                        )
                        .overlay {
                            GlowLight()
                                .scaleEffect(0.62)
                                .environment(\.colorScheme, isDark ? .dark : .light)
                                .overlay {
                                    Text("28")
                                        .font(.custom(TypeScale.GlowWeight.medium.rawValue, fixedSize: 14))
                                        .foregroundStyle(color(isDark ? 0x04121D : 0x3A0703))
                                }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .frame(height: 42)
                    Text("Mon")
                        .font(.custom(TypeScale.GlowWeight.light.rawValue, fixedSize: 14))
                        .foregroundStyle(color(isDark ? 0xF3F3F6 : 0x212228))
                }
                .padding(7)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(
                            colors: isDark ? [color(0x34353A), color(0x1F2024)] : [.white, color(0xE4E7EC)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        .shadow(color: .black.opacity(isDark ? 0.5 : 0.14), radius: 4, x: 2, y: 4)
                }
                .padding(.horizontal, 7)
            }
        }
    }

    private func color(_ hex: UInt32) -> Color { .adaptive(light: hex, dark: hex) }
}
