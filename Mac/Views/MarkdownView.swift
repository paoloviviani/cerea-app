import CereaCore
import SwiftUI

struct MarkdownText: View {
    let text: String
    var size: CGFloat = 14
    var color: Color = .ink
    @Environment(\.textScale) private var scale

    var body: some View {
        let groups = MarkdownGroup.group(MarkdownBlock.parse(text))
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                view(for: group, first: index == 0)
            }
        }
        .foregroundStyle(color)
    }

    private func inline(_ s: String) -> AttributedString {
        InlineMarkdown.attributed(s, codeSize: ((size - 1) * scale).rounded())
    }

    private func paragraph(_ s: String) -> some View {
        Text(inline(s)).textFont(size).lineSpacing(4)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func view(for group: MarkdownGroup, first: Bool) -> some View {
        switch group {
        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in row(item) }
            }
        case .quote(let s):
            paragraph(s)
                .foregroundStyle(Color.inkMuted)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Capsule().fill(Color.lineStrong).frame(width: 3) }
                .directed(by: s)
        case .block(let block):
            switch block {
            case .paragraph(let s):
                paragraph(s).directed(by: s)
            case .heading(let level, let s):
                Text(inline(s))
                    .textFont(level == 1 ? 20 : level == 2 ? 17 : 15, .semibold)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, first ? 0 : 8)
                    .accessibilityAddTraits(.isHeader)
                    .directed(by: s)
            case .code(let language, let code): CodeBlockView(language: language, code: code)
            case .math(let source): CodeBlockView(language: "", title: L("Maths (source)"), code: source)
            case .table(let rows): TableView(rows: rows, size: size)
            case .rule: Divider().padding(.vertical, 4)
            case .bullet, .quote: EmptyView()   // grouped above
            }
        }
    }

    private func row(_ item: MarkdownGroup.Item) -> some View {
        var text = item.text
        var marker = item.marker
        var box: String? = nil
        if marker == "•" {
            if text.hasPrefix("[ ] ") { box = "square"; text.removeFirst(4) }
            else if text.lowercased().hasPrefix("[x] ") { box = "checkmark.square"; text.removeFirst(4) }
            else { marker = ["•", "◦", "▪"][min(item.depth, 2)] }
        }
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
            paragraph(text)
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

enum InlineMarkdown {
    static func attributed(_ s: String, codeSize: CGFloat) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard var out = try? AttributedString(markdown: s, options: options) else { return AttributedString(s) }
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
        return out
    }
}
