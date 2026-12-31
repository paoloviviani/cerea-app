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

    /// The actions stay at the right of the title, and the line under it wraps. They go under the title
    /// only where the title itself has no room beside them.
    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            SideOrUnder(spacing: 16) {
                Text(verbatim: title).textFont(22, .semibold).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) { actions() }
            }
            if let subtitle {
                Text(verbatim: subtitle).textFont(13).foregroundStyle(Color.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Words and, at their right, controls; under the words where there is no room for both. Its own
/// layout: what `ViewThatFits` shows does not follow a text that becomes selectable.
struct SideOrUnder: Layout {
    var spacing: CGFloat
    /// The most the words ask for before the controls go under them; nil: their whole width.
    var cap: CGFloat? = nil

    private struct Frames {
        var size: CGSize
        var words: CGRect
        var controls: CGRect
    }

    private func frames(_ width: CGFloat?, _ subviews: Subviews) -> Frames {
        let words = subviews[0], controls = subviews[1]
        let wanted = controls.sizeThatFits(.unspecified)
        let ideal = words.sizeThatFits(.unspecified).width
        let gap = wanted.width > 0 ? spacing : 0
        let total = width.flatMap { $0.isFinite ? $0 : nil } ?? ideal + gap + wanted.width
        if wanted.width == 0 || min(ideal, cap ?? ideal) + gap + wanted.width <= total {
            let left = max(0, total - gap - wanted.width)
            let used = words.sizeThatFits(ProposedViewSize(width: left, height: nil))
            let height = max(used.height, wanted.height)
            return Frames(size: CGSize(width: total, height: height),
                          words: CGRect(x: 0, y: (height - used.height) / 2, width: left, height: used.height),
                          controls: CGRect(x: total - wanted.width, y: (height - wanted.height) / 2,
                                           width: wanted.width, height: wanted.height))
        }
        let above = words.sizeThatFits(ProposedViewSize(width: total, height: nil))
        let below = controls.sizeThatFits(ProposedViewSize(width: total, height: nil))
        return Frames(size: CGSize(width: total, height: above.height + 8 + below.height),
                      words: CGRect(x: 0, y: 0, width: total, height: above.height),
                      controls: CGRect(x: 0, y: above.height + 8, width: below.width, height: below.height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let found = frames(bounds.width, subviews)
        for (view, frame) in zip(subviews, [found.words, found.controls]) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(width: frame.width, height: frame.height))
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

/// One boxed group: each view in it is a row, with a line between two. `lazy`: for a list that can
/// be long, whose rows are made as they come into sight.
struct Box<Content: View>: View {
    var lazy = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        _VariadicView.Tree(BoxRows(lazy: lazy)) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(radius: 10)
    }
}

private struct BoxRows: _VariadicView_UnaryViewRoot {
    let lazy: Bool

    @ViewBuilder func body(children: _VariadicView.Children) -> some View {
        if lazy {
            LazyVStack(alignment: .leading, spacing: 0) { rows(children) }
        } else {
            VStack(alignment: .leading, spacing: 0) { rows(children) }
        }
    }

    private func rows(_ children: _VariadicView.Children) -> some View {
        ForEach(children) { child in
            VStack(alignment: .leading, spacing: 0) {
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
    /// The second line was written by the server or a user, at any length: it is cut at four lines,
    /// with the whole of it under the pointer. The app's own texts are never cut.
    var theirs = false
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
            SideOrUnder(spacing: 12, cap: 220) {
                Group {
                    if let open {
                        Button(action: open) { words.contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                    } else {
                        words.accessibilityElement(children: .combine)
                    }
                }
                HStack(spacing: 10) { controls() }
            }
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
                Text(verbatim: detail).textFont(12).foregroundStyle(detailColor).lineLimit(theirs ? 4 : nil)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .help(theirs ? detail : "")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension BoxRow where Controls == EmptyView {
    init(title: String, detail: String? = nil, detailColor: Color = .inkMuted, theirs: Bool = false,
         tags: [ResourceTag] = [], icon: String? = nil, iconColor: Color = .inkMuted, open: (() -> Void)? = nil) {
        self.init(title: title, detail: detail, detailColor: detailColor, theirs: theirs, tags: tags, icon: icon,
                  iconColor: iconColor, open: open) { EmptyView() }
    }
}

/// A switch at the right of its row.
struct RowSwitch: View {
    /// Its name for VoiceOver.
    let name: String
    let isOn: Binding<Bool>
    /// What it does, where a line beside it says so.
    var hint: String? = nil

    var body: some View {
        Toggle(name, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
            .accessibilityHint(hint ?? "")
    }
}

/// A row that is a switch.
struct SwitchBoxRow: View {
    let title: String
    var detail: String? = nil
    let isOn: Binding<Bool>

    var body: some View {
        BoxRow(title: title, detail: detail) { RowSwitch(name: title, isOn: isOn, hint: detail) }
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
