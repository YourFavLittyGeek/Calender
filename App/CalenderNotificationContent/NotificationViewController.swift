import UIKit
import SwiftUI
import UserNotifications
import UserNotificationsUI

// MARK: - Notification content extension
//
// Stage 1 of the notification build wrote this file; stage 2 gave it
// the CalenderNotificationContent extension target (synchronized
// group over this folder, embedded in the app). It lives outside
// App/Calender (the app target's synchronized group) on purpose, so
// it cannot leak into the app binary.
//
// What it draws: design B, compact — task on the left, icon actions
// under it, day/date block on the right (bold Didot number, mono
// month), realistic metal clips over the top edge. It reads only the
// notification's userInfo payload (keys duplicated below; they must
// match NotificationID in App/Calender/Notifications.swift — stage 2
// may extract a shared file into both targets instead).
//
// Honest limits, by iOS design:
// - This view appears only in the expanded/long-press presentation,
//   never on the banner itself. The banner stays iOS's.
// - Action buttons under this view are iOS text buttons. The icons
//   drawn here are the Consistent Trio in the same order/positions
//   (task Complete·Tomorrow·Focus, routine Complete·Skip·Snooze,
//   morning Plan·Tomorrow·Focus, evening Review·Tomorrow·Snooze),
//   34pt circles; they are design language, not tappable controls —
//   taps go to the text actions, which the app delegate handles.
// - If "Hide task titles" is on, the payload has no title and this
//   view shows the generic text, exactly like the banner.

/// Payload keys — keep in sync with `NotificationID` in the app target.
private enum PayloadKey {
    static let kind = "calender.kind"
    static let title = "calender.title"
    static let context = "calender.context"
    static let dayNumber = "calender.dayNumber"
    static let month = "calender.month"
    static let weekday = "calender.weekday"
}

final class NotificationViewController: UIViewController,
    UNNotificationContentExtension {
    private var hosting: UIHostingController<NotificationContentB>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
    }

    func didReceive(_ notification: UNNotification) {
        let content = notification.request.content
        let info = content.userInfo
        let view = NotificationContentB(
            title: (info[PayloadKey.title] as? String) ?? content.title,
            context: (info[PayloadKey.context] as? String) ?? content.subtitle,
            message: content.body,
            weekday: info[PayloadKey.weekday] as? String,
            dayNumber: info[PayloadKey.dayNumber] as? String,
            month: info[PayloadKey.month] as? String,
            kind: info[PayloadKey.kind] as? String
        )
        if let hosting {
            hosting.rootView = view
        } else {
            let hosting = UIHostingController(rootView: view)
            hosting.view.backgroundColor = .clear
            addChild(hosting)
            self.view.addSubview(hosting.view)
            hosting.view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                hosting.view.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
                hosting.view.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
                hosting.view.topAnchor.constraint(equalTo: self.view.topAnchor),
                hosting.view.bottomAnchor.constraint(equalTo: self.view.bottomAnchor)
            ])
            hosting.didMove(toParent: self)
            self.hosting = hosting
        }
        // Compact B: roughly 2.6:1. Stage 2 sets the same ratio as
        // UNNotificationExtensionInitialContentSizeRatio in Info.plist.
        preferredContentSize = CGSize(
            width: self.view.bounds.width,
            height: max(120, self.view.bounds.width / 2.6)
        )
    }
}

/// B compact, self-contained: the extension cannot import the app's
/// Design.swift unless stage 2 shares it, so the few tokens used are
/// restated here (warm paper / AMOLED, Didot, mono month).
private struct NotificationContentB: View {
    var title: String
    var context: String
    var message: String
    var weekday: String?
    var dayNumber: String?
    var month: String?
    var kind: String?

    /// Consistent Trio: three icons, same positions everywhere.
    private var trioSymbols: [String] {
        switch kind {
        case "occurrence": ["checkmark", "forward.end", "moon"]
        case "digest-morning": ["calendar", "sunrise", "scope"]
        case "digest-evening": ["calendar", "sunrise", "moon"]
        default: ["checkmark", "sunrise", "scope"] // task / deadline
        }
    }

    @Environment(\.colorScheme) private var scheme

    private var ink: Color {
        scheme == .dark
            ? Color(red: 0.961, green: 0.949, blue: 0.918)
            : Color(red: 0.102, green: 0.090, blue: 0.071)
    }
    private var secondary: Color {
        scheme == .dark
            ? Color(red: 0.655, green: 0.620, blue: 0.565)
            : Color(red: 0.431, green: 0.404, blue: 0.361)
    }
    private var overdue: Color {
        scheme == .dark
            ? Color(red: 1.0, green: 0.541, blue: 0.502)
            : Color(red: 0.706, green: 0.137, blue: 0.094)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(.headline, weight: .semibold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                Text(context.isEmpty ? message : context)
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(secondary)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    ForEach(trioSymbols, id: \.self) { icon($0) }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            if let dayNumber {
                VStack(spacing: 0) {
                    if let weekday {
                        Text(weekday)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .tracking(1.2)
                            .foregroundStyle(overdue)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .offset(x: 0.6)
                    }
                    Text(dayNumber)
                        .font(.custom("Didot", size: 34).weight(.bold))
                        .foregroundStyle(ink)
                        .monospacedDigit()
                    if let month {
                        Text(month)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .tracking(2)
                            .foregroundStyle(secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .offset(x: 1)
                    }
                }
                // One axis: FRI/day/DEC centred in a fixed column;
                // offsets are half the tracking (trailing pad).
                .frame(width: 64)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(
                    colors: scheme == .dark
                        ? [Color(red: 0.102, green: 0.102, blue: 0.125),
                           Color(red: 0.047, green: 0.047, blue: 0.063)]
                        : [.white, Color(red: 0.953, green: 0.937, blue: 0.902)],
                    startPoint: .top, endPoint: .bottom
                ))
        }
        .overlay(alignment: .top) { clips }
        // Fixed date column + trio row: cap growth, title/context
        // already wrap to 2 lines and truncate gracefully.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(context). \(message)")
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .light))
            .foregroundStyle(secondary)
            .frame(width: 34, height: 34)
            .background(secondary.opacity(0.12), in: Circle())
            .accessibilityHidden(true)
    }

    private var clips: some View {
        HStack {
            clip
            Spacer()
            clip
        }
        .padding(.horizontal, 34)
        .offset(y: -7)
        .accessibilityHidden(true)
    }

    private var clip: some View {
        Capsule()
            .fill(LinearGradient(
                colors: [
                    Color(red: 0.92, green: 0.93, blue: 0.95),
                    Color(red: 0.62, green: 0.64, blue: 0.68),
                    Color(red: 0.38, green: 0.39, blue: 0.43)
                ],
                startPoint: .leading, endPoint: .trailing
            ))
            .frame(width: 10, height: 26)
            .overlay {
                Capsule().strokeBorder(Color.black.opacity(0.18), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.18), radius: 2, y: 2)
    }
}
