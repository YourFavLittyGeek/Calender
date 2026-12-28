import SwiftUI
import Domain
import Application

// MARK: - What a day's dots say

/// The open things on a day: how many, and the colors of their areas.
struct DayMarks {
    /// Nil is something without an area or project. The most frequent first.
    var colors: [String?] = []
    var count = 0
}

extension AppModel {
    func dayMarks(on day: LocalDay) -> DayMarks {
        let open = dayItems(on: day).filter { !$0.isCompleted }
        var counts: [(hex: String?, count: Int)] = []
        for item in open {
            let hex = markColor(item)
            if let index = counts.firstIndex(where: { $0.hex == hex }) { counts[index].count += 1 } else { counts.append((hex, 1)) }
        }
        let sorted = counts.enumerated().sorted {
            ($1.element.count, $0.offset) < ($0.element.count, $1.offset)
        }
        return DayMarks(colors: sorted.map(\.element.hex), count: open.count)
    }

    private func markColor(_ item: DayItem) -> String? {
        /// Its own area, that of its project, or else the project's color.
        func color(_ categoryID: UUID?, _ projectID: UUID?) -> String? {
            let project = project(projectID)
            return category(categoryID)?.colorHex ?? category(project?.categoryID)?.colorHex ?? project?.colorHex
        }
        switch item {
        case .task(let row), .timedTask(let row, _):
            return color(row.task.categoryID, row.task.projectID)
        case .block(let block):
            return color(taskRow(block.taskID)?.task.categoryID, block.projectID)
        case .event:
            return nil
        case .occurrence(let occurrence):
            if occurrence.owner.kind == .routine {
                return category(routines.first { $0.id == occurrence.owner.id }?.categoryID)?.colorHex
            }
            let task = taskRow(occurrence.owner.id)?.task
            return color(task?.categoryID, task?.projectID)
        case .appleEvent(let event):
            return event.colorHex
        }
    }
}

/// Up to three dots under a day's number, one for each area.
struct DayDots: View {
    let marks: DayMarks

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(marks.colors.prefix(3).enumerated()), id: \.offset) { _, hex in
                Circle()
                    .fill(hex.map { Color.fill(hex: $0) } ?? (Look.isGlow ? GlowColor.litBottom : Color.secondaryText))
                    .frame(width: 5, height: 5)
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}
