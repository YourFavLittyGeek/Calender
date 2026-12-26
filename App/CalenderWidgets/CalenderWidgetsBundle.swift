import SwiftUI
import WidgetKit

// The widget extension: Focus Live Activity (Dynamic Island, Lock
// Screen, StandBy) plus the home/lock widgets — desk page today,
// live date (the icon carries no date; this widget's timeline
// swaps at midnight), areas shelf, calendar pad, focus lamp, Lock
// Screen trio. Shared
// types/intents live in App/Shared (FocusActivityShared.swift,
// ShortcutCommandsShared.swift for the Control Center tiles,
// WidgetSnapshotShared.swift), compiled into this target and the
// app target alike. Drawing: FocusLiveActivity.swift,
// CalenderWidgets.swift. See docs/widgets-design.md and
// docs/live-activity-design.md.
@main
struct CalenderWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        DateWidget()
        ShelfWidget()
        PadWidget()
        FocusWidget()
        LockWidget()
        FocusLiveActivity()
        CaptureControl()
        TodayControl()
        FocusControl()
    }
}
