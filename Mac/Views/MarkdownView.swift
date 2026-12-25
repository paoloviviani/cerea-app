import CereaCore
import SwiftUI

struct MarkdownText: View {
    let text: String
    var size: CGFloat = 14
    var color: Color = .ink
    /// Still being written.
    var streaming = false
    @Environment(\.textScale) private var scale

    var body: some View {
        let groups = MarkdownCache.groups(text, growing: streaming)
        // A code block is coloured when it closes.
        let open = streaming && MarkdownBlock.endsInCode(text)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                view(for: group, at: index, open: open && index == groups.count - 1)
            }
        }
        .foregroundStyle(color)
    }

    private func inline(_ s: String) -> AttributedString {
        InlineMarkdown.attributed(s, codeSize: ((size - 1) * scale).rounded())
    }

    /// A list item's words, and the box of a task in place of its marker.
    static func listText(_ item: MarkdownGroup.Item) -> (text: String, box: String?) {
        var text = item.text
        guard item.marker == "•" else { return (text, nil) }
        if text.hasPrefix("[ ] ") { text.removeFirst(4); return (text, "square") }
        if text.lowercased().hasPrefix("[x] ") { text.removeFirst(4); return (text, "checkmark.square") }
        return (text, nil)
    }

    private func paragraph(_ s: String, at place: String) -> some View {
        let text = inline(s)
        return FindableText(text: text, place: place).textFont(size).lineSpacing(4)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .linkHelp(text)
    }

    @ViewBuilder private func view(for group: MarkdownGroup, at index: Int, open: Bool) -> some View {
        switch group {
        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in row(item, at: "\(index)/\(i)") }
            }
        case .quote(let s):
            paragraph(s, at: "\(index)")
                .foregroundStyle(Color.inkMuted)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(Color.lineStrong).frame(width: 3) }
                .directed(by: s)
        case .block(let block):
            switch block {
            case .paragraph(let s):
                paragraph(s, at: "\(index)").directed(by: s)
            case .heading(let level, let s):
                FindableText(text: inline(s), place: "\(index)")
                    .textFont(level == 1 ? 20 : level == 2 ? 17 : 15, .semibold)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, index == 0 ? 0 : 8)
                    .accessibilityAddTraits(.isHeader)
                    .directed(by: s)
            case .code(let language, let code): CodeBlockView(language: language, code: code, plain: open).findPlace("\(index)")
            case .math(let source): MathBlockView(source: source, size: size)
            case .table(let rows): TableView(rows: rows, size: size).findPlace("\(index)")
            case .rule: Divider().padding(.vertical, 4)
            case .bullet, .quote: EmptyView()   // grouped above
            }
        }
    }

    private func row(_ item: MarkdownGroup.Item, at place: String) -> some View {
        let (text, box) = Self.listText(item)
        var marker = item.marker
        if marker == "•" { marker = ["•", "◦", "▪"][min(item.depth, 2)] }
        return HStack(alignment: .firstTextBaseline, spacing: 7) {
            Group {
                if let box {
                    Image(systemName: box).textFont(12)
                        .accessibilityLabel(box == "square" ? L("Not done") : L("Done"))
                } else {
                    Text(verbatim: marker).textFont(size).monospacedDigit()
                }
            }
            .foregroundStyle(Color.inkFaint)
            .frame(minWidth: 16 * scale, alignment: .trailing)
            paragraph(text, at: place)
        }
        .padding(.leading, CGFloat(item.depth) * 22)
        .directed(by: item.text)
    }
}

extension View {
    /// Lays a block out from the right when its text reads that way.
    func directed(by text: String) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, TextDirection.isRightToLeft(text) ? .rightToLeft : .leftToRight)
    }
}

/// Parsed once: finished text is not read again when the reply below it grows.
@MainActor
enum MarkdownCache {
    private final class Box<T>: NSObject { let value: T; init(_ value: T) { self.value = value } }
    private static let blocks = NSCache<NSString, Box<[MarkdownGroup]>>()

    static func groups(_ text: String, growing: Bool) -> [MarkdownGroup] {
        if let found = blocks.object(forKey: text as NSString) { return found.value }
        let parsed = MarkdownGroup.group(MarkdownBlock.parse(text))
        // Each step of a growing text is not worth keeping.
        if !growing {
            blocks.countLimit = 500
            blocks.setObject(Box(parsed), forKey: text as NSString)
        }
        return parsed
    }
}

extension View {
    /// The addresses behind a paragraph's links, on hover.
    @ViewBuilder func linkHelp(_ text: AttributedString) -> some View {
        let links = text.runs.compactMap { $0.link?.absoluteString }
        if links.isEmpty { self }
        else { help(links.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: "\n")) }
    }
}

enum InlineMarkdown {
    @MainActor private static var made: [String: AttributedString] = [:]

    @MainActor static func attributed(_ s: String, codeSize: CGFloat) -> AttributedString {
        let key = "\(codeSize) " + s
        if let found = made[key] { return found }
        let out = parse(s, codeSize: codeSize)
        if made.count > 600 { made = [:] }
        made[key] = out
        return out
    }

    /// The words as shown, without keeping them: a search over a long chat would push out what
    /// the screen needs.
    @MainActor static func characters(_ s: String) -> String { String(parse(s, codeSize: 13).characters) }

    private static func parse(_ s: String, codeSize: CGFloat) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        // Formulas are kept from the Markdown reader, which would take their marks for its own.
        let math = MathSpans.extract(s)
        guard var out = try? AttributedString(markdown: math.text, options: options) else { return AttributedString(s) }
        var code: [Range<AttributedString.Index>] = [], links: [Range<AttributedString.Index>] = []
        for run in out.runs {
            if run.inlinePresentationIntent?.contains(.code) == true { code.append(run.range) }
            if run.link != nil { links.append(run.range) }
        }
        for range in code {
            out[range].font = .system(size: codeSize, design: .monospaced)
            out[range].backgroundColor = Color.selectedFill
        }
        for range in links {
            out[range].foregroundColor = Color.brand
            out[range].underlineStyle = Text.LineStyle.single
        }
        for (number, formula) in math.found.enumerated() {
            guard let range = out.range(of: MathSpans.mark(number)) else { continue }
            out.replaceSubrange(range, with: MathInline.attributed(formula, size: codeSize + 1))
        }
        return out
    }
}
