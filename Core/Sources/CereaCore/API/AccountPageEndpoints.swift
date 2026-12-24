import Foundation

/// A public link to an artifact. Its address is not listed: the server keeps only a hash of it.
public struct SharedLink: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var type: String?
    public var conversationId: String?
    public var conversationTitle: String?
    /// `conversation` or `agent`.
    public var source: String?
    /// `signed_in` or `anyone`.
    public var audience: String
    public var expiresAt: String?
    /// `active`, `expired` or `revoked`.
    public var status: String
    @Whole public var views: Int?
    public var createdAt: String?
}

public struct SharedLinkList: Decodable, Hashable, Sendable {
    @Lossy public var items: [SharedLink]
    /// False: no link opens, and none can be made.
    public var enabled: Bool?
}

extension CereaClient {
    /// The latest 500.
    public func sharedLinks() async throws -> SharedLinkList {
        try await decode(Call(path: ["shares"], query: [("limit", "500")]))
    }

    public func revokeSharedLink(_ id: String) async throws {
        try await perform(Call(method: "DELETE", path: ["shares", id]))
    }
}
