import SwiftUI

/// A pane with a panel at its trailing side, whose edge can be dragged. Where there is no room for
/// both, the panel covers the pane: it has its own button to close it.
///
/// Not `.inspector`: inside a split view's detail it gives the window a wider least size than it has,
/// also while closed, so that small windows cut their content off at both sides.
struct SidePanel<Pane: View, Panel: View>: View {
    let shown: Bool
    @ViewBuilder let pane: Pane
    @ViewBuilder let panel: Panel
    @AppStorage("sidePanelWidth", store: AppDefaults.current) private var width = 420.0
    @State private var before: Double?
    @State private var pointing = false
    @Environment(\.layoutDirection) private var direction

    private let leastPanel = 300.0, mostPanel = 760.0, leastPane = 320.0

    var body: some View {
        GeometryReader { room in
            let total = room.size.width
            let covers = shown && total < leastPane + leastPanel
            let side = min(max(width, leastPanel), mostPanel, max(leastPanel, total - leastPane))
            pane
                .frame(width: shown && !covers ? total - side : total)
                .frame(width: total, height: room.size.height, alignment: .leading)
                // Neither the pointer nor the keyboard reaches what can't be seen. The message field gives
                // the keyboard up by itself when disabled (`ComposerTextView`).
                .disabled(covers)
                .accessibilityHidden(covers)
                .overlay(alignment: .trailing) {
                    if shown {
                        panel
                            .frame(width: covers ? total : side, height: room.size.height)
                            .overlay(alignment: .leading) { if !covers { edge(side) } }
                    }
                }
        }
    }

    /// The pointer over the edge; put back once, also when the panel goes from under it.
    private func point(_ over: Bool) {
        guard over != pointing else { return }
        pointing = over
        if over { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
    }

    private func edge(_ side: Double) -> some View {
        Rectangle().fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(width: 9)
            .contentShape(Rectangle())
            .onHover { point($0) }
            .onDisappear {
                point(false)
                before = nil
            }
            // Of the window: the edge moves under the pointer.
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let start = before ?? side
                    before = start
                    let wider = direction == .rightToLeft ? drag.translation.width : -drag.translation.width
                    width = min(max(start + wider, leastPanel), mostPanel)
                }
                .onEnded { _ in before = nil })
            .offset(x: direction == .rightToLeft ? 4 : -4)
            .accessibilityHidden(true)
    }
}
