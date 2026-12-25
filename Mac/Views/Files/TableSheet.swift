import CereaCore
import SwiftUI

/// A table of a document while it is edited as a grid.
struct TableDraft: Identifiable {
    let id = UUID()
    let table: MarkdownTable
}

/// The grid: cells to type in, rows and columns to add and take away. The first row is the header.
struct TableSheet: View {
    let draft: TableDraft
    /// The cells, and for each column which one of the old table it was.
    let done: ([[String]], [Int?]) -> Void
    let cancel: () -> Void
    @State private var rows: [Row]
    @State private var columns: [Column]

    private struct Column: Identifiable { let id = UUID(); var from: Int? }
    private struct Row: Identifiable { let id = UUID(); var cells: [UUID: String] }

    init(draft: TableDraft, done: @escaping ([[String]], [Int?]) -> Void, cancel: @escaping () -> Void) {
        self.draft = draft
        self.done = done
        self.cancel = cancel
        let columns = (0..<draft.table.columns).map { Column(from: $0) }
        _columns = State(initialValue: columns)
        _rows = State(initialValue: draft.table.cells.map { cells in
            Row(cells: Dictionary(uniqueKeysWithValues: zip(columns.map(\.id), cells)))
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Edit Table")).textFont(15, .semibold).accessibilityAddTraits(.isHeader)
            ScrollView([.horizontal, .vertical]) {
                Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                    GridRow {
                        ForEach(columns) { column in
                            removeButton(L("Delete Column")) { columns.removeAll { $0.id == column.id } }
                                .disabled(columns.count < 2)
                        }
                    }
                    ForEach($rows) { $row in
                        GridRow {
                            ForEach(columns) { column in
                                TextField("", text: Binding(
                                    get: { row.cells[column.id] ?? "" }, set: { row.cells[column.id] = $0 }))
                                    .textFieldStyle(.roundedBorder).frame(width: 150)
                                    .font(row.id == rows.first?.id ? .body.bold() : .body)
                                    .accessibilityLabel(L("Cell"))
                            }
                            removeButton(L("Delete Row")) { rows.removeAll { $0.id == row.id } }
                                .opacity(row.id == rows.first?.id ? 0 : 1)
                                .disabled(row.id == rows.first?.id)
                        }
                    }
                }
                .padding(2)
            }
            HStack(spacing: 8) {
                Button(L("Add Row")) { rows.append(Row(cells: [:])) }
                Button(L("Add Column")) { columns.append(Column(from: nil)) }
                Spacer(minLength: 0)
                Button(L("Cancel"), action: cancel).keyboardShortcut(.cancelAction)
                Button(L("Done")) {
                    done(rows.map { row in columns.map { row.cells[$0.id] ?? "" } }, columns.map(\.from))
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 600, maxWidth: 900, minHeight: 260, idealHeight: 420, maxHeight: 700)
    }

    private func removeButton(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "minus.circle").foregroundStyle(Color.inkFaint)
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}
