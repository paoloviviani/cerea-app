#if os(macOS) || os(Linux)
import Foundation

extension Account {
    func fetchThumbnails(_ messages: [LiveMessage]) {
        for message in messages {
            for case .images(let images) in message.blocks {
                for image in images where image.thumbnail == nil {
                    guard let ref = image.ref, thumbnailsAsked.insert(ref.versionID).inserted else { continue }
                    Task { [weak self] in
                        guard let self else { return }
                        // Kept by the client in the same cache, under its own key too.
                        let cache = ByteCache(limit: 4 << 20)
                        switch await attempt({
                            try await self.client.thumbnail(ref, size: .medium, contentKey: ref.versionID, cache: cache)
                        }) {
                        case .success(let data):
                            thumbnails[ref.versionID] = data
                            changed()
                        case .failure: break
                        case nil: thumbnailsAsked.remove(ref.versionID)
                        }
                    }
                }
            }
        }
    }

    /// Downloads one version to `destination`; false when it could not.
    func download(_ ref: FileVersionRef, to destination: URL, what: LiveNotice.What) async -> Bool {
        switch await attempt({ try await self.client.download(ref, to: destination) }) {
        case .success: return true
        case .failure(let error):
            engine.show(what, engine.problem(error))
            return false
        case nil: return false
        }
    }
}

extension ChatEngine {
    /// A name from the server, as one safe file name.
    public nonisolated static func fileName(_ name: String) -> String {
        var out = String(name.map { "/\\:".contains($0) || $0.isNewline ? "_" : $0 })
            .filter { $0.unicodeScalars.allSatisfy { $0.value >= 32 && $0.properties.generalCategory != .format } }
        while out.hasPrefix(".") { out.removeFirst() }
        out = String(out.suffix(120))
        return out.isEmpty ? "file" : out
    }

    /// The file, downloaded into the app's own private folder, ready to be opened.
    public func fetch(_ file: LiveFile) async -> URL? {
        guard let account, let ref = file.ref else { return nil }
        let folder = URL(fileURLWithPath: env.downloads).appendingPathComponent(Self.fileName(ref.versionID))
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let destination = folder.appendingPathComponent(Self.fileName(file.name))
        return await account.download(ref, to: destination, what: .open) ? destination : nil
    }

    /// Saves the file where the user chose.
    public func save(_ file: LiveFile, to destination: URL) async -> Bool {
        guard let account, let ref = file.ref else { return false }
        return await account.download(ref, to: destination, what: .download)
    }
}
#endif
