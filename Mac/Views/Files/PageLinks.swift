import AppKit
import CereaCore

/// The question before a link in a page or a document opens: the whole address, and nothing opens on
/// its own. Return does not answer it, so that a question that comes up while the user types is safe.
@MainActor
enum PageLinks {
    private static var asking = false

    static func ask(_ url: URL, over window: NSWindow?, open: @escaping (URL) -> Void) {
        // One question at a time, however often a page is clicked.
        guard !asking else { return }
        asking = true
        let mail = url.scheme?.lowercased() == "mailto"
        let alert = NSAlert()
        alert.messageText = L("Open external link?")
        alert.informativeText = mail ? L("This link starts an email in your mail app. Only continue if you trust it.")
            : L("This link goes to another website and opens in your browser. Only continue if you trust it.")
        alert.accessoryView = field(url)
        let go = alert.addButton(withTitle: L("Open Link"))
        go.keyEquivalent = ""
        alert.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        let answer: (NSApplication.ModalResponse) -> Void = { response in
            asking = false
            if response == .alertFirstButtonReturn { open(url) }
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
    }

    /// The address, selectable and scrolled when it is very long, with the host set off.
    private static func field(_ url: URL) -> NSView {
        let shown = PageLink.shown(url)
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let text = NSMutableAttributedString(string: shown.text,
                                             attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
        if let host = shown.host {
            text.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold),
                                .foregroundColor: NSColor.labelColor], range: NSRange(host, in: shown.text))
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        let width: CGFloat = 320
        let needed = text.boundingRect(with: NSSize(width: width - 16, height: 10_000),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading]).height
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: width, height: min(120, ceil(needed) + 14))
        scroll.borderType = .bezelBorder
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.textContainerInset = NSSize(width: 4, height: 6)
            view.textStorage?.setAttributedString(text)
            view.setAccessibilityLabel(L("Address"))
        }
        return scroll
    }
}
