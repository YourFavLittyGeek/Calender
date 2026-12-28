import SwiftUI
import WidgetKit
import AppIntents

// MARK: - Home & Lock Screen widgets: the desk, outside the app
//
// Same world as the rooms, shrunk to widget sizes: task + date
// column (small C and medium B — date always right, ring below
// the date at bottom-right), the live-date desk page alone
// (small; the app icon prints no date, this timeline swaps at
// midnight), spiral pad (large, upcoming below),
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
// Tokens come from App/Shared/DesignTokensShared.swift (compiled
// into this target): warm paper / AMOLED, red weekday, bold Didot
// day, mono month, ring in the desk page's bottom-right corner,
// simplified metallic clips. No restated palette here.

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

// Clips are the shared `SpiralClips` (DesignTokensShared,
// STEP 5): wire through the paper, leg centre = hole centre.
// Widgets use its `.complete` layer — the paper here is the
// WidgetKit containerBackground, which cannot be sandwiched
// between behind/over layers, so the back leg is edge-clipped
// at the top edge instead. Counts/footprints unchanged
// (3/3/5/7, 7x16); `horizontalPadding` is now the edge-to-
// first/last-centre inset (old outer padding + half the old
// 7pt capsule), so clip centres stay where they were — the
// large pad's centres now sit exactly over the grid columns,
// as its budget comment always intended.

/// Red weekday, bold Didot day, mono month — notification B's date
/// column, from the entry's own date so it is right even when the
/// snapshot is stale or absent.
private struct DateColumn: View {
    let date: Date
    var daySize: CGFloat = 56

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
                .foregroundStyle(Color.overdue)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .center)
                .offset(x: 1.1)
            Text("\(Calendar.current.component(.day, from: date))")
                .font(TypeScale.displayBold(daySize))
                .monospacedDigit()
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(
                    maxWidth: .infinity,
                    minHeight: daySize * 1.02,
                    alignment: .center
                )
            Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(TypeScale.monoText(.caption))
                .tracking(4)
                .foregroundStyle(Color.secondaryText)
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

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.hairline, lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: snapshot?.doneFraction ?? 0)
                .stroke(
                    Color.ringGreen,
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            Text(label)
                .font(.system(size: size * 0.28, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Color.ink)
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

    var body: some View {
        // Fixed columns: circles 26, dot 8, title flexible and
        // truncating, time trailing on the shared right edge —
        // every row's title starts and time ends at the same x.
        HStack(alignment: .center, spacing: 8) {
            Button(intent: CompleteWidgetItemIntent(item: item)) {
                Image(systemName: "checkmark")
                    .font(TypeScale.icon(11))
                    .foregroundStyle(Color.secondaryText)
                    .frame(width: 26, height: 26)
                    .overlay {
                        Circle().strokeBorder(
                            Color.secondaryText.opacity(0.55),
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
                        .font(TypeScale.icon(11))
                        .foregroundStyle(Color.tomorrow)
                        .frame(width: 26, height: 26)
                        .overlay {
                            Circle().strokeBorder(
                                Color.tomorrow.opacity(0.55),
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
                .fill(Color.fill(hex: item.colorHex))
                .frame(width: 8, height: 8)
            Text(item.title ?? "Task")
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let timeText = item.timeText {
                Text(timeText)
                    .font(TypeScale.monoText(.caption))
                    .monospacedDigit()
                    .foregroundStyle(item.isOverdue
                        ? Color.overdue : Color.secondaryText)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .frame(height: 26)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

private struct PaperBackground: View {

    var body: some View {
        LinearGradient(
            colors: [Color.paperTop, Color.paperBottom],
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
            if entry.isGlow {
                GlowTodayWidget(entry: entry)
                    .containerBackground(for: .widget) { GlowWidgetBackground() }
            } else {
                TodayWidgetView(entry: entry)
                    .containerBackground(for: .widget) { PaperBackground() }
            }
        }
        .configurationDisplayName("Today")
        .description("Next task beside today's date column, progress ring below the date. Check completes, sunrise schedules tomorrow.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct TodayWidgetView: View {
    let entry: CalenderWidgetEntry
    @Environment(\.widgetFamily) private var family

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
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                Text(nextTitle)
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(nextMeta)
                    .font(TypeScale.mono(10))
                    .minimumScaleFactor(0.8)
                    .monospacedDigit()
                    .foregroundStyle(nextIsOverdue
                        ? Color.overdue : Color.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                if let next = entry.live?.nextItem {
                  HStack(spacing: 8) {
                    Button(intent: CompleteWidgetItemIntent(item: next)) {
                        Image(systemName: "checkmark")
                            .font(TypeScale.icon(12))
                            .foregroundStyle(Color.secondaryText)
                            .frame(width: 28, height: 28)
                            .overlay {
                                Circle().strokeBorder(
                                    Color.secondaryText.opacity(0.55),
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
                            .font(TypeScale.icon(12))
                            .foregroundStyle(Color.tomorrow)
                            .frame(width: 28, height: 28)
                            .overlay {
                                Circle().strokeBorder(
                                    Color.tomorrow.opacity(0.55),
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
                .fill(Color.hairline)
                .frame(width: 1)
                .frame(maxHeight: .infinity)
            VStack(spacing: 2) {
                SpiralClips(
                    count: 3, distribution: .edgeCentres,
                    horizontalPadding: 7.5,
                    clipWidth: 7, clipHeight: 16, clipOffsetY: -6
                )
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
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(
                maxWidth: .infinity, maxHeight: .infinity,
                alignment: .leading
            )
            Rectangle()
                .fill(Color.hairline)
                .frame(width: 1)
                .frame(maxHeight: .infinity)
            VStack(spacing: 2) {
                SpiralClips(
                    count: 3, distribution: .edgeCentres,
                    horizontalPadding: 9.5,
                    clipWidth: 7, clipHeight: 16, clipOffsetY: -6
                )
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

// MARK: - Live Date (small)
//
// The app icon carries no date any more (STEP 4: iOS cannot
// redraw icon artwork at midnight, so "FRIDAY 25" was wrong 364
// days a year — the icon is now just the spiral-clipped page and
// the ring). This widget is where the live date lives instead:
// the desk page alone, red weekday / bold Didot day / mono month
// centred under the clips, progress ring in the bottom-right
// corner, tap opens Today (calender://today).
//
// The date has NO App Group dependency: it is derived only from
// the timeline entry's own date. The snapshot is read solely for
// the ring, and only while it describes the entry's day — after
// midnight the ring resets to empty rather than showing
// yesterday's fraction, and with no snapshot at all (app never
// opened, group unprovisioned) the date is still exactly right.

struct LiveDateEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot?

    /// Ring numbers only while the snapshot describes this
    /// entry's day; nil (empty ring) from 00:00 until the app
    /// next writes a snapshot.
    var liveSnapshot: WidgetSnapshot? {
        guard let snapshot,
              Calendar.current.isDate(
                  snapshot.dayStart, inSameDayAs: date
              )
        else { return nil }
        return snapshot
    }
}

struct LiveDateProvider: TimelineProvider {
    func placeholder(in context: Context) -> LiveDateEntry {
        // Real today, no snapshot: the gallery placeholder is
        // redacted by the system, and even unredacted it must
        // never show an invented date.
        LiveDateEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(
        in context: Context,
        completion: @escaping (LiveDateEntry) -> Void
    ) {
        completion(LiveDateEntry(
            date: Date(), snapshot: WidgetSharedStore.snapshot
        ))
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<LiveDateEntry>) -> Void
    ) {
        let now = Date()
        let calendar = Calendar.current
        let snapshot = WidgetSharedStore.snapshot
        // One entry now, then an entry at each of the next seven
        // midnights (startOfDay + whole days, so DST days swap at
        // local 00:00). WidgetKit swaps to the midnight entry at
        // 00:00 even if the policy refresh below is late, the app
        // stays closed, or the App Group never provisioned — the
        // date cannot go stale. The policy asks for a fresh
        // timeline at the first midnight so the ring picks up the
        // new day's snapshot promptly; the app also reloads all
        // timelines on every snapshot change.
        let today = calendar.startOfDay(for: now)
        let midnights = (1...7).compactMap {
            calendar.date(byAdding: .day, value: $0, to: today)
        }
        let entries = [LiveDateEntry(date: now, snapshot: snapshot)]
            + midnights.map {
                LiveDateEntry(date: $0, snapshot: snapshot)
            }
        completion(Timeline(
            entries: entries,
            policy: .after(
                midnights.first ?? now.addingTimeInterval(3600)
            )
        ))
    }
}

struct DateWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "CalenderDateWidget",
            provider: LiveDateProvider()
        ) { entry in
            if entry.isGlow {
                GlowDateWidget(entry: entry)
                    .containerBackground(for: .widget) { GlowWidgetBackground() }
            } else {
                DateWidgetView(entry: entry)
                    .containerBackground(for: .widget) { PaperBackground() }
            }
        }
        .configurationDisplayName("Live Date")
        .description("Today's weekday, day and month on the spiral-clipped desk page, with the progress ring. The date updates at midnight; tap to open Today.")
        .supportedFamilies([.systemSmall])
    }
}

private struct DateWidgetView: View {
    let entry: LiveDateEntry

    var body: some View {
        // Budget, small 158x158 less system margins (~126pt of
        // height): clips 16 + date column ~85 (weekday, Didot
        // day at 50, mono month) fits with the ring overlaid in
        // the desk page's bottom-right corner instead of in the
        // flow, so nothing can push the month off the page.
        // Weekday/day/month share DateColumn's one optical
        // centre, clips centred over them.
        VStack(spacing: 2) {
            SpiralClips(
                count: 5, distribution: .edgeCentres,
                horizontalPadding: 17.5,
                clipWidth: 7, clipHeight: 16, clipOffsetY: -6
            )
            DateColumn(date: entry.date, daySize: 50)
            Spacer(minLength: 0)
        }
        .frame(
            maxWidth: .infinity, maxHeight: .infinity,
            alignment: .top
        )
        .overlay(alignment: .bottomTrailing) {
            DoneRing(snapshot: entry.liveSnapshot, size: 34)
        }
        .widgetURL(WidgetLink.today)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            entry.date.formatted(
                .dateTime.weekday(.wide).month(.wide).day()
            ) + ". "
                + DoneRing(snapshot: entry.liveSnapshot)
                    .accessibilityLabelText
        )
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
            if entry.isGlow {
                GlowAreasWidget(entry: entry)
                    .containerBackground(for: .widget) { GlowWidgetBackground() }
            } else {
                ShelfWidgetView(entry: entry)
                    .containerBackground(for: .widget) { PaperBackground() }
            }
        }
        .configurationDisplayName("Areas Shelf")
        .description("Your areas as book spines. Tap a spine to open Areas filtered to it.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

private struct ShelfWidgetView: View {
    let entry: CalenderWidgetEntry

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
                    .fill(Color.ink)
                    .frame(height: 4)
                strip(snapshot)
                    .padding(.top, 6)
            } else {
                Spacer(minLength: 0)
                Text("Open Calender")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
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
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let time = snapshot.nextItem?.timeText {
                Text(time)
                    .font(TypeScale.monoText(.caption))
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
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
                    .foregroundStyle(Color.onFill(hex: area.colorHex))
                    .lineLimit(1)
                    .frame(minWidth: 24, minHeight: 14, alignment: .center)
                    .background(
                        Color.onFill(hex: area.colorHex).opacity(0.22),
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
                        .foregroundStyle(Color.onFill(hex: area.colorHex))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: nameHeight, alignment: .center)
                        .rotationEffect(.degrees(-90))
                        .frame(width: 15, height: nameHeight, alignment: .center)
                        .clipped()
                }
                Spacer(minLength: 2)
                Image(systemName: area.iconName)
                    .font(TypeScale.icon(12))
                    .foregroundStyle(Color.onFill(hex: area.colorHex))
                    .frame(width: 14, height: 14, alignment: .center)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipped()
            .background(
                Color.fill(hex: area.colorHex)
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
            if entry.isGlow {
                GlowCalendarWidget(entry: entry)
                    .containerBackground(for: .widget) { GlowWidgetBackground() }
            } else {
                PadWidgetView(entry: entry)
                    .containerBackground(for: .widget) { PaperBackground() }
            }
        }
        .configurationDisplayName("Calendar Pad")
        .description("This month's spiral pad with icon-tile days, plus what's coming up.")
        .supportedFamilies([.systemLarge])
        .contentMarginsDisabled()
    }
}

private struct PadWidgetView: View {
    let entry: CalenderWidgetEntry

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
            // (314 - 6x3) / 7 = 42.29, first centre 21.14 from
            // the inner edge, spacing one column pitch (45.29)
            // via edgeCentres — exact, leg centre = hole centre.
            SpiralClips(
                count: 7, distribution: .edgeCentres,
                horizontalPadding: 21.14,
                clipWidth: 7, clipHeight: 16, clipOffsetY: -6
            )
            header
            if let snapshot = entry.live {
                weekdayRow(snapshot)
                grid(snapshot)
                upcoming(snapshot)
            } else {
                Spacer(minLength: 0)
                Text("Open Calender")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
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
                .foregroundStyle(Color.ink)
            Text("\(Calendar.current.component(.year, from: entry.date))")
                .font(.system(.headline))
                .monospacedDigit()
                .foregroundStyle(Color.secondaryText)
            Spacer(minLength: 8)
            if let snapshot = entry.live {
                Text("\(snapshot.openCount) open")
                    .font(TypeScale.monoText(.caption))
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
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
                    .foregroundStyle(Color.secondaryText)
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
                    .fill(Color.fill(hex: day.tileColorHex)
                        .opacity(0.88))
                    .frame(width: 26, height: 26)
                    .overlay {
                        Image(systemName: icon)
                            .font(TypeScale.icon(12))
                            .foregroundStyle(Color.onFill(hex: day.tileColorHex))
                    }
                    .overlay {
                        if day.isToday {
                            RoundedRectangle(
                                cornerRadius: 8, style: .continuous
                            )
                            .strokeBorder(Color.ink, lineWidth: 1.8)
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
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                            .frame(
                                minWidth: 14, minHeight: 11,
                                alignment: .center
                            )
                            .background(Color.paperTop, in: Capsule())
                            .padding(.trailing, 1)
                            .padding(.bottom, 1)
                    }
            } else if day.isToday {
                Text("\(day.dayNumber)")
                    .font(.system(.subheadline, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.paperTop)
                    .frame(width: 26, height: 26)
                    .background(Color.ink, in: Circle())
            } else {
                Text("\(day.dayNumber)")
                    .font(.system(.subheadline))
                    .monospacedDigit()
                    .foregroundStyle(day.inMonth
                        ? Color.ink
                        : Color.secondaryText.opacity(0.45))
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
                .fill(Color.hairline)
                .frame(height: 1)
            VStack(spacing: 5) {
                if rows.isEmpty {
                    Text("Nothing upcoming")
                        .font(.system(.caption))
                        .foregroundStyle(Color.secondaryText)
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
            if entry.isGlow {
                GlowFocusWidget(entry: entry)
                    .containerBackground(for: .widget) { GlowWidgetBackground() }
            } else {
                FocusWidgetView(entry: entry)
                    .containerBackground(for: .widget) {
                        ZStack {
                            Color.lampRoom
                            RadialGradient(
                                colors: [Color.lamp.opacity(0.32), .clear],
                                center: .top, startRadius: 0, endRadius: 150
                            )
                        }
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
                .foregroundStyle(Color.lamp)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .center)
                .offset(x: 1.2)
            timerText
            Text(subtitle)
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(Color.warmWhite.opacity(0.75))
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
                    colors: [Color.lamp.opacity(0.30), .clear],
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
        .font(TypeScale.display(isRunning ? 44 : 38))
        .monospacedDigit()
        .foregroundStyle(Color.warmWhite)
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
            .font(TypeScale.icon(size * 0.42))
            .foregroundStyle(Color.warmWhite)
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
            if entry.isGlow {
                GlowLockWidget(entry: entry)
                    .containerBackground(for: .widget) { AccessoryWidgetBackground() }
            } else {
                LockWidgetView(entry: entry)
                    .containerBackground(for: .widget) { AccessoryWidgetBackground() }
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
        .tint(Color.ringGreen)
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
                    .font(TypeScale.icon(16))
                    .frame(width: 26, height: 26, alignment: .center)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(nextTitle)
                    .font(.system(.subheadline, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(subtitle)
                    .font(TypeScale.monoText(.caption))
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
            .font(TypeScale.icon(11))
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
