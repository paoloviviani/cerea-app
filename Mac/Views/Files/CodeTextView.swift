import AppKit
import CereaCore
import SwiftUI

/// Source with line numbers and the Mac's find bar (⌘F). A text view of its own, so that long
/// files scroll without delay.
struct CodeTextView: NSViewRepresentable {
    let text: String
    var language = ""
    var wrap = false
    @Environment(\.textScale) private var scale

    final class Holder {
        var shown: String? = nil
        var language = ""
        var scale: CGFloat = 0
        var wrap: Bool? = nil
    }

    func makeCoordinator() -> Holder { Holder() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        // The older text layout: the line numbers ask it where each line is.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = true
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        let view = FindTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isRichText = false
        view.drawsBackground = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.textContainerInset = NSSize(width: 6, height: 8)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.setAccessibilityLabel(L("Source"))
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        scroll.verticalRulerView = LineNumbers(view)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, let container = view.textContainer else { return }
        let holder = context.coordinator
        if holder.wrap != wrap {
            holder.wrap = wrap
            scroll.hasHorizontalScroller = !wrap
            view.isHorizontallyResizable = !wrap
            container.widthTracksTextView = wrap
            let width = wrap ? scroll.contentSize.width : CGFloat.greatestFiniteMagnitude
            container.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            if wrap { view.setFrameSize(NSSize(width: scroll.contentSize.width, height: view.frame.height)) }
        }
        guard holder.shown != text || holder.language != language || holder.scale != scale else { return }
        let grew = holder.shown.map { !$0.isEmpty && text.hasPrefix($0) } ?? false
        holder.shown = text
        holder.language = language
        holder.scale = scale
        let size = (12 * scale).rounded()
        let styled = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular),
            .foregroundColor: Palette.ink,
        ])
        for span in SyntaxColors.spans(text, language: language) where span.start + span.length <= styled.length {
            let color: NSColor = switch span.kind {
            case .comment: Palette.codeComment
            case .string: Palette.codeString
            case .number: Palette.codeNumber
            case .keyword: Palette.codeKeyword
            case .name: Palette.codeName
            }
            styled.addAttribute(.foregroundColor, value: color, range: NSRange(location: span.start, length: span.length))
        }
        view.textStorage?.setAttributedString(styled)
        if let ruler = scroll.verticalRulerView as? LineNumbers { ruler.reset(size: size) }
        // While it is written, the end stays in view.
        if grew { view.scrollToEndOfDocument(nil) }
    }
}

/// ⌘F and ⌘G find in the text that has the keyboard, without a menu of the app's for it.
private final class FindTextView: NSTextView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard window?.firstResponder === self, flags.contains(.command), !flags.contains(.option),
              let key = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        let action: NSTextFinder.Action
        switch key {
        case "f": action = .showFindInterface
        case "g": action = flags.contains(.shift) ? .previousMatch : .nextMatch
        default: return super.performKeyEquivalent(with: event)
        }
        let item = NSMenuItem()
        item.tag = action.rawValue
        performTextFinderAction(item)
        return true
    }
}

private final class LineNumbers: NSRulerView {
    private weak var text: NSTextView?
    /// UTF-16 offsets where lines start.
    private var starts: [Int] = [0]
    private var size: CGFloat = 11

    init(_ view: NSTextView) {
        text = view
        super.init(scrollView: view.enclosingScrollView, orientation: .verticalRuler)
        clientView = view
        ruleThickness = 34
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: view)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func moved() { needsDisplay = true }

    func reset(size: CGFloat) {
        self.size = max(9, size - 1)
        starts = [0]
        var at = 0
        for unit in (text?.string ?? "").utf16 {
            at += 1
            if unit == 10 { starts.append(at) }
        }
        ruleThickness = max(30, CGFloat(String(starts.count).count) * self.size * 0.65 + 14)
        needsDisplay = true
    }

    /// The line that holds this offset, from 0.
    private func line(at offset: Int) -> Int {
        var low = 0, high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= offset { low = middle } else { high = middle - 1 }
        }
        return low
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let text, let layout = text.layoutManager, let container = text.textContainer else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular),
            .foregroundColor: Palette.inkFaint,
        ]
        let visible = text.visibleRect
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let length = text.string.utf16.count
        var index = line(at: characters.location)
        while index < starts.count, starts[index] <= NSMaxRange(characters) {
            let start = starts[index]
            let fragment: NSRect
            if start < length {
                fragment = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: start), effectiveRange: nil)
            } else {
                fragment = layout.extraLineFragmentRect
            }
            let y = convert(NSPoint(x: 0, y: fragment.minY + text.textContainerOrigin.y), from: text).y
            let number = String(index + 1) as NSString
            let width = number.size(withAttributes: attributes).width
            number.draw(at: NSPoint(x: ruleThickness - width - 6, y: y + 1), withAttributes: attributes)
            index += 1
        }
    }
}
