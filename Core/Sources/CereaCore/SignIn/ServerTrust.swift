import Foundation
#if canImport(Security)
import Security
#endif

/// The certificates the user chose to trust, for a server whose certificate the system refuses.
///
/// The system's own check always runs first. Only when it fails does a certificate count as trusted,
/// and then only the exact one the user saw, for the exact host and port they saw it for. Nothing is
/// trusted without the user saying so. Every `URLSession` of the client asks here, before any token
/// is sent (the check is part of the handshake).
public final class ServerTrust: @unchecked Sendable {
    /// Why the system refused the certificate.
    public enum Fault: Equatable, Sendable {
        case unknownIssuer, expired, notYetValid, otherName, other

        /// From the code of the error `SecTrustEvaluateWithError` gives (Security's `errSec…`).
        public init(code: Int) {
            switch code {
            case -67843: self = .unknownIssuer   // errSecNotTrusted
            case -25318: self = .unknownIssuer   // errSecCreateChainFailed
            case -67818: self = .expired         // errSecCertificateExpired
            case -67819: self = .notYetValid     // errSecCertificateNotValidYet
            case -67602: self = .otherName       // errSecHostNameMismatch
            default: self = .other
            }
        }
    }

    public struct Refusal: Equatable, Sendable {
        public var host: String
        public var port: Int
        /// SHA-256 of the server's own certificate, in hex.
        public var fingerprint: String
        /// The one trusted before, when this is another.
        public var previous: String?
        public var fault = Fault.other
    }

    public enum Decision: Equatable, Sendable {
        /// The system accepts it: no pin is needed.
        case system
        /// The one the user trusts.
        case pinned
        /// Not trusted: ask the user.
        case unknown
        /// Another than the one the user trusted.
        case changed
    }

    public static func decide(systemAccepts: Bool, shown: String, pinned: String?) -> Decision {
        if systemAccepts { return .system }
        guard let pinned else { return .unknown }
        return pinned == shown ? .pinned : .changed
    }

    private final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var all: [String: ServerTrust] = [:]
    }
    private static let registry = Registry()

    /// One per directory, so that everyone sees a pin at once.
    public static func shared(directory: String) -> ServerTrust {
        registry.lock.lock(); defer { registry.lock.unlock() }
        let key = GalopinHome.resolve(directory)
        if let held = registry.all[key] { return held }
        let made = ServerTrust(directory: directory)
        registry.all[key] = made
        return made
    }

    private let store: TokenStore
    private let lock = NSLock()
    private var refusals: [String: Refusal] = [:]
    private var observer: (@Sendable (Refusal) -> Void)?

    init(directory: String) { store = TokenStore(directory: directory, file: "certificates.json") }

    private static func key(_ host: String, _ port: Int) -> String {
        "\(host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))):\(port)"
    }

    /// Told of each refusal, from any thread.
    public func observe(_ told: (@Sendable (Refusal) -> Void)?) {
        lock.lock(); observer = told; lock.unlock()
    }

    /// A store that cannot be read holds no pin: the certificate is refused.
    public func pin(host: String, port: Int) -> String? { try? store.text(Self.key(host, port)) }

    public func trust(host: String, port: Int, fingerprint: String) throws {
        try store.setText(fingerprint, for: Self.key(host, port))
        lock.lock(); refusals[Self.key(host, port)] = nil; lock.unlock()
    }

    public func forget(host: String, port: Int) throws {
        try store.setText(nil, for: Self.key(host, port))
    }

    /// The last refusal for this server, taken away.
    public func takeRefusal(host: String, port: Int) -> Refusal? {
        lock.lock(); defer { lock.unlock() }
        return refusals.removeValue(forKey: Self.key(host, port))
    }

    /// Whether to let the connection go on; a refusal is noted and told.
    @discardableResult
    public func evaluate(host: String, port: Int, systemAccepts: Bool, fingerprint: String, fault: Fault = .other) -> Decision {
        let pinned = pin(host: host, port: port)
        let decision = Self.decide(systemAccepts: systemAccepts, shown: fingerprint, pinned: pinned)
        guard decision == .unknown || decision == .changed else { return decision }
        let refusal = Refusal(host: host, port: port, fingerprint: fingerprint,
                              previous: decision == .changed ? pinned : nil, fault: fault)
        lock.lock()
        refusals[Self.key(host, port)] = refusal
        let told = observer
        lock.unlock()
        told?(refusal)
        return decision
    }

    /// "AB:CD:…" in two lines of sixteen.
    public static func shown(_ fingerprint: String) -> String {
        let pairs = stride(from: 0, to: fingerprint.count, by: 2).map { i in
            String(fingerprint.dropFirst(i).prefix(2)).uppercased()
        }
        return stride(from: 0, to: pairs.count, by: 16)
            .map { pairs[$0..<min($0 + 16, pairs.count)].joined(separator: ":") }.joined(separator: ":\n")
    }

    #if canImport(Security)
    static func answer(_ challenge: URLAuthenticationChallenge, trust store: ServerTrust?,
                       _ done: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, let server = space.serverTrust,
              let store else { return done(.performDefaultHandling, nil) }
        var error: CFError?
        // The system's own check, first and always.
        if SecTrustEvaluateWithError(server, &error) { return done(.performDefaultHandling, nil) }
        guard let chain = SecTrustCopyCertificateChain(server) as? [SecCertificate], let leaf = chain.first else {
            return done(.cancelAuthenticationChallenge, nil)
        }
        let fingerprint = Digest256.hex(of: SecCertificateCopyData(leaf) as Data)
        let fault = error.map { Fault(code: CFErrorGetCode($0)) } ?? .other
        switch store.evaluate(host: space.host, port: space.port, systemAccepts: false, fingerprint: fingerprint, fault: fault) {
        case .pinned: done(.useCredential, URLCredential(trust: server))
        default: done(.cancelAuthenticationChallenge, nil)
        }
    }
    #endif
}
