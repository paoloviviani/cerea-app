import CereaCore
import SwiftUI

/// A tool's page under its row, as the web interface shows it (McpAppFrame.svelte): in the sealed web
/// view, with what it may reach said above it. What it asks for is asked here, outside the page.
struct McpAppCard: View {
    let app: LiveApp
    let store: MacStore
    @State private var view: McpAppView? = nil

    var body: some View {
        // A container of its own: the task runs also while there is nothing in it.
        VStack(alignment: .leading, spacing: 0) {
            if let view { McpAppBody(view: view, id: app.id, store: store, full: false) }
        }
        .task(id: app) {
            view = store.apps.view(app, chat: store.selection, make: store.chatActions.appSession)
        }
    }
}

/// The page that fills the window, over everything else.
struct McpAppFullScreen: View {
    let store: MacStore

    var body: some View {
        if let id = store.apps.fullScreen, let view = store.apps[id] {
            McpAppBody(view: view, id: id, store: store, full: true)
                .background(Color.surface)
                .accessibilityAddTraits(.isModal)
        }
    }
}

private struct McpAppBody: View {
    let view: McpAppView
    let id: String
    let store: MacStore
    let full: Bool
    @State private var details = false
    @Environment(\.colorScheme) private var colorScheme

    private var session: McpAppSession { view.session }
    private var server: String { session.app.app.server }
    /// The other place shows the page: the card while it fills the window, and the reverse.
    private var away: Bool { full != session.fullScreen }

    var body: some View {
        Group {
            if !McpAppView.canSeal || view.failed || session.phase == .unsealable {
                Label(L("The view from \(server) can't be shown safely on this Mac."), systemImage: "lock.shield")
                    .textFont(12).foregroundStyle(Color.inkFaint).fixedSize(horizontal: false, vertical: true)
            } else if session.phase != .unavailable {
                cardView
            }
        }
        .task(id: McpAppSync(generation: session.generation, phase: session.phase)) {
            session.setTheme(dark: colorScheme == .dark)
            // Not ended by the card scrolling away, or by the change it makes itself.
            Task { await view.sync() }
        }
        .onChange(of: colorScheme) { session.setTheme(dark: colorScheme == .dark) }
        .onChange(of: session.fullScreen) { _, on in store.apps.setFullScreen(id, on, byUser: false) }
    }

    private var cardView: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if !session.domains.isEmpty {
                let list = session.domains.joined(separator: ", ")
                Text(L("This view can contact: \(list)")).textFont(11).foregroundStyle(Color.inkFaint)
                    .lineLimit(1).truncationMode(.tail).help(list)
                    .padding(.horizontal, 10).padding(.bottom, 4)
            }
            if !away, let ask = session.asks.first {
                McpAppApproval(session: session, ask: ask, server: server)
            }
            if session.suggested {
                Text(L("\(server) suggested a message. It is above your message box.")).textFont(12)
                    .foregroundStyle(Color.brand).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 6)
            }
            page
            if session.hasProblem { problems }
        }
        .background(Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: full ? 0 : Radius.md))
        .overlay {
            if !full && session.app.app.prefersBorder != false {
                RoundedRectangle(cornerRadius: Radius.md).strokeBorder(Color.line)
            }
        }
        .modifier(LinkQuestion(link: linkBinding, open: { url in
            session.linkAnswered(true)
            store.actions.openLink(url)
        }))
    }

    private var linkBinding: Binding<ExternalLink?> {
        Binding(get: { away ? nil : session.link }, set: { if $0 == nil && !away { session.linkAnswered(false) } })
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(L("Interactive view from \(server)")).textFont(12).foregroundStyle(Color.inkFaint)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            let label = session.fullScreen ? L("Close Full Screen") : L("Full Screen")
            Button {
                store.apps.setFullScreen(id, !session.fullScreen, byUser: true)
            } label: {
                Image(systemName: full ? "xmark" : "arrow.up.left.and.arrow.down.right").textFont(11)
                    .padding(4)
            }
            .buttonStyle(QuietButtonStyle())
            .keyboardShortcut(full ? KeyboardShortcut.cancelAction : nil)
            .help(label)
            .accessibilityLabel(label)
            .disabled(session.phase != .ready)
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 3)
    }

    @ViewBuilder private var page: some View {
        if session.phase == .closed {
            note(L("The view tried to reach outside its own area and was closed."))
        } else if away {
            Color.clear.frame(height: CGFloat(session.height))
        } else if let web = view.web {
            webArea(web)
        } else {
            note(L("Loading the view…"))
        }
    }

    private var escape: (@MainActor () -> Void)? {
        guard full else { return nil }
        let store = store
        let id = id
        return { store.apps.setFullScreen(id, false, byUser: true) }
    }

    private var pageHeight: CGFloat? { full ? nil : CGFloat(session.height) }
    private var pageMaxHeight: CGFloat? { full ? CGFloat.infinity : nil }

    private func webArea(_ web: SealedWebView) -> some View {
        let through: Bool = !full && session.measured
        let area = McpAppWeb(web: web, scrollsThrough: through, escape: escape)
            .frame(maxWidth: .infinity, maxHeight: pageMaxHeight)
            .frame(height: pageHeight)
        return area
            .onGeometryChange(for: CGSize.self, of: { (proxy: GeometryProxy) -> CGSize in proxy.size }, action: { (size: CGSize) in
                session.setSize(width: Double(size.width), height: Double(size.height))
            })
            .accessibilityLabel(L("\(server) view"))
    }

    private func note(_ text: String) -> some View {
        Text(text).textFont(12).foregroundStyle(Color.inkFaint).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: pageMaxHeight).padding(.vertical, 24).padding(.horizontal, 12)
    }

    private var problems: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(details ? L("Hide Details") : L("Show Details")) { details.toggle() }
                .buttonStyle(.link).textFont(11)
            if details {
                Text(L("This view reported problems. Copy them if you ask an administrator for help."))
                    .textFont(11).foregroundStyle(Color.inkFaint).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    Text(verbatim: session.diagnosticsText).textFont(11, design: .monospaced)
                        .foregroundStyle(Color.inkMuted).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .frame(maxHeight: 130)
                .fixedSize(horizontal: false, vertical: true)
                .card(radius: Radius.md, fill: .sunken)
                HStack(spacing: 8) {
                    Button(L("Copy")) { copyToPasteboard(session.diagnosticsText) }.buttonStyle(AppButtonStyle())
                    Button(L("Reload View")) { session.reload() }.buttonStyle(AppButtonStyle())
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }
}

private struct McpAppSync: Equatable {
    var generation: Int
    var phase: McpAppSession.Phase
}

/// The question about a call of the page, outside it. No key answers it: a page can't time one.
private struct McpAppApproval: View {
    let session: McpAppSession
    let ask: McpAppAsk
    let server: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(L("The view from \(server) wants to call \(ask.tool).")).textFont(13)
                    .fixedSize(horizontal: false, vertical: true)
                if session.asks.count > 1 {
                    Text(verbatim: "+\(session.asks.count - 1)").textFont(11).foregroundStyle(Color.inkFaint)
                }
            }
            Text(L("Arguments")).textFont(11, .semibold).foregroundStyle(Color.inkMuted)
            ScrollView {
                Text(verbatim: ask.arguments).textFont(11, design: .monospaced).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(maxHeight: 120)
            .fixedSize(horizontal: false, vertical: true)
            .card(radius: Radius.md, fill: .sunken)
            Flow(spacing: 8) {
                Button(L("Allow Once")) { session.answer(ask.id, .once) }
                    .buttonStyle(AppButtonStyle(kind: .primary)).disabled(!session.armed)
                Button(L("Allow This Tool for the Rest of the Chat")) { session.answer(ask.id, .conversation) }
                    .buttonStyle(AppButtonStyle()).disabled(!session.armed)
                Button(L("Deny")) { session.answer(ask.id, .deny) }.buttonStyle(AppButtonStyle())
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.warn.opacity(0.08))
        .accessibilityElement(children: .contain)
    }
}

/// The session's web view, moved to whichever place shows it: moving it does not load it again.
private struct McpAppWeb: NSViewRepresentable {
    let web: SealedWebView
    let scrollsThrough: Bool
    let escape: (@MainActor () -> Void)?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ container: NSView, context: Context) {
        web.setScrollThrough(scrollsThrough)
        web.onEscape(escape)
        guard let view = web.webView else { return }
        if view.superview !== container {
            container.subviews.forEach { $0.removeFromSuperview() }
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }
    }
}

struct McpAppSuggestionChip: View {
    let suggestion: McpAppSuggestion
    let store: MacStore

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("\(suggestion.from) suggests a message:")).textFont(12, .medium)
                Text(verbatim: suggestion.text).textFont(12).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(L("Insert")) {
                let key = store.selection
                let draft = store.drafts[key]
                let kept = String(draft.reversed().drop(while: \.isWhitespace).reversed())
                store.drafts[key] = kept.isEmpty ? suggestion.text : kept + "\n\n" + suggestion.text
                store.apps.dismissSuggestion()
                store.focusComposer += 1
            }
            .buttonStyle(AppButtonStyle())
            Button(L("Dismiss")) { store.apps.dismissSuggestion() }.buttonStyle(AppButtonStyle())
        }
        .padding(10)
        .card(radius: Radius.md)
    }
}
