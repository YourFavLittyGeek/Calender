import SwiftUI

extension Color {
    init(_ tone: Tone) {
        self.init(uiColor: UIColor { traits in
            let color = traits.userInterfaceStyle == .dark ? tone.dark : tone.light
            return UIColor(red: color.red, green: color.green, blue: color.blue, alpha: 1)
        })
    }

    static let page = Color(Tone.page)
    static let card = Color(Tone.card)
    static let overdue = Color(Tone.crimson)
}

extension View {
    /// The background of every screen. The accents are readable on it, but not on the gray that iOS uses for sheets.
    func onPage() -> some View { scrollContentBackground(.hidden).background(Color.page.ignoresSafeArea()) }
}

enum Theme: String, CaseIterable, Identifiable {
    case system = "System", light = "Light", dark = "Dark"

    var id: Self { self }

    /// For the whole window, so that open sheets change too.
    @MainActor
    func apply() {
        let style: UIUserInterfaceStyle = switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }
}
