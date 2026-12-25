import AppKit
import CereaCore
import SwiftUI
import WebKit

/// A Mermaid diagram drawn in the reply. It is drawn once in the sealed view that artifacts use,
/// kept as a picture, and the view is closed: a long chat holds no web view per diagram.
struct MermaidBlock: View {
    let code: String
    @State private var result: MermaidDrawing? = nil
    @State private var attempt = 0
    private var source = Fold("source")
    @Environment(\.showArtifact) private var show
    @Environment(\.textScale) private var scale

    init(code: String) { self.code = code }

    private var drawing: MermaidDrawing? { result ?? MermaidDrawing.kept(code) }
    private var sealed: Bool {
        SealedPolicy.canSeal(webRTCSwitch: SealedWebView.hasWebRTCSwitch, hostList: SealedWebView.hasHostList)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(L("Diagram")).textFont(11, .medium).foregroundStyle(Color.inkFaint)
                Spacer()
                if sealed {
                    Button(source.isOpen() ? L("Show Diagram") : L("Show Source")) { source.set(!source.isOpen()) }
                        .buttonStyle(.link).textFont(11)
                }
                Button(L("Open")) { open() }.buttonStyle(.link).textFont(11)
                    .help(L("Open the diagram beside the chat"))
                CopyButton(text: code, label: L("Copy code"), showsTitle: true)
            }
            .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 4)
            Divider()
            if source.isOpen() || !sealed {
                text
            } else {
                picture
            }
        }
        .card(radius: Radius.md, fill: .sunken)
    }

    @ViewBuilder private var picture: some View {
        switch drawing?.outcome {
        case .picture(let image, let width):
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                .frame(maxWidth: width)
                .frame(maxWidth: .infinity)
                .background(Color.white)
                .contentShape(Rectangle())
                .onTapGesture { open() }
                .accessibilityLabel(L("Diagram. Its source is one button away."))
                .accessibilityAddTraits(.isImage)
                .accessibilityAction { open() }
        case .wrong(let why):
            VStack(alignment: .leading, spacing: 6) {
                Label(L("This diagram can't be drawn."), systemImage: "exclamationmark.triangle")
                    .textFont(12).foregroundStyle(Color.danger)
                Text(verbatim: why).textFont(11, design: .monospaced).foregroundStyle(Color.inkMuted)
                    .lineLimit(6).textSelection(.enabled)
            }
            .padding(12)
            text
        case .none:
            if drawing?.late == true {
                HStack(spacing: 8) {
                    Text(L("The diagram didn't load.")).textFont(12).foregroundStyle(Color.inkMuted)
                    Button(L("Try Again")) {
                        MermaidDrawing.forget(code)
                        result = nil
                        attempt += 1
                    }
                    .buttonStyle(AppButtonStyle())
                }
                .padding(12)
                text
            } else {
                MermaidDrawer(code: code) { found in
                    MermaidDrawing.keep(found, for: code)
                    result = found
                }
                .id(attempt)
                .frame(height: (220 * scale).rounded())
                .overlay { ProgressView().controlSize(.small).accessibilityLabel(L("Drawing the diagram…")) }
                .background(Color.white)
                // Its picture takes its place; until then it takes no clicks.
                .allowsHitTesting(false)
            }
        }
    }

    private var text: some View {
        SidewaysScroll(behind: .sunken) {
            Text(verbatim: code).textFont(12, design: .monospaced).lineSpacing(3)
                .textSelection(.enabled).fixedSize().padding(12)
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func open() {
        show(ArtifactState(id: "code/mermaid/\(code.hashValue)", title: L("Diagram"), kind: "mermaid",
                           language: "mermaid", content: code))
    }
}

/// What came of drawing a diagram.
final class MermaidDrawing {
    enum Outcome {
        case picture(NSImage, width: CGFloat)
        /// The source cannot be drawn, with the reason the page gave.
        case wrong(String)
    }
    /// Nil when nothing came in time.
    let outcome: Outcome?
    var late: Bool { outcome == nil }

    init(_ outcome: Outcome?) { self.outcome = outcome }

    nonisolated(unsafe) private static let cache: NSCache<NSString, MermaidDrawing> = {
        let cache = NSCache<NSString, MermaidDrawing>()
        cache.countLimit = 60
        return cache
    }()

    static func kept(_ code: String) -> MermaidDrawing? { cache.object(forKey: code as NSString) }
    static func keep(_ drawing: MermaidDrawing, for code: String) { cache.setObject(drawing, forKey: code as NSString) }
    static func forget(_ code: String) { cache.removeObject(forKey: code as NSString) }
}

private struct MermaidDrawer: NSViewRepresentable {
    let code: String
    let done: @MainActor (MermaidDrawing) -> Void

    @MainActor final class Holder {
        var sealed: SealedWebView?
        var task: Task<Void, Never>?
    }

    func makeCoordinator() -> Holder { Holder() }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let holder = context.coordinator
        let code = code, done = done
        holder.task = Task { @MainActor in
            guard let view = try? await SealedWebView.make(html: SealedDocuments.mermaid(code),
                                                           policy: SealedPolicy(kind: .artifact)),
                  !Task.isCancelled else {
                if !Task.isCancelled { done(MermaidDrawing(nil)) }
                return
            }
            holder.sealed = view
            view.webView.frame = NSRect(x: 0, y: 0, width: max(container.bounds.width, 320), height: 320)
            view.webView.autoresizingMask = [.width]
            container.addSubview(view.webView)
            view.load()
            let drawing = await Self.draw(view)
            if Task.isCancelled { return }
            done(drawing)
            view.close()
            holder.sealed = nil
        }
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: Holder) {
        coordinator.task?.cancel()
        coordinator.sealed?.close()
        coordinator.sealed = nil
    }

    /// Asks the page how far it is, then takes its picture. The app asks; the page can say nothing
    /// to the app by itself.
    private static func draw(_ sealed: SealedWebView) async -> MermaidDrawing {
        let ask = """
        (function () {
          var root = document.getElementById('artifact-root');
          if (!root) return '';
          var svg = root.querySelector('svg');
          if (svg) { var box = svg.getBoundingClientRect(); return JSON.stringify({ height: box.height }); }
          var said = root.querySelector('pre');
          return said ? JSON.stringify({ error: String(said.textContent).slice(0, 600) }) : '';
        })()
        """
        struct Said: Decodable { var height: Double?; var error: String? }
        for _ in 0..<150 {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, let web = sealed.webView else { break }
            if sealed.progress == .failed || sealed.progress == .stopped { break }
            guard let answer = try? await web.evaluateJavaScript(ask) as? String,
                  let said = try? JSONDecoder().decode(Said.self, from: Data(answer.utf8)) else { continue }
            if let error = said.error { return MermaidDrawing(.wrong(error)) }
            guard let height = said.height, height > 1 else { continue }
            // As tall as the drawing, up to a limit that a taller one is made smaller to fit.
            let shown = min(max(height + 32, 80), 900)
            if height + 32 > 900 {
                _ = try? await web.evaluateJavaScript("document.querySelector('#artifact-root svg').style.maxHeight = '868px'; 0")
            }
            web.setFrameSize(NSSize(width: web.frame.width, height: shown))
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let image = try? await web.takeSnapshot(configuration: nil) else { break }
            return MermaidDrawing(.picture(image, width: web.frame.width))
        }
        return MermaidDrawing(nil)
    }
}
