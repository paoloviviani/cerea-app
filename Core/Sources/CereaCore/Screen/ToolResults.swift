import Foundation

/// A page a web search found.
public struct SearchHit: Equatable, Sendable {
    public var title: String
    public var url: URL
    public var snippet: String

    public init(title: String, url: URL, snippet: String = "") {
        self.title = title; self.url = url; self.snippet = snippet
    }
}

/// A passage a search of the knowledge found.
public struct KnowledgePassage: Equatable, Sendable {
    public var document: String
    public var base: String
    public var text: String

    public init(document: String, base: String = "", text: String) {
        self.document = document; self.base = base; self.text = text
    }
}

/// Reads the text results of Cerea's own search tools. Anything that does not have the shape gives
/// nothing, and the result is then shown as it came.
public enum ToolResults {
    public static let most = 20

    public static func webHits(_ text: String) -> [SearchHit] {
        let lines = text.components(separatedBy: "\n")
        func heading(_ i: Int) -> (String, URL)? {
            guard i + 1 < lines.count,
                  let number = lines[i].range(of: #"^\d{1,2}\. "#, options: .regularExpression),
                  lines[i + 1].hasPrefix("http"), !lines[i + 1].contains(" "),
                  let url = Citations.webURL(lines[i + 1]) else { return nil }
            return (String(lines[i][number.upperBound...]), url)
        }
        var out: [SearchHit] = []
        var i = 0
        while i < lines.count, out.count < most {
            guard let (title, url) = heading(i) else { i += 1; continue }
            var snippet: [String] = []
            var j = i + 2
            while j < lines.count, heading(j) == nil {
                let line = lines[j]
                if line == "Page text:" || line.hasPrefix("Notes: ")
                    || line.range(of: #"^\(\d+ results via "#, options: .regularExpression) != nil { break }
                if !line.isEmpty, !line.hasPrefix("Published: ") { snippet.append(line) }
                j += 1
            }
            out.append(SearchHit(title: ToolSteps.line(title, max: 200), url: url,
                                 snippet: ToolSteps.line(snippet.joined(separator: " "), max: 300)))
            i = j
        }
        return out
    }

    public static func passages(_ text: String) -> [KnowledgePassage] {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.hasPrefix("[Passages retrieved from ") == true else { return [] }
        var out: [KnowledgePassage] = []
        var body: [String] = []
        var head: (String, String)?
        func flush() {
            if let (document, base) = head, out.count < most {
                out.append(KnowledgePassage(document: document, base: base,
                                            text: body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            body = []
        }
        for line in lines.dropFirst() {
            if line.hasPrefix("[End of the retrieved passages.") { break }
            if line.hasPrefix("## "), line.hasSuffix(")"), let open = line.range(of: " (", options: .backwards) {
                flush()
                head = (ToolSteps.line(String(line[line.index(line.startIndex, offsetBy: 3)..<open.lowerBound]), max: 200),
                        ToolSteps.line(String(line[open.upperBound..<line.index(before: line.endIndex)]), max: 100))
                continue
            }
            body.append(line)
        }
        flush()
        return out
    }
}

/// Some models write citations as `【https://example.com/page】` or `【4†source】`. A marker with an
/// address becomes a link showing the site's name; one without goes, as in the web interface.
public enum Citations {
    static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host()?.isEmpty == false else { return nil }
        return url
    }

    /// `growing`: the text is still written, and a marker cut short is held back.
    public static func replaced(in text: String, growing: Bool = false) -> String {
        guard text.contains("【") else { return text }
        var out: [String] = []
        var code = false
        let lines = text.components(separatedBy: "\n")
        for (number, line) in lines.enumerated() {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { code.toggle(); out.append(line); continue }
            if code || !line.contains("【") { out.append(line); continue }
            var rest = Substring(line), made = ""
            while let open = rest.firstIndex(of: "【") {
                made += rest[..<open]
                let after = rest[rest.index(after: open)...]
                guard let close = after.firstIndex(of: "】") else {
                    if !(growing && number == lines.count - 1) { made += rest[open...] }
                    rest = ""
                    break
                }
                made += link(String(after[..<close]))
                rest = after[after.index(after: close)...]
            }
            out.append(made + rest)
        }
        return out.joined(separator: "\n")
    }

    private static func link(_ inner: String) -> String {
        guard let found = inner.range(of: #"https?://[^\s】<>]+"#, options: [.regularExpression, .caseInsensitive]),
              let url = webURL(String(inner[found])), var host = url.host() else { return "" }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        // A host that could end the link's words is not shown as one.
        guard !host.contains(where: { "[]()\\`*_".contains($0) }) else { return "" }
        return " [\(host)](<\(url.absoluteString)>)"
    }
}
