// A `cerea://` link is the web address of the signed-in server with that scheme: it opens a chat, a
// project, a page or a session in the app. It only ever opens or fills in: nothing is sent, started
// or changed, whoever wrote the link.
import Foundation

public enum AppLink: Equatable, Sendable {
    case chat(String, artifact: String?)
    case project(String)
    case model(String)
    /// The Resources page `tab` (knowledge, memory, skills, models, connectors, agents).
    case resources(String)
    case session(computer: String, agent: String)
    /// A new chat with this text in the message field, unsent.
    case newChat(prompt: String?)

    public static let scheme = "cerea"
    static let textLimit = 10_000

    public enum Problem: Error, Equatable, Sendable { case otherServer, unknown }

    public static func parse(_ url: URL, server: URL) -> Result<AppLink, Problem> {
        guard url.scheme?.lowercased() == scheme, url.user == nil, url.password == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host, !host.isEmpty else { return .failure(.unknown) }
        let ownPort = server.port ?? (server.scheme == "http" ? 80 : 443)
        guard host.lowercased() == server.host?.lowercased(), (parts.port ?? ownPort) == ownPort else {
            return .failure(.otherServer)
        }
        var path = parts.percentEncodedPath.split(separator: "/").map(String.init)
        for segment in server.path.split(separator: "/").map(String.init) {
            guard path.first == segment else { return .failure(.otherServer) }
            path.removeFirst()
        }
        var query: [String: String] = [:]
        for item in parts.queryItems ?? [] { query[item.name] = item.value }
        func id(_ text: String?) -> String? {
            guard let text = text?.removingPercentEncoding, !text.isEmpty, text.utf8.count <= 300, text != ".",
                  text != "..", !text.unicodeScalars.contains(where: { $0.value < 33 || $0 == "\\" }) else { return nil }
            return text
        }
        func words(_ text: String?) -> String? {
            let clean = String((text ?? "").unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0.value >= 32 }
                .map(Character.init).prefix(textLimit))
            return clean.isEmpty ? nil : clean
        }
        let found: AppLink?
        switch path.first {
        case nil: found = .newChat(prompt: words(query["prompt"] ?? query["q"]))
        case "conversation" where path.count == 2:
            found = id(path[1]).map { .chat($0, artifact: words(query["artifact"])) }
        case "projects" where path.count == 2: found = id(path[1]).map { .project($0) }
        case "models" where path.count >= 2:
            found = id(path.dropFirst().joined(separator: "/")).map { .model($0) }
        case "resources" where path.count == 1: found = id(query["tab"]).map { .resources($0) }
        case "code" where path.count == 1:
            if let computer = id(query["device"]), let agent = id(query["agent"]) {
                found = .session(computer: computer, agent: agent)
            } else {
                found = nil
            }
        default: found = nil
        }
        return found.map(Result.success) ?? .failure(.unknown)
    }

    /// The address of the same thing in the web interface, to hand to someone.
    public func webURL(server: URL) -> URL? {
        guard var parts = URLComponents(url: server, resolvingAgainstBaseURL: false) else { return nil }
        var base = parts.percentEncodedPath
        while base.hasSuffix("/") { base.removeLast() }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("/")
        func escaped(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        var query: [URLQueryItem] = []
        switch self {
        case .chat(let id, let artifact):
            parts.percentEncodedPath = base + "/conversation/" + escaped(id)
            if let artifact { query = [URLQueryItem(name: "artifact", value: artifact)] }
        case .project(let id): parts.percentEncodedPath = base + "/projects/" + escaped(id)
        case .model(let id):
            parts.percentEncodedPath = base + "/models/" + id.split(separator: "/").map { escaped(String($0)) }.joined(separator: "/")
        case .resources(let tab):
            parts.percentEncodedPath = base + "/resources"
            query = [URLQueryItem(name: "tab", value: tab)]
        case .session(let computer, let agent):
            parts.percentEncodedPath = base + "/code"
            query = [URLQueryItem(name: "device", value: computer), URLQueryItem(name: "agent", value: agent)]
        case .newChat(let prompt):
            parts.percentEncodedPath = base + "/"
            if let prompt { query = [URLQueryItem(name: "prompt", value: prompt)] }
        }
        parts.queryItems = query.isEmpty ? nil : query
        return parts.url
    }
}
