import AppKit
import CereaCore
import SwiftUI

/// A CSV table as the Mac's own table, which stays fluid with many rows. Headers sort; with
/// `edit`, cells are typed in.
struct TableGrid: View {
    let csv: String
    /// Called with the new CSV text; nil shows the table read only.
    var edit: ((String) -> Void)? = nil
    @State private var filter = ""
    @State private var sort = GridSort()
    @State private var selected: [Int] = []

    var body: some View {
        if let table = CSVTable.parse(csv) {
            let rows = table.shown(filter: filter, column: sort.column, ascending: sort.ascending)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TextField(L("Filter rows"), text: $filter).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                    Text(L("\(rows.count) of \(table.rows.count) rows")).textFont(11).foregroundStyle(Color.inkFaint)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if edit != nil {
                        Button(L("Add Row")) { change(table) { $0.rows.append(Array(repeating: "", count: $0.header.count)) } }
                        Button(L("Delete Row")) {
                            let gone = Set(selected)
                            change(table) { table in
                                table.rows = table.rows.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
                            }
                            selected = []
                        }
                        .disabled(selected.isEmpty)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                NativeGrid(table: table, rows: Array(rows.prefix(CSVTable.shownLimit)), sort: $sort, selected: $selected,
                     set: edit == nil ? nil : { row, column, value in
                         change(table) { table in
                             guard table.rows.indices.contains(row) else { return }
                             while table.rows[row].count <= column { table.rows[row].append("") }
                             table.rows[row][column] = value
                         }
                     })
                if rows.count > CSVTable.shownLimit {
                    Text(L("Only the first \(CSVTable.shownLimit) rows are shown. Filter to find others."))
                        .textFont(11).foregroundStyle(Color.inkFaint).padding(6)
                }
                if table.rows.isEmpty {
                    Text(L("The table has no rows.")).textFont(12).foregroundStyle(Color.inkFaint).padding(8)
                }
            }
        } else {
            // What can't be read as a table is shown as it is.
            CodeTextView(text: csv)
        }
    }

    private func change(_ table: CSVTable, _ edit: (inout CSVTable) -> Void) {
        var table = table
        edit(&table)
        self.edit?(table.text())
    }
}

struct GridSort: Equatable {
    var column: Int? = nil
    var ascending = true
}

private struct NativeGrid: NSViewRepresentable {
    let table: CSVTable
    /// The rows shown, by their place in the table.
    let rows: [Int]
    @Binding var sort: GridSort
    @Binding var selected: [Int]
    var set: ((Int, Int, String) -> Void)?
    @Environment(\.textScale) private var scale

    func makeCoordinator() -> Holder { Holder(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = CopyingTable()
        view.usesAlternatingRowBackgroundColors = true
        view.allowsMultipleSelection = true
        view.allowsColumnReordering = false
        view.columnAutoresizingStyle = .noColumnAutoresizing
        view.gridStyleMask = .solidVerticalGridLineMask
        view.style = .plain
        view.delegate = context.coordinator
        view.dataSource = context.coordinator
        view.copyRows = { [weak holder = context.coordinator] in holder?.copySelection() }
        view.setAccessibilityLabel(L("Table"))
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTableView else { return }
        let holder = context.coordinator
        let old = holder.parent
        holder.parent = self
        let size = (12 * scale).rounded()
        view.rowHeight = size + 10
        if view.tableColumns.count != table.header.count || old.table.header != table.header || holder.fresh {
            holder.fresh = false
            for column in view.tableColumns.reversed() { view.removeTableColumn(column) }
            for (index, name) in table.header.enumerated() {
                let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(String(index)))
                column.title = name
                column.headerToolTip = name
                // As wide as its first rows, within limits.
                var longest = name.count
                for row in table.rows.prefix(100) where index < row.count { longest = max(longest, row[index].count) }
                column.width = min(360, max(60, CGFloat(longest) * size * 0.62 + 24))
                column.minWidth = 40
                view.addTableColumn(column)
            }
        }
        for (index, column) in view.tableColumns.enumerated() {
            let image = sort.column == index
                ? NSImage(systemSymbolName: sort.ascending ? "chevron.up" : "chevron.down",
                          accessibilityDescription: sort.ascending ? L("Sorted ascending") : L("Sorted descending"))
                : nil
            view.setIndicatorImage(image, in: column)
        }
        // Not while a cell is typed in: the field would go from under the keyboard.
        let typing = (view.window?.firstResponder as? NSTextView)?.isDescendant(of: view) == true
        guard !typing, holder.drawn?.table != table || holder.drawn?.rows != rows || holder.drawn?.scale != scale else { return }
        holder.drawn = (table, rows, scale)
        holder.reloading = true
        view.reloadData()
        // The selection is of rows of the table, wherever sorting put them.
        let chosen = Set(selected)
        view.selectRowIndexes(IndexSet(rows.indices.filter { chosen.contains(rows[$0]) }), byExtendingSelection: false)
        holder.reloading = false
    }

    @MainActor final class Holder: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
        var parent: NativeGrid
        var fresh = true
        var reloading = false
        var drawn: (table: CSVTable, rows: [Int], scale: CGFloat)? = nil

        init(_ parent: NativeGrid) { self.parent = parent }

        func numberOfRows(in tableView: NSTableView) -> Int { parent.rows.count }

        private func value(row: Int, column: Int) -> String {
            guard parent.rows.indices.contains(row), parent.table.rows.indices.contains(parent.rows[row]) else { return "" }
            let cells = parent.table.rows[parent.rows[row]]
            return column < cells.count ? cells[column] : ""
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let tableColumn, let column = Int(tableColumn.identifier.rawValue) else { return nil }
            let identifier = NSUserInterfaceItemIdentifier("cell")
            let field = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTextField ?? { () -> NSTextField in
                let field = NSTextField(string: "")
                field.identifier = identifier
                field.isBordered = false
                field.drawsBackground = false
                field.lineBreakMode = .byTruncatingTail
                field.cell?.usesSingleLineMode = false
                field.delegate = self
                return field
            }()
            let text = value(row: row, column: column)
            field.isEditable = parent.set != nil
            field.isSelectable = true
            field.font = NSFont.systemFont(ofSize: (12 * parent.scale).rounded())
            field.stringValue = text
            field.toolTip = text.count > 40 ? String(text.prefix(2000)) : nil
            field.maximumNumberOfLines = 1
            return field
        }

        func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
            guard let column = Int(tableColumn.identifier.rawValue) else { return }
            // Up, down, then as written.
            if parent.sort.column != column { parent.sort = GridSort(column: column, ascending: true) }
            else if parent.sort.ascending { parent.sort.ascending = false }
            else { parent.sort = GridSort() }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !reloading, let view = notification.object as? NSTableView else { return }
            let chosen = view.selectedRowIndexes.compactMap { parent.rows.indices.contains($0) ? parent.rows[$0] : nil }
            if chosen != parent.selected { parent.selected = chosen }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, let view = field.enclosingTable, let set = parent.set else { return }
            let row = view.row(for: field), column = view.column(for: field)
            guard row >= 0, column >= 0, parent.rows.indices.contains(row), field.stringValue != value(row: row, column: column) else { return }
            set(parent.rows[row], column, field.stringValue)
        }

        /// Return goes down a cell; with Shift or Option it starts a new line in this one.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), let view = control.enclosingTable else { return false }
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            let row = view.row(for: control), column = view.column(for: control)
            view.window?.makeFirstResponder(view)
            if row >= 0, column >= 0, row + 1 < parent.rows.count {
                view.selectRowIndexes(IndexSet(integer: row + 1), byExtendingSelection: false)
                view.scrollRowToVisible(row + 1)
                view.editColumn(column, row: row + 1, with: nil, select: true)
            }
            return true
        }

        /// The selected rows as tab-separated text, which spreadsheets take.
        func copySelection() {
            let width = parent.table.header.count
            let lines = parent.selected.compactMap { index -> String? in
                guard parent.table.rows.indices.contains(index) else { return nil }
                let cells = parent.table.rows[index]
                return (0..<width).map { column in
                    (column < cells.count ? cells[column] : "").replacingOccurrences(of: "\t", with: " ")
                        .replacingOccurrences(of: "\n", with: " ")
                }.joined(separator: "\t")
            }
            guard !lines.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        }
    }
}

private final class CopyingTable: NSTableView {
    var copyRows: () -> Void = {}
    @objc func copy(_ sender: Any?) { copyRows() }
}

private extension NSView {
    var enclosingTable: NSTableView? {
        var view = superview
        while let current = view {
            if let table = current as? NSTableView { return table }
            view = current.superview
        }
        return nil
    }
}
