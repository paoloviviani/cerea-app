import Foundation

/// A file waiting to be sent with a message.
public struct Attachment: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let name: String
    public let mime: String
    public let data: Data
    public init(name: String, mime: String, data: Data) { self.name = name; self.mime = mime; self.data = data }
    public var isImage: Bool { mime.hasPrefix("image/") }
    public static func == (a: Attachment, b: Attachment) -> Bool { a.id == b.id }
}

public enum AttachmentRules {
    public static let maxFile = 30 * 1024 * 1024
    public static let maxTotal = 90 * 1024 * 1024
    public static let documents: Set<String> = [
        "application/pdf", "application/msword",
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "application/vnd.ms-excel", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "application/vnd.ms-powerpoint", "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "application/vnd.oasis.opendocument.text", "application/vnd.oasis.opendocument.spreadsheet",
        "application/vnd.oasis.opendocument.presentation", "application/epub+zip",
        "application/json", "application/xml", "application/csv",
    ]

    /// Why a file cannot be attached, or nil when it can.
    public static func refusal(name: String, mime: String, size: Int, multimodal: Bool, current: [Attachment]) -> String? {
        if size > maxFile { return "\(name) is too large: files are limited to 30 MB." }
        if current.reduce(size, { $0 + $1.data.count }) > maxTotal { return "A message takes up to 90 MB of files in all." }
        if mime.hasPrefix("image/") { return multimodal ? nil : "This model cannot look at images. Pick one that can, or attach a document." }
        if mime.hasPrefix("text/") || documents.contains(mime) { return nil }
        return "\(name) is not a type Cerea can read (documents, text and images are)."
    }
}
