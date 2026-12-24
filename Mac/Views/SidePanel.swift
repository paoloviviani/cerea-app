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

    private func edge(_ side: Double) -> some View {
        Divider()
            .frame(width: 9)
            .contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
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
