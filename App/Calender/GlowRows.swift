import SwiftUI
import Domain
import Application

// MARK: - The parts that the Glow screens share
//
// A list is one raised card with its rows directly in it, a thin line
// between two rows. Progress is a sunken track that is lit as far as it goes.

/// One raised card around rows.
struct GlowGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Group(subviews: content) { rows in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    if row.id != rows.first?.id {
                        Rectangle().fill(Color.hairline).frame(height: 1).accessibilityHidden(true)
                    }
                    row
                }
            }
        }
        .environment(\.isRowInCard, true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .background { GlowRaised(radius: 30, depth: .card) }
    }
}

/// A row with a checkbox: title, a quiet line below it, and what matters at the end.
struct GlowRow<Leading: View, Trailing: View>: View {
    let title: String
    var detail: String?
    var dot: Color?
    var isDone = false
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 4) {
            leading
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(TypeScale.body)
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? Color.secondaryText : Color.ink)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                if let detail { detailLine(detail) }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        // The checkbox, centered in 44 points, starts where the card's text does.
        .padding(.leading, -10)
        .frame(minHeight: AppPreferences().cardDensity == .compact ? 46 : 54)
        .contentShape(Rectangle())
        .animation(Motion.smooth(reduceMotion: reduceMotion), value: isDone)
    }

    private func detailLine(_ detail: String) -> some View {
        HStack(spacing: 7) {
            if let dot {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(dot)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
            }
            Text(detail)
                .font(TypeScale.caption)
                .foregroundStyle(Color.secondaryText)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
        }
    }
}

/// The time or date at the end of a row.
struct GlowRowNote: View {
    let text: String
    var isDone = false
    var isLate = false

    var body: some View {
        Text(text)
            .font(TypeScale.subhead)
            .strikethrough(isDone)
            .monospacedDigit()
            .foregroundStyle(isLate ? Color.overdue : Color.secondaryText)
            .lineLimit(1)
            .fixedSize()
    }
}

/// Sunken, and lit from the left as far as things are done.
struct GlowProgressLine: View {
    /// 0...1.
    let progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                track
                if progress > 0 {
                    lit.frame(width: max(9, geometry.size.width * min(1, progress)))
                }
            }
        }
        .frame(height: 9)
        .animation(Motion.number(reduceMotion: reduceMotion), value: progress)
        .accessibilityHidden(true)
    }

    private var track: some View {
        Capsule()
            .fill(
                LinearGradient(colors: [GlowColor.sunkenTop, GlowColor.sunkenBottom], startPoint: .top, endPoint: .bottom)
                    .shadow(.inner(color: GlowColor.inner, radius: 2.5, x: 1, y: 2))
            )
            .background { Capsule().fill(GlowColor.lip).offset(y: 1) }
    }

    private var lit: some View {
        Capsule()
            .fill(LinearGradient(colors: [GlowColor.litBottom, GlowColor.litTop], startPoint: .leading, endPoint: .trailing))
            .shadow(color: GlowColor.halo.opacity(0.6), radius: 3)
    }
}

/// The day on top of Today and of a day's page: its number in a sunken
/// window, its name, and how much of it is done.
struct GlowDayCard: View {
    let day: LocalDay
    let detail: String
    let progress: Double
    let caption: String
    /// Of the window.
    var side: CGFloat = 132

    var body: some View {
        HStack(spacing: 18) {
            Text("\(day.day)")
                .font(.custom(TypeScale.GlowWeight.extraLight.rawValue, fixedSize: side * 0.58))
                .tracking(-side * 0.026)
                .foregroundStyle(GlowColor.link)
                .shadow(color: GlowColor.halo.opacity(0.55), radius: 10)
                .contentTransition(.numericText(value: Double(day.day)))
                .frame(width: side, height: side)
                .background { GlowSunken(radius: 28) }
            VStack(alignment: .leading, spacing: 0) {
                Text(day.start(in: .current).formatted(.dateTime.weekday(.wide)))
                    .font(TypeScale.display(41))
                    .tracking(-1.8)
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(detail)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 2)
                GlowProgressLine(progress: progress)
                    .padding(.top, side > 120 ? 14 : 10)
                Text(caption)
                    .font(TypeScale.caption)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .background { GlowRaised(radius: 40) }
        // The window has a fixed size, so the words beside it stop growing.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// "‹ Areas", on the line of the menu button.
struct GlowBackButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(TypeScale.icon(13))
                Text(title).font(TypeScale.callout).lineLimit(1)
            }
            .foregroundStyle(Color.secondaryText)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
        }
        .buttonStyle(GlowFlatButtonStyle(radius: 15))
        .padding(.leading, -12)
    }
}

/// The large name of an area or a project, with its counts.
struct GlowTitle: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(TypeScale.roomTitle)
                .tracking(-1.9)
                .foregroundStyle(Color.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(TypeScale.subhead)
                .monospacedDigit()
                .foregroundStyle(Color.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A row that is one button: buried while it is pushed.
struct GlowRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? 1 : 0.4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background {
                GlowBuried(radius: 20)
                    .padding(.horizontal, -12)
                    .opacity(configuration.isPressed ? 1 : 0)
            }
            .animation(.easeOut(duration: 0.18), value: configuration.isPressed)
    }
}

/// "New project", as the last row of a card.
struct GlowLinkRow: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(TypeScale.body)
                .foregroundStyle(GlowColor.link)
                .frame(minHeight: 54)
        }
        .buttonStyle(GlowRowButtonStyle())
    }
}

/// A project as a row: its name, how far it is, and its tasks in numbers.
struct GlowProjectRow: View {
    @Environment(AppModel.self) private var model
    let project: Project
    let action: () -> Void

    var body: some View {
        let progress = model.progress(of: project)
        let percent = Int((progress * 100).rounded())
        Button {
            if !HoldMenu.isOpen { action() }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Circle()
                        .fill(Color.fill(hex: project.colorHex))
                        .frame(width: 7, height: 7)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                    Text(project.title)
                        .font(TypeScale.body)
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    GlowRowNote(text: "\(percent)%")
                }
                GlowProgressLine(progress: progress).padding(.top, 10)
                Text(counts)
                    .font(TypeScale.caption)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
                    .padding(.top, 8)
            }
            .padding(.vertical, 13)
        }
        .buttonStyle(GlowRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(project.title), \(percent) percent, \(counts)")
        .accessibilityAction { action() }
        .projectMenu(project, radius: 20, bleed: 12)
    }

    private var counts: String {
        GlowProjectRow.counts(model.tasks(inProject: project.id))
    }

    static func counts(_ tasks: [TaskRow]) -> String {
        guard !tasks.isEmpty else { return "No tasks yet" }
        let done = tasks.count { $0.task.isCompleted }
        return "\(tasks.count - done) open, \(done) done"
    }
}

/// The front of an area on the wheel. Without the soft shadows of the other
/// cards, because it turns under the finger.
struct GlowWheelSurface: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        let start = UnitPoint(x: 0.25, y: 0), end = UnitPoint(x: 0.75, y: 1)
        shape
            .fill(LinearGradient(colors: [GlowColor.raisedLit, GlowColor.raisedDeep], startPoint: start, endPoint: end))
            .shadow(color: GlowColor.drop, radius: 12, x: 9, y: 12)
        shape
            .strokeBorder(LinearGradient(colors: [GlowColor.rim, GlowColor.rimDeep], startPoint: start, endPoint: end), lineWidth: 1)
    }
}

/// "No routines yet", where rows would be.
struct GlowQuietRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(TypeScale.body)
            .foregroundStyle(Color.secondaryText)
            .frame(minHeight: 54)
    }
}
