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

    private var locked: Bool { editor.held || editor.state == .locked }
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
                    .disabled(!editor.dirty || saving || locked || editor.state == .conflict)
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
        // Nothing is typed into while it is locked.
        .onChange(of: locked) { _, locked in if locked { NSApp.keyWindow?.makeFirstResponder(nil) } }
        .onAppear { editor.follow(latest) }
        .confirmationDialog(L("Discard your edits?"), isPresented: $confirmCancel) {
            Button(L("Discard"), role: .destructive) { store.endEditing(saving: false) }
        } message: {
            Text(L("What you saved before stays."))
        }
    }

    @ViewBuilder private var notes: some View {
        switch editor.state {
        case .conflict:
            PanelNote(text: L("This was changed while you were editing."), symbol: "exclamationmark.triangle") {
                copyMine
                Button(L("Keep My Text")) { editor.keepMine(on: latest) }.controlSize(.small)
                    .disabled(locked || latest.number <= editor.base || !latest.complete)
                Button(L("Take the New Version")) {
                    editor.keepMine(on: latest)
                    editor.text = latest.content
                }
                .controlSize(.small)
                .disabled(locked || latest.number <= editor.base || !latest.complete)
            }
        case .failed(let problem):
            PanelNote(text: L("Not saved: \(LiveMapping.words(problem))"), symbol: "exclamationmark.triangle") {
                copyMine
                Button(L("Try Again")) { Task { await editor.save() } }.controlSize(.small)
            }
        default: EmptyView()
        }
        if locked {
            PanelNote(text: L("The assistant is writing. You can edit again when it has finished."), symbol: "lock")
        }
    }

    private var copyMine: some View {
        Button(L("Copy My Text")) {
            editor.takePending()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(editor.text, forType: .string)
        }
        .controlSize(.small)
    }

    @ViewBuilder private var text: some View {
        if editor.kind == .table {
            TableGrid(csv: editor.text, edit: locked ? nil : { editor.text = $0 }, typing: { editor.pending = $0 })
        } else if preview {
            ScrollView {
                MarkdownText(text: editor.text).frame(maxWidth: Metrics.column, alignment: .leading)
                    .padding(20).frame(maxWidth: .infinity)
            }
        } else {
            // Not SwiftUI's TextEditor, which makes curly quotes and long dashes of what is typed.
            CodeTextView(text: editor.text, language: "markdown", wrap: true,
                         edit: locked ? nil : { editor.text = $0 })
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
