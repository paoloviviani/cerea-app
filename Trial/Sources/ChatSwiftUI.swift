import AppKit
import CereaCore
import SwiftUI

/// Renderer A: what the app does today, a `LazyVStack` of Markdown views. Copied from
/// Sources/ChatDetailView.swift and Sources/MarkdownView.swift, with AppKit colours and the block
/// parser moved to CereaCore so that both renderers share it.
final class ChatStore: ObservableObject {
    @Published var messages: [ChatContent.Message]
    @Published var streaming = false
    /// Only used when no NSScrollView is found under the SwiftUI view: the message to jump to.
    @Published var jump: Int?

    init(messages: [ChatContent.Message]) { self.messages = messages }
}

struct SwiftUIChatView: View {
    @ObservedObject var store: ChatStore

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(store.messages) { m in
                        TrialMessageRow(message: m).id(m.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: 760).frame(maxWidth: .infinity)
                .padding(.horizontal, 24).padding(.vertical, 20)
            }
            .onChange(of: store.messages.last?.text) { _, _ in if store.streaming { proxy.scrollTo("bottom") } }
            .onChange(of: store.jump) { _, id in if let id { proxy.scrollTo(id, anchor: .top) } }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct TrialMessageRow: View {
    let message: ChatContent.Message

    var body: some View {
        if message.isUser {
            HStack {
                Spacer(minLength: 72)
                Text(message.text).font(.system(size: 14)).textSelection(.enabled)
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))
            }
        } else {
            TrialMarkdownView(text: message.text).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TrialMarkdownView: View {
    let text: String

    private func inline(_ s: String) -> Text {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var a = try? AttributedString(markdown: s, options: opts) else { return Text(s) }
        var codeRanges: [Range<AttributedString.Index>] = [], linkRanges: [Range<AttributedString.Index>] = []
        for run in a.runs {
            if run.inlinePresentationIntent?.contains(.code) == true { codeRanges.append(run.range) }
            if run.link != nil { linkRanges.append(run.range) }
        }
        for r in codeRanges {
            a[r].font = .system(size: 13, design: .monospaced)
            a[r].backgroundColor = Color.primary.opacity(0.06)
        }
        for r in linkRanges {
            a[r].foregroundColor = Color.accentColor
            a[r].underlineStyle = Text.LineStyle.single
        }
        return Text(a)
    }

    var body: some View {
        let list = MarkdownBlock.parse(text)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(list.enumerated()), id: \.offset) { _, b in view(for: b) }
        }
    }

    @ViewBuilder private func view(for b: MarkdownBlock) -> some View {
        switch b {
        case .paragraph(let s):
            inline(s).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
        case .heading(let level, let s):
            inline(s).font(.system(size: level == 1 ? 21 : level == 2 ? 18 : 15, weight: .semibold)).padding(.top, 6).textSelection(.enabled)
        case .bullet(let marker, let s, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(marker).font(.system(size: 14)).foregroundStyle(.secondary).frame(minWidth: 16, alignment: .trailing)
                inline(s).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
            }.padding(.leading, CGFloat(depth) * 18 + 4)
        case .quote(let s):
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.5)).frame(width: 3)
                inline(s).font(.system(size: 14)).foregroundStyle(.secondary).lineSpacing(4).textSelection(.enabled)
            }.fixedSize(horizontal: false, vertical: true)
        case .code(let language, let code): TrialCodeBlock(language: language, code: code)
        case .math(let source): TrialCodeBlock(language: "maths (source)", code: source)
        case .table(let rows): TrialTableBlock(rows: rows, inline: inline)
        case .rule: Divider()
        }
    }
}

struct TrialCodeBlock: View {
    let language: String
    let code: String

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                } label: { Label("Copy", systemImage: "doc.on.doc").font(.system(size: 11)) }
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            Divider()
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.12), lineWidth: 1))
    }
}

struct TrialTableBlock: View {
    let rows: [[String]]
    let inline: (String) -> Text

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    GridRow {
                        ForEach(Array(r.enumerated()), id: \.offset) { _, c in
                            inline(c).font(.system(size: 13, weight: i == 0 ? .semibold : .regular))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .frame(minWidth: 80, maxWidth: 320, alignment: .leading)
                        }
                    }
                    Divider()
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }
}
