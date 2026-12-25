import AppKit
import CereaCore
import Foundation

/// What the side panel holds of a chat.
enum PanelContent: Equatable {
    /// `version` nil follows the latest.
    case artifact(String, version: Int?)
    /// A file a tool made, by its name; `version` nil follows the latest.
    case file(String, version: String?)
    case attached(LiveFile)
    /// A file a coding agent showed, of a session in the folder `workspace`.
    case shown(PresentedFile, AgentRef, workspace: String)
    /// Everything the chat holds.
    case list
    /// A card that is not one of the open chat's items, as of a session.
    case loose(ArtifactState)

    /// Two versions of one artifact or file are one thing.
    func shows(sameAs other: PanelContent) -> Bool {
        switch (self, other) {
        case (.artifact(let a, _), .artifact(let b, _)): a == b
        case (.file(let a, _), .file(let b, _)): a == b
        default: self == other
        }
    }
}

@MainActor extension MacStore {
    /// The server has the calls for documents, tables, slides and file versions.
    var documentCalls: Bool { samplePanel || (pages?.revision ?? 0) >= 2 }

    func offers(_ feature: String) -> Bool { documentCalls && (samplePanel || pages?.has(feature) == true) }

    /// Shows this in the panel. An edit is saved first; where that fails the user is asked.
    func present(_ content: PanelContent?) {
        guard content != panel else { return }
        let document = editor.flatMap { $0.dirty ? $0 : nil }
        // While the field that is typed in is still there.
        fileEdit?.content.commit()
        let file = fileEdit.flatMap { $0.unsaved ? $0 : nil }
        guard document != nil || file != nil else {
            panel = content
            return
        }
        // What the answer is for: it may come after the chat or the session changed.
        let chat = selection, session = openHead?.ref
        Task {
            var saved = true
            if let document { saved = await document.save() }
            if let file { saved = await file.save() && saved }
            guard document == nil || editor === document, file == nil || fileEdit === file,
                  selection == chat, openHead?.ref == session else { return }
            if saved {
                panel = content
            } else {
                panelAfterDiscard = content
                discardAsked = true
            }
        }
    }

    func discardEdits() {
        endEditing(saving: false)
        discardAsked = false
        panel = panelAfterDiscard
        panelAfterDiscard = nil
    }

    /// The card of an artifact, in the chat or in a session.
    func show(_ card: ArtifactState) {
        let artifact = card.identifier.isEmpty ? nil : transcript.items.artifact(card.identifier)
        // By its content too: a session can name an artifact as the chat does.
        if openHead == nil, let artifact, let version = artifact.version(card.version), version.content == card.content {
            present(.artifact(artifact.identifier, version: card.version == artifact.latest.number ? nil : card.version))
        } else {
            present(.loose(card))
        }
    }

    /// A file of a message: one a tool made opens with its versions.
    func openFile(_ file: LiveFile) {
        if let ref = file.ref {
            for made in transcript.items.files {
                if let version = made.versions.first(where: { $0.versionID == ref.versionID && $0.fileID == ref.fileID }) {
                    present(.file(made.name, version: version.id == made.latest.id ? nil : version.id))
                    return
                }
            }
        }
        present(.attached(file))
    }

    func open(_ item: ChatItem) {
        switch item {
        case .artifact(let identifier): present(.artifact(identifier, version: nil))
        case .file(let name): present(.file(name, version: nil))
        }
    }
}

extension MacStore {
    /// Ends the edit in the panel. `saving` true saves it, and keeps what cannot be saved for when
    /// the document is opened again.
    func endEditing(saving: Bool) {
        // The store is the window's: all that changes it is on the main thread.
        MainActor.assumeIsolated {
            endFileEdit(saving: saving)
            guard let editor else { return }
            // While the cell it is typed in is still there.
            if saving { editor.takePending() }
            self.editor = nil
            discardAsked = false
            if saving {
                let left = unsavedEdits.leave(editor)
                Task { @MainActor in
                    if !(await left.value) {
                        hint = L("Your edits couldn't be saved. They are kept until you open the document again.")
                    } else if editor.pictureProblem != nil {
                        hint = L("A picture could not be added to the document.")
                    }
                }
            } else {
                editor.pending = nil
                Task { @MainActor in _ = await editor.close(saving: false) }
            }
        }
    }

    /// The same for a changed file.
    @MainActor private func endFileEdit(saving: Bool) {
        guard let edit = fileEdit else { return }
        if saving { edit.content.commit() }
        fileEdit = nil
        discardAsked = false
        if !saving { return edit.discard() }
        guard edit.unsaved else { return }
        let left = unsavedEdits.leave(edit)
        Task { @MainActor in
            if !(await left.value) {
                hint = L("Your changes to the PDF couldn't be saved. They are kept until you open the file again.")
            }
        }
    }

    /// "Stop editing": what is not saved is thrown away.
    @MainActor func stopFileEdit() { endFileEdit(saving: false) }

    /// An edit kept for the document now shown goes on.
    func resumeEditing() {
        MainActor.assumeIsolated {
            resumeFileEdit()
            guard editor == nil, case .artifact(let identifier, nil)? = panel, let chat = transcript.chat,
                  let context = pages,
                  let kept = unsavedEdits.take(conversation: chat, identifier: identifier, context: context) else { return }
            editor = kept
            kept.start()
        }
    }

    @MainActor private func resumeFileEdit() {
        let name: String? = switch panel {
        case .file(let name, nil)?: name
        case .attached(let file)?: file.name
        default: nil
        }
        guard fileEdit == nil, let name, let chat = transcript.chat, let context = pages else { return }
        fileEdit = unsavedEdits.takeFile(conversation: chat, name: name, context: context)
    }

    /// The same account signed in again: the edit on screen, those kept and the files with typed
    /// words are saved with the new sign-in.
    @MainActor func rebindEdits(_ context: PageContext) {
        editor?.rebind(context)
        fileEdit?.rebind(context)
        unsavedEdits.rebind(context)
        code.rebindFiles(context)
    }

    /// Edits of documents, and of files on a computer.
    @MainActor var hasUnsavedEdits: Bool {
        editor?.dirty == true || fileEdit?.unsaved == true || unsavedEdits.hasUnsaved || code.hasUnsavedFiles
    }

    @MainActor func discardAllEdits() {
        unsavedEdits.discardAll()
        code.discardFiles()
        endEditing(saving: false)
    }

    /// Before something that would lose edits: saves them, and asks when that fails. False when
    /// the user would rather not go on. `keeping`: what comes next can be given up, so what could
    /// not be saved stays.
    @MainActor func settleEdits(goOn: String, keeping: Bool = false) async -> Bool {
        guard hasUnsavedEdits else { return true }
        let saving = Task { @MainActor () -> Bool in
            var saved = true
            if let editor, editor.dirty { saved = await editor.save() }
            if let fileEdit, fileEdit.unsaved { saved = await fileEdit.save() && saved }
            let others = await unsavedEdits.saveAll()
            let files = await code.saveFiles()
            return saved && others && files
        }
        // A server that does not answer does not hold this up for ever.
        let patience = Task {
            try? await Task.sleep(for: .seconds(10))
            saving.cancel()
        }
        let saved = await saving.value
        patience.cancel()
        if saved { return true }
        let alert = NSAlert()
        alert.messageText = L("Your edits couldn't be saved.")
        alert.informativeText = keeping ? L("If you sign in as another user, they are lost.")
            : L("If you go on, they are lost.")
        alert.addButton(withTitle: L("Cancel"))
        alert.addButton(withTitle: goOn).hasDestructiveAction = true
        guard await answer(alert) == .alertSecondButtonReturn else { return false }
        if !keeping { discardAllEdits() }
        return true
    }

    /// Asks without holding the main actor, so that replies and the editor's heartbeats go on: on
    /// the window as a sheet, or in a dialog of its own where there is none. Also while the app
    /// waits to quit.
    @MainActor private func answer(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        // A hidden app would ask where nobody sees it.
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        let window = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 }
            .first { $0.isVisible && $0.canBecomeMain && $0.attachedSheet == nil && $0.sheetParent == nil }
        return await withCheckedContinuation { (waiting: CheckedContinuation<NSApplication.ModalResponse, Never>) in
            if let window {
                alert.beginSheetModal(for: window) { waiting.resume(returning: $0) }
            } else {
                // Run from the run loop, not from a task of the main actor's: it would stop the others.
                RunLoop.main.perform(inModes: [.common]) {
                    MainActor.assumeIsolated { waiting.resume(returning: alert.runModal()) }
                }
            }
        }
    }

    /// The panel's item, when it is one of the chat's.
    var panelItem: ChatItem? {
        switch panel {
        case .artifact(let identifier, _): .artifact(identifier)
        case .file(let name, _): .file(name)
        default: nil
        }
    }

    /// A new artifact opens beside the chat while it is written, as on the web: not over an edit,
    /// a session, a page or the link just made for another one, and not where it would cover the chat.
    func openNewArtifact() {
        let allowed = editor == nil && fileEdit == nil && page == nil && sharing == nil && openHead == nil && besideHead == nil && roomForPanel
        if let identifier = autoOpen.next(transcript.items, allowed: allowed) {
            panel = .artifact(identifier, version: nil)
        }
    }
}
