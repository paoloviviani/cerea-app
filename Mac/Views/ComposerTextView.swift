import AppKit
import SwiftUI

/// The message field: grows with its text, sends on Return, takes files and pictures.
struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var fontSize: CGFloat
    var focus: Int
    var onSend: () -> Void
    var onFiles: ([URL]) -> Void
    var onPicture: (Data, String) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let view = TextView(frame: .zero)
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textColor = Palette.ink
        view.insertionPointColor = Palette.ink
        view.setAccessibilityLabel(L("Message"))
        view.onResize = { [weak coordinator = context.coordinator] in coordinator?.measure() }
        context.coordinator.view = view
        context.coordinator.focus = focus
        scroll.documentView = view
        // A new chat is ready to type in.
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let view = coordinator.view else { return }
        view.onFiles = onFiles
        view.onPicture = onPicture
        if view.font?.pointSize != fontSize {
            view.font = .systemFont(ofSize: fontSize)
        }
        if view.string != text {
            view.string = text
            view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        if coordinator.focus != focus {
            coordinator.focus = focus
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
        DispatchQueue.main.async { coordinator.measure() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        weak var view: TextView?
        var focus = 0
        init(_ parent: ComposerTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view else { return }
            parent.text = view.string
            measure()
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // Asked here, not on the key, so an input method can finish a word with Return first.
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            if NSApp.currentEvent?.modifierFlags.intersection([.shift, .option]).isEmpty == false {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                parent.onSend()
            }
            return true
        }

        func measure() {
            guard let view, let manager = view.layoutManager, let container = view.textContainer else { return }
            manager.ensureLayout(for: container)
            let used = ceil(manager.usedRect(for: container).height)
            if abs(used - parent.height) > 0.5 { parent.height = used }
        }
    }

    final class TextView: NSTextView {
        var onFiles: ([URL]) -> Void = { _ in }
        var onPicture: (Data, String) -> Void = { _, _ in }
        var onResize: () -> Void = {}

        override func setFrameSize(_ newSize: NSSize) {
            let width = frame.width
            super.setFrameSize(newSize)
            if width != newSize.width { DispatchQueue.main.async { [weak self] in self?.onResize() } }
        }

        override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
            super.readablePasteboardTypes + [.fileURL, .png, .tiff]
        }

        private func files(_ board: NSPasteboard) -> [URL] {
            board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }

        override func paste(_ sender: Any?) {
            if !take(NSPasteboard.general) { super.paste(sender) }
        }

        private func take(_ board: NSPasteboard) -> Bool {
            let found = files(board)
            if !found.isEmpty { onFiles(found); return true }
            guard board.string(forType: .string) == nil else { return false }
            if let png = board.data(forType: .png) ?? board.data(forType: .tiff)
                .flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
                onPicture(png, L("Pasted picture.png"))
                return true
            }
            return false
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let found = files(sender.draggingPasteboard)
            if !found.isEmpty { onFiles(found); return true }
            return super.performDragOperation(sender)
        }
    }
}
