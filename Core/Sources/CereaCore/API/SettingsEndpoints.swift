import Foundation

extension CereaClient {
    /// Every chat of the user, those in projects too.
    public func deleteAllConversations() async throws {
        try await perform(Call(method: "DELETE", path: ["conversations"], timeout: 300))
    }
}
