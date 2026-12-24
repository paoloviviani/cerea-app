import XCTest
@testable import CereaCore

final class MathTests: XCTestCase {
    private func line(_ source: String) -> String? {
        guard let runs = MathParser.parse(source).flatMap(MathText.runs) else { return nil }
        var parts: [(level: Int, text: String)] = []
        for run in runs {
            if parts.last?.level == run.level { parts[parts.count - 1].text += run.text } else { parts.append((run.level, run.text)) }
        }
        return parts.map { $0.level == 1 ? "^{\($0.text)}" : $0.level == -1 ? "_{\($0.text)}" : $0.text }
            .joined().replacingOccurrences(of: "\u{2009}", with: " ")
    }

    func testCommonFormulasOnALine() {
        XCTAssertEqual(line("E = mc^2"), "E = mc^{2}")
        XCTAssertEqual(line(#"\alpha_i + \beta^{n-1}"#), "α_{i} + β^{n−1}")
        XCTAssertEqual(line(#"\frac{a+b}{2}"#), "(a + b)/2")
        XCTAssertEqual(line(#"\sqrt{x}"#), "√x")
        XCTAssertEqual(line("-x"), "−x")
        XCTAssertEqual(line(#"\sin x \leq 1"#), "sin x ≤ 1")
        XCTAssertEqual(line(#"\mathbb{R}^n"#), "ℝ^{n}")
        XCTAssertEqual(line("x_{12}^2"), "x_{12}^{2}")
        XCTAssertEqual(line(#"\ce{2H2 + O2 -> 2H2O}"#)?.replacingOccurrences(of: " ", with: ""), "2H_{2}+O_{2}→2H_{2}O")
        XCTAssertEqual(line(#"\ce{SO4^2-}"#), "SO_{4}^{2−}")
        XCTAssertNil(line(#"\begin{pmatrix}1&0\\0&1\end{pmatrix}"#), "a matrix needs lines of its own")
    }

    func testStructures() {
        XCTAssertEqual(MathParser.parse(#"\sum_{i=0}^n i"#),
                       .row([.scripts(base: .atom("∑", .large), sub: .row([.atom("i", .variable), .atom("=", .spaced), .atom("0", .upright)]),
                                      sup: .atom("n", .variable), limits: true), .atom("i", .variable)]))
        guard case .grid(let rows, "(", ")", .center)? = MathParser.parse(#"\begin{pmatrix}1&0\\0&1\\\end{pmatrix}"#) else { return XCTFail() }
        XCTAssertEqual(rows.count, 2)
        guard case .fenced("(", .fraction, ")")? = MathParser.parse(#"\left( \frac{1}{2} \right)"#) else { return XCTFail() }
        guard case .grid(let lines, "", "", .pairs)? = MathParser.parse(#"a &= b \\ &= c"#) else { return XCTFail() }
        XCTAssertEqual(lines.count, 2)
    }

    func testWhatItDoesNotKnowStaysSource() {
        for source in [#"\unknown{x}"#, #"\frac{1}"#, "{x", "x}", #"\left( x"#, #"\begin{tikz}\end{tikz}"#, "x_1_2"] {
            XCTAssertNil(MathParser.parse(source), source)
        }
    }

    func testHostileTextIsBounded() {
        XCTAssertNil(MathParser.parse(String(repeating: "{", count: 3000)))
        XCTAssertNil(MathParser.parse(String(repeating: #"\sqrt"#, count: 700)))
        XCTAssertNil(MathParser.parse(String(repeating: "x^", count: 1500) + "x"))
        XCTAssertNil(MathParser.parse(String(repeating: #"\left("#, count: 500)))
        XCTAssertNil(MathParser.parse(String(repeating: #"\begin{matrix}"#, count: 200)))
        XCTAssertNil(MathParser.parse(String(repeating: "x", count: 5000)))
    }

    func testFindingFormulasInText() {
        func sources(_ text: String) -> [String] { MathSpans.extract(text).found.map(\.source) }
        XCTAssertEqual(sources(#"Let $x$ and \(y_1\), then $$z$$."#), ["x", "y_1", "z"])
        XCTAssertEqual(sources("It costs $5 and $10 today."), [])
        XCTAssertEqual(sources("Use `$PATH` and ``a ` $b$`` here"), [])
        XCTAssertEqual(sources(#"A \$ sign, $a \$ b$"#), [#"a \$ b"#])
        XCTAssertEqual(MathSpans.extract("a $x_1$ b").text, "a \(MathSpans.mark(0)) b")
    }

    func testBlocks() {
        XCTAssertEqual(MarkdownBlock.parse("$$x^2$$"), [.math("x^2")])
        XCTAssertEqual(MarkdownBlock.parse("\\[\na\n\\]"), [.math("a")])
        XCTAssertEqual(MarkdownBlock.parse("$$ a\nb $$\nafter"), [.math("a\nb"), .paragraph("after")])
        XCTAssertEqual(MarkdownBlock.parse("$$a$$ and $$b$$"), [.paragraph("$$a$$ and $$b$$")])
        XCTAssertEqual(MarkdownBlock.parse("| $|x|$ | b |"), [.table([["$|x|$", "b"]])])
    }
}
