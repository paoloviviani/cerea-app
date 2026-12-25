import CereaCore
import SwiftUI
import WebKit

/// A page, a drawing, a diagram or a deck in a web view with no network of its own, nothing of
/// Cerea's and no way out. Only the libraries such pages are written for load, from their public sites.
struct SealedArtifactPane: View {
    let store: MacStore
    let kind: ArtifactKind
    let content: String
    @State private var logo: String? = nil
    @State private var logoKnown = false
    @State private var failed = false
    @State private var progress = SealedWebView.Progress.loading

    private var refused: Bool {
        failed || !SealedPolicy.canSeal(webRTCSwitch: SealedWebView.hasWebRTCSwitch, hostList: SealedWebView.hasHostList)
    }

    private var problem: String? {
        switch progress {
        case .failed: L("This page didn't load.")
        case .stopped: L("This page stopped working. Close it and open it again.")
        default: nil
        }
    }

    private var page: String {
        switch kind {
        case .svg: SealedDocuments.svg(content)
        case .mermaid: SealedDocuments.mermaid(content)
        case .react: SealedDocuments.react(content)
        case .slides:
            SealedDocuments.slides(content, labels: SealedDocuments.SlideLabels(
                previous: L("Previous slide"), next: L("Next slide"), overview: L("All slides"), notes: L("Speaker notes")),
                                   logo: logo)
        default: content
        }
    }

    var body: some View {
        Group {
            if refused {
                // Never an unsealed view in its place.
                PanelMessage(text: L("This Mac can't open pages safely, so this one stays closed."), symbol: "lock.shield")
            } else if kind == .slides && !logoKnown {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ZStack {
                    SealedPage(html: page, open: store.actions.openLink, progress: { progress = $0 }) { failed = true }
                    if let problem {
                        PanelMessage(text: problem, symbol: "exclamationmark.triangle").background(Color.page)
                    } else if progress == .loading {
                        ProgressView(L("Opening…")).controlSize(.small)
                    }
                }
            }
        }
        .task {
            guard kind == .slides else { return }
            logo = await store.slideLogo(for: content)
            logoKnown = true
        }
    }
}

private struct SealedPage: NSViewRepresentable {
    let html: String
    let open: (URL) -> Void
    let progress: @MainActor (SealedWebView.Progress) -> Void
    let failed: @MainActor () -> Void

    /// A page that has not loaded by then is said not to have.
    private static let limit = Duration.seconds(20)

    @MainActor final class Holder {
        var sealed: SealedWebView?
        var closed = false
        /// Given up on before there was a view.
        var expired = false
    }

    func makeCoordinator() -> Holder { Holder() }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let holder = context.coordinator
        // Counted from here: making the view can be what never ends.
        Task { @MainActor in
            try? await Task.sleep(for: Self.limit)
            guard !holder.closed, holder.sealed?.progress ?? .loading == .loading else { return }
            holder.expired = holder.sealed == nil
            // Its own content is there; a library that never came must not hide it.
            progress(holder.sealed?.committed == true ? .loaded : .failed)
        }
        Task { @MainActor in
            guard let view = try? await SealedWebView.make(html: html, policy: SealedPolicy(kind: .artifact)) else { return failed() }
            guard !holder.closed, !holder.expired else { return view.close() }
            holder.sealed = view
            view.progressChanged = progress
            let open = open
            view.linkClicked = { [weak view] url in PageLinks.ask(url, over: view?.webView?.window, open: open) }
            view.webView.frame = container.bounds
            view.webView.autoresizingMask = [.width, .height]
            container.addSubview(view.webView)
            view.load()
        }
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: Holder) {
        coordinator.closed = true
        coordinator.sealed?.close()
        coordinator.sealed = nil
    }
}
