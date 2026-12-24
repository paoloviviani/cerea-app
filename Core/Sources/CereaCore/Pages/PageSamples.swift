#if DEBUG && (os(macOS) || os(Linux))
import Foundation

/// For pictures of pages: a context with no server behind it, and models filled with made-up data
/// that they then never read again.
extension PageContext {
    public static func sample(features: [String: Bool] = [:], revision: Int = 2) -> PageContext? {
        let store = TokenStore(directory: NSTemporaryDirectory() + "cerea-pictures")
        guard let session = try? SignInSession.shared(typed: "https://chat.example.invalid", store: store) else { return nil }
        let context = PageContext(client: CereaClient(session: session), engine: nil)
        context.features = features
        context.revision = revision
        return context
    }
}
#endif
