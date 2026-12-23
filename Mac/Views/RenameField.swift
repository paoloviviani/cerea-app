import AppKit
import SwiftUI

/// A title edited in its row. It takes the keyboard itself, also in a sidebar that is still sliding
/// in; Return or leaving keeps the text, Escape drops it.
struct RenameField: NSViewRepresentable {
    let title: String
    let label: String
    let size: CGFloat
    /// The new text, or nil for Escape.
    let done: (String?) -> Void

    func makeNSView(context: Context) -> Field {
        let field = Field(string: title)
        field.bezelStyle = .roundedBezel
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.font = .systemFont(ofSize: size)
        field.delegate = context.coordinator
        field.setAccessibilityLabel(label)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.done = done
        field.font = .systemFont(ofSize: size)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Field, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: nsView.intrinsicContentSize.height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Field: NSTextField {
        private var asked = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !asked else { return }
            asked = true
            DispatchQueue.main.async { [weak self] in self?.take(tries: 20) }
        }

        /// A sidebar that was hidden can refuse for a while.
        private func take(tries: Int) {
            guard tries > 0, let window, currentEditor() == nil else { return }
            window.makeFirstResponder(self)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.take(tries: tries - 1) }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var done: (String?) -> Void
        private var finished = false
        init(done: @escaping (String?) -> Void) { self.done = done }

        private func finish(_ text: String?) {
            guard !finished else { return }
            finished = true
            done(text)
        }

        func controlTextDidEndEditing(_ note: Notification) {
            finish((note.object as? NSTextField)?.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) { finish(nil) }
            else if selector == #selector(NSResponder.insertNewline(_:)) { finish(control.stringValue) }
            else { return false }
            return true
        }
    }
}
