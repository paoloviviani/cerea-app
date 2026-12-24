import AppKit
import CereaCore
import SwiftUI

/// A document or a table while the user edits it. Saving makes a new version.
struct EditPane: View {
    let store: MacStore
    @Bindable var editor: DocumentEditor
    /// The newest version of the chat, which the assistant may have written meanwhile.
    let latest: ArtifactVersion
    @State private var preview = false
    @State private var confirmCancel = false

    private var locked: Bool { editor.state == .locked }
    private var saving: Bool { editor.state == .saving }

    var body: some View {
        VStack(spacing: 0) {
            Flow(spacing: 8) {
                if editor.kind == .markdown {
                    Picker(L("View"), selection: $preview) {
                        Text(L("Write")).tag(false)
                        Text(L("Preview")).tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Button(L("Save")) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    Task { await editor.save() }
                }
                    .disabled(!editor.dirty || saving || editor.state == .conflict)
                    .keyboardShortcut("s", modifiers: .command)
                Button(L("Done")) { done() }.disabled(saving || editor.state == .conflict)
                Button(L("Cancel")) { if editor.dirty { confirmCancel = true } else { store.endEditing(saving: false) } }
                Text(saving ? L("Saving…") : editor.dirty ? L("Not saved") : L("Saved"))
                    .textFont(11).foregroundStyle(Color.inkFaint).fixedSize().frame(height: 22)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            notes
            Divider()
            text.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: latest) { _, latest in editor.follow(latest) }
        .onAppear { editor.follow(latest) }
        .confirmationDialog(L("Discard your edits?"), isPresented: $confirmCancel) {
            Button(L("Discard"), role: .destructive) { store.endEditing(saving: false) }
        } message: {
            Text(L("What you saved before stays."))
        }
    }

    @ViewBuilder private var notes: some View {
        switch editor.state {
        case .locked:
            PanelNote(text: L("The assistant is writing. You can edit again when it has finished."), symbol: "lock")
        case .conflict:
            PanelNote(text: L("This was changed while you were editing."), symbol: "exclamationmark.triangle") {
                Button(L("Keep My Text")) { editor.keepMine(on: latest) }.controlSize(.small)
                    .disabled(latest.number <= editor.base || !latest.complete)
                Button(L("Take the New Version")) {
                    editor.keepMine(on: latest)
                    editor.text = latest.content
                }
                .controlSize(.small)
                .disabled(latest.number <= editor.base || !latest.complete)
            }
        case .failed(let problem):
            PanelNote(text: L("Not saved: \(LiveMapping.words(problem))"), symbol: "exclamationmark.triangle") {
                Button(L("Try Again")) { Task { await editor.save() } }.controlSize(.small)
            }
        default: EmptyView()
        }
    }

    @ViewBuilder private var text: some View {
        if editor.kind == .table {
            TableGrid(csv: editor.text, edit: locked ? nil : { editor.text = $0 })
        } else if preview {
            ScrollView {
                MarkdownText(text: editor.text).frame(maxWidth: Metrics.column, alignment: .leading)
                    .padding(20).frame(maxWidth: .infinity)
            }
        } else {
            TextEditor(text: $editor.text)
                .textFont(13, design: .monospaced)
                .scrollContentBackground(.hidden)
                .padding(8)
                .disabled(locked)
                .accessibilityLabel(L("Document source"))
        }
    }

    private func done() {
        // A cell still being typed in is taken first.
        NSApp.keyWindow?.makeFirstResponder(nil)
        Task {
            if await editor.save() { store.endEditing(saving: true) }
        }
    }
}
