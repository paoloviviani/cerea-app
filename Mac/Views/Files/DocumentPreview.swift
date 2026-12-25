import AppKit
import CereaCore
import SwiftUI

/// A document as it reads: its text with formulas, its pictures and its diagrams drawn.
struct DocumentPreview: View {
    let store: MacStore
    let markdown: String
    var streaming = false

    var body: some View {
        let parts = DocumentPart.split(markdown)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    switch part {
                    case .text(let text):
                        MarkdownText(text: text, streaming: streaming && index == parts.count - 1)
                    case .picture(let alt, let hash):
                        DocumentPictureView(store: store, alt: alt, hash: hash).id(hash)
                    case .diagram(let source):
                        SealedArtifactPane(store: store, kind: .mermaid, content: source)
                            .environment(\.pageLetsScrollThrough, true)
                            .frame(height: 300)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            .id(source)
                            .accessibilityLabel(L("Diagram"))
                    }
                }
            }
            .frame(maxWidth: Metrics.column, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct DocumentPictureView: View {
    let store: MacStore
    let alt: String
    let hash: String
    @State private var image: NSImage? = nil
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: min(image.size.width, Metrics.column))
                    .accessibilityLabel(alt.isEmpty ? L("Picture") : alt)
            } else {
                Label(failed ? (alt.isEmpty ? L("This picture could not be loaded.") : alt) : L("Loading…"),
                      systemImage: failed ? "photo.badge.exclamationmark" : "photo")
                    .textFont(12).foregroundStyle(Color.inkFaint).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.sunken, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard image == nil else { return }
        guard store.documentCalls, let context = store.pages, let chat = store.transcript.chat else { return failed = true }
        let client = context.client, hash = hash
        guard case .success(let data)? = await context.attempt({ try await client.documentPicture(conversation: chat, sha256: hash) }),
              RasterPicture.type(of: data) != nil, let loaded = NSImage(data: data) else { return failed = true }
        image = loaded
    }
}
