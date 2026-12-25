import SwiftUI

/// The surface colors of the handover: true black, or warm paper. Text and separators use the system's colors.
extension Color {
    static let page = adaptive(light: 0xF8F7F4, dark: 0x000000)
    static let card = adaptive(light: 0xFFFFFF, dark: 0x0D0D0F)
    /// Only for what is overdue or destructive.
    static let overdue = adaptive(light: 0xB42318, dark: 0xFF8A80)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            func part(_ shift: UInt32) -> CGFloat { CGFloat((value >> shift) & 0xFF) / 255 }
            return UIColor(red: part(16), green: part(8), blue: part(0), alpha: 1)
        })
    }
}
