import SwiftUI

@main
struct CalenderApp: App {
    @State private var model = AppModel()

    init() {
        // Delegate + categories before any scene exists, so a launch
        // from a notification action is not lost. This never asks for
        // permission; that only happens from Settings, after the
        // priming sheet. See Notifications.swift.
        NotificationManager.shared.install()
        // Watch commands queued while closed are delivered to the
        // delegate; install before any scene exists, like above.
        WatchSyncManager.shared.install()
    }
    @Environment(\.scenePhase) private var scenePhase
    /// Settings → General → Appearance. System follows iOS; the other
    /// two pin the mockup's AMOLED black or warm paper.
    @AppStorage(AppSettings.appearanceKey)
    private var appearanceRaw = AppearanceSetting.system.rawValue
    @AppStorage(AppSettings.designKey) private var designRaw = DesignSetting.paper.rawValue

    private func followDesign() {
        AppIcon.follow(
            DesignSetting(rawValue: designRaw) ?? .paper, AppearanceSetting(rawValue: appearanceRaw) ?? .system
        )
    }

    var body: some Scene {
        let _ = DesignSetting.use(designRaw)
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(
                    (AppearanceSetting(rawValue: appearanceRaw) ?? .system).colorScheme
                )
                // Color only where it means something.
                .tint(Color.controlTint)
                .task {
                    NotificationManager.shared.attach(model)
                    await model.open()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    Task { await model.returned() }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.returned() }
                followDesign()
            }
        }
        .onChange(of: designRaw) {
            followDesign()
            // Widgets and the Watch change with it.
            if model.state == .ready { WidgetSnapshotWriter.shared.write(from: model) }
        }
        .onChange(of: appearanceRaw) { followDesign() }
    }
}
