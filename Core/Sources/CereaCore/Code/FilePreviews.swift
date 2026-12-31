#if os(macOS) || os(Linux)
import Foundation

/// Which files are drawn by macOS, going by their names. macOS has no way to ask what Quick Look can
/// draw: for a file it does not know it shows an icon, so what it knows is listed.
public enum MacPreview {
    private static let quickLook: Set<String> = [
        "rtf", "rtfd", "pages", "numbers", "key",
        "mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "mp4", "m4v", "mov",
        "ttf", "otf", "ttc", "usdz", "usd", "usda", "usdc", "obj", "stl",
        "psd", "icns", "ico", "tga", "exr", "hdr", "dng", "cr2", "cr3", "nef", "arw", "orf", "raf", "rw2",
    ]
    private static let own: Set<String> = [
        "pdf", "png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "tiff", "tif", "avif",
    ]

    public static func quickLooks(_ name: String) -> Bool {
        OfficePreview.makes(name) || quickLook.contains(PresentedFile.ending(name))
    }

    /// Of a file that is not text: whether the app or Quick Look draws it.
    public static func draws(_ name: String) -> Bool { own.contains(PresentedFile.ending(name)) || quickLooks(name) }
}

extension CodeFilesModel {
    /// The largest file fetched to be looked at, as for a file an agent showed.
    public static let previewLimit = ShownFileModel.previewLimit

    /// Fetches an open file into a folder of its own, for the views that draw one. The caller removes
    /// the folder. Nothing is left behind when it fails.
    public func fetchPreview(_ path: String) async -> Result<URL, CodeProblem>? {
        // A name from the computer: used only when it is a plain file name.
        let name = (path as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", name != "/" else { return .failure(.other) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cerea-shown-" + UUID().uuidString)
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return .failure(.other) }
        let failed = await fetch(path, to: url)
        // It may have grown since it was read, or the screen may be gone.
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
        if failed == nil, !Task.isCancelled, let size, size <= Self.previewLimit { return .success(url) }
        try? FileManager.default.removeItem(at: folder)
        return Task.isCancelled ? nil : .failure(failed ?? .other)
    }
}
#endif
