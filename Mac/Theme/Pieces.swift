import CereaCore
import SwiftUI

// The one look of the pages of Resources, Tools and Settings: a title with a line under it, sections,
// boxes of rows with the controls at the right.

/// The way back to the list, above the title, where the pane has no room for the menu.
struct MenuBack {
    let title: String
    let back: () -> Void
}

extension EnvironmentValues {
    @Entry var menuBack: MenuBack? = nil
}

/// The way back from a detail to its list, above the title.
struct DetailBack {
    let title: String
    /// Going back drops something the user wrote: ask first.
    var asks = false
    let back: () -> Void
}

/// A page: it scrolls as a whole. Its buttons are the app's.
struct PageScaffold<Actions: View, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var detail: DetailBack? = nil
    @ViewBuilder var actions: () -> Actions
    @ViewBuilder var content: () -> Content
    @Environment(\.menuBack) private var back

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let back {
                    Button(action: back.back) {
                        Label(back.title, systemImage: "chevron.left").textFont(13)
                    }
                    .buttonStyle(.link)
                    .padding(.bottom, 8)
                }
                if let detail {
                    ResourceBackButton(title: detail.title, asks: detail.asks, back: detail.back).padding(.bottom, 8)
                }
                header.padding(.bottom, 6)
                content()
            }
            .frame(maxWidth: Metrics.settingsPage, alignment: .leading)
            .padding(.horizontal, 28).padding(.top, 12).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .buttonStyle(AppButtonStyle())
    }

    /// The actions go under the title where there is no room for both.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                titles.frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) { actions() }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 10) {
                titles
                HStack(spacing: 8) { actions() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title).textFont(22, .semibold).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle {
                Text(verbatim: subtitle).textFont(13).foregroundStyle(Color.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension PageScaffold where Actions == EmptyView {
    init(title: String, subtitle: String? = nil, detail: DetailBack? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, detail: detail, actions: { EmptyView() }, content: content)
    }
}

/// A section's title, with what it offers at the right, and what is in it.
struct PagePart<Actions: View, Content: View>: View {
    var title: String? = nil
    /// Said beside the title, such as whether a computer is online.
    var status: String? = nil
    var statusColor: Color = .inkMuted
    var icon: String? = nil
    @ViewBuilder var actions: () -> Actions
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack(spacing: 8) {
                    if let icon {
                        Image(systemName: icon).textFont(13).foregroundStyle(Color.inkMuted).accessibilityHidden(true)
                    }
                    Text(verbatim: title).textFont(15, .semibold).accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                    if let status { Text(verbatim: status).textFont(12, .medium).foregroundStyle(statusColor) }
                    Spacer(minLength: 8)
                    actions()
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 18)
    }
}

extension PagePart where Actions == EmptyView {
    init(title: String? = nil, status: String? = nil, statusColor: Color = .inkMuted, icon: String? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, status: status, statusColor: statusColor, icon: icon, actions: { EmptyView() },
                  content: content)
    }
}

/// One boxed group: each view in it is a row, with a line between two.
struct Box<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        _VariadicView.Tree(BoxRows()) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(radius: 10)
    }
}

private struct BoxRows: _VariadicView_UnaryViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(children) { child in
                if child.id != children.first?.id {
                    Rectangle().fill(Color.line).frame(height: 1).padding(.horizontal, 14)
                }
                child
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            }
        }
    }
}

/// A small word beside a name.
struct ResourceTag: View {
    let text: String
    var color: Color = .inkMuted

    var body: some View {
        Text(verbatim: text).textFont(11, .medium).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Color.sunken, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .fixedSize()
    }
}

/// The one row: a name, maybe tags, a second line, and the controls at the right. One that opens
/// something has a chevron.
struct BoxRow<Controls: View>: View {
    let title: String
    var detail: String? = nil
    var detailColor: Color = .inkMuted
    var tags: [ResourceTag] = []
    var icon: String? = nil
    var iconColor: Color = .inkMuted
    var open: (() -> Void)? = nil
    @ViewBuilder var controls: () -> Controls

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon).textFont(15).foregroundStyle(iconColor).frame(width: 20)
                    .accessibilityHidden(true)
            }
            if let open {
                Button(action: open) { words.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            } else {
                words.accessibilityElement(children: .combine)
            }
            HStack(spacing: 10) { controls() }
            if let open {
                Button(action: open) {
                    Image(systemName: "chevron.right").textFont(12, .semibold).foregroundStyle(Color.inkFaint)
                        .frame(width: 16, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(verbatim: title).textFont(13, .medium).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                ForEach(Array(tags.enumerated()), id: \.offset) { $0.element }
            }
            if let detail, !detail.isEmpty {
                Text(verbatim: detail).textFont(12).foregroundStyle(detailColor).lineLimit(4)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension BoxRow where Controls == EmptyView {
    init(title: String, detail: String? = nil, detailColor: Color = .inkMuted, tags: [ResourceTag] = [],
         icon: String? = nil, iconColor: Color = .inkMuted, open: (() -> Void)? = nil) {
        self.init(title: title, detail: detail, detailColor: detailColor, tags: tags, icon: icon,
                  iconColor: iconColor, open: open) { EmptyView() }
    }
}

/// A switch at the right of its row.
struct RowSwitch: View {
    /// Its name for VoiceOver.
    let name: String
    let isOn: Binding<Bool>

    var body: some View {
        Toggle(name, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
    }
}

/// A row that is a switch.
struct SwitchBoxRow: View {
    let title: String
    var detail: String? = nil
    let isOn: Binding<Bool>

    var body: some View {
        BoxRow(title: title, detail: detail) { RowSwitch(name: title, isOn: isOn) }
    }
}

/// A line of its own on a page: an explanation or a warning.
struct PageNote: View {
    let text: String
    var color: Color = .inkMuted

    init(_ text: String, color: Color = .inkMuted) {
        self.text = text; self.color = color
    }

    var body: some View {
        Text(verbatim: text).textFont(12).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
