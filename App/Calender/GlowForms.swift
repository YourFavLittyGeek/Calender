import SwiftUI

// MARK: - Lists and controls of sheets and Settings
//
// `PageList`, `PageForm`, `RowPicker` and `RowLink` are the system's own in
// the Paper design. In Glow every section is one raised card, switches and
// fields are sunken, and what is chosen is buried.

struct PageList<Content: View>: View {
    /// Above the first section, directly on the page. Only in Glow.
    var top: AnyView?
    @ViewBuilder let content: Content

    var body: some View {
        if Look.isGlow {
            GlowList(top: top) { content }
        } else {
            List { content }
        }
    }
}

struct PageForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if Look.isGlow {
            GlowList { content }
        } else {
            Form { content }
        }
    }
}

/// The sections of a list or form, each as a raised card.
struct GlowList<Content: View>: View {
    var top: AnyView?
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if let top { top }
                ForEach(sections: content) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        if !section.header.isEmpty {
                            VStack(alignment: .leading) { section.header }
                                .font(TypeScale.subhead)
                                .foregroundStyle(Color.secondaryText)
                                .padding(.horizontal, 6)
                                .accessibilityAddTraits(.isHeader)
                        }
                        if !section.content.isEmpty {
                            GlowGroup {
                                ForEach(section.content) { row in
                                    row.padding(.vertical, 4).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                }
                            }
                        }
                        if !section.footer.isEmpty {
                            VStack(alignment: .leading) { section.footer }
                                .font(TypeScale.caption)
                                .foregroundStyle(Color.secondaryText)
                                .padding(.horizontal, 6)
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.screenInset)
            .padding(.top, Spacing.m)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .font(TypeScale.body)
        .foregroundStyle(Color.ink)
        .buttonStyle(GlowRowButtonStyle())
        .toggleStyle(GlowToggleStyle())
        .labeledContentStyle(GlowLabeledContentStyle())
    }
}

private struct GlowLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) { configuration.label }
            Spacer(minLength: Spacing.s)
            configuration.content
        }
    }
}

/// A picker with its label. Outside a list the system would leave the label out.
struct RowPicker<Value: Hashable, Options: View, RowLabel: View>: View {
    let selection: Binding<Value>
    let options: Options
    let label: RowLabel

    init(
        selection: Binding<Value>, @ViewBuilder content: () -> Options, @ViewBuilder label: () -> RowLabel
    ) {
        self.selection = selection
        self.options = content()
        self.label = label()
    }

    var body: some View {
        if Look.isGlow {
            HStack(spacing: Spacing.s) {
                label.accessibilityHidden(true)
                Spacer(minLength: 0)
                Picker(selection: selection) { options } label: { label }
                    .labelsHidden()
                    .glowMenu()
            }
        } else {
            Picker(selection: selection) { options } label: { label }
        }
    }
}

extension RowPicker where RowLabel == Text {
    init(_ title: String, selection: Binding<Value>, @ViewBuilder content: () -> Options) {
        self.init(selection: selection, content: content) { Text(title) }
    }
}

extension View {
    /// The chosen value of a menu is quiet, and not a whole row to push.
    @ViewBuilder
    func glowMenu() -> some View {
        if Look.isGlow {
            pickerStyle(.menu)
                .buttonStyle(.borderless)
                .tint(Color.secondaryText)
        } else {
            self
        }
    }
}

/// A row that opens another page.
struct RowLink<Destination: View, RowLabel: View>: View {
    @ViewBuilder let destination: Destination
    @ViewBuilder let label: RowLabel

    var body: some View {
        if Look.isGlow {
            NavigationLink { destination } label: {
                HStack(spacing: Spacing.s) {
                    label
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(TypeScale.icon(12))
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 52)
            }
        } else {
            NavigationLink { destination } label: { label }
        }
    }
}

/// The name of a group of settings.
struct SettingsHeader: View {
    let title: String

    var body: some View {
        if Look.isGlow {
            Text(title)
        } else {
            Text(title).font(TypeScale.micro).tracking(0.8).textCase(.uppercase).foregroundStyle(Color.secondaryText)
        }
    }
}

// MARK: - Switch

struct GlowToggleStyle: ToggleStyle {
    var showsLabel = true

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: Spacing.m) {
                if showsLabel {
                    configuration.label
                    Spacer(minLength: Spacing.s)
                }
                GlowSwitch(isOn: configuration.isOn)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

/// A sunken track, lit when on, with a raised knob.
private struct GlowSwitch: View {
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            GlowSunken(radius: 16)
            Capsule()
                .fill(LinearGradient(colors: [GlowColor.litTop, GlowColor.litBottom], startPoint: .top, endPoint: .bottom))
                .shadow(color: GlowColor.halo.opacity(0.6), radius: 4)
                .opacity(isOn ? 1 : 0)
            Circle()
                .fill(LinearGradient(colors: [GlowColor.raisedLit, GlowColor.raisedDeep], startPoint: .top, endPoint: .bottom))
                .overlay { Circle().strokeBorder(GlowColor.rim, lineWidth: 0.5) }
                .shadow(color: GlowColor.drop, radius: 3, y: 2)
                .frame(width: 25, height: 25)
                .padding(3.5)
        }
        .frame(width: 54, height: 32)
        .opacity(isEnabled ? 1 : 0.5)
        .animation(Motion.snappy(reduceMotion: reduceMotion), value: isOn)
        .accessibilityHidden(true)
    }
}

// MARK: - Choosing one of a few

/// Flat words side by side; the chosen one is buried.
struct GlowSegments<Value: Hashable>: View {
    let options: [(title: String, value: Value)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                let isChosen = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(isChosen ? TypeScale.calloutSemibold : TypeScale.callout)
                        .foregroundStyle(isChosen ? Color.ink : Color.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(GlowFlatButtonStyle(isChosen: isChosen, radius: 16))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .appSensoryFeedback(.selection, trigger: selection)
    }
}

// MARK: - Surfaces that differ between the designs

extension View {
    /// For switches whose name stands beside them already.
    @ViewBuilder
    func glowBareSwitches() -> some View {
        if Look.isGlow { toggleStyle(GlowToggleStyle(showsLabel: false)) } else { self }
    }

    /// A switch with its name.
    @ViewBuilder
    func glowSwitch() -> some View {
        if Look.isGlow { toggleStyle(GlowToggleStyle()) } else { self }
    }

    /// What is written in: a card in Paper, sunken in Glow.
    func fieldSurface(radius: CGFloat, glow: CGFloat = 24) -> some View {
        background {
            if Look.isGlow {
                GlowSunken(radius: glow)
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.card)
            }
        }
    }

    /// A tile with a thin edge in Paper; in Glow the row lies in the card around it.
    @ViewBuilder
    func ledgerSurface(edge: Color = Color.hairline) -> some View {
        if Look.isGlow {
            self
        } else {
            padding(.horizontal, 12)
                .background(Color.card, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                        .strokeBorder(edge, lineWidth: 1)
                }
        }
    }
}
