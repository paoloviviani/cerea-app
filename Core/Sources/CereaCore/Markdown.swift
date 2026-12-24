import Foundation

/// The blocks of a chat answer: `$$` and `\[` maths on lines of their own are blocks. Inline styling
/// and maths are left in the text for the view.
public enum MarkdownBlock: Equatable, Sendable {
    case paragraph(String)
    case heading(Int, String)
    case bullet(marker: String, text: String, depth: Int)
    case quote(String)
    case code(language: String, text: String)
    case math(String)
    case table([[String]])
    case rule

    /// Whether the text ends inside a code block that is not closed yet.
    public static func endsInCode(_ text: String) -> Bool {
        var open = false
        var math: String?
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let close = math { if line.hasSuffix(close) { math = nil }; continue }
            if line.hasPrefix("```") { open.toggle() } else if !open, let opened = mathOpens(line), opened.whole == nil {
                math = opened.close
            }
        }
        return open
    }

    /// A line that starts a formula of its own: the whole of it when it closes there, else what
    /// comes after the opening mark and what closes it.
    private static func mathOpens(_ line: String) -> (first: String, close: String, whole: String?)? {
        for (open, close) in [("$$", "$$"), ("\\[", "\\]")] where line.hasPrefix(open) {
            let rest = String(line.dropFirst(2))
            guard let found = rest.range(of: close) else { return (rest, close, nil) }
            // Words after it: the line is text with a formula in it.
            guard found.upperBound == rest.endIndex else { return nil }
            return (rest, close, String(rest[..<found.lowerBound]))
        }
        return nil
    }

    public static func parse(_ text: String) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = []
        var para: [String] = []
        var code: [String]? = nil
        var math: [String]? = nil
        var close = "$$"
        var lang = ""
        var table: [String] = []
        func flush() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] } }
        func flushTable() {
            guard !table.isEmpty else { return }
            let rows = table.filter { $0.range(of: #"^\|?[\s:|-]+\|?$"#, options: .regularExpression) == nil }
                .map { r -> [String] in
                    // A bar inside a formula does not end a cell.
                    let spans = MathSpans.extract(r)
                    var cells = spans.text.split(separator: "|", omittingEmptySubsequences: false).map { part in
                        var cell = part.trimmingCharacters(in: .whitespaces)
                        for (n, formula) in spans.found.enumerated() {
                            cell = cell.replacingOccurrences(of: MathSpans.mark(n), with: formula.raw)
                        }
                        return cell
                    }
                    if cells.first == "" { cells.removeFirst() }
                    if cells.last == "" { cells.removeLast() }
                    return cells
                }
            out.append(.table(rows)); table = []
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if math != nil {
                if line.hasSuffix(close) {
                    let last = String(line.dropLast(close.count))
                    if !last.isEmpty { math!.append(last) }
                    out.append(.math(math!.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))); math = nil
                } else { math!.append(raw) }
                continue
            }
            if line.hasPrefix("```") {
                if let c = code { out.append(.code(language: lang, text: c.joined(separator: "\n"))); code = nil }
                else { flush(); flushTable(); code = []; lang = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
                continue
            }
            if code != nil { code!.append(raw); continue }
            if let opened = mathOpens(line) {
                flush(); flushTable()
                if let whole = opened.whole { out.append(.math(whole.trimmingCharacters(in: .whitespaces))) }
                else { math = opened.first.isEmpty ? [] : [opened.first]; close = opened.close }
                continue
            }
            if line.hasPrefix("|") && line.dropFirst().contains("|") { flush(); table.append(line); continue }
            flushTable()
            if line.isEmpty { flush(); continue }
            if let m = line.range(of: #"^#{1,6} "#, options: .regularExpression) {
                flush()
                out.append(.heading(line[m].count - 1, String(line[m.upperBound...])))
                continue
            }
            if line.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil { flush(); out.append(.rule); continue }
            if let m = raw.range(of: #"^\s*([-*•]|\d+[.)]) "#, options: .regularExpression) {
                flush()
                let lead = raw[m]
                let depth = lead.prefix { $0 == " " || $0 == "\t" }.count / 2
                let marker = lead.trimmingCharacters(in: .whitespaces)
                out.append(.bullet(marker: marker.first!.isNumber ? marker : "•", text: String(raw[m.upperBound...]), depth: depth))
                continue
            }
            if line.hasPrefix(">") { flush(); out.append(.quote(String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces))); continue }
            para.append(raw)
        }
        // Unfinished blocks while streaming.
        if let c = code { out.append(.code(language: lang, text: c.joined(separator: "\n"))) }
        if let m = math { out.append(.math(m.joined(separator: "\n"))) }
        flushTable(); flush()
        return out
    }
}
