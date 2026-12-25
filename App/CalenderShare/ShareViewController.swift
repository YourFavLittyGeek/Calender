import UIKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Share extension: the paper slip, from anywhere
//
// Shared text or a link becomes a task: compact slip, title
// editable, the link (or the rest of the text) in the notes, one
// Add tap. The database is not in the App Group, so Add queues a
// PendingCapture and the app creates the task on its next drain
// (launch, foreground, or at once via the Darwin nudge while it
// is alive) through the quick-capture parser — "@Area" typed in
// the title files it, exactly as in the app. The slip says so;
// it never pretends the task already exists.
//
// Tap tiles, no swipe: Add and Cancel are buttons, like the
// Shortcuts tiles. Colours restated (the extension cannot see
// Design.swift): warm paper / AMOLED by colour scheme, light
// outline icons, mono link, black Add pill.

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let slip = ShareSlipView(
            items: extensionContext?.inputItems
                .compactMap { $0 as? NSExtensionItem } ?? [],
            onAdd: { [weak self] title, notes in
                PendingCapture.enqueue(PendingCapture(
                    id: UUID().uuidString,
                    text: title,
                    notes: notes,
                    plannedDay: nil,
                    source: .share,
                    queuedAt: Date()
                ))
                self?.extensionContext?.completeRequest(
                    returningItems: nil, completionHandler: nil
                )
            },
            onCancel: { [weak self] in
                self?.extensionContext?.cancelRequest(
                    withError: NSError(
                        domain: "com.yourfavlittygeek.calender.share",
                        code: NSUserCancelledError
                    )
                )
            }
        )
        let host = UIHostingController(rootView: slip)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

private struct ShareSlipView: View {
    let items: [NSExtensionItem]
    var onAdd: (String, String) -> Void
    var onCancel: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var title = ""
    @State private var notes = ""
    @State private var loaded = false
    @FocusState private var titleFocused: Bool

    private var page: Color {
        scheme == .dark ? .black
            : Color(red: 0.969, green: 0.961, blue: 0.941)
    }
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
    private var paperTop: Color {
        scheme == .dark
            ? Color(red: 0.10, green: 0.10, blue: 0.125) : .white
    }
    private var paperBottom: Color {
        scheme == .dark
            ? Color(red: 0.047, green: 0.047, blue: 0.063)
            : Color(red: 0.953, green: 0.937, blue: 0.914)
    }

    private var canAdd: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 16) {
            slip
            Text("Added when Calender next opens — undo is in its History.")
                .font(.footnote)
                .foregroundStyle(secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .font(.body)
                    .foregroundStyle(secondary)
                    .frame(minWidth: 88, minHeight: 50)
                    .accessibilityIdentifier("share-cancel")
                Button {
                    onAdd(
                        title.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        ),
                        notes
                    )
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(
                            canAdd ? ink : secondary.opacity(0.4),
                            in: Capsule()
                        )
                        .foregroundStyle(page)
                }
                .disabled(!canAdd)
                .accessibilityIdentifier("share-add")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(page)
        .task { await load() }
    }

    /// The slip: perforated top edge, editable title on a ruled
    /// line, the link or remaining text as mono notes below.
    private var slip: some View {
        VStack(alignment: .leading, spacing: 12) {
            perforation
            Text("Add to Calender")
                .font(.caption2.weight(.semibold))
                .tracking(1.4)
                .textCase(.uppercase)
                .foregroundStyle(secondary)
            TextField("Task", text: $title, axis: .vertical)
                .font(.title3.weight(.semibold))
                .foregroundStyle(ink)
                .lineLimit(1...3)
                .focused($titleFocused)
                .accessibilityIdentifier("share-title")
            Rectangle()
                .fill(secondary.opacity(0.35))
                .frame(height: 1)
            if !notes.isEmpty {
                Label {
                    Text(notes)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(secondary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: "link")
                        .font(.system(size: 13, weight: .light))
                        .foregroundStyle(secondary)
                }
            } else if loaded {
                Text("Type @Area or #Project in the title to file it.")
                    .font(.footnote)
                    .foregroundStyle(secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(
                    colors: [paperTop, paperBottom],
                    startPoint: .top, endPoint: .bottom
                ))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(secondary.opacity(0.25), lineWidth: 1)
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.08),
                radius: 8, y: 3)
    }

    private var perforation: some View {
        HStack(spacing: 6) {
            ForEach(0..<24, id: \.self) { _ in
                Circle()
                    .fill(page)
                    .frame(width: 5, height: 5)
                    .overlay {
                        Circle().strokeBorder(
                            secondary.opacity(0.3), lineWidth: 0.5
                        )
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
    }

    // MARK: Reading what was shared

    /// Title from the page title or the text's first line; notes
    /// from the link, or the text after the first line. A bare
    /// link titles itself with its host, link in the notes.
    private func load() async {
        var sharedText: String?
        var sharedURL: URL?
        var pageTitle: String?
        for item in items {
            if pageTitle == nil {
                pageTitle = item.attributedContentText?.string
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            for provider in item.attachments ?? [] {
                if sharedURL == nil,
                   provider.hasItemConformingToTypeIdentifier(
                       UTType.url.identifier
                   ) {
                    sharedURL = await loadURL(provider)
                }
                if sharedText == nil,
                   provider.hasItemConformingToTypeIdentifier(
                       UTType.plainText.identifier
                   ) {
                    sharedText = await loadText(provider)
                }
            }
        }

        let text = sharedText?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = (text ?? "")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let firstLine = lines.first(where: { !$0.isEmpty })
        let rest = lines.dropFirst()
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        if let pageTitle, !pageTitle.isEmpty {
            title = pageTitle
        } else if let firstLine, firstLine != sharedURL?.absoluteString {
            title = firstLine
        } else if let host = sharedURL?.host() {
            title = host
        }

        var noteParts: [String] = []
        if let sharedURL { noteParts.append(sharedURL.absoluteString) }
        if !rest.isEmpty { noteParts.append(rest) }
        notes = noteParts.joined(separator: "\n")

        loaded = true
        titleFocused = title.isEmpty
    }

    // Called on a background thread, so not on the main actor.
    private func loadURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(
                forTypeIdentifier: UTType.url.identifier, options: nil
            ) { @Sendable item, _ in
                continuation.resume(returning: item as? URL)
            }
        }
    }

    private func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(
                forTypeIdentifier: UTType.plainText.identifier, options: nil
            ) { @Sendable item, _ in
                if let text = item as? String {
                    continuation.resume(returning: text)
                } else if let data = item as? Data {
                    continuation.resume(
                        returning: String(data: data, encoding: .utf8)
                    )
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
