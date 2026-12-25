import AppKit
import CereaCore
import PDFKit
import Quartz
import SwiftUI

/// Draws a fetched file by its kind. Its content is untrusted: web pages and drawings are shown as
/// their source, never run.
struct FileView: View {
    let store: MacStore
    let url: URL
    let name: String
    /// Markdown drawn, or as written.
    var preview = true

    private enum Kind { case pdf, picture, table, markdown, text, quickLook, other }

    private var kind: Kind {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": .pdf
        case "png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "tiff", "tif", "avif": .picture
        case "csv", "tsv": .table
        case "md", "markdown": .markdown
        case "txt", "log", "json", "yaml", "yml", "xml", "html", "htm", "svg", "css", "js", "jsx", "ts", "tsx", "py", "swift",
             "sh", "sql", "toml", "ini", "c", "h", "cpp", "java", "go", "rs", "rb", "php", "r", "tex": .text
        case "docx", "xlsx", "pptx", "doc", "xls", "ppt", "odt", "ods", "odp", "rtf", "pages", "numbers", "key",
             "mp3", "m4a", "wav", "mp4", "mov", "zip": .quickLook
        default: .other
        }
    }

    var body: some View {
        switch kind {
        case .pdf: PDFPane(store: store, url: url)
        case .picture: PicturePane(url: url, name: name)
        case .table, .markdown, .text: TextFileView(url: url, name: name, table: kind == .table, markdown: kind == .markdown && preview)
        case .quickLook: QuickLookPane(url: url)
        case .other: PanelMessage(text: L("There is no preview for this kind of file."), symbol: "doc.questionmark")
        }
    }
}

private struct TextFileView: View {
    let url: URL
    let name: String
    let table: Bool
    let markdown: Bool
    @State private var text: String? = nil
    @State private var cut = false
    @State private var unreadable = false

    private static let limit = 2_000_000

    var body: some View {
        VStack(spacing: 0) {
            if cut { PanelNote(text: L("Only the start of this file is shown. Save it to see all of it."), symbol: "scissors") }
            if let text {
                if text.isEmpty { PanelMessage(text: L("The file is empty."), symbol: "doc") }
                else if table {
                    TableGrid(csv: text, separator: (name as NSString).pathExtension.lowercased() == "tsv" ? "\t" : ",")
                }
                else if markdown {
                    ScrollView {
                        MarkdownText(text: text).frame(maxWidth: Metrics.column, alignment: .leading)
                            .padding(20).frame(maxWidth: .infinity)
                    }
                } else {
                    CodeTextView(text: text, language: (name as NSString).pathExtension.lowercased())
                }
            } else if unreadable {
                PanelMessage(text: L("This file isn't readable text."), symbol: "doc.questionmark")
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            let url = url, limit = Self.limit
            let read = await Task.detached { () -> (String?, Bool) in
                guard let handle = try? FileHandle(forReadingFrom: url) else { return (nil, false) }
                defer { try? handle.close() }
                guard var data = try? handle.read(upToCount: limit + 1) else { return ("", false) }
                let cut = data.count > limit
                if cut { data = data.prefix(limit) }
                // A file of bytes, not of words.
                if data.prefix(8000).contains(0) { return (nil, false) }
                return (String(decoding: data, as: UTF8.self), cut)
            }.value
            text = read.0
            cut = read.1
            unreadable = read.0 == nil
        }
    }
}

// MARK: PDF

@MainActor @Observable
private final class PDFState: NSObject, PDFDocumentDelegate {
    @ObservationIgnored weak var view: PDFView?
    var page = 1
    var pages = 0
    var matches = 0
    var match = 0
    var searching = false
    @ObservationIgnored private var found: [PDFSelection] = []
    @ObservationIgnored private var ended: NSObjectProtocol? = nil

    /// Searches a piece at a time, so that a long document does not hold up the window.
    func find(_ words: String) {
        guard let document = view?.document else { return }
        document.cancelFindString()
        found = []
        matches = 0
        match = 0
        view?.highlightedSelections = nil
        searching = words.count >= 2
        guard searching else { return }
        if ended == nil {
            document.delegate = self
            ended = NotificationCenter.default.addObserver(forName: .PDFDocumentDidEndFind, object: document,
                                                           queue: .main) { [weak self] _ in
                self?.onMain { self?.finished() }
            }
        }
        document.beginFindString(words, withOptions: .caseInsensitive)
    }

    nonisolated func didMatchString(_ instance: PDFSelection) {
        onMain { self.add(instance) }
    }

    /// PDFKit does not say on which thread it calls.
    private nonisolated func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(work) }
        }
    }

    private func add(_ instance: PDFSelection) {
        found.append(instance)
        matches = found.count
        // The first is shown at once; the rest are highlighted when all are there.
        if found.count == 1 { step(0) }
    }

    private func finished() {
        // The end of a search that was given up for another.
        guard view?.document?.isFinding != true else { return }
        searching = false
        view?.highlightedSelections = found.isEmpty ? nil : found
    }

    func step(_ by: Int) {
        guard !found.isEmpty, let view else { return }
        match = (match + by + found.count) % found.count
        view.setCurrentSelection(found[match], animate: true)
        view.scrollSelectionToVisible(nil)
    }

    func turned() {
        guard let view, let document = view.document, let current = view.currentPage else { return }
        pages = document.pageCount
        page = document.index(for: current) + 1
    }

    func close() {
        view?.document?.cancelFindString()
        if let ended { NotificationCenter.default.removeObserver(ended) }
        ended = nil
    }
}

private struct PDFPane: View {
    let store: MacStore
    let url: URL
    @State private var state = PDFState()
    @State private var words = ""

    var body: some View {
        VStack(spacing: 0) {
            Flow(spacing: 8) {
                Text(L("Page \(state.page) of \(state.pages)")).textFont(11).foregroundStyle(Color.inkMuted)
                    .monospacedDigit().fixedSize().frame(height: 24)
                HStack(spacing: 2) {
                    IconButton(symbol: "minus.magnifyingglass", label: L("Zoom Out"), size: 12) { state.view?.zoomOut(nil) }
                    IconButton(symbol: "plus.magnifyingglass", label: L("Zoom In"), size: 12) { state.view?.zoomIn(nil) }
                    IconButton(symbol: "arrow.left.and.right.square", label: L("Fit the Width"), size: 12) {
                        state.view?.autoScales = true
                    }
                }
                HStack(spacing: 4) {
                    TextField(L("Find"), text: $words).textFieldStyle(.roundedBorder).frame(width: 130)
                        .onSubmit { state.step(1) }
                        .onChange(of: words) { _, words in state.find(words) }
                    if words.count >= 2 {
                        Text(state.matches == 0 ? (state.searching ? L("Searching…") : L("Not found"))
                             : L("\(state.match + 1) of \(state.matches)"))
                            .textFont(11).foregroundStyle(Color.inkFaint).monospacedDigit().fixedSize()
                        IconButton(symbol: "chevron.up", label: L("Previous Match"), size: 10) { state.step(-1) }
                        IconButton(symbol: "chevron.down", label: L("Next Match"), size: 10) { state.step(1) }
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            PDFHolder(url: url, state: state, open: store.actions.openLink)
        }
        .onDisappear { state.close() }
    }
}

private struct PDFHolder: NSViewRepresentable {
    let url: URL
    let state: PDFState
    let open: (URL) -> Void

    final class Holder: NSObject, PDFViewDelegate {
        var open: (URL) -> Void = { _ in }
        var observer: NSObjectProtocol?

        /// A link of a document goes nowhere but to a browser or mail app, and only after the user
        /// has seen its address.
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
            guard let address = PageLink.address(url, mail: true) else { return }
            PageLinks.ask(address, over: sender.window, open: open)
        }
    }

    func makeCoordinator() -> Holder { Holder() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        context.coordinator.open = open
        view.delegate = context.coordinator
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(url: url)
        view.autoScales = true
        state.view = view
        let state = state
        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: .PDFViewPageChanged, object: view, queue: .main) { _ in
            MainActor.assumeIsolated { state.turned() }
        }
        // Not while the view is being made.
        Task { @MainActor in state.turned() }
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {}

    static func dismantleNSView(_ view: PDFView, coordinator: Holder) {
        if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) }
    }
}

// MARK: Pictures

@MainActor
private final class PictureState {
    weak var scroll: FittingScrollView?

    func zoom(_ by: CGFloat) {
        guard let scroll else { return }
        scroll.fitted = false
        scroll.animator().magnification = min(scroll.maxMagnification, max(scroll.minMagnification, scroll.magnification * by))
    }

    func fit() {
        scroll?.fitted = true
        scroll?.fit()
    }
}

/// Shows its picture whole, also when its size changes, until the user zooms.
private final class FittingScrollView: NSScrollView {
    var fitted = true

    /// The whole picture, but not larger than it is.
    func fit() {
        guard let image = documentView, image.frame.width > 0, image.frame.height > 0,
              frame.width > 0, frame.height > 0 else { return }
        magnification = min(1, frame.width / image.frame.width, frame.height / image.frame.height)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if fitted { fit() }
    }

    override func magnify(with event: NSEvent) {
        fitted = false
        super.magnify(with: event)
    }
}

private struct PicturePane: View {
    let url: URL
    let name: String
    @State private var state = PictureState()

    var body: some View {
        if let image = NSImage(contentsOf: url), image.size.width > 0 {
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    IconButton(symbol: "minus.magnifyingglass", label: L("Zoom Out"), size: 12) { state.zoom(0.75) }
                    IconButton(symbol: "plus.magnifyingglass", label: L("Zoom In"), size: 12) { state.zoom(1.33) }
                    IconButton(symbol: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left",
                               label: L("Fit the Picture"), size: 12) { state.fit() }
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
                PictureHolder(image: image, name: name, state: state)
            }
        } else {
            PanelMessage(text: L("This picture can't be shown."), symbol: "photo")
        }
    }
}

private struct PictureHolder: NSViewRepresentable {
    let image: NSImage
    let name: String
    let state: PictureState

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = FittingScrollView()
        let view = NSImageView(image: image)
        view.frame = NSRect(origin: .zero, size: image.size)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.animates = true
        view.setAccessibilityLabel(name)
        scroll.contentView = CenteringClipView()
        scroll.documentView = view
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.05
        scroll.maxMagnification = 16
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        state.scroll = scroll
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}
}

private final class CenteringClipView: NSClipView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let view = documentView else { return rect }
        if rect.width > view.frame.width { rect.origin.x = (view.frame.width - rect.width) / 2 }
        if rect.height > view.frame.height { rect.origin.y = (view.frame.height - rect.height) / 2 }
        return rect
    }
}

// MARK: Quick Look

private struct QuickLookPane: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        guard let preview = QLPreviewView(frame: .zero, style: .normal) else { return container }
        preview.autostarts = false
        preview.previewItem = url as NSURL
        preview.frame = container.bounds
        preview.autoresizingMask = [.width, .height]
        container.addSubview(preview)
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        for case let preview as QLPreviewView in view.subviews { preview.close() }
    }
}
