import SwiftUI
import Domain

/// One thing on a day, in the Calendar's list.
struct DayItemCard: View {
    let item: DayItem
    let day: LocalDay
    @Environment(\.isRowInCard) private var isRowInCard

    var body: some View {
        switch item {
        case .task(let row):
            TaskCardView(row: row, listedOn: day, compact: true, swipeEnabled: true)
        case .timedTask(let row, let block):
            TaskCardView(row: row, block: block, listedOn: day, compact: true, swipeEnabled: true)
        case .occurrence(let occurrence):
            OccurrenceCardView(occurrence: occurrence, swipeEnabled: true, listedOn: day, compact: true)
        case .block(let block):
            EventBlockCard(block: block)
        case .event(let event):
            plainDayCard(
                title: event.title,
                detail: eventDetail(event),
                symbol: "calendar",
                colorHex: nil
            )
        case .appleEvent(let event):
            plainDayCard(
                title: event.title,
                detail: "Apple Calendar · \(event.calendarTitle) · "
                    + (event.isAllDay
                        ? "All day" : event.start.rangeText(to: event.end)),
                symbol: "calendar",
                colorHex: event.colorHex
            )
        }
    }

    private func eventDetail(_ event: CalendarEventSnapshot) -> String {
        if case .timed(let start, let end) = event.timing {
            return start.rangeText(to: end)
        }
        return "All day"
    }

    private func plainDayCard(
        title: String, detail: String, symbol: String,
        colorHex: String?, isDone: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(TypeScale.icon(.row))
                .foregroundStyle(
                    colorHex.map(Color.text(hex:)) ?? Color.secondaryText
                )
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(TypeScale.bodyMedium)
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? Color.secondaryText : Color.ink)
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text(detail)
                    .font(TypeScale.subhead)
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.85)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, isRowInCard ? 0 : Spacing.cardPadding)
        .padding(.vertical, Spacing.m)
        .cardSurface(radius: Radius.card)
        .accessibilityElement(children: .combine)
    }
}
