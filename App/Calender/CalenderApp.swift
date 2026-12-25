import SwiftUI

@main
struct CalenderApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    /// Settings → General → Appearance. System follows iOS; the other
    /// two pin the mockup's AMOLED black or warm paper.
    @AppStorage(AppSettings.appearanceKey)
    private var appearanceRaw = AppearanceSetting.system.rawValue

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(
                    (AppearanceSetting(rawValue: appearanceRaw) ?? .system).colorScheme
                )
                // Color only where it means something.
                .tint(.primary)
                .task { await model.open() }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    Task { await model.returned() }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.returned() } }
        }
    }
}
