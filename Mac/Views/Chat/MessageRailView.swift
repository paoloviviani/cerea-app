import AppKit
import CereaCore
import SwiftUI

/// Which mark of the rail is the current one: the turn being read, or the one just jumped to.
/// Only the rail watches it, so that scrolling redraws nothing else.
@MainActor
@Observable
final class RailTracker {
    /// The mark at the reading line; nil while the view follows the end, which is the last one.
    var reading: String?
    /// The mark jumped to, kept until the user moves the view or it follows the end again.
    var jumped: String?

    @ObservationIgnored var ids: [String] = []
    @ObservationIgnored private var anchors: [String: WeakRailAnchor] = [:]
    @ObservationIgnored private var due = false
    @ObservationIgnored private var followed = true

    func add(_ anchor: RailAnchorView) { anchors[anchor.id] = WeakRailAnchor(view: anchor) }
    func remove(_ anchor: RailAnchorView) {
        if anchors[anchor.id]?.view === anchor { anchors[anchor.id] = nil }
    }

    func userMoved() {
        if jumped != nil { jumped = nil }
    }

    /// The view moved. Measured once at the end of the turn of the run loop.
    func moved(in document: NSView?, visible: CGRect, following: Bool) {
        if following && !followed { userMoved() }
        followed = following
        guard !due else { return }
        due = true
        DispatchQueue.main.async { [weak self, weak document] in
            self?.due = false
            if let document { self?.measure(document, visible: visible, following: following) }
        }
    }

    private func measure(_ document: NSView, visible: CGRect, following: Bool) {
        var found: String?
        if !following {
            var drawn: [(id: String, top: Double)] = []
            let height = document.bounds.height
            for (id, held) in anchors {
                guard let view = held.view, view.window != nil else { continue }
                let frame = view.convert(view.bounds, to: document)
                drawn.append((id, Double(document.isFlipped ? frame.minY : height - frame.maxY)))
            }
            let top = document.isFlipped ? visible.minY : height - visible.maxY
            // At the end there is nothing left to scroll up to the reading line.
            let atEnd = top + visible.height >= height - 2
            let line = Double(top + (atEnd ? visible.height : visible.height / 3))
            found = MessageRail.current(ticks: ids, drawn: drawn, line: line).map { ids[$0] }
        }
        if found != reading { reading = found }
    }
}

private struct WeakRailAnchor {
    weak var view: RailAnchorView?
}

/// Lies behind a message the user wrote and tells the rail where it is.
struct RailAnchor: NSViewRepresentable {
    let id: String
    let tracker: RailTracker

    func makeNSView(context: Context) -> RailAnchorView { RailAnchorView(id: id, tracker: tracker) }
    func updateNSView(_ view: RailAnchorView, context: Context) {}
}

final class RailAnchorView: NSView {
    let id: String
    private weak var tracker: RailTracker?

    init(id: String, tracker: RailTracker) {
        self.id = id
        self.tracker = tracker
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { tracker?.add(self) } else { tracker?.remove(self) }
    }
}

/// A thin rail at the right edge of a long chat, one mark per message the user wrote. Pointing at a
/// mark shows its message and the start of the answer; a click goes there. With the keyboard the
/// arrows move along it, Return goes there and Escape closes the preview.
struct MessageRailView: View {
    let ticks: [RailTick]
    let tracker: RailTracker
    let answer: (String) -> String
    let jump: (String) -> Void
    /// The mark whose preview is shown, for pictures.
    var shownAtStart: Int? = nil

    @State private var hovered: Int? = nil
    @State private var keyed: Int? = nil
    @FocusState private var focused: Bool

    private static let width: CGFloat = 20

    private var current: Int {
        let wanted = tracker.jumped ?? tracker.reading
        return ticks.firstIndex { $0.id == wanted } ?? ticks.count - 1
    }
    private var previewed: Int? {
        let found = hovered ?? (focused ? keyed : nil) ?? shownAtStart
        return found.flatMap { ticks.indices.contains($0) ? $0 : nil }
    }

    var body: some View {
        GeometryReader { space in
            let room = Double(space.size.height) - 24
            if ticks.count >= MessageRail.minimum && room >= 100 {
                rail(MessageRail.fit(count: ticks.count, available: room), in: space.size)
            }
        }
        // Only as wide as the marks: the preview stands out of it.
        .frame(width: Self.width)
        .onChange(of: ticks.map(\.id), initial: true) { _, ids in
            tracker.ids = ids
            hovered = nil
            keyed = nil
        }
    }

    private func rail(_ fit: (height: Double, scrolls: Bool), in size: CGSize) -> some View {
        let height = CGFloat(fit.height)
        let list = fit.scrolls ? size.height - 24 : height * CGFloat(ticks.count)
        let top = (size.height - list) / 2
        return marks(height: height, scrolls: fit.scrolls)
            .frame(width: Self.width, height: list)
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.brandSolid, lineWidth: focused ? 1.5 : 0))
            .onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.home) { move(-ticks.count) }
            .onKeyPress(.end) { move(ticks.count) }
            .onKeyPress(.return) { choose() }
            .onKeyPress(.space) { choose() }
            .onKeyPress(.escape) { close() }
            .onChange(of: focused) { _, on in keyed = on ? current : nil }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("Your messages"))
            .frame(width: Self.width, height: size.height)
            .overlay(alignment: .topTrailing) { preview(height: height, top: top, size: size, scrolls: fit.scrolls) }
    }

    @ViewBuilder private func marks(height: CGFloat, scrolls: Bool) -> some View {
        if scrolls {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) { column(height) }
                    .onChange(of: keyed ?? current, initial: true) { _, at in
                        if ticks.indices.contains(at) { proxy.scrollTo(ticks[at].id) }
                    }
            }
        } else {
            column(height)
        }
    }

    private func column(_ height: CGFloat) -> some View {
        let now = current
        return VStack(spacing: 0) {
            ForEach(Array(ticks.enumerated()), id: \.element.id) { index, tick in
                mark(index, tick, current: index == now, height: height)
            }
        }
    }

    private func mark(_ index: Int, _ tick: RailTick, current: Bool, height: CGFloat) -> some View {
        let label = MessageRail.label(tick.question)
        return Button { jump(tick.id) } label: {
            Capsule().fill(colour(index, current: current))
                .frame(width: length(index, current: current), height: 2)
                .frame(width: Self.width, height: height, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { inside in
            if inside { hovered = index } else if hovered == index { hovered = nil }
        }
        .accessibilityLabel(L("Go to: \(label)"))
        .accessibilityAddTraits(current ? .isSelected : [])
        .id(tick.id)
    }

    private func length(_ index: Int, current: Bool) -> CGFloat {
        let away = previewed.map { abs(index - $0) } ?? 3
        if away == 0 { return 18 }
        if away == 1 { return 14 }
        if away == 2 { return 11 }
        return current ? 13 : 8
    }

    private func colour(_ index: Int, current: Bool) -> Color {
        if previewed == index { return .ink }
        return current ? .brandSolid : .inkFaint
    }

    @ViewBuilder private func preview(height: CGFloat, top: CGFloat, size: CGSize, scrolls: Bool) -> some View {
        if let index = previewed {
            // A rail that scrolls does not say where its mark is: the card stands in the middle.
            let middle = scrolls ? size.height / 2 : top + height * (CGFloat(index) + 0.5)
            let y = max(8, min(middle - 50, size.height - 150))
            RailPreview(question: ticks[index].question, answer: answer(ticks[index].id))
                .offset(x: -(Self.width + 8), y: y)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let at = (keyed ?? current) + step
        keyed = max(0, min(at, ticks.count - 1))
        hovered = nil
        return .handled
    }

    private func choose() -> KeyPress.Result {
        let at = keyed ?? current
        guard ticks.indices.contains(at) else { return .ignored }
        jump(ticks[at].id)
        return .handled
    }

    private func close() -> KeyPress.Result {
        guard previewed != nil else { return .ignored }
        keyed = nil
        hovered = nil
        return .handled
    }
}

private struct RailPreview: View {
    let question: String
    let answer: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: question).textFont(12, .semibold).foregroundStyle(Color.ink).lineLimit(3)
            if !answer.isEmpty {
                Text(verbatim: answer).textFont(12).foregroundStyle(Color.inkMuted).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .frame(width: 300)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(Color.line))
        .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
    }
}
