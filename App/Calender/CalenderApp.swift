import SwiftUI

@main
struct CalenderApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("theme") private var theme = Theme.system

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                // Color only where it means something.
                .tint(.primary)
                .task { await model.open() }
                .onAppear { theme.apply() }
                .onChange(of: theme) { theme.apply() }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    Task { await model.returned() }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.returned() } }
        }
    }
}
