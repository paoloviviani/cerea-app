/// A formula that stands among words, as runs of styled text.
public struct MathRun: Equatable, Sendable {
    public var text: String
    public var italic: Bool
    public var bold: Bool
    /// 0 on the line, 1 raised, -1 lowered.
    public var level: Int
}

public enum MathText {
    /// Nil when it cannot stand on a line of text, as a matrix cannot.
    public static func runs(_ node: MathNode) -> [MathRun]? {
        var out: [MathRun] = []
        return add(node, 0, &out) ? out : nil
    }

    private static func put(_ text: String, _ level: Int, _ out: inout [MathRun], italic: Bool = false, bold: Bool = false) {
        guard !text.isEmpty else { return }
        if var last = out.last, last.level == level, last.italic == italic, last.bold == bold {
            last.text += text
            out[out.count - 1] = last
        } else {
            out.append(MathRun(text: text, italic: italic, bold: bold, level: level))
        }
    }

    /// Whether it needs parentheses next to a slash or under a root.
    private static func compound(_ node: MathNode) -> Bool {
        switch node {
        case .row(let items): items.count > 1
        case .fraction: true
        default: false
        }
    }

    private static func wrapped(_ node: MathNode, _ level: Int, _ out: inout [MathRun]) -> Bool {
        guard compound(node) else { return add(node, level, &out) }
        put("(", level, &out)
        guard add(node, level, &out) else { return false }
        put(")", level, &out)
        return true
    }

    private static func add(_ node: MathNode, _ level: Int, _ out: inout [MathRun]) -> Bool {
        switch node {
        case .atom(let text, let style):
            switch style {
            case .variable: put(text, level, &out, italic: true)
            case .bold: put(text, level, &out, bold: true)
            case .spaced: put(level == 0 ? "\u{2009}" + text + "\u{2009}" : text, level, &out)
            default: put(text, level, &out)
            }
        case .row(let items):
            for (index, item) in items.enumerated() {
                // A function's name keeps off its argument.
                if index > 0, isName(items[index - 1]), isWord(item) { put("\u{2009}", level, &out) }
                guard add(item, level, &out) else { return false }
            }
        case .fraction(let top, let bottom, let line):
            guard line, wrapped(top, level, &out) else { return false }
            put("/", level, &out)
            return wrapped(bottom, level, &out)
        case .root(let index, let body):
            if let index { guard add(index, 1, &out) else { return false } }
            put("√", level, &out)
            return wrapped(body, level, &out)
        case .scripts(let base, let sub, let sup, _):
            guard add(base, level, &out) else { return false }
            if let sub { guard add(sub, level == 0 ? -1 : level, &out) else { return false } }
            if let sup { guard add(sup, level == 0 ? 1 : level, &out) else { return false } }
        case .fenced(let open, let body, let close):
            put(open, level, &out)
            guard add(body, level, &out) else { return false }
            put(close, level, &out)
        case .accent(let mark, let body, _):
            var inner: [MathRun] = []
            guard add(body, level, &inner), !inner.isEmpty else { return false }
            // The mark follows each character it covers: a line spans them all, another mark one.
            let spans = mark == "\u{0305}" || mark == "\u{0332}"
            if !spans && inner.map(\.text.count).reduce(0, +) > 1 { return false }
            for run in inner {
                let marked = run.text.map { String($0) + mark }.joined()
                put(marked, run.level, &out, italic: run.italic, bold: run.bold)
            }
        case .space(let ems):
            if ems >= 1 { put("\u{2003}", level, &out) } else if ems > 0 { put("\u{2009}", level, &out) }
        case .grid:
            return false
        }
        return true
    }

    public static func isName(_ node: MathNode) -> Bool {
        if case .scripts(let base, _, _, _) = node { return isName(base) }
        guard case .atom(let text, .upright) = node else { return false }
        return MathParser.functions.contains(text) || MathParser.limitFunctions.contains(text)
    }

    private static func isWord(_ node: MathNode) -> Bool {
        if case .atom(let text, _) = node { return text != "(" && text != "[" }
        if case .fenced = node { return false }
        return true
    }
}

/// The formulas inside a line of Markdown: `$…$`, `$$…$$`, `\(…\)` and `\[…\]`, outside code.
public enum MathSpans {
    public struct Found: Equatable, Sendable {
        /// The formula without its delimiters.
        public var source: String
        /// As written, for when it cannot be drawn.
        public var raw: String
    }

    /// Stands for the formula number `n` in the text given back.
    public static func mark(_ n: Int) -> String { "\u{E010}\(n)\u{E011}" }

    public static func extract(_ text: String) -> (text: String, found: [Found]) {
        guard text.contains("$") || text.contains("\\(") || text.contains("\\[") else { return (text, []) }
        let chars = Array(text)
        var out = "", found: [Found] = []
        var at = 0
        func matches(_ i: Int, _ word: [Character]) -> Bool {
            i + word.count <= chars.count && Array(chars[i..<i + word.count]) == word
        }
        /// The next `close` from `from`, not escaped.
        func end(_ close: [Character], from: Int) -> Int? {
            var i = from
            while i < chars.count, i - from <= MathParser.longest {
                if matches(i, close) { return i }
                if chars[i] == "\\" { i += 1 }
                i += 1
            }
            return nil
        }
        func take(_ open: Int, _ close: Int, _ closeAt: Int) {
            let source = String(chars[(at + open)..<closeAt]).trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = String(chars[at..<(closeAt + close)])
            out += mark(found.count)
            found.append(Found(source: source, raw: raw))
            at = closeAt + close
        }
        while at < chars.count, found.count < 200 {
            let c = chars[at]
            if c == "`" {
                var run = 0
                while at + run < chars.count, chars[at + run] == "`" { run += 1 }
                let ticks = Array(repeating: Character("`"), count: run)
                var i = at + run
                while i < chars.count, !(matches(i, ticks) && !matches(i + run, ["`"])) { i += 1 }
                let stop = i < chars.count ? i + run : at + run
                out += String(chars[at..<stop])
                at = stop
                continue
            }
            if c == "\\" {
                if matches(at, ["\\", "("]), let close = end(["\\", ")"], from: at + 2), close > at + 2 { take(2, 2, close); continue }
                if matches(at, ["\\", "["]), let close = end(["\\", "]"], from: at + 2), close > at + 2 { take(2, 2, close); continue }
                out.append(c)
                if at + 1 < chars.count { out.append(chars[at + 1]) }
                at += 2
                continue
            }
            if c == "$" {
                if matches(at, ["$", "$"]), let close = end(["$", "$"], from: at + 2), close > at + 2 { take(2, 2, close); continue }
                if let close = end(["$"], from: at + 1), close > at + 1 {
                    // Tight on both sides or padded on both, and no digit after: "$5 and $10" stays money.
                    let first = chars[at + 1], last = chars[close - 1]
                    let digit = close + 1 < chars.count && chars[close + 1].isNumber
                    if first.isWhitespace == last.isWhitespace, !digit { take(1, 1, close); continue }
                }
                if matches(at, ["$", "$"]) { out += "$$"; at += 2; continue }
            }
            out.append(c)
            at += 1
        }
        if at < chars.count { out += String(chars[at...]) }
        return (out, found)
    }
}
