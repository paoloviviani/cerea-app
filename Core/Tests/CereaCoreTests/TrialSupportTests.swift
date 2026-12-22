import XCTest
@testable import CereaCore

final class TrialSupportTests: XCTestCase {
    func testTheChatIsDeterministicAndHasEveryKind() {
        let a = ChatContent.messages()
        XCTAssertEqual(a, ChatContent.messages())
        XCTAssertNotEqual(a, ChatContent.messages(seed: 7))
        XCTAssertEqual(a.count, 500)
        XCTAssertEqual(a.filter(\.isUser).count, 250)
        let blocks = a.flatMap { MarkdownBlock.parse($0.text) }
        var kinds = Set<String>()
        for b in blocks {
            switch b {
            case .paragraph: kinds.insert("paragraph")
            case .heading: kinds.insert("heading")
            case .bullet(_, _, let depth): kinds.insert(depth > 0 ? "nested" : "bullet")
            case .quote: kinds.insert("quote")
            case .code: kinds.insert("code")
            case .math: kinds.insert("math")
            case .table(let rows): kinds.insert("table"); XCTAssertEqual(rows.first?.count, 3)
            case .rule: kinds.insert("rule")
            }
        }
        XCTAssertEqual(kinds, ["paragraph", "heading", "bullet", "nested", "quote", "code", "math", "table"])
    }

    func testStreamingTokens() {
        let tokens = ChatContent.streamingTokens()
        XCTAssertEqual(tokens.count, 750)
        XCTAssertEqual(tokens, ChatContent.streamingTokens())
        XCTAssertTrue(tokens.allSatisfy { !$0.isEmpty && $0.count <= 6 })
    }

    func testMarkdownBlocks() {
        XCTAssertEqual(MarkdownBlock.parse("# T\n\ntext\nmore\n\n$$\na=1\n$$\n```py\n$$\n```\n> q\n---"),
                       [.heading(1, "T"), .paragraph("text\nmore"), .math("a=1"), .code(language: "py", text: "$$"), .quote("q"), .rule])
        XCTAssertEqual(MarkdownBlock.parse("$$\nx"), [.math("x")])
        XCTAssertEqual(MarkdownBlock.parse("```\nx"), [.code(language: "", text: "x")])
    }

    func testRedaction() {
        let r = Redactor(home: "/Users/jane.doe", words: ["jane.doe", "Janes-MacBook", "ab"])
        let hash = "0123456789abcdef0123456789abcdef01234567"
        let text = """
        /Users/jane.doe/Documents /Users/other/x jane.doe@example.com https://chat.example.org/chat?t=1 \
        ws://10.0.0.1:9 at 192.168.1.20 on janes-macbook token eyJhbGciOi.eyJzdWIi.sig \
        Abcdefgh1234Abcdefgh1234Abcdefgh1234 cdhash H"\(hash)" version 0.95.1 ab
        """
        let out = r.redact(text)
        for secret in ["jane", "other/x", "example.com", "chat.example", "10.0.0.1", "192.168", "eyJ", "Abcdefgh1234"] {
            XCTAssertFalse(out.lowercased().contains(secret.lowercased()), "\(secret) in \(out)")
        }
        XCTAssertTrue(out.contains(hash))
        XCTAssertTrue(out.contains("0.95.1"))
        XCTAssertTrue(out.contains("~/Documents"))
        XCTAssertTrue(out.hasSuffix(" ab"))
    }

    func testReport() throws {
        var report = TrialReport(system: ["virtual machine": "yes"])
        report.record(.init("a", .galopin, "A", .pass, numbers: ["ms": 1.25]))
        report.record(.init("b", .signing, "B", .fail, gating: false, detail: "lost"))
        XCTAssertTrue(report.failed.isEmpty)
        report.record(.init("c", .sealed, "C", .fail, detail: "reached https://x.example/y"))
        XCTAssertEqual(report.failed.map(\.id), ["c"])
        report.record(.init("c", .sealed, "C", .notRun))
        XCTAssertEqual(report.checks.last?.status, .fail)
        report.record(.init("c", .sealed, "C", .pass))
        XCTAssertTrue(report.failed.isEmpty)
        let md = report.markdown()
        XCTAssertTrue(md.contains("only indicative"))
        XCTAssertTrue(md.contains("- **pass**: A [ms 1.2]") || md.contains("- **pass**: A [ms 1.3]"))
        XCTAssertTrue(md.contains("a finding, not an error"))
        let dir = NSTemporaryDirectory() + "report-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: dir) }
        report.record(.init("d", .sealed, "D", .pass, detail: "https://secret.example"))
        try report.save(to: dir, redactor: Redactor(home: "/nowhere", words: []))
        let loaded = TrialReport.load(from: dir)
        XCTAssertEqual(loaded.checks.count, 4)
        XCTAssertEqual(loaded.checks.last?.detail, "<address>")
    }

    func testFrameStats() {
        let n = FrameStats.numbers(timestamps: [0, 0.016, 0.032, 0.082, 0.232])
        XCTAssertEqual(n["frames"], 5)
        XCTAssertEqual(n["over 33 ms"], 2)
        XCTAssertEqual(n["over 100 ms"], 1)
        XCTAssertEqual(n["max ms"]!, 150, accuracy: 0.001)
        XCTAssertEqual(FrameStats.numbers(timestamps: [1])["frames"], 1)
    }
}

final class SelectionCheckTests: XCTestCase {
    private let messages = [
        ChatContent.Message(id: 0, isUser: true, text: "Question"),
        ChatContent.Message(id: 1, isUser: false, text: "First **words** ([notes](https://example.invalid/x)).\n\n- middle\n\nThe last line."),
    ]

    func testWholeReplyIsRecognisedWithoutMarks() {
        XCTAssertEqual(SelectionCheck.wholeReply(in: "First words (notes).\n•\tmiddle\nThe last line.", messages: messages), 1)
    }

    func testOneBlockAloneIsNotAWholeReply() {
        XCTAssertNil(SelectionCheck.wholeReply(in: "The last line.", messages: messages))
        XCTAssertNil(SelectionCheck.wholeReply(in: "", messages: messages))
    }
}
