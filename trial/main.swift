import AppKit
import SwiftUI

@MainActor @Observable final class Bench { var on = false; var frames: [String: CGRect] = [:] }
nonisolated(unsafe) let bench = MainActor.assumeIsolated { Bench() }

/// A text that says where it is; selectable always, or once `bench.on`.
struct Word: View {
    let id: String
    let late: Bool
    var body: some View {
        Group {
            if late && !bench.on { Text(id) } else { Text(id).textSelection(.enabled) }
        }
    }
}
extension View {
    func spot(_ id: String) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { bench.frames[id] = $0 }
    }
    func box() -> some View {
        background(Color.white, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.gray, lineWidth: 1))
    }
}
struct Case: Identifiable { let id: String; let make: @MainActor (Bool, String) -> AnyView }

@MainActor func cell(_ w: String, _ late: Bool, frame: Bool = true, capped: Bool = true) -> AnyView {
    let t = Word(id: w, late: late).fixedSize(horizontal: false, vertical: true).spot(w)
    let c = capped ? AnyView(Capped(cap: 280) { t }) : AnyView(t)
    let p = c.padding(.horizontal, 12).padding(.vertical, 7)
    return frame ? AnyView(p.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)) : AnyView(p)
}
@MainActor func table(_ w: String, _ late: Bool, parts: Bool = true, frame: Bool = true, capped: Bool = true) -> some View {
    TableLayout(columns: 2) {
        if parts { Rectangle().fill(Color.yellow).layoutValue(key: TableLayout.Part.self, value: .fill(row: 0)) }
        cell("Head" + w, late, frame: frame, capped: capped)
        cell("Count" + w, late, frame: frame, capped: capped)
        cell(w, late, frame: frame, capped: capped)
        cell("7" + w, late, frame: frame, capped: capped)
        if parts { Divider().layoutValue(key: TableLayout.Part.self, value: .line(row: 1)) }
    }
}
let wide = String(repeating: " wide", count: 60)
@MainActor let cases: [Case] = [
    Case(id: "plain") { @MainActor l, w in AnyView(Word(id: w, late: l).spot(w)) },
    Case(id: "fixed") { @MainActor l, w in AnyView(Word(id: w, late: l).fixedSize().spot(w)) },
    Case(id: "scrollshort") { @MainActor l, w in AnyView(ScrollView(.horizontal) { Word(id: w, late: l).fixedSize().spot(w) }) },
    Case(id: "scrollwide") { @MainActor l, w in AnyView(ScrollView(.horizontal) { HStack { Word(id: w, late: l).spot(w); Text(wide) }.fixedSize() }) },
    Case(id: "scrollone") { @MainActor l, w in AnyView(ScrollView(.horizontal) { Word(id: w + wide, late: l).fixedSize().spot(w) }) },
    Case(id: "cellonly") { @MainActor l, w in AnyView(cell(w, l)) },
    Case(id: "cellnoframe") { @MainActor l, w in AnyView(cell(w, l, frame: false)) },
    Case(id: "cellnocap") { @MainActor l, w in AnyView(cell(w, l, capped: false)) },
    Case(id: "table") { @MainActor l, w in AnyView(table(w, l).fixedSize()) },
    Case(id: "tablenoparts") { @MainActor l, w in AnyView(table(w, l, parts: false).fixedSize()) },
    Case(id: "tablenoframe") { @MainActor l, w in AnyView(table(w, l, frame: false).fixedSize()) },
    Case(id: "tablenocap") { @MainActor l, w in AnyView(table(w, l, capped: false).fixedSize()) },
    Case(id: "tablebox") { @MainActor l, w in AnyView(table(w, l).box().clipShape(RoundedRectangle(cornerRadius: 8)).fixedSize()) },
    Case(id: "tableboxonly") { @MainActor l, w in AnyView(table(w, l).box().fixedSize()) },
    Case(id: "tableclip") { @MainActor l, w in AnyView(table(w, l).clipShape(RoundedRectangle(cornerRadius: 8)).fixedSize()) },
    Case(id: "clip") { @MainActor l, w in AnyView(Word(id: w, late: l).spot(w).padding(6).clipShape(RoundedRectangle(cornerRadius: 8))) },
    Case(id: "hover") { @MainActor l, w in AnyView(Word(id: w, late: l).spot(w).contentShape(Rectangle()).onHover { _ in }) },
    Case(id: "grid") { @MainActor l, w in AnyView(Grid { GridRow { cell(w, l); cell("x" + w, l) } }.fixedSize()) },
    Case(id: "direction") { @MainActor l, w in AnyView(Word(id: w, late: l).spot(w).environment(\.layoutDirection, .leftToRight)) },
]
struct Page: View {
    let late: Bool
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(cases) { c in c.make(late, (late ? "late" : "now") + c.id) }
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
@MainActor func names(_ v: NSView?) -> String {
    var out: [String] = [], v = v
    while let e = v, out.count < 3 { out.append("\(type(of: e))".prefix(30).description); v = e.superview }
    return out.joined(separator: "<")
}
@MainActor func walk(_ v: NSView, _ f: (NSView) -> Void) { f(v); v.subviews.forEach { walk($0, f) } }

@MainActor func run() async {
    for late in [false, true] {
        bench.on = false
        bench.frames = [:]
        let w = NSWindow(contentRect: NSRect(x: 0, y: 40, width: 760, height: 1000), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: Page(late: late))
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try? await Task.sleep(for: .seconds(2))
        bench.on = true
        try? await Task.sleep(for: .seconds(2))
        let root = w.contentView!
        var sel: [CGRect] = []
        walk(root) { v in if "\(type(of: v))".contains("SelectionTextField") { sel.append(v.convert(v.bounds, to: root)) } }
        print("TRIAL window \(root.bounds) key \(w.isKeyWindow) selection views \(sel.count)")
        for c in cases {
            let id = (late ? "late" : "now") + c.id
            guard let f = bench.frames[id] else { print("TRIAL \(id) no frame"); continue }
            // The hosting view is flipped, as is the global space.
            let at = root.convert(NSPoint(x: f.minX + 3, y: f.midY), to: nil)
            let end = root.convert(NSPoint(x: f.minX + 60, y: f.midY), to: nil)
            let over = sel.filter { $0.intersects(f) }.count
            let hit = names(root.hitTest(root.superview!.convert(at, from: nil)))
            NSPasteboard.general.clearContents()
            for (t, p) in [(NSEvent.EventType.leftMouseDown, at), (.leftMouseDragged, end), (.leftMouseDragged, end), (.leftMouseUp, end)] {
                if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
            }
            try? await Task.sleep(for: .milliseconds(400))
            NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
            print("TRIAL \(id): copied [\(NSPasteboard.general.string(forType: .string)?.prefix(24) ?? "-")] selection views there \(over), frame \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)), hit \(hit)")
            w.makeFirstResponder(nil)
        }
        w.close()
    }
    exit(0)
}
setvbuf(stdout, nil, _IOLBF, 0)
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    Task { @MainActor in await run() }
    app.run()
}
