#if DEBUG && (os(macOS) || os(Linux))
import Foundation

extension PageContext {
    /// A page context without a server, for the app's pictures: `answer` gets the method, the path
    /// below the API's base and the query, and returns the status and the JSON.
    public static func sample(features: [String: Bool], limits: Me.Limits? = nil, revision: Int = 1,
                              answer: @escaping @Sendable (String, String, [String: String]) -> (status: Int, body: String))
        -> PageContext? {
        guard let address = URL(string: "https://chat.example.org"),
              let session = try? SignInSession.shared(server: address,
                                                      store: TokenStore(directory: NSTemporaryDirectory() + "cerea-sample"))
        else { return nil }
        var client = CereaClient(session: session)
        client.stand = answer
        let context = PageContext(client: client, engine: nil)
        context.features = features
        context.limits = limits
        context.revision = revision
        return context
    }
}
#endif
