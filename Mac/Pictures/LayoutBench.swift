#if DEBUG
import AppKit
import CereaCore
import SwiftUI

/// `Cerea --layout-bench`: how long parts of a chat take to lay out and draw. A measuring branch
/// only, not for the app.
@MainActor
enum LayoutBench {
    nonisolated static var wanted: Bool { CommandLine.arguments.contains("--layout-bench") }
    /// Parts left out: "selection", "help", "divider".
    static var off: Set<String> = []

    nonisolated private static func sentence(_ n: Int, _ i: Int) -> String {
        "The harbour log for day \(n).\(i) notes a **falling tide**, a light wind from the *south-west* and the ferry "
            + "`Marigold` alongside the north quay at 0\(i % 10):15, with [the tide table](https://example.org/tides/\(n)/\(i)) to hand."
    }
    nonisolated private static func prose(_ n: Int, _ from: Int) -> String { (0..<4).map { sentence(n, from + $0) }.joined(separator: " ") }
    nonisolated private static func bare(_ n: Int) -> String {
        (0..<4).map { "The harbour log for day \(n).\($0) notes a falling tide, a light wind from the south-west and the ferry Marigold alongside the north quay." }
            .joined(separator: " ")
    }
    nonisolated private static func list(_ n: Int) -> String { (0..<8).map { "- Berth \($0 + 1): \(sentence(n, $0))" }.joined(separator: "\n") }
    nonisolated private static func table(_ n: Int) -> String {
        (["| Day | Tide | Time | Height | Note |", "| --- | --- | --- | ---: | --- |"]
            + (0..<12).map { "| \(n).\($0) | \($0 % 2 == 1 ? "low" : "high") | 0\($0 % 10):15 | \($0).37 | quay \($0) is **clear** |" })
            .joined(separator: "\n")
    }
    nonisolated private static func code(_ n: Int) -> String {
        "```python\n" + (0..<30).map { "def tide_\(n)_\($0)(hour):\n    return \($0) * sin(hour / 12.42)  # harbour \(n)" }.joined(separator: "\n") + "\n```"
    }
    nonisolated private static func answer(_ n: Int) -> String {
        "## Day \(n)\n\n\(prose(n, 1))\n\n\(prose(n, 5))\n\n### Berths\n\n\(list(n))\n\n### Tides\n\n\(table(n))\n\n\(code(n))\n\n\(prose(n, 9))"
    }

    static func start() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard let store = PictureRunner.store else { return }
            NSApp.activate(ignoringOtherApps: true)
            let window = NSWindow(contentRect: NSRect(x: 100, y: 60, width: 900, height: 760), styleMask: [.titled],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.makeKeyAndOrderFront(nil)
            @MainActor func markdown(_ make: @escaping @MainActor (Int) -> String) -> @MainActor (Int) -> AnyView {
                { n in AnyView(MarkdownText(text: make(n))) }
            }
            let empty: @MainActor (Int) -> AnyView = { _ in AnyView(Color.clear.frame(height: 10)) }
            @MainActor func message(_ n: Int) -> AnyView {
                AnyView(MessageView(message: MessageState(id: "m\(n)", role: .assistant, blocks: [.markdown(answer(n))]),
                                    isLast: true, store: store))
            }
            let cases: [(String, Set<String>, @MainActor (Int) -> AnyView)] = [
                ("warm-up", [], message),
                ("empty", [], empty),
                ("plain paragraph", [], markdown(bare)),
                ("plain paragraph", ["selection"], markdown(bare)),
                ("paragraph", [], markdown { prose($0, 1) }),
                ("paragraph", ["selection"], markdown { prose($0, 1) }),
                ("paragraph", ["help"], markdown { prose($0, 1) }),
                ("paragraph", ["selection", "help"], markdown { prose($0, 1) }),
                ("heading", [], markdown { "## Day \($0)" }),
                ("list of 8", [], markdown(list)),
                ("list of 8", ["selection"], markdown(list)),
                ("list of 8", ["selection", "help"], markdown(list)),
                ("table 13x5", [], markdown(table)),
                ("table 13x5", ["selection"], markdown(table)),
                ("table 13x5", ["divider"], markdown(table)),
                ("table 13x5", ["selection", "divider"], markdown(table)),
                ("code 60 lines", [], markdown(code)),
                ("code 60 lines", ["selection"], markdown(code)),
                ("answer", [], markdown(answer)),
                ("answer", ["selection"], markdown(answer)),
                ("answer", ["selection", "help"], markdown(answer)),
                ("message", [], message),
                ("message", ["selection"], message),
                ("two messages", [], { n in AnyView(VStack { message(n); message(n + 500) }) }),
            ]
            var n = 1
            for (name, off, make) in cases {
                Self.off = off
                var laid: [Double] = [], drawn: [Double] = [], shown: [Double] = []
                for _ in 0..<7 {
                    n += 1
                    let view = make(n)
                    let start = ProcessInfo.processInfo.systemUptime
                    let host = NSHostingView(rootView: ScrollView {
                        VStack(alignment: .leading, spacing: 0) { view }.frame(maxWidth: 854).padding(.horizontal, 20)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity))
                    window.contentView = host
                    host.layoutSubtreeIfNeeded()
                    laid.append(ProcessInfo.processInfo.systemUptime - start)
                    window.displayIfNeeded()
                    CATransaction.flush()
                    drawn.append(ProcessInfo.processInfo.systemUptime - start)
                    // What SwiftUI leaves for the next turns of the run loop.
                    await Task.yield()
                    try? await Task.sleep(for: .milliseconds(1))
                    shown.append(ProcessInfo.processInfo.systemUptime - start)
                    try? await Task.sleep(for: .milliseconds(120))
                }
                func middle(_ all: [Double]) -> Int { Int(all.sorted()[all.count / 2] * 1000) }
                print("BENCH \(name)\(off.isEmpty ? "" : " without " + off.sorted().joined(separator: ", ")): "
                      + "first \(Int(drawn[0] * 1000)), then laid out \(middle(laid)), drawn \(middle(drawn)), settled \(middle(shown)) ms")
                fflush(stdout)
            }
            Self.off = []
            print("BENCH loop"); fflush(stdout)
            let end = Date().addingTimeInterval(75)
            while Date() < end {
                n += 1
                window.contentView = NSHostingView(rootView: ScrollView { message(n).frame(maxWidth: 854) })
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                try? await Task.sleep(for: .milliseconds(1))
            }
            print("BENCH done"); fflush(stdout)
            exit(0)
        }
    }
}

extension View {
    @ViewBuilder func benchSelectable() -> some View {
        if LayoutBench.off.contains("selection") { textSelection(.disabled) } else { textSelection(.enabled) }
    }
}
#endif
