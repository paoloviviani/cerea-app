import Foundation

/// Quotas and spending.
public struct UsageReport: Decodable, Hashable, Sendable {
    public struct Entry: Decodable, Hashable, Sendable {
        public var label: String
        public var used: Double?
        public var limit: Double?
        /// An ISO 4217 code for money, else what is counted.
        public var unit: String
        public var period: String?
        /// A shared budget: it applies, but has no figures.
        public var noFigures: Bool?
        /// The counter could not be read: not zero.
        public var unknown: Bool?

        public var money: Bool { unit.count == 3 && unit.allSatisfy { $0.isASCII && $0.isUppercase } }
        /// How much of the limit is used, 0 to 1.
        public var fraction: Double? {
            guard let used, let limit, limit > 0 else { return nil }
            return min(1, max(0, used / limit))
        }
    }
    public struct Link: Decodable, Hashable, Sendable {
        public var label: String
        public var href: String
    }
    public struct Section: Decodable, Hashable, Sendable {
        public var title: String
        @Lossy public var entries: [Entry]
        public var link: Link?
        /// Why it has no entries, for the user to read.
        public var error: String?
    }
    @Lossy public var sections: [Section]
}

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
    public func usage() async throws -> UsageReport {
        try await decode(Call(path: ["usage"], timeout: 60))
    }

    /// The latest 500.
    public func sharedLinks() async throws -> SharedLinkList {
        try await decode(Call(path: ["shares"], query: [("limit", "500")]))
    }

    public func revokeSharedLink(_ id: String) async throws {
        try await perform(Call(method: "DELETE", path: ["shares", id]))
    }
}
