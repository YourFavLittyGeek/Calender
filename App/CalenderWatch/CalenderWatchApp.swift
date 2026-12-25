import SwiftUI

// Calender on the wrist: Next (swipe complete/tomorrow), Desk
// (FRI/25/DEC + ring), Shelf (mini spines). Data is the phone's
// snapshot over WatchConnectivity; commands queue back through
// the same pending-action queue as widgets and notifications.
// See docs/watch-design.md.
@main
struct CalenderWatchApp: App {
    @State private var store = WatchStore()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(store)
                .task { store.start() }
        }
    }
}
