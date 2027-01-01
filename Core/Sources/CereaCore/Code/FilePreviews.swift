#if os(macOS) || os(Linux)
import Foundation

/// Which files are drawn by macOS, going by their names. macOS has no way to ask what Quick Look can
/// draw: for a file it does not know it shows an icon, so what it knows is listed.
public enum MacPreview {
    private static let quickLook: Set<String> = [
        "rtf", "rtfd", "pages", "numbers", "key",
        "mp3", "m4a", "m4b", "m4r", "aac", "wav", "aif", "aiff", "aifc", "caf", "flac",
        "mp4", "m4v", "mov", "mpg", "mpeg", "3gp",
        "ttf", "otf", "ttc", "usdz", "usd", "usda", "usdc", "obj", "stl",
        "psd", "ai", "jp2", "icns", "ico", "tga", "exr", "hdr", "dng", "cr2", "cr3", "nef", "arw", "orf", "raf", "rw2", "pef", "srw",
    ]
    private static let own: Set<String> = [
        "pdf", "png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "heif", "tiff", "tif", "avif",
    ]

    /// Office files that the server converts and macOS is not known to draw.
    private static let serverOnly: Set<String> = [
        "xlsb", "ods", "ots", "odp", "otp", "odg", "ott", "fodt", "fods", "fodp", "vsd", "vsdx", "pub", "wpd", "wps",
    ]

    public static func quickLooks(_ name: String) -> Bool {
        let ending = PresentedFile.ending(name)
        return quickLook.contains(ending) || OfficePreview.makes(name) && !serverOnly.contains(ending)
    }

    /// Removes the copies a quit left behind. For the start of the app, when none is in use.
    public static func sweep(_ directory: URL = FileManager.default.temporaryDirectory) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        where name.hasPrefix(copies) || name.hasPrefix(againCopies) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }
    static let copies = "cerea-shown-"
    /// Of the files "Try Again" uploads anew.
    static let againCopies = "cerea-again-"

    /// Of a file that is not text: whether the app or Quick Look draws it.
    public static func draws(_ name: String) -> Bool { own.contains(PresentedFile.ending(name)) || quickLooks(name) }
}

public enum FetchedPreview: Equatable, Sendable { case ready(URL), tooLarge, failed(CodeProblem) }

extension CodeFilesModel {
    /// The largest file fetched to be looked at, as for a file an agent showed.
    public static let previewLimit = ShownFileModel.previewLimit

    /// Fetches an open file into a folder of its own, for the views that draw one. The caller removes
    /// the folder. Nothing is left behind when it fails.
    public func fetchPreview(_ path: String) async -> FetchedPreview? {
        // A name from the computer: used only when it is a plain file name.
        let name = (path as NSString).lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", name != "/" else { return .failed(.other) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(MacPreview.copies + UUID().uuidString)
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return .failed(.other) }
        let got = await fetch(path, to: url, limit: Self.previewLimit)
        if case .success(true)? = got, !Task.isCancelled { return .ready(url) }
        try? FileManager.default.removeItem(at: folder)
        guard !Task.isCancelled, let got else { return nil }
        if case .failure(let problem) = got { return .failed(problem) }
        return .tooLarge
    }
}
#endif
