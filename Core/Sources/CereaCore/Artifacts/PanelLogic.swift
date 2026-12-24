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
