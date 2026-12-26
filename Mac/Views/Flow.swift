import SwiftUI

/// Lays views out in rows, wrapping like words.
struct Flow: Layout {
    var spacing: CGFloat = 6
    var alignment: HorizontalAlignment = .leading

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(index: Int, size: CGSize)]] = [[]]
        var x: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x + size.width > width + 0.5 && !rows[rows.count - 1].isEmpty { rows.append([]); x = 0 }
            rows[rows.count - 1].append((index, size))
            x += size.width + spacing
        }
        return rows
    }

    private func width(of row: [(index: Int, size: CGSize)]) -> CGFloat {
        row.reduce(0) { $0 + $1.size.width } + spacing * CGFloat(max(0, row.count - 1))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = rows(subviews, width: proposal.width ?? .infinity)
        let height = all.reduce(0) { $0 + ($1.map(\.size.height).max() ?? 0) } + spacing * CGFloat(max(0, all.count - 1))
        return CGSize(width: all.map(width(of:)).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            let spare = bounds.width - width(of: row)
            var x = bounds.minX + (alignment == .center ? spare / 2 : alignment == .trailing ? spare : 0)
            let tall = row.map(\.size.height).max() ?? 0
            for item in row {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (tall - item.size.height) / 2),
                                           proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += tall + spacing
        }
    }
}

/// Lets a view be as wide as it wants up to `cap`, and wraps it beyond that. A plain `maxWidth`
/// frame cuts text off instead, inside a sideways scroll view.
struct Capped: Layout {
    var cap: CGFloat

    private func fit(_ view: LayoutSubview) -> CGSize {
        #if DEBUG
        LayoutCount.cells += 1
        #endif
        let ideal = view.sizeThatFits(.unspecified)
        guard ideal.width > cap else { return ideal }
        return view.sizeThatFits(ProposedViewSize(width: cap, height: nil))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first.map(fit) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// The cells of a table, row by row: each column as wide as its widest cell, each row as high as its
/// highest. Not a `Grid`: with cells that fill their row it shares the height out evenly, so that a
/// row of one line gets more than it needs and the last one is cut.
struct TableLayout: Layout {
    let columns: Int

    struct Sizes {
        var widths: [CGFloat] = []
        var heights: [CGFloat] = []
    }

    func makeCache(subviews: Subviews) -> Sizes? { nil }
    func updateCache(_ cache: inout Sizes?, subviews: Subviews) { cache = nil }

    private func sizes(_ subviews: Subviews, _ cache: inout Sizes?) -> Sizes {
        if let cache { return cache }
        guard columns > 0 else { return Sizes() }
        #if DEBUG
        LayoutCount.tables += 1
        #endif
        var out = Sizes(widths: Array(repeating: 0, count: columns),
                        heights: Array(repeating: 0, count: (subviews.count + columns - 1) / columns))
        for (index, cell) in subviews.enumerated() {
            let size = cell.sizeThatFits(.unspecified)
            out.widths[index % columns] = max(out.widths[index % columns], size.width)
            out.heights[index / columns] = max(out.heights[index / columns], size.height)
        }
        cache = out
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Sizes?) -> CGSize {
        let sizes = sizes(subviews, &cache)
        return CGSize(width: sizes.widths.reduce(0, +), height: sizes.heights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Sizes?) {
        let sizes = sizes(subviews, &cache)
        var y = bounds.minY
        for (row, height) in sizes.heights.enumerated() {
            var x = bounds.minX
            for (column, width) in sizes.widths.enumerated() {
                let index = row * columns + column
                guard index < subviews.count else { return }
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: height))
                x += width
            }
            y += height
        }
    }
}

#if DEBUG
enum LayoutCount {
    nonisolated(unsafe) static var tables = 0
    nonisolated(unsafe) static var cells = 0
    nonisolated(unsafe) static var stacks = 0
}

/// Counts how often what is in it is measured, and at which widths.
struct CountedLayout: Layout {
    nonisolated(unsafe) static var widths: [String] = []
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        LayoutCount.stacks += 1
        Self.widths.append(proposal.width.map { "\(Int(min($0, 99999)))" } ?? "ideal")
        return subviews.first?.sizeThatFits(proposal) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
#endif
