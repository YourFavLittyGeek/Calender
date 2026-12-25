import SwiftUI
import WidgetKit
import AppIntents

// MARK: - Home & Lock Screen widgets: the desk, outside the app
//
// Same world as the rooms, shrunk to widget sizes: task + date
// column (small C and medium B — date always right, ring below
// the date at bottom-right), spiral pad (large, upcoming below),
// taller book-spine shelf with next-task strip (medium), desk
// lamp (small; idle play, running icon trio), and the Lock
// Screen trio (circular ring, rectangular check + sunrise +
// mini ring, inline count). Refinements chosen 2026-12-25.
// Design: ~/workspace/calender-widgets.html mockup,
// docs/widgets-design.md.
//
// Alignment rules (audited 2026-12-25 — text sat off-grid):
// one left inset per widget, every row's icons/titles/times on
// fixed columns, tabular digits everywhere a number can change,
// tracked caps offset by half their tracking so the optical
// centre is the real centre (tracking pads the trailing edge),
// titles truncate instead of pushing times off the right edge,
// and bottom-anchored pieces share one bottom edge.
//
// Everything drawn comes from the WidgetSnapshot the app writes to
// the App Group on every model read (App/Shared/
// WidgetSnapshotShared.swift). No database, no demo data: before
// the app has ever written a snapshot — or after midnight, when
// the snapshot is yesterday's — the date is still right and the
// counts say "Open Calender" instead of inventing a day.
//
// Tokens are restated here (the extension cannot see Design.swift,
// as with the Live Activity): warm paper / AMOLED by colour
// scheme, red weekday, bold Didot day, mono month, ring in the
// desk page's bottom-right corner, simplified metallic clips.

private enum Paper {
    static func top(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.10, green: 0.10, blue: 0.125)
            : Color.white
    }
    static func bottom(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.047, green: 0.047, blue: 0.063)
            : Color(red: 0.953, green: 0.937, blue: 0.914)
    }
    static func ink(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.961, green: 0.949, blue: 0.918)
            : Color(red: 0.102, green: 0.090, blue: 0.071)
    }
    static func secondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.655, green: 0.620, blue: 0.565)
            : Color(red: 0.431, green: 0.404, blue: 0.361)
    }
    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.12)
            : Color.black.opacity(0.09)
    }
    static func overdue(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 1.0, green: 0.55, blue: 0.50)
            : Color(red: 0.706, green: 0.137, blue: 0.094)
    }
    static let milestone = Color(red: 0.573, green: 0.251, blue: 0.055)
    static let ringGreen = Color(red: 0.18, green: 0.70, blue: 0.42)
    /// Swipe Tomorrow's indigo, for the sunrise Schedule circle.
    static func tomorrow(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.55, green: 0.58, blue: 1.0)
            : Color(red: 0.25, green: 0.28, blue: 0.85)
    }
    static let lamp = Color(red: 1.0, green: 0.76, blue: 0.42)
    static let lampRoom = Color(red: 0.035, green: 0.028, blue: 0.022)
    static let warmWhite = Color(red: 1.0, green: 0.96, blue: 0.90)

    static func didot(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(
            bold ? "Didot-Bold" : "Didot", size: size,
            relativeTo: .largeTitle
        )
    }

    /// Stored area colour from hex; secondary ink when absent/bad.
    static func fill(hex: String?, scheme: ColorScheme) -> Color {
        guard let rgb = rgb(hex) else { return secondary(scheme) }
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }

    /// White or warm ink on an area fill, whichever contrasts more
    /// (the app's Color.onFill rule; white alone failed 4.5:1 on
    /// most seed colours).
    static func onFill(hex: String?) -> Color {
        guard let rgb = rgb(hex) else { return .white }
        func linear(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92
                : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb.0)
            + 0.7152 * linear(rgb.1) + 0.0722 * linear(rgb.2)
        let whiteContrast = 1.05 / (luminance + 0.05)
        let inkContrast = (luminance + 0.05) / 0.058
        return whiteContrast >= inkContrast
            ? .white
            : Color(red: 0.102, green: 0.090, blue: 0.071)
    }

    private static func rgb(_ hex: String?) -> (Double, Double, Double)? {
        guard let hex else { return nil }
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16)
        else { return nil }
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }
}

// MARK: - Timeline

struct CalenderWidgetEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot?
    /// The snapshot describes an earlier day (app not opened since
    /// midnight): date stays right, counts/rows are not shown as
    /// today's.
    var isStale: Bool {
        guard let snapshot else { return true }
        return !Calendar.current.isDate(
            snapshot.dayStart, inSameDayAs: date
        )
    }
    var live: WidgetSnapshot? { isStale ? nil : snapshot }
}

struct CalenderWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> CalenderWidgetEntry {
        CalenderWidgetEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(
        in context: Context,
        completion: @escaping (CalenderWidgetEntry) -> Void
    ) {
        completion(CalenderWidgetEntry(
            date: Date(), snapshot: WidgetSharedStore.snapshot
        ))
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<CalenderWidgetEntry>) -> Void
    ) {
        let now = Date()
        let snapshot = WidgetSharedStore.snapshot
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(
            for: calendar.date(byAdding: .day, value: 1, to: now) ?? now
        )
        // Roll the date at midnight even if the refresh is late;
        // ask for a fresh timeline at the next task's start, the
        // focus end, or midnight — whichever comes first. The app
        // also reloads all timelines on every snapshot change, so
        // this policy is only the floor while the app stays closed.
        var refresh = midnight
        if let snapshot, !CalenderWidgetEntry(
            date: now, snapshot: snapshot
        ).isStale {
            let upcoming = (snapshot.items + snapshot.upcoming)
                .compactMap(\.startDate)
                + [snapshot.focus.endDate].compactMap { $0 }
            if let next = upcoming.filter({ $0 > now }).min() {
                refresh = min(refresh, next)
            }
        }
        if refresh.timeIntervalSince(now) < 60 {
            refresh = now.addingTimeInterval(60)
        }
        let entries = [
            CalenderWidgetEntry(date: now, snapshot: snapshot),
            CalenderWidgetEntry(date: midnight, snapshot: snapshot),
        ]
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }
}

// MARK: - Shared pieces

/// Simplified metallic clips: the pad's spiral, reduced to what a
/// widget can hold — gradient capsule, punch hole, soft shadow.
private struct WidgetClips: View {
    var count: Int

    var body: some View {
        HStack {
            ForEach(0..<count, id: \.self) { _ in
                Capsule()
                    .fill(LinearGradient(
                        colors: [
                            Color(red: 0.23, green: 0.23, blue: 0.24),
                            Color(red: 0.56, green: 0.56, blue: 0.58),
                            Color(red: 0.95, green: 0.95, blue: 0.97),
                            Color(red: 0.68, green: 0.68, blue: 0.70),
                            Color(red: 0.11, green: 0.11, blue: 0.12),
                        ],
                        startPoint: .leading, endPoint: .trailing
                    ))
                    .frame(width: 7, height: 16)
                    .overlay(alignment: .bottom) {
                        Circle()
                            .fill(Color.black.opacity(0.45))
                            .frame(width: 3.5, height: 3.5)
                            .padding(.bottom, 2)
                    }
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                if count > 1 { Spacer(minLength: 0) }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Red weekday, bold Didot day, mono month — notification B's date
/// column, from the entry's own date so it is right even when the
/// snapshot is stale or absent.
private struct DateColumn: View {
    let date: Date
    var daySize: CGFloat = 56
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // FRI / day / DEC share one optical centre: each line is
        // centred in the full column width, and tracked lines are
        // shifted right by half their tracking — SwiftUI tracking
        // pads after the last glyph too, which otherwise leaves
        // tracked caps sitting visibly left of the day number.
        VStack(spacing: 2) {
            Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                .font(.system(.caption, weight: .bold))
                .tracking(2.2)
                .foregroundStyle(Paper.overdue(scheme))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .center)
                .offset(x: 1.1)
            Text("\(Calendar.current.component(.day, from: date))")
                .font(Paper.didot(daySize, bold: true))
                .monospacedDigit()
                .foregroundStyle(Paper.ink(scheme))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(
                    maxWidth: .infinity,
                    minHeight: daySize * 1.02,
                    alignment: .center
                )
            Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(.system(.caption, design: .monospaced))
                .tracking(4)
                .foregroundStyle(Paper.secondary(scheme))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .center)
                .offset(x: 2)
        }
        .multilineTextAlignment(.center)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// The desk page's bottom-right progress ring.
private struct DoneRing: View {
    let snapshot: WidgetSnapshot?
    var size: CGFloat = 36
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Circle()
                .stroke(Paper.hairline(scheme), lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: snapshot?.doneFraction ?? 0)
                .stroke(
                    Paper.ringGreen,
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            Text(label)
                .font(.system(size: size * 0.28, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Paper.ink(scheme))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: size, height: size, alignment: .center)
        }
        .frame(width: size, height: size)
        .accessibilityLabel(accessibilityLabel)
    }

    private var label: String {
        guard let snapshot else { return "—" }
        if snapshot.totalCount > 0,
           snapshot.doneCount == snapshot.totalCount {
            return "✓"
        }
        return "\(Int((snapshot.doneFraction * 100).rounded()))%"
    }

    private var accessibilityLabel: String {
        guard let snapshot else { return "Open Calender" }
        return "\(snapshot.doneCount) of \(snapshot.totalCount) done, "
            + "\(snapshot.openCount) left"
    }
}

/// One actionable row: check + sunrise circles (the intents),
/// area dot, title, mono time. Title is a neutral label when
/// hidden. The sunrise Schedule circle shows on today's rows
/// (medium); the large pad's upcoming rows are already future
/// days, so they keep the check only. Scope/Focus is deliberately
/// absent: a third circle would crush the title at medium width,
/// and Focus already has its own lamp widget.
private struct WidgetTaskRow: View {
    let item: WidgetItem
    var showSchedule: Bool = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Fixed columns: circles 26, dot 8, title flexible and
        // truncating, time trailing on the shared right edge —
        // every row's title starts and time ends at the same x.
        HStack(alignment: .center, spacing: 8) {
            Button(intent: CompleteWidgetItemIntent(item: item)) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .light))
                    .foregroundStyle(Paper.secondary(scheme))
                    .frame(width: 26, height: 26)
                    .overlay {
                        Circle().strokeBorder(
                            Paper.secondary(scheme).opacity(0.55),
                            lineWidth: 1.5
                        )
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Complete \(item.title ?? "task")")
            if showSchedule {
                Button(intent: ScheduleWidgetItemIntent(item: item)) {
                    Image(systemName: "sunrise")
                        .font(.system(size: 11, weight: .light))
                        .foregroundStyle(Paper.tomorrow(scheme))
                        .frame(width: 26, height: 26)
                        .overlay {
                            Circle().strokeBorder(
                                Paper.tomorrow(scheme).opacity(0.55),
                                lineWidth: 1.5
                            )
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "Schedule \(item.title ?? "task") tomorrow"
                )
            }
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Paper.fill(hex: item.colorHex, scheme: scheme))
                .frame(width: 8, height: 8)
            Text(item.title ?? "Task")
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Paper.ink(scheme))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let timeText = item.timeText {
                Text(timeText)
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(item.isOverdue
                        ? Paper.overdue(scheme) : Paper.secondary(scheme))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .frame(height: 26)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

private struct PaperBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(
            colors: [Paper.top(scheme), Paper.bottom(scheme)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}

// MARK: - Today (small desk page, medium desk + next 3)

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "CalenderTodayWidget",
            provider: CalenderWidgetProvider()
        ) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(for: .widget) { PaperBackground() }
        }
        .configurationDisplayName("Today")
        .description("Next task beside today's date column, progress ring below the date. Check completes, sunrise schedules tomorrow.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct TodayWidgetView: View {
    let entry: CalenderWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if family == .systemMedium {
                medium
            } else {
                small
            }
        }
        .widgetURL(WidgetLink.today)
    }

    /// Small C (chosen 2026-12-25): task left with its check,
    /// date column right behind the hairline with clips over the
    /// date, progress circle below the right-side date at the
    /// bottom-right corner.
    private var small: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("NEXT")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(2)
                    .foregroundStyle(Paper.secondary(scheme))
                    .lineLimit(1)
                Text(nextTitle)
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Paper.ink(scheme))
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(nextMeta)
                    .font(.system(size: 10, design: .monospaced))
                    .minimumScaleFactor(0.8)
                    .monospacedDigit()
                    .foregroundStyle(nextIsOverdue
                        ? Paper.overdue(scheme) : Paper.secondary(scheme))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                if let next = entry.live?.nextItem {
                  HStack(spacing: 8) {
                    Button(intent: CompleteWidgetItemIntent(item: next)) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .light))
                            .foregroundStyle(Paper.secondary(scheme))
                            .frame(width: 28, height: 28)
                            .overlay {
                                Circle().strokeBorder(
                                    Paper.secondary(scheme).opacity(0.55),
                                    lineWidth: 1.5
                                )
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        "Complete \(next.title ?? "task")"
                    )
                    Button(intent: ScheduleWidgetItemIntent(item: next)) {
                        Image(systemName: "sunrise")
                            .font(.system(size: 12, weight: .light))
                            .foregroundStyle(Paper.tomorrow(scheme))
                            .frame(width: 28, height: 28)
                            .overlay {
                                Circle().strokeBorder(
                                    Paper.tomorrow(scheme).opacity(0.55),
                                    lineWidth: 1.5
                                )
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        "Schedule \(next.title ?? "task") tomorrow"
                    )
                  }
                }
            }
            .frame(
                maxWidth: .infinity, maxHeight: .infinity,
                alignment: .topLeading
            )
            Rectangle()
                .fill(Paper.hairline(scheme))
                .frame(width: 1)
                .frame(maxHeight: .infinity)
            VStack(spacing: 2) {
                WidgetClips(count: 3)
                    .padding(.horizontal, 4)
                    .offset(y: -6)
                DateColumn(date: entry.date, daySize: 36)
                Spacer(minLength: 0)
                // Bottom edge shared with the check/sunrise duo;
                // ring centred on the date-column axis (FRI/day/
                // DEC/clips/ring one centre line), still in the
                // bottom-right area below the date.
                DoneRing(snapshot: entry.live)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(width: 58)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var nextTitle: String {
        guard let snapshot = entry.live else { return "Open Calender" }
        guard let next = snapshot.nextItem else { return "All done ✓" }
        return next.title ?? "Task"
    }

    private var nextMeta: String {
        guard let snapshot = entry.live else { return "" }
        guard let next = snapshot.nextItem else {
            return "Nothing left today"
        }
        let left = "\(snapshot.openCount) left"
        if let time = next.timeText {
            return "\(time) · \(left)"
        }
        return left
    }

    private var nextIsOverdue: Bool {
        entry.live?.nextItem?.isOverdue ?? false
    }

    /// Medium B (chosen 2026-12-25): same family as small C —
    /// rows left on the shared left edge, date column right
    /// behind the hairline, ring below the date bottom-right.
    private var medium: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 11) {
                if let snapshot = entry.live, !snapshot.items.isEmpty {
                    ForEach(snapshot.items.prefix(3)) { item in
                        WidgetTaskRow(item: item, showSchedule: true)
                    }
                } else {
                    Text(entry.live == nil ? "Open Calender" : "All done ✓")
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(Paper.secondary(scheme))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(
                maxWidth: .infinity, maxHeight: .infinity,
                alignment: .leading
            )
            Rectangle()
                .fill(Paper.hairline(scheme))
                .frame(width: 1)
                .frame(maxHeight: .infinity)
            VStack(spacing: 2) {
                WidgetClips(count: 3)
                    .padding(.horizontal, 6)
                    .offset(y: -6)
                DateColumn(date: entry.date, daySize: 40)
                Spacer(minLength: 0)
                DoneRing(snapshot: entry.live)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(width: 84)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

}

// MARK: - Shelf (medium)

struct ShelfWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "CalenderShelfWidget",
            provider: CalenderWidgetProvider()
        ) { entry in
            ShelfWidgetView(entry: entry)
                .containerBackground(for: .widget) { PaperBackground() }
        }
        .configurationDisplayName("Areas Shelf")
        .description("Your areas as book spines. Tap a spine to open Areas filtered to it.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

private struct ShelfWidgetView: View {
    let entry: CalenderWidgetEntry
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Exact budget, medium 338x158, own padding 12x10 ->
        // inner 314x138: spine max 109 + shelf line 4 + gap 6
        // + strip 16 = 135, top spacer absorbs the slack so the
        // strip always sits on the bottom padding edge. Spine
        // bottoms rest exactly on the shelf line (no gap).
        VStack(spacing: 0) {
            if let snapshot = entry.live, !snapshot.areas.isEmpty {
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(snapshot.areas.prefix(9)) { area in
                        spine(area)
                    }
                }
                Rectangle()
                    .fill(Paper.ink(scheme))
                    .frame(height: 4)
                strip(snapshot)
                    .padding(.top, 6)
            } else {
                Spacer(minLength: 0)
                Text("Open Calender")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Paper.secondary(scheme))
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .widgetURL(WidgetLink.areas)
    }

    /// Next-task strip under the shelf line: title on the left
    /// inset, mono time on the shared right edge, baseline-aligned.
    private func strip(_ snapshot: WidgetSnapshot) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(snapshot.nextItem.map {
                "Next · \($0.title ?? "Task")"
            } ?? "All done ✓")
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(Paper.ink(scheme))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let time = snapshot.nextItem?.timeText {
                Text(time)
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Paper.secondary(scheme))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .frame(height: 16)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func spine(_ area: WidgetArea) -> some View {
        // Taller than the first shelf (B): spines use the full
        // medium height above the strip, names legible at a glance.
        let height = 84 + CGFloat(min(area.openCount, 5)) * 5
        // padding 12 + pill 14 + icon 14 + min spacers 4
        let nameHeight = height - 44
        return Link(destination: WidgetLink.area(area.id)) {
            VStack(spacing: 0) {
                Text("\(area.openCount)")
                    .font(.system(size: 11, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Paper.onFill(hex: area.colorHex))
                    .lineLimit(1)
                    .frame(minWidth: 24, minHeight: 14, alignment: .center)
                    .background(
                        Paper.onFill(hex: area.colorHex).opacity(0.22),
                        in: Capsule()
                    )
                Spacer(minLength: 2)
                if let name = area.name {
                    // Vertical name centred in a fixed box so every
                    // spine's name shares one centre line; tracking
                    // offset keeps the optical centre true.
                    Text(name.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(Paper.onFill(hex: area.colorHex))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: nameHeight, alignment: .center)
                        .rotationEffect(.degrees(-90))
                        .frame(width: 15, height: nameHeight, alignment: .center)
                        .clipped()
                }
                Spacer(minLength: 2)
                Image(systemName: area.iconName)
                    .font(.system(size: 12, weight: .light))
                    .foregroundStyle(Paper.onFill(hex: area.colorHex))
                    .frame(width: 14, height: 14, alignment: .center)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipped()
            .background(
                Paper.fill(hex: area.colorHex, scheme: scheme)
                    .opacity(area.openCount == 0 ? 0.45 : 1),
                in: UnevenRoundedRectangle(
                    topLeadingRadius: 8, bottomLeadingRadius: 3,
                    bottomTrailingRadius: 3, topTrailingRadius: 8,
                    style: .continuous
                )
            )
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(
            "\(area.name ?? "Area"), \(area.openCount) open tasks"
        )
    }
}

// MARK: - Pad (large)

struct PadWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "CalenderPadWidget",
            provider: CalenderWidgetProvider()
        ) { entry in
            PadWidgetView(entry: entry)
                .containerBackground(for: .widget) { PaperBackground() }
        }
        .configurationDisplayName("Calendar Pad")
        .description("This month's spiral pad with icon-tile days, plus what's coming up.")
        .supportedFamilies([.systemLarge])
        .contentMarginsDisabled()
    }
}

private struct PadWidgetView: View {
    let entry: CalenderWidgetEntry
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Exact budget, large 338x354, own padding 12 ->
        // inner 314x330, distributed evenly, no spacer dumping
        // slack in one gap: clips 16 + header 18 + weekday 10 +
        // grid 166 (6 rows x 26 + 5 row gaps x 2) + upcoming 96
        // (divider 1 + 7 + 3 rows x 26 + 2 gaps x 5), with four
        // even 6pt section gaps = 330. Header, weekday row, grid
        // and divider all span the full inner width, so December
        // and "N open" sit on the grid's left/right insets.
        VStack(spacing: 6) {
            // Clip centres over the grid columns: column width
            // (314 - 6x3) / 7 = 42.29, centre 21.14, clip 7 wide
            // -> horizontal padding 17.6.
            WidgetClips(count: 7)
                .padding(.horizontal, 17.6)
            header
            if let snapshot = entry.live {
                weekdayRow(snapshot)
                grid(snapshot)
                upcoming(snapshot)
            } else {
                Spacer(minLength: 0)
                Text("Open Calender")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Paper.secondary(scheme))
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .widgetURL(WidgetLink.calendar)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(entry.date.formatted(.dateTime.month(.wide)))
                .font(.system(.headline, weight: .bold))
                .foregroundStyle(Paper.ink(scheme))
            Text("\(Calendar.current.component(.year, from: entry.date))")
                .font(.system(.headline))
                .monospacedDigit()
                .foregroundStyle(Paper.secondary(scheme))
            Spacer(minLength: 8)
            if let snapshot = entry.live {
                Text("\(snapshot.openCount) open")
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Paper.secondary(scheme))
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .lineLimit(1)
        .frame(height: 18)
    }

    private func weekdayRow(_ snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: 3) {
            ForEach(
                Array(snapshot.weekdayInitials.enumerated()),
                id: \.offset
            ) { _, initial in
                Text(initial)
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(Paper.secondary(scheme))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .frame(height: 10)
                    .offset(x: 0.5)
            }
        }
    }

    private func grid(_ snapshot: WidgetSnapshot) -> some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: 3), count: 7
            ),
            spacing: 2
        ) {
            ForEach(snapshot.monthDays) { day in
                cell(day)
            }
        }
    }

    @ViewBuilder
    private func cell(_ day: WidgetMonthDay) -> some View {
        ZStack(alignment: .bottomTrailing) {
            if let icon = day.tileIconName, day.inMonth {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(day.isMilestone
                        ? Paper.milestone
                        : Paper.fill(hex: day.tileColorHex, scheme: scheme)
                            .opacity(0.88))
                    .frame(width: 26, height: 26)
                    .overlay {
                        Image(systemName: icon)
                            .font(.system(size: 12, weight: .light))
                            .foregroundStyle(day.isMilestone
                                ? Color.white
                                : Paper.onFill(hex: day.tileColorHex))
                    }
                    .overlay {
                        if day.isToday {
                            RoundedRectangle(
                                cornerRadius: 8, style: .continuous
                            )
                            .strokeBorder(Paper.ink(scheme), lineWidth: 1.8)
                            .frame(width: 26, height: 26)
                        }
                    }
                    // Badge inside the TILE's bottom-right corner
                    // (it used to anchor to the wider cell, so it
                    // floated away from the tile it belongs to).
                    .overlay(alignment: .bottomTrailing) {
                        Text("\(day.dayNumber)")
                            .font(.system(size: 8, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(Paper.secondary(scheme))
                            .lineLimit(1)
                            .frame(
                                minWidth: 14, minHeight: 11,
                                alignment: .center
                            )
                            .background(Paper.top(scheme), in: Capsule())
                            .padding(.trailing, 1)
                            .padding(.bottom, 1)
                    }
            } else if day.isToday {
                Text("\(day.dayNumber)")
                    .font(.system(.subheadline, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Paper.top(scheme))
                    .frame(width: 26, height: 26)
                    .background(Paper.ink(scheme), in: Circle())
            } else {
                Text("\(day.dayNumber)")
                    .font(.system(.subheadline))
                    .monospacedDigit()
                    .foregroundStyle(day.inMonth
                        ? Paper.ink(scheme)
                        : Paper.secondary(scheme).opacity(0.45))
                    .frame(width: 26, height: 26)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 26, alignment: .center)
        .accessibilityLabel(
            "\(day.dayNumber)\(day.isToday ? ", today" : "")"
                + (day.count > 0 ? ", \(day.count) tasks" : "")
        )
    }

    @ViewBuilder
    private func upcoming(_ snapshot: WidgetSnapshot) -> some View {
        let rows = Array(snapshot.upcoming.prefix(3))
        // Divider spans the full inner width, same inset as the
        // grid; rows are the fixed-column WidgetTaskRow (check
        // 26 / dot 8 / title truncating / time on the shared
        // right edge, 26 tall). Height is reserved at 96
        // (divider 1 + 7 + 3x26 + 2x5) even with fewer rows, so
        // the grid above never shifts and no gap opens up.
        VStack(spacing: 0) {
            Rectangle()
                .fill(Paper.hairline(scheme))
                .frame(height: 1)
            VStack(spacing: 5) {
                if rows.isEmpty {
                    Text("Nothing upcoming")
                        .font(.system(.caption))
                        .foregroundStyle(Paper.secondary(scheme))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 26)
                } else {
                    ForEach(rows) { item in
                        WidgetTaskRow(item: item)
                    }
                }
            }
            .padding(.top, 7)
        }
        .frame(height: 96, alignment: .top)
    }
}

// MARK: - Focus lamp (small)

struct FocusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "CalenderFocusWidget",
            provider: CalenderWidgetProvider()
        ) { entry in
            FocusWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    ZStack {
                        Paper.lampRoom
                        RadialGradient(
                            colors: [Paper.lamp.opacity(0.32), .clear],
                            center: .top, startRadius: 0, endRadius: 150
                        )
                    }
                }
        }
        .configurationDisplayName("Focus")
        .description("The desk lamp: start Focus on your next task, or pause the running session.")
        .supportedFamilies([.systemSmall])
    }
}

private struct FocusWidgetView: View {
    let entry: CalenderWidgetEntry

    private var focus: WidgetFocus? { entry.live?.focus }
    private var isRunning: Bool { focus?.isActive ?? false }

    var body: some View {
        // Idle (A): label, length, next task, one play circle.
        // Running (B): bigger lamp glow, larger timer, task name,
        // and the Live Activity icon trio in fixed positions —
        // pause/play · plus-circle extend · check finish.
        VStack(spacing: 2) {
            Text("FOCUS")
                .font(.system(size: 10, weight: .bold))
                .tracking(2.4)
                .foregroundStyle(Paper.lamp)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .center)
                .offset(x: 1.2)
            timerText
            Text(subtitle)
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(Paper.warmWhite.opacity(0.75))
                .lineLimit(1)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 2)
            Spacer(minLength: 0)
            controls
        }
        .background {
            if isRunning {
                RadialGradient(
                    colors: [Paper.lamp.opacity(0.30), .clear],
                    center: .center, startRadius: 0, endRadius: 110
                )
                .allowsHitTesting(false)
            }
        }
        .widgetURL(WidgetLink.focus)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder
    private var timerText: some View {
        Group {
            if let focus, focus.isActive, !focus.isPaused,
               let end = focus.endDate {
                Text(
                    timerInterval: min(entry.date, end)...end,
                    countsDown: true
                )
            } else if let focus, focus.isActive {
                Text(Self.timeText(focus.pausedRemaining))
            } else {
                Text("\(focus?.startMinutes ?? 25):00")
            }
        }
        .font(Paper.didot(isRunning ? 44 : 38))
        .monospacedDigit()
        .foregroundStyle(Paper.warmWhite)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .multilineTextAlignment(.center)
        .frame(
            maxWidth: .infinity,
            minHeight: isRunning ? 46 : 40,
            alignment: .center
        )
    }

    private var subtitle: String {
        guard let focus else { return "Open Calender" }
        if focus.isActive {
            let state = focus.isPaused ? "Paused" : "Focusing"
            if let title = focus.taskTitle { return "\(state) · \(title)" }
            return state
        }
        if let title = focus.nextTaskTitle { return title }
        return focus.nextTaskID == nil ? "Nothing open" : "Next task"
    }

    @ViewBuilder
    private var controls: some View {
        if let focus, focus.isActive {
            HStack(alignment: .center, spacing: 10) {
                Button(intent: ToggleWidgetFocusIntent()) {
                    circle(focus.isPaused ? "play" : "pause", size: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    focus.isPaused ? "Resume focus" : "Pause focus"
                )
                Button(intent: ExtendWidgetFocusIntent()) {
                    circle("plus.circle", size: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "Extend \(focus.extendMinutes ?? 5) minutes"
                )
                Button(intent: FinishWidgetFocusIntent()) {
                    circle("checkmark", size: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Finish focus")
            }
            .frame(maxWidth: .infinity, alignment: .center)
        } else {
            // Starting needs the app running (session record, Live
            // Activity, chime), so the intent opens it and queues
            // the same Focus command a notification action queues.
            Button(intent: StartWidgetFocusIntent(
                taskID: focus?.nextTaskID
            )) {
                circle("play", size: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start focus")
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func circle(_ symbol: String, size: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .light))
            .foregroundStyle(Paper.warmWhite)
            .frame(width: size, height: size, alignment: .center)
            .background(Color.white.opacity(0.10), in: Circle())
            .overlay {
                Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
            }
            .contentShape(Circle())
    }

    private static func timeText(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Lock Screen (circular, rectangular, inline)

struct LockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "CalenderLockWidget",
            provider: CalenderWidgetProvider()
        ) { entry in
            LockWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    AccessoryWidgetBackground()
                }
        }
        .configurationDisplayName("Today on Lock Screen")
        .description("Progress ring, next task, and how much is left today.")
        .supportedFamilies([
            .accessoryCircular, .accessoryRectangular, .accessoryInline,
        ])
    }
}

private struct LockWidgetView: View {
    let entry: CalenderWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryInline: inline
            default: rectangular
            }
        }
        .widgetURL(WidgetLink.today)
    }

    private var circular: some View {
        Gauge(value: entry.live?.doneFraction ?? 0) {
            Image(systemName: "sun.max")
        } currentValueLabel: {
            Text(ringLabel)
                .font(.system(.caption, weight: .semibold))
                .monospacedDigit()
        }
        .gaugeStyle(.accessoryCircular)
        .tint(Paper.ringGreen)
        .accessibilityLabel(DoneRing(snapshot: entry.live).accessibilityLabelText)
    }

    /// Rectangular B (chosen 2026-12-25): check + sunrise for
    /// the next task, title/subtitle on one left edge, mini ring
    /// on the right edge — "not now" without unlocking.
    private var rectangular: some View {
        HStack(alignment: .center, spacing: 8) {
            if let next = entry.live?.nextItem {
                Button(intent: CompleteWidgetItemIntent(item: next)) {
                    lockCircle("checkmark")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Complete \(next.title ?? "task")")
                Button(intent: ScheduleWidgetItemIntent(item: next)) {
                    lockCircle("sunrise")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "Schedule \(next.title ?? "task") tomorrow"
                )
            } else {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 16, weight: .light))
                    .frame(width: 26, height: 26, alignment: .center)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(nextTitle)
                    .font(.system(.subheadline, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(subtitle)
                    .font(.system(.caption, design: .monospaced))
                    .monospacedDigit()
                    .opacity(0.65)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            DoneRing(snapshot: entry.live, size: 30)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func lockCircle(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .light))
            .frame(width: 26, height: 26, alignment: .center)
            .overlay {
                Circle().strokeBorder(
                    Color.primary.opacity(0.55), lineWidth: 1.5
                )
            }
            .contentShape(Circle())
    }

    private var inline: some View {
        let weekday = entry.date
            .formatted(.dateTime.weekday(.abbreviated)).uppercased()
        let day = Calendar.current.component(.day, from: entry.date)
        if let snapshot = entry.live {
            return Text("○ \(snapshot.openCount) left · \(weekday) \(day)")
                .monospacedDigit()
        }
        return Text("○ — · \(weekday) \(day)")
    }

    private var ringLabel: String {
        guard let snapshot = entry.live else { return "—" }
        if snapshot.totalCount > 0,
           snapshot.doneCount == snapshot.totalCount {
            return "✓"
        }
        return "\(Int((snapshot.doneFraction * 100).rounded()))%"
    }

    private var nextTitle: String {
        guard let snapshot = entry.live else { return "Open Calender" }
        return snapshot.nextItem?.title
            ?? (snapshot.nextItem == nil ? "All done" : "Task")
    }

    private var subtitle: String {
        guard let snapshot = entry.live else { return "—" }
        if let next = snapshot.nextItem {
            let left = "\(snapshot.openCount) left"
            if let time = next.timeText { return "\(time) · \(left)" }
            return left
        }
        return "\(snapshot.doneCount) done"
    }
}

private extension DoneRing {
    var accessibilityLabelText: String {
        guard let snapshot else { return "Open Calender" }
        return "\(snapshot.doneCount) of \(snapshot.totalCount) done, "
            + "\(snapshot.openCount) left"
    }
}
