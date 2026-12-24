import AppKit
import CereaCore
import SwiftUI

/// The message field: grows with its text, sends on Return, takes files and pictures.
struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var fontSize: CGFloat
    /// Whose text this is: one chat's edits are never undone into another's.
    var chat: String
    /// A new request to take the keyboard, when it is larger than the last one answered.
    var focus: Int
    var served: Int
    var store: MacStore
    /// Takes the keyboard by itself when it appears. Only the window's main field does: a second
    /// one, beside a chat or in a sheet, waits to be asked.
    var claims = true
    var onFocus: (Int) -> Void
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
        view.store = store
        view.claims = claims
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
        // What is typed is what is sent.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.onResize = { [weak coordinator = context.coordinator] in coordinator?.measure() }
        context.coordinator.view = view
        context.coordinator.chat = chat
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let view = coordinator.view else { return }
        view.onFiles = onFiles
        view.onPicture = onPicture
        // Disabled where a panel covers it: a request for the keyboard then waits until it is seen again.
        let enabled = context.environment.isEnabled
        let uncovered = enabled && !view.isEditable
        if view.isEditable != enabled {
            view.isEditable = enabled
            view.isSelectable = enabled
        }
        if !enabled, let window = view.window, window.firstResponder === view {
            coordinator.gaveUp = true
            DispatchQueue.main.async {
                if !view.isEditable, window.firstResponder === view { window.makeFirstResponder(nil) }
            }
        }
        if view.font?.pointSize != fontSize {
            view.font = .systemFont(ofSize: fontSize)
        }
        let other = coordinator.chat != chat
        coordinator.chat = chat
        if view.string != text {
            view.string = text
            view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            coordinator.undo.removeAllActions()
        } else if other {
            coordinator.undo.removeAllActions()
        }
        if uncovered, view.window?.firstResponder is TextView {
            // The user writes elsewhere by now: neither what was asked for meanwhile nor what it had.
            coordinator.gaveUp = false
            if focus > served { DispatchQueue.main.async { onFocus(focus) } }
        } else if uncovered, coordinator.gaveUp, focus <= served {
            coordinator.gaveUp = false
            DispatchQueue.main.async {
                // Only what nobody else has taken.
                if view.isEditable, let window = view.window, window.firstResponder === window { view.takeKeyboard() }
            }
        } else if enabled, focus > served {
            coordinator.gaveUp = false
            DispatchQueue.main.async {
                // A field on its way out leaves the request to the next one.
                guard view.window != nil, view.isEditable else { return }
                view.takeKeyboard()
                onFocus(focus)
            }
        }
        DispatchQueue.main.async { coordinator.measure() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        weak var view: TextView?
        var chat = ""
        /// It had the keyboard when a panel covered it.
        var gaveUp = false
        /// The field's own, emptied whenever its text is replaced.
        let undo = UndoManager()
        init(_ parent: ComposerTextView) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view, parent.claims else { return }
            parent.store.composerCaret = view.selectedRange().location
        }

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
        weak var store: MacStore?
        var claims = true
        private var moves: NSKeyValueObservation?

        func takeKeyboard() {
            if window?.makeFirstResponder(self) == true { store?.keyboard.taken() }
        }

        /// Ready to type in when the store's `ComposerKeyboard` says so: asked when the field comes
        /// into the window, and when the keyboard moves (the window picks a button at times).
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard claims else { return }
            moves = window?.observe(\.firstResponder) { [weak self] _, _ in
                DispatchQueue.main.async { self?.claim(appearing: false) }
            }
            DispatchQueue.main.async { [weak self] in self?.claim(appearing: true) }
        }

        private func claim(appearing: Bool) {
            guard isEditable, let store, let window, window.firstResponder !== self else { return }
            // After a move: never from another message field (the two would take turns), and not
            // while VoiceOver is on, which moves the keyboard without a key or click.
            if !appearing && (window.firstResponder is TextView || NSWorkspace.shared.isVoiceOverEnabled) { return }
            let free = window.firstResponder == nil || window.firstResponder === window
            if appearing ? store.keyboard.takesOnAppearing(free: free) : store.keyboard.takesAfterMove { takeKeyboard() }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if claims, newWindow == nil, let window { store?.keyboard.fieldLeft(focused: window.firstResponder === self) }
            super.viewWillMove(toWindow: newWindow)
        }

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
            if let text = board.string(forType: .string) {
                // A long paste becomes a file, as in the web interface.
                guard LongPaste.asFile, text.utf16.count >= DictationText.longPaste else { return false }
                onPicture(Data(text.utf8), DictationText.pastedName(text))
                return true
            }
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
