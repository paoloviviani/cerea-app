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
    Case(id: "sidefit") { @MainActor l, w in AnyView(SidewaysScroll(behind: .white) { Word(id: w, late: l).fixedSize().spot(w).padding(6) }) },
    Case(id: "sidewide") { @MainActor l, w in AnyView(SidewaysScroll(behind: .white) { Word(id: w + wide, late: l).fixedSize().spot(w).padding(6) }) },
    Case(id: "sidewidenofade") { @MainActor l, w in AnyView(SidewaysScroll(behind: .white, fades: false) { Word(id: w + wide, late: l).fixedSize().spot(w).padding(6) }) },
    Case(id: "sidetable") { @MainActor l, w in AnyView(SidewaysScroll(behind: .white) { table(w, l).box().clipShape(RoundedRectangle(cornerRadius: 8)) }.environment(\.layoutDirection, .leftToRight)) },
    Case(id: "sidetablehover") { @MainActor l, w in AnyView(SidewaysScroll(behind: .white) { table(w, l).box().clipShape(RoundedRectangle(cornerRadius: 8)) }.contentShape(Rectangle()).onHover { _ in }) },
    Case(id: "sidewidehover") { @MainActor l, w in AnyView(SidewaysScroll(behind: .white) { Word(id: w + wide, late: l).fixedSize().spot(w).padding(6) }.contentShape(Rectangle()).onHover { _ in }) },
    Case(id: "direction") { @MainActor l, w in AnyView(Word(id: w, late: l).spot(w).environment(\.layoutDirection, .leftToRight)) },
]
struct SidewaysScroll<Content: View>: View {
    let behind: Color
    var fades = true
    @ViewBuilder let content: Content
    @State private var more = false
    @State private var wide = false
    @State private var widths = Widths()

    /// Not observed: only which of the two is wider matters.
    private final class Widths {
        var content: CGFloat = 0
        var room: CGFloat = .infinity
        var wide: Bool { content > room + 0.5 }
    }

    var body: some View {
        Group {
            if wide { scrolling } else { measured }
        }
        // With a least width, it is as wide as the room whatever the content wants.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.room = $0; wide = widths.wide }
    }

    /// As wide as it wants to be, in a scroll view or not.
    private var measured: some View {
        content
            .fixedSize(horizontal: true, vertical: false)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.content = $0; wide = widths.wide }
    }

    private var scrolling: some View {
        ScrollView(.horizontal) {
            measured.onGeometryChange(for: Bool.self) { proxy in
                (proxy.bounds(of: .scrollView)?.maxX ?? .infinity) < proxy.size.width - 1
            } action: { more = $0 }
        }
        .overlay(alignment: .trailing) {
            if more && fades {
                LinearGradient(colors: [behind.opacity(0), behind], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 36)
                    .allowsHitTesting(false)
            }
        }
    }
}


/// As the app has it: the real modifiers.
struct Real: View {
    let id: String
    var body: some View { Text(id).selectableWhenPointed() }
}
@MainActor func realCell(_ w: String) -> some View {
    Capped(cap: 280) { Real(id: w).fixedSize(horizontal: false, vertical: true) }
        .spot(w).padding(.horizontal, 12).padding(.vertical, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
}
@MainActor func realTable(_ w: String, cells: Bool = true) -> some View {
    TableLayout(columns: 2) {
        Rectangle().fill(Color.yellow).layoutValue(key: TableLayout.Part.self, value: .fill(row: 0))
        ForEach(0..<2, id: \.self) { r in
            ForEach(0..<2, id: \.self) { c in
                if cells { realCell(r == 1 && c == 0 ? w : "h\(r)\(c)" + w).selectablePart(enabled: false) }
                else { realCell(r == 1 && c == 0 ? w : "h\(r)\(c)" + w) }
            }
        }
        Divider().layoutValue(key: TableLayout.Part.self, value: .line(row: 1))
    }
    .box().clipShape(RoundedRectangle(cornerRadius: 8))
}
@MainActor let realCases: [Case] = [
    Case(id: "plain") { @MainActor _, w in AnyView(Real(id: w).spot(w).selectablePart()) },
    Case(id: "side") { @MainActor _, w in AnyView(SidewaysScroll(behind: .white) { Real(id: w).fixedSize().spot(w).padding(6) }.selectablePart()) },
    Case(id: "wide") { @MainActor _, w in AnyView(SidewaysScroll(behind: .white) { Real(id: w + wide).fixedSize().spot(w).padding(6) }.selectablePart()) },
    Case(id: "scroll") { @MainActor _, w in AnyView(ScrollView(.horizontal) { Real(id: w).fixedSize().spot(w).padding(6) }.selectablePart()) },
    Case(id: "tableapp") { @MainActor _, w in AnyView(SidewaysScroll(behind: .white) { realTable(w) }.environment(\.layoutDirection, .leftToRight).selectablePart(enabled: true).selectablePart(enabled: false)) },
    Case(id: "tablenoouter") { @MainActor _, w in AnyView(SidewaysScroll(behind: .white) { realTable(w) }.selectablePart()) },
    Case(id: "tableplaincells") { @MainActor _, w in AnyView(SidewaysScroll(behind: .white) { realTable(w, cells: false) }.selectablePart()) },
    Case(id: "tablenoside") { @MainActor _, w in AnyView(realTable(w, cells: false).fixedSize().selectablePart()) },
    Case(id: "outeroff") { @MainActor _, w in AnyView(Real(id: w).spot(w).selectablePart(enabled: true).selectablePart(enabled: false)) },
    Case(id: "inneroff") { @MainActor _, w in AnyView(Real(id: w).spot(w).selectablePart(enabled: false).selectablePart(enabled: true)) },
]
struct RealPage: View {
    let mode: String
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(realCases) { c in c.make(true, mode + c.id) }
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.selectsWhenPointed, true)
    }
}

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

@MainActor func move(_ p: NSPoint, _ w: NSWindow) {
    let on = w.convertPoint(toScreen: p)
    let global = CGPoint(x: on.x, y: NSScreen.screens[0].frame.maxY - on.y)
    if CGPreflightPostEventAccess() {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: global, mouseButton: .left)?.post(tap: .cghidEventTap)
    } else {
        CGWarpMouseCursorPosition(global)
        if let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) { NSApp.postEvent(e, atStart: false) }
    }
}
@MainActor func run() async {
    for (mode, always) in [("pointed", false), ("always", true)] {
        SelectableWhenPointed.alwaysSelectable = always
        bench.on = false
        bench.frames = [:]
        let w = NSWindow(contentRect: NSRect(x: 0, y: 40, width: 760, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: RealPage(mode: mode))
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try? await Task.sleep(for: .seconds(2))
        bench.on = true
        try? await Task.sleep(for: .seconds(2))
        let root = w.contentView!
        var sel: [CGRect] = []
        walk(root) { v in if "\(type(of: v))".contains("SelectionTextField") { sel.append(v.convert(v.bounds, to: root)) } }
        print("TRIAL window \(root.bounds) key \(w.isKeyWindow) selection views \(sel.count)")
        for c in realCases {
            let id = mode + c.id
            guard let g = bench.frames[id] else { print("TRIAL \(id) no frame"); continue }
            // The title bar is in the global space and not in the content view.
            let f = g.offsetBy(dx: 0, dy: 10 - (bench.frames[mode + "plain"]?.minY ?? 10))
            // The hosting view is flipped, as is the global space.
            let at = root.convert(NSPoint(x: f.minX + 3, y: f.midY), to: nil)
            let end = root.convert(NSPoint(x: f.minX + 60, y: f.midY), to: nil)
            move(NSPoint(x: 700, y: at.y), w)
            try? await Task.sleep(for: .milliseconds(500))
            let hovers = SelectableWhenPointed.hovers, turns = SelectableWhenPointed.turns
            move(at, w)
            try? await Task.sleep(for: .milliseconds(700))
            let heard = "hovers \(SelectableWhenPointed.hovers - hovers) turns \(SelectableWhenPointed.turns - turns)"
            sel = []
            walk(root) { v in if "\(type(of: v))".contains("SelectionTextField") { sel.append(v.convert(v.bounds, to: root)) } }
            let over = sel.filter { $0.intersects(f) }.count
            let hit = names(root.hitTest(root.superview!.convert(at, from: nil)))
            NSPasteboard.general.clearContents()
            for (t, p) in [(NSEvent.EventType.leftMouseDown, at), (.leftMouseDragged, end), (.leftMouseDragged, end), (.leftMouseUp, end)] {
                if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
            }
            try? await Task.sleep(for: .milliseconds(400))
            NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
            print("TRIAL \(id): \(heard) copied [\(NSPasteboard.general.string(forType: .string)?.prefix(24) ?? "-")] selection views there \(over), frame \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)), hit \(hit)")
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
