import Foundation

extension ChatItems {
    /// The item `offset` places from this one, as the panel's previous and next go.
    public func item(_ item: ChatItem, moved offset: Int) -> ChatItem? {
        guard let at = order.firstIndex(of: item), order.indices.contains(at + offset) else { return nil }
        return order[at + offset]
    }

    /// The last version of an artifact that is not deleted or being written, to edit on.
    public func editable(_ identifier: String) -> ArtifactVersion? {
        guard whole, let latest = artifact(identifier)?.latest, latest.complete, !latest.deleted, !latest.partial,
              latest.type == .markdown || latest.type == .table else { return nil }
        return latest
    }
}

/// A new artifact version opens the panel when it starts to be written: once for each version, so
/// that one the user closed stays closed.
public struct AutoOpen: Sendable {
    private var seen: Set<String> = []
    public init() {}

    /// The artifact to open now. A version counts as seen also when opening is not `allowed`.
    public mutating func next(_ items: ChatItems, allowed: Bool) -> String? {
        var found: String? = nil
        for artifact in items.artifacts.artifacts where !artifact.versions.isEmpty && !artifact.latest.complete {
            if seen.insert(artifact.identifier + "#\(artifact.latest.number)").inserted, allowed { found = artifact.identifier }
        }
        return found
    }
}

extension MadeVersion {
    /// As a file of a message, to open and save. Without ids, or gone, it can only be named.
    public func file(named name: String, conversation: String) -> LiveFile {
        var live = LiveFile(id: id, name: name, mime: FileKind.mime(of: name), size: size)
        live.withheld = withheld
        if let fileID, let versionID, kept, !withheld {
            live.ref = FileVersionRef(conversationID: conversation, fileID: fileID, versionID: versionID)
        }
        return live
    }
}

extension Artifact {
    /// One version of its own, for a card that is not one of a chat's items.
    public static func loose(kind: String, title: String, language: String?, content: String, complete: Bool) -> Artifact {
        Artifact(identifier: "", versions: [ArtifactVersion(type: .normalize(kind), title: title, language: language,
                                                            content: content, complete: complete, change: .create,
                                                            number: 1, messageID: "")])
    }
}

extension MadeFile {
    /// With the versions as the server lists them in place of those the messages name; one the
    /// list does not have stays.
    public func listed(by file: ConversationFile) -> MadeFile {
        guard !file.versions.isEmpty else { return self }
        let known = Set(file.versions.map(\.id))
        let listed = file.versions.map { version in
            MadeVersion(id: version.id, fileID: file.id, versionID: version.id, size: version.size,
                        messageID: version.messageId ?? "")
        }
        return MadeFile(name: name, versions: versions.filter { !known.contains($0.id) && $0.versionID == nil } + listed)
    }
}

extension LiveFile {
    /// For sample screens and files that only have a name.
    public init(named id: String, name: String, size: Int? = nil, ref: FileVersionRef? = nil) {
        self.init(id: id, name: name, mime: FileKind.mime(of: name), size: size)
        self.ref = ref
    }
}
