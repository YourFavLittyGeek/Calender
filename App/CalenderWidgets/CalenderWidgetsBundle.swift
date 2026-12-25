import SwiftUI
import WidgetKit

// The widget extension exists for the Focus Live Activity: Dynamic
// Island, Lock Screen and StandBy. There are deliberately no home
// screen widgets yet — nothing here pretends to be one. The shared
// attributes/intents live in App/Shared/FocusActivityShared.swift,
// compiled into this target and the app target alike.
@main
struct CalenderWidgetsBundle: WidgetBundle {
    var body: some Widget {
        FocusLiveActivity()
    }
}
