import Foundation

/// The blocks of a chat answer. Inline styling is left in the text for the view.
public enum MarkdownBlock: Equatable, Sendable {
    case paragraph(String)
    case heading(Int, String)
    case bullet(marker: String, text: String, depth: Int)
    case quote(String)
    case code(language: String, text: String)
    case table([[String]])
    case rule

    public static func parse(_ text: String) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = []
        var para: [String] = []
        var code: [String]? = nil
        var lang = ""
        var table: [String] = []
        func flush() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] } }
        func flushTable() {
            guard !table.isEmpty else { return }
            let rows = table.filter { $0.range(of: #"^\|?[\s:|-]+\|?$"#, options: .regularExpression) == nil }
                .map { r -> [String] in
                    var cells = r.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                    if cells.first == "" { cells.removeFirst() }
                    if cells.last == "" { cells.removeLast() }
                    return cells
                }
            out.append(.table(rows)); table = []
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let c = code { out.append(.code(language: lang, text: c.joined(separator: "\n"))); code = nil }
                else { flush(); flushTable(); code = []; lang = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
                continue
            }
            if code != nil { code!.append(raw); continue }
            if line.hasPrefix("|") && line.dropFirst().contains("|") { flush(); table.append(line); continue }
            flushTable()
            if line.isEmpty { flush(); continue }
            if let m = line.range(of: #"^#{1,6} "#, options: .regularExpression) {
                flush(); out.append(.heading(line[m].count - 1, String(line[m.upperBound...]))); continue
            }
            if line.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil { flush(); out.append(.rule); continue }
            if let m = raw.range(of: #"^\s*([-*•]|\d+[.)]) "#, options: .regularExpression) {
                flush()
                let lead = raw[m]
                let depth = lead.prefix { $0 == " " || $0 == "\t" }.count / 2
                let marker = lead.trimmingCharacters(in: .whitespaces)
                out.append(.bullet(marker: marker.first!.isNumber ? marker : "•", text: String(raw[m.upperBound...]), depth: depth)); continue
            }
            if line.hasPrefix(">") { flush(); out.append(.quote(String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces))); continue }
            para.append(raw)
        }
        if let c = code { out.append(.code(language: lang, text: c.joined(separator: "\n"))) }   // an unfinished block while streaming
        flushTable(); flush()
        return out
    }
}
