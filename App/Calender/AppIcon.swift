import UIKit

/// The Home Screen icon follows Settings → Design and Appearance. With "Same
/// as iPhone" the chosen icon holds a light and a dark picture, and iOS shows
/// the one for its own Home Screen style. iOS tells the user about each change.
@MainActor
enum AppIcon {
    private static var waiting: Task<Void, Never>?

    static func follow(_ design: DesignSetting, _ appearance: AppearanceSetting) {
        // The message from iOS would stand in the way of the tests.
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        let name: String? = switch (design, appearance) {
        case (.paper, .system): nil
        case (.paper, .warmPaper): "AppIcon-PaperLight"
        case (.paper, .amoled): "AppIcon-PaperDark"
        case (.glow, .system): "AppIcon-Glow"
        case (.glow, .warmPaper): "AppIcon-GlowLight"
        case (.glow, .amoled): "AppIcon-GlowDark"
        }
        waiting?.cancel()
        waiting = Task {
            // Trying a few choices in a row changes it once.
            try? await Task.sleep(for: .seconds(1))
            let app = UIApplication.shared
            guard !Task.isCancelled, app.applicationState == .active,
                  app.supportsAlternateIcons, app.alternateIconName != name else { return }
            try? await app.setAlternateIconName(name)
        }
    }
}
