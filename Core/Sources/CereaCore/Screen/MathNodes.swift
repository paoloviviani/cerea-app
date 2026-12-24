import Foundation

/// How an atom of a formula is set.
public enum MathStyle: Equatable, Sendable {
    case variable, upright, bold
    /// A relation or a binary operator: set apart from its neighbours.
    case spaced
    /// ∑, ∫ and their like, larger than the text.
    case large
}

public enum MathAlign: Equatable, Sendable { case center, left, pairs }

/// A formula, as far as the app can draw it.
public indirect enum MathNode: Equatable, Sendable {
    case atom(String, MathStyle)
    case row([MathNode])
    case fraction(MathNode, MathNode, line: Bool)
    case root(index: MathNode?, body: MathNode)
    /// `limits`: under and over the base, as with a sum on its own line.
    case scripts(base: MathNode, sub: MathNode?, sup: MathNode?, limits: Bool)
    case fenced(String, MathNode, String)
    case grid([[MathNode]], open: String, close: String, align: MathAlign)
    /// A mark over (or with `under`, below) its body: the combining character, and whether it is a line.
    case accent(String, MathNode, under: Bool)
    /// In ems.
    case space(Double)
}

/// Reads the LaTeX that answers commonly hold. Anything it does not know makes the whole formula nil,
/// and the app then shows the source: a wrong drawing is worse than none. The text is untrusted:
/// its length and depth are bounded.
public enum MathParser {
    public static let longest = 4000
    static let deepest = 24
    /// The most rows of a formula, and cells of a row: each is a view.
    static let mostRows = 60, mostCells = 20

    public static func parse(_ source: String) -> MathNode? {
        guard source.count <= longest else { return nil }
        var parser = Parser(chars: Array(source))
        guard let rows = parser.rows(until: nil, depth: 0), parser.at >= parser.chars.count else { return nil }
        if rows.count == 1, rows[0].count == 1 { return rows[0][0] }
        return .grid(rows, open: "", close: "", align: .pairs)
    }

    static let symbols: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ", "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ",
        "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ",
        "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "infty": "∞", "partial": "∂", "nabla": "∇", "emptyset": "∅", "varnothing": "∅", "hbar": "ℏ", "ell": "ℓ",
        "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ", "forall": "∀", "exists": "∃", "nexists": "∄", "neg": "¬", "lnot": "¬",
        "angle": "∠", "triangle": "△", "square": "□", "prime": "′", "degree": "°", "circ": "∘", "bullet": "•",
        "ldots": "…", "dots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱", "%": "%", "$": "$", "#": "#", "&": "&", "_": "_",
        "{": "{", "}": "}", "|": "‖", "Vert": "‖", "vert": "|", "lbrace": "{", "rbrace": "}",
        "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉", "backslash": "\\",
    ]

    static let operators: [String: String] = [
        "cdot": "⋅", "times": "×", "div": "÷", "pm": "±", "mp": "∓", "ast": "∗", "star": "⋆", "oplus": "⊕", "otimes": "⊗",
        "cup": "∪", "cap": "∩", "setminus": "∖", "wedge": "∧", "land": "∧", "vee": "∨", "lor": "∨",
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠", "approx": "≈", "equiv": "≡", "sim": "∼",
        "simeq": "≃", "cong": "≅", "propto": "∝", "ll": "≪", "gg": "≫", "in": "∈", "notin": "∉", "ni": "∋",
        "subset": "⊂", "subseteq": "⊆", "supset": "⊃", "supseteq": "⊇", "mid": "∣", "parallel": "∥", "perp": "⊥",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "gets": "←", "leftrightarrow": "↔", "Rightarrow": "⇒",
        "Leftarrow": "⇐", "Leftrightarrow": "⇔", "implies": "⟹", "iff": "⟺", "mapsto": "↦", "longrightarrow": "⟶",
        "uparrow": "↑", "downarrow": "↓", "rightleftharpoons": "⇌", "coloneqq": "≔", "models": "⊨", "vdash": "⊢",
    ]

    static let large: [String: String] = [
        "sum": "∑", "prod": "∏", "coprod": "∐", "int": "∫", "iint": "∬", "iiint": "∭", "oint": "∮",
        "bigcup": "⋃", "bigcap": "⋂", "bigoplus": "⨁", "bigotimes": "⨂", "bigvee": "⋁", "bigwedge": "⋀",
    ]

    /// Set upright; the second group takes its limits below, as a sum does.
    static let functions: Set<String> = ["sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh",
                                         "cosh", "tanh", "coth", "log", "ln", "lg", "exp", "deg", "det", "dim", "ker",
                                         "gcd", "hom", "arg", "Pr", "mod"]
    static let limitFunctions: Set<String> = ["lim", "max", "min", "sup", "inf", "limsup", "liminf", "argmax", "argmin"]

    static let spaces: [String: Double] = [",": 0.17, ":": 0.22, ";": 0.28, " ": 0.3, "quad": 1, "qquad": 2, "!": 0]

    static let accents: [String: (String, Bool)] = [
        "hat": ("\u{0302}", false), "widehat": ("\u{0302}", false), "bar": ("\u{0304}", false),
        "overline": ("\u{0305}", false), "vec": ("\u{20D7}", false), "overrightarrow": ("\u{20D7}", false),
        "dot": ("\u{0307}", false), "ddot": ("\u{0308}", false), "tilde": ("\u{0303}", false),
        "widetilde": ("\u{0303}", false), "underline": ("\u{0332}", true),
    ]

    struct Parser {
        let chars: [Character]
        var at = 0

        private var next: Character? { at < chars.count ? chars[at] : nil }

        private mutating func skipSpaces() { while let c = next, c.isWhitespace { at += 1 } }

        /// The name after a backslash, which is already taken.
        private mutating func command() -> String? {
            guard let first = next else { return nil }
            at += 1
            guard first.isASCII && first.isLetter else { return first.isNewline ? " " : String(first) }
            var name = String(first)
            while let c = next, c.isASCII && c.isLetter { name.append(c); at += 1 }
            return name
        }

        /// The text of `{…}` as it stands, for `\text`.
        private mutating func rawGroup() -> String? {
            skipSpaces()
            guard next == "{" else { return nil }
            at += 1
            var out = "", level = 0
            while let c = next {
                at += 1
                if c == "{" { level += 1; continue }
                if c == "}" { if level == 0 { return out }; level -= 1; continue }
                if c == "\\", let n = next { out.append(n); at += 1; continue }
                out.append(c == "~" ? " " : c)
            }
            return nil
        }

        /// Cells and rows up to `\end{name}`, a closing brace, `\right` or the end.
        mutating func rows(until end: String?, depth: Int) -> [[MathNode]]? {
            var rows: [[MathNode]] = [], cells: [MathNode] = [], items: [MathNode] = []
            func closeCell() { cells.append(items.count == 1 ? items[0] : .row(items)); items = [] }
            while true {
                skipSpaces()
                guard let c = next else {
                    if end != nil { return nil }
                    break
                }
                if c == "&" {
                    at += 1; closeCell()
                    guard cells.count < MathParser.mostCells else { return nil }
                    continue
                }
                if c == "}" {
                    if end == "}" { at += 1; break }
                    return nil
                }
                if c == "\\" {
                    let start = at
                    at += 1
                    guard let name = command() else { return nil }
                    if name == "\\" {
                        // A spacing such as `\\[4pt]` is left out.
                        if next == "[" { while let n = next, n != "]" { at += 1 }; at += 1 }
                        closeCell(); rows.append(cells); cells = []
                        // One more may follow, empty, after a closing `\\`.
                        guard rows.count <= MathParser.mostRows else { return nil }
                        continue
                    }
                    if name == "end" {
                        guard let env = rawGroup(), end == "env:" + env else { return nil }
                        break
                    }
                    if name == "right" {
                        guard end == "right" else { return nil }
                        break
                    }
                    at = start
                }
                guard let node = scripted(previous: items.last, depth: depth) else { return nil }
                items.append(node)
                if items.count > 600 { return nil }
            }
            if !items.isEmpty || !cells.isEmpty || rows.isEmpty { closeCell(); rows.append(cells) }
            if rows.last == [.row([])], rows.count > 1 { rows.removeLast() }
            return rows.count <= MathParser.mostRows && rows.allSatisfy({ $0.count <= MathParser.mostCells }) ? rows : nil
        }

        private mutating func group(depth: Int) -> MathNode? {
            guard let rows = rows(until: "}", depth: depth + 1), rows.count == 1, rows[0].count == 1 else { return nil }
            return rows[0][0]
        }

        /// One argument: a group, or the next single thing.
        private mutating func argument(depth: Int) -> MathNode? {
            skipSpaces()
            if next == "{" { at += 1; return group(depth: depth) }
            // `x^12` raises the 1 only.
            if let c = next, c.isNumber { at += 1; return .atom(String(c), .upright) }
            return atom(previous: nil, depth: depth + 1)
        }

        /// An atom and what is raised and lowered on it.
        private mutating func scripted(previous: MathNode?, depth: Int) -> MathNode? {
            guard depth < MathParser.deepest else { return nil }
            var base: MathNode
            if next == "^" || next == "_" {
                base = .row([])
            } else {
                guard let node = atom(previous: previous, depth: depth) else { return nil }
                base = node
            }
            var sub: MathNode?, sup: MathNode?
            var limits: Bool?
            var raised = false
            while true {
                skipSpaces()
                if next == "^" || next == "_" {
                    let up = next == "^"
                    at += 1
                    guard let value = argument(depth: depth) else { return nil }
                    if up {
                        // A second raise is an error, as in TeX; primes before one join it.
                        guard !raised else { return nil }
                        raised = true
                        if let old = sup { sup = .row([old, value]) } else { sup = value }
                    } else {
                        guard sub == nil else { return nil }
                        sub = value
                    }
                } else if next == "'" {
                    at += 1
                    guard !raised else { return nil }
                    if case .atom(let marks, _)? = sup { sup = .atom(marks + "′", .upright) } else { sup = .atom("′", .upright) }
                } else if next == "\\" {
                    let start = at
                    at += 1
                    let name = command()
                    if name == "limits" { limits = true } else if name == "nolimits" { limits = false }
                    else { at = start; break }
                } else {
                    break
                }
            }
            if sub == nil && sup == nil { return base }
            return .scripts(base: base, sub: sub, sup: sup, limits: limits ?? MathParser.takesLimits(base))
        }

        private mutating func delimiter() -> String? {
            skipSpaces()
            guard let c = next else { return nil }
            at += 1
            if c == "\\" {
                guard let name = command() else { return nil }
                return MathParser.symbols[name]
            }
            if c == "." { return "" }
            if c == "<" { return "⟨" }
            if c == ">" { return "⟩" }
            return "()[]|".contains(c) ? String(c) : nil
        }

        private mutating func atom(previous: MathNode?, depth: Int) -> MathNode? {
            guard depth < MathParser.deepest else { return nil }
            skipSpaces()
            guard let c = next else { return nil }
            at += 1
            if c == "{" { return group(depth: depth) }
            if c == "\\" { return named(depth: depth) }
            if c == "~" { return .space(0.3) }
            if c.isNumber {
                var number = String(c)
                while let n = next, n.isNumber || ((n == "." || n == ",") && at + 1 < chars.count && chars[at + 1].isNumber) {
                    number.append(n); at += 1
                }
                return .atom(number, .upright)
            }
            if c.isLetter { return .atom(String(c), .variable) }
            if c == "-" || c == "+" {
                let sign = c == "-" ? "−" : "+"
                // A sign at the start, or after an operator or an opening mark, is not between two things.
                return .atom(sign, MathParser.isOperand(previous) ? .spaced : .upright)
            }
            if "=<>".contains(c) { return .atom(String(c), .spaced) }
            if c == "*" { return .atom("∗", .spaced) }
            if "()[]|/.,;:!?\"@".contains(c) { return .atom(String(c), .upright) }
            if c.unicodeScalars.first.map({ $0.value > 127 }) == true {
                return .atom(String(c), MathParser.operators.values.contains(String(c)) ? .spaced : .upright)
            }
            return nil
        }

        private mutating func named(depth: Int) -> MathNode? {
            guard let name = command() else { return nil }
            if let symbol = MathParser.symbols[name] {
                // Small Greek letters lean, as variables do.
                let lower = symbol.unicodeScalars.first.map { (0x3B1...0x3F5).contains($0.value) } == true
                return .atom(symbol, lower ? .variable : .upright)
            }
            if let op = MathParser.operators[name] { return .atom(op, .spaced) }
            if let op = MathParser.large[name] { return .atom(op, .large) }
            if MathParser.functions.contains(name) || MathParser.limitFunctions.contains(name) {
                return .atom(name, .upright)
            }
            if let space = MathParser.spaces[name] { return .space(space) }
            if let (mark, under) = MathParser.accents[name] {
                guard let body = argument(depth: depth + 1) else { return nil }
                return .accent(mark, body, under: under)
            }
            switch name {
            case "frac", "dfrac", "tfrac", "cfrac", "binom", "dbinom", "tbinom":
                guard let top = argument(depth: depth + 1), let bottom = argument(depth: depth + 1) else { return nil }
                if name.hasSuffix("binom") { return .fenced("(", .fraction(top, bottom, line: false), ")") }
                return .fraction(top, bottom, line: true)
            case "sqrt":
                skipSpaces()
                var index: MathNode?
                if next == "[" {
                    at += 1
                    var inner = ""
                    while let c = next, c != "]" { inner.append(c); at += 1 }
                    guard next == "]", inner.count < 40 else { return nil }
                    at += 1
                    var parser = Parser(chars: Array(inner))
                    guard let rows = parser.rows(until: nil, depth: depth + 1), rows.count == 1, rows[0].count == 1 else { return nil }
                    index = rows[0][0]
                }
                guard let body = argument(depth: depth + 1) else { return nil }
                return .root(index: index, body: body)
            case "text", "textrm", "mbox", "textit", "textbf", "mathrm", "mathsf", "mathtt", "operatorname":
                if name == "operatorname", next == "*" { at += 1 }
                guard let text = rawGroup() else { return nil }
                return .atom(text, name == "textbf" ? .bold : name == "textit" ? .variable : .upright)
            case "mathbf", "boldsymbol", "bm":
                guard let body = argument(depth: depth + 1) else { return nil }
                return MathParser.restyled(body) { _ in .bold }
            case "mathbb", "mathcal", "mathscr", "mathfrak":
                guard let text = rawGroup() else { return nil }
                let letters = text.map { MathParser.alphabet(name, $0) }
                return .atom(letters.joined(), .upright)
            case "left":
                guard let open = delimiter(), let rows = rows(until: "right", depth: depth + 1),
                      let close = delimiter() else { return nil }
                let body = rows.count == 1 && rows[0].count == 1 ? rows[0][0] : .grid(rows, open: "", close: "", align: .center)
                return .fenced(open, body, close)
            case "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr":
                return delimiter().map { .atom($0, .upright) }
            case "displaystyle", "textstyle", "scriptstyle", "nonumber", "notag":
                return .row([])
            case "not":
                guard case .atom(let symbol, let style)? = argument(depth: depth + 1) else { return nil }
                return .atom(symbol + "\u{0338}", style)
            case "pmod":
                guard let body = argument(depth: depth + 1) else { return nil }
                return .row([.space(0.6), .atom("(", .upright), .atom("mod", .upright), .space(0.3), body, .atom(")", .upright)])
            case "boxed":
                guard let body = argument(depth: depth + 1) else { return nil }
                return .fenced("[", body, "]")
            case "ce":
                guard let text = rawGroup() else { return nil }
                return Chemistry.node(text)
            case "begin":
                return environment(depth: depth + 1)
            default:
                return nil
            }
        }

        private mutating func environment(depth: Int) -> MathNode? {
            guard depth < MathParser.deepest, let env = rawGroup() else { return nil }
            let fences: (String, String, MathAlign)
            switch env {
            case "matrix", "smallmatrix", "gathered", "gather", "gather*", "equation", "equation*": fences = ("", "", .center)
            case "pmatrix": fences = ("(", ")", .center)
            case "bmatrix": fences = ("[", "]", .center)
            case "Bmatrix": fences = ("{", "}", .center)
            case "vmatrix": fences = ("|", "|", .center)
            case "Vmatrix": fences = ("‖", "‖", .center)
            case "cases": fences = ("{", "", .left)
            case "aligned", "align", "align*", "split": fences = ("", "", .pairs)
            case "array":
                guard rawGroup() != nil else { return nil }
                fences = ("", "", .center)
            default: return nil
            }
            guard let rows = rows(until: "env:" + env, depth: depth) else { return nil }
            return .grid(rows, open: fences.0, close: fences.1, align: fences.2)
        }
    }

    /// Whether a sign after this stands between two things.
    static func isOperand(_ node: MathNode?) -> Bool {
        switch node {
        case nil: false
        case .atom(let text, let style): style != .spaced && style != .large && !["(", "[", ",", ";"].contains(text)
        case .space: false
        default: true
        }
    }

    static func takesLimits(_ base: MathNode) -> Bool {
        guard case .atom(let text, let style) = base else { return false }
        if style == .large { return !"∫∬∭∮".contains(text) }
        return style == .upright && limitFunctions.contains(text)
    }

    static func restyled(_ node: MathNode, _ change: (MathStyle) -> MathStyle) -> MathNode {
        switch node {
        case .atom(let text, let style): .atom(text, change(style))
        case .row(let items): .row(items.map { restyled($0, change) })
        default: node
        }
    }

    static func alphabet(_ name: String, _ c: Character) -> String {
        if name == "mathbb" {
            let double: [Character: String] = ["C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ", "E": "𝔼", "1": "𝟙"]
            if let found = double[c] { return found }
        }
        guard c.isASCII, c.isUppercase, let value = c.asciiValue else { return String(c) }
        // The letters that Unicode placed elsewhere.
        let script: [Character: String] = ["B": "ℬ", "E": "ℰ", "F": "ℱ", "H": "ℋ", "I": "ℐ", "L": "ℒ", "M": "ℳ", "R": "ℛ"]
        let base: UInt32
        switch name {
        case "mathbb": base = 0x1D538
        case "mathcal", "mathscr":
            if let found = script[c] { return found }
            base = 0x1D49C
        default: return String(c)
        }
        return Unicode.Scalar(base + UInt32(value - 65)).map { String(Character($0)) } ?? String(c)
    }
}
