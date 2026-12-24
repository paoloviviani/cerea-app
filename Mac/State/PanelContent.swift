import CereaCore
import Foundation

/// What the side panel holds of a chat.
enum PanelContent: Equatable {
    /// `version` nil follows the latest.
    case artifact(String, version: Int?)
    /// A file a tool made, by its name; `version` nil follows the latest.
    case file(String, version: String?)
    case attached(LiveFile)
    /// Everything the chat holds.
    case list
    /// A card that is not one of the open chat's items, as of a session.
    case loose(ArtifactState)
}

@MainActor extension MacStore {
    /// The server has the calls for documents, tables, slides and file versions.
    var documentCalls: Bool { samplePanel || (pages?.revision ?? 0) >= 2 }

    func offers(_ feature: String) -> Bool { documentCalls && (samplePanel || pages?.has(feature) == true) }

    /// Shows this in the panel. An edit is saved first; where that fails the user is asked.
    func present(_ content: PanelContent?) {
        guard content != panel else { return }
        guard let editor, editor.dirty else {
            panel = content
            return
        }
        Task {
            if await editor.save() {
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
    func endEditing(saving: Bool) {
        guard let editor else { return }
        self.editor = nil
        Task { @MainActor in
            guard !(await editor.close(saving: saving)) else { return }
            _ = await editor.close(saving: false)
            hint = L("Your last edits weren't saved.")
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
    /// a session or a page, and not where it would cover the chat.
    func openNewArtifact() {
        let allowed = editor == nil && page == nil && openHead == nil && besideHead == nil && roomForPanel
        if let identifier = autoOpen.next(transcript.items, allowed: allowed) {
            panel = .artifact(identifier, version: nil)
        }
    }
}
