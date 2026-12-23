import CereaCore
import SwiftUI
import WebKit

/// Something the assistant made. A page opens in the sealed view; everything else is shown as text.
struct ArtifactCard: View {
    let artifact: ArtifactState
    let open: () -> Void
    @State private var shown = false

    private var page: Bool { artifact.kind == "html" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: page ? "macwindow" : "doc.plaintext").textFont(15).foregroundStyle(Color.inkMuted)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: artifact.title).textFont(13, .medium).lineLimit(1).truncationMode(.tail)
                    Text(verbatim: artifact.complete ? artifact.language ?? artifact.kind : L("Writing…"))
                        .textFont(11).foregroundStyle(Color.inkFaint)
                }
                Spacer(minLength: 8)
                if page {
                    Button(L("Open"), action: open).disabled(!artifact.complete)
                } else {
                    Button(shown ? L("Hide") : L("Show")) { shown.toggle() }
                }
            }
            if shown && !page {
                if artifact.kind == "markdown" { MarkdownText(text: artifact.content, size: 13) }
                else { MonoBox(title: artifact.language ?? artifact.kind, text: artifact.content) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: Radius.md)
        .accessibilityElement(children: .contain)
    }
}

/// An HTML artifact in a web view with no network, nothing of Cerea's and no way out.
struct ArtifactSheet: View {
    let artifact: ArtifactState
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: artifact.title).textFont(13, .semibold).lineLimit(1)
                Spacer()
                Button(L("Done"), action: close).keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            SealedPage(html: artifact.content)
        }
        .frame(minWidth: 640, idealWidth: 860, minHeight: 440, idealHeight: 620)
    }
}

private struct SealedPage: NSViewRepresentable {
    let html: String

    @MainActor final class Holder {
        var sealed: SealedWebView?
        var closed = false
    }

    func makeCoordinator() -> Holder { Holder() }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let holder = context.coordinator
        Task { @MainActor in
            // With no view on failure, nothing is shown: never an unsealed one.
            guard let view = try? await SealedWebView.make(html: html, policy: SealedPolicy(kind: .artifact),
                                                           layers: .sealed), !holder.closed else { return }
            holder.sealed = view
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
