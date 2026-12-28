import SwiftUI

// MARK: - The Watch in the Glow design
//
// Shown when Settings → Design on the iPhone is Glow; otherwise the pages of
// WatchViews.swift. The Watch is black, so its light is always blue. The same
// pages, gestures and commands, and one more while Focus runs: its ring, with
// pause, longer and finish.

/// "1 of 4 done"
private func doneText(_ snapshot: WatchSnapshot) -> String {
    "\(snapshot.doneCount) of \(snapshot.totalCount) done"
}

private struct GlowWatchKey: View {
    var title: String?
    let symbol: String
    var isLit = false

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).font(TypeScale.icon(18))
            if let title {
                Text(title).font(.outfit(15, relativeTo: .caption2)).monospacedDigit()
            }
        }
        .foregroundStyle(isLit ? GlowColor.link : GlowColor.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, minHeight: 44)
    }
}

// MARK: Next

struct GlowNextPage: View {
    @Environment(WatchStore.self) private var store
    @Binding var capturing: Bool
    @Binding var page: WatchPage
    /// What letting go of the swiped card would do.
    @State private var letGo: String?

    var body: some View {
        VStack(spacing: 8) {
            if store.isFresh, let snapshot = store.snapshot {
                if let item = snapshot.nextItem {
                    SwipeTaskCard(item: item, letGo: $letGo)
                } else {
                    Text(snapshot.totalCount == 0 ? "Nothing planned" : "All done")
                        .font(.outfit(24, .extraLight, relativeTo: .title3))
                        .foregroundStyle(GlowColor.ink)
                        .frame(maxWidth: .infinity, minHeight: 84)
                }
                HStack {
                    Text(letGo ?? store.status ?? (snapshot.nextItem == nil ? "" : "Next"))
                    Spacer(minLength: 4)
                    if letGo == nil { Text("\(snapshot.openCount) left") }
                }
                .font(.outfit(13, relativeTo: .caption2))
                .foregroundStyle(GlowColor.quiet)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 6)
            } else {
                Spacer(minLength: 0)
                StaleNote()
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if store.isFresh, let focus = store.snapshot?.focus { focusKey(focus) }
                Button { capturing = true } label: { GlowWatchKey(symbol: "mic") }
                    .accessibilityLabel("Add a task")
                    .accessibilityIdentifier("watch-capture")
            }
            .buttonStyle(GlowFlatButtonStyle(radius: 20))
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private func focusKey(_ focus: WatchFocus) -> some View {
        if focus.isActive {
            Button { page = .focus } label: { GlowWatchKey(title: "Focus", symbol: "clock", isLit: true) }
                .accessibilityLabel("Show Focus")
        } else if focus.nextTaskID != nil {
            Button { store.startFocus() } label: {
                GlowWatchKey(title: "\(focus.startMinutes) min", symbol: "clock")
            }
            .accessibilityLabel("Start Focus, \(focus.startMinutes) minutes")
            .accessibilityIdentifier("watch-focus-start")
        }
    }
}

// MARK: Focus

struct GlowFocusPage: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        if let focus = store.snapshot?.focus, focus.isActive {
            VStack(spacing: 4) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    dial(focus, remaining: remaining(focus, at: context.date))
                }
                HStack(spacing: 2) {
                    Button { store.toggleFocus() } label: { GlowWatchKey(symbol: focus.isPaused ? "play" : "pause") }
                        .accessibilityLabel(focus.isPaused ? "Resume Focus" : "Pause Focus")
                        .accessibilityIdentifier("watch-focus-toggle")
                    Button { store.extendFocus() } label: { GlowWatchKey(symbol: "plus") }
                        .accessibilityLabel("\(focus.extendMinutes ?? 5) minutes longer")
                    Button { store.finishFocus() } label: { GlowWatchKey(symbol: "checkmark") }
                        .accessibilityLabel("Finish Focus")
                }
                .buttonStyle(GlowFlatButtonStyle(radius: 20))
            }
            .padding(.horizontal, 4)
        }
    }

    private func remaining(_ focus: WatchFocus, at date: Date) -> TimeInterval {
        guard !focus.isPaused, let end = focus.endDate else { return max(0, focus.pausedRemaining) }
        return max(0, end.timeIntervalSince(date))
    }

    private func dial(_ focus: WatchFocus, remaining: TimeInterval) -> some View {
        let planned = focus.plannedDuration ?? 0
        let progress = planned > 0 ? min(1, max(0, 1 - remaining / planned)) : 0
        let total = Int(remaining.rounded())
        return GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            ZStack {
                GlowSunken(radius: side / 2)
                Circle()
                    .trim(from: 0, to: max(0.001, progress))
                    .stroke(GlowColor.litTop, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: GlowColor.halo, radius: 6)
                    .padding(9)
                    .opacity(focus.isPaused ? 0.45 : 1)
                Text(String(format: "%d:%02d", total / 60, total % 60))
                    .font(.outfit(side * 0.29, .extraLight))
                    .monospacedDigit()
                    .foregroundStyle(GlowColor.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 20)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(focus.taskTitle ?? "Focus"), \(total / 60) minutes left")
    }
}

// MARK: Today

struct GlowDeskPage: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        let now = Date()
        GeometryReader { geometry in
            let side = min(122, geometry.size.height * 0.56)
            VStack(spacing: 6) {
                Text(now.formatted(.dateTime.day()))
                    .font(.outfit(side * 0.6, .extraLight))
                    .foregroundStyle(GlowColor.link)
                    .shadow(color: GlowColor.halo.opacity(0.7), radius: 10)
                    .frame(width: side, height: side)
                    .background { GlowSunken(radius: side * 0.24) }
                Text(now.formatted(.dateTime.weekday(.wide)))
                    .font(.outfit(30, .extraLight))
                    .foregroundStyle(GlowColor.ink)
                    .minimumScaleFactor(0.6)
                if store.isFresh, let snapshot = store.snapshot {
                    line(snapshot.doneFraction)
                    Text(doneText(snapshot)).font(.outfit(13)).foregroundStyle(GlowColor.quiet)
                } else {
                    Text("Open Calender on iPhone").font(.outfit(13)).foregroundStyle(GlowColor.quiet)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("watch-desk")
    }

    private func line(_ progress: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                GlowSunken(radius: 4)
                if progress > 0 {
                    Capsule()
                        .fill(LinearGradient(
                            colors: [GlowColor.litBottom, GlowColor.litTop], startPoint: .leading, endPoint: .trailing
                        ))
                        .shadow(color: GlowColor.halo, radius: 3)
                        .frame(width: max(7, geometry.size.width * min(1, progress)))
                }
            }
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }
}

// MARK: Areas

struct GlowShelfPage: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            if store.isFresh, let areas = store.snapshot?.areas, !areas.isEmpty {
                let shown = Array(areas.sorted { $0.openCount > $1.openCount }.prefix(5))
                ForEach(shown) { row($0) }
                if areas.count > shown.count {
                    Text("\(areas.count - shown.count) more on iPhone")
                        .font(.outfit(12))
                        .foregroundStyle(GlowColor.quiet)
                }
            } else {
                StaleNote()
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("watch-shelf")
    }

    private func row(_ area: WatchArea) -> some View {
        HStack(spacing: 11) {
            Image(systemName: area.iconName)
                .font(TypeScale.icon(17))
                .foregroundStyle(Color(watchHex: area.colorHex))
                .frame(width: 24)
            Text(area.name ?? "Area")
                .font(.outfit(17))
                .foregroundStyle(GlowColor.ink)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            if area.openCount > 0 {
                Text("\(area.openCount)").font(.outfit(15)).foregroundStyle(GlowColor.quiet)
            }
        }
        .lineLimit(1)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(area.name ?? "Area"), \(area.openCount) open")
    }
}

// MARK: Add a task

struct GlowCaptureSheet: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("New task", text: $text)
                .textFieldStyle(.plain)
                .font(.outfit(17, relativeTo: .body))
                .foregroundStyle(GlowColor.ink)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background { GlowSunken(radius: 22) }
                .accessibilityIdentifier("watch-capture-text")
            Text("Understands days, times and areas")
                .font(.outfit(12.5, relativeTo: .caption2))
                .foregroundStyle(GlowColor.quiet)
                .lineLimit(2)
                .padding(.horizontal, 6)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Button { dismiss() } label: { key("Cancel", GlowColor.ink) }
                Button {
                    store.capture(text)
                    dismiss()
                } label: { key("Add", GlowColor.link) }
                    .disabled(isEmpty)
                    .opacity(isEmpty ? 0.4 : 1)
                    .accessibilityIdentifier("watch-capture-add")
            }
            .buttonStyle(GlowFlatButtonStyle(radius: 20))
        }
        .padding(.horizontal, 4)
        .toolbar(.hidden, for: .navigationBar)
    }

    private func key(_ title: String, _ color: Color) -> some View {
        Text(title)
            .font(.outfit(16, relativeTo: .body))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 44)
    }
}
