import AppKit
import CereaCore

/// Renderer B: one NSTextView for the whole transcript, on TextKit 1.
///
/// One view rather than one per message, because:
/// - a selection can run across blocks and messages, and Copy works as in any document;
/// - there are no row heights to compute and cache, and no views to recycle;
/// - a streaming reply only replaces the tail of one text storage.
/// TextKit 1 rather than TextKit 2, because tables (`NSTextTable`) and boxed code (`NSTextBlock`)
/// need it; non-contiguous layout keeps it from laying out the whole transcript on open.
@MainActor
final class TextKitTranscript {
    let scrollView = NSScrollView()
    let textView: NSTextView
    private let storage = NSTextStorage()
    private var replyStart = 0

    init() {
        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = true
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 900, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), textContainer: container)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 24, height: 20)
        textView.backgroundColor = .textBackgroundColor
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
    }

    func load(_ messages: [ChatContent.Message]) {
        let all = NSMutableAttributedString()
        for m in messages { all.append(Self.render(m.text, isUser: m.isUser)) }
        storage.setAttributedString(all)
        replyStart = storage.length
    }

    func beginReply() { replyStart = storage.length }

    func updateReply(_ text: String) {
        let range = NSRange(location: replyStart, length: storage.length - replyStart)
        storage.replaceCharacters(in: range, with: Self.render(text, isUser: false))
    }

    func scrollToBottom() { textView.scrollToEndOfDocument(nil) }

    // MARK: Markdown to attributed text

    private static let body = NSFont.systemFont(ofSize: 14)
    private static let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    private static func paragraphStyle(before: CGFloat = 0, after: CGFloat = 10) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacingBefore = before
        style.paragraphSpacing = after
        return style
    }

    private static func inline(_ s: String, font: NSFont, color: NSColor, style: NSParagraphStyle) -> NSMutableAttributedString {
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: s, options: opts) else {
            return NSMutableAttributedString(string: s, attributes: base)
        }
        let out = NSMutableAttributedString()
        for run in parsed.runs {
            var attributes = base
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                attributes[.font] = mono
                attributes[.backgroundColor] = NSColor.quaternaryLabelColor
            } else if intent.contains(.stronglyEmphasized) {
                attributes[.font] = NSFont.systemFont(ofSize: font.pointSize, weight: .bold)
            } else if intent.contains(.emphasized) {
                attributes[.font] = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            if run.link != nil {
                attributes[.foregroundColor] = NSColor.linkColor
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            out.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
        }
        return out
    }

    private static func box() -> NSTextBlock {
        let block = NSTextBlock()
        block.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.08)
        block.setWidth(10, type: .absoluteValueType, for: .padding)
        block.setContentWidth(100, type: .percentageValueType)
        return block
    }

    static func render(_ text: String, isUser: Bool) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func line(_ s: NSMutableAttributedString, _ style: NSParagraphStyle) {
            s.append(NSAttributedString(string: "\n", attributes: [.font: body, .paragraphStyle: style]))
            out.append(s)
        }
        if isUser {
            let style = paragraphStyle(before: 16, after: 16)
            style.alignment = .right
            style.headIndent = 120
            style.firstLineHeadIndent = 120
            line(inline(text, font: body, color: .labelColor, style: style), style)
            return out
        }
        for block in MarkdownBlock.parse(text) {
            switch block {
            case .paragraph(let s):
                let style = paragraphStyle()
                // Line breaks inside a paragraph stay in it.
                line(inline(s.replacingOccurrences(of: "\n", with: "\u{2028}"), font: body, color: .labelColor, style: style), style)
            case .heading(let level, let s):
                let style = paragraphStyle(before: 8)
                let font = NSFont.systemFont(ofSize: level == 1 ? 21 : level == 2 ? 18 : 15, weight: .semibold)
                line(inline(s, font: font, color: .labelColor, style: style), style)
            case .bullet(let marker, let s, let depth):
                let style = paragraphStyle(after: 4)
                let indent = CGFloat(depth) * 18 + 4
                style.firstLineHeadIndent = indent
                style.headIndent = indent + 20
                style.tabStops = [NSTextTab(textAlignment: .left, location: indent + 20)]
                let item = NSMutableAttributedString(string: marker + "\t",
                                                     attributes: [.font: body, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style])
                item.append(inline(s, font: body, color: .labelColor, style: style))
                line(item, style)
            case .quote(let s):
                let style = paragraphStyle()
                style.firstLineHeadIndent = 16
                style.headIndent = 16
                line(inline(s, font: body, color: .secondaryLabelColor, style: style), style)
            case .code(_, let code), .math(let code):
                let style = paragraphStyle(after: 0)
                style.lineSpacing = 2
                style.textBlocks = [box()]
                out.append(NSAttributedString(string: code + "\n",
                                              attributes: [.font: mono, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]))
                line(NSMutableAttributedString(), paragraphStyle(after: 4))
            case .table(let rows):
                let columns = rows.map(\.count).max() ?? 0
                if columns == 0 { continue }
                let table = NSTextTable()
                table.numberOfColumns = columns
                for (r, row) in rows.enumerated() {
                    for c in 0..<columns {
                        let cell = NSTextTableBlock(table: table, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1)
                        cell.setBorderColor(.separatorColor)
                        cell.setWidth(1, type: .absoluteValueType, for: .border)
                        cell.setWidth(6, type: .absoluteValueType, for: .padding)
                        let style = paragraphStyle(after: 0)
                        style.textBlocks = [cell]
                        let font = NSFont.systemFont(ofSize: 13, weight: r == 0 ? .semibold : .regular)
                        line(inline(c < row.count ? row[c] : "", font: font, color: .labelColor, style: style), style)
                    }
                }
                line(NSMutableAttributedString(), paragraphStyle(after: 4))
            case .rule:
                let style = paragraphStyle()
                line(NSMutableAttributedString(string: "―――――――――",
                                               attributes: [.font: body, .foregroundColor: NSColor.separatorColor, .paragraphStyle: style]), style)
            }
        }
        return out
    }
}
