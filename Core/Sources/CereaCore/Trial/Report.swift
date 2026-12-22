import Foundation

/// What the trial app records. No user names, home paths, server addresses or tokens: every text is
/// passed through `Redactor` before it is stored.
public struct TrialReport: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case pass, fail
        case notRun = "not run"
    }

    public enum Part: String, Codable, CaseIterable, Sendable {
        case galopin, signing, chat, sealed

        public var title: String {
            switch self {
            case .galopin: return "1. galopin"
            case .signing: return "2. A second build over the first"
            case .chat: return "3. Long chat"
            case .sealed: return "4. Sealed content"
            }
        }
    }

    public struct Check: Codable, Equatable, Sendable {
        public var id: String
        public var part: Part
        public var title: String
        public var status: Status
        /// Whether a fail makes `--auto` exit non-zero. False for findings that are expected either
        /// way, such as what an ad hoc signature loses.
        public var gating: Bool
        public var numbers: [String: Double]
        public var detail: String
        /// Whether the short report shows the detail of a pass too (what a pass did not prove).
        public var keepDetail: Bool?

        public init(_ id: String, _ part: Part, _ title: String, _ status: Status, gating: Bool = true,
                    numbers: [String: Double] = [:], detail: String = "", keepDetail: Bool? = nil) {
            self.id = id; self.part = part; self.title = title; self.status = status
            self.gating = gating; self.numbers = numbers; self.detail = detail; self.keepDetail = keepDetail
        }
    }

    public var system: [String: String]
    public var checks: [Check]

    public init(system: [String: String] = [:], checks: [Check] = []) { self.system = system; self.checks = checks }

    /// A later result of the same check replaces the earlier one, except that "not run" never
    /// replaces a result.
    public mutating func record(_ check: Check) {
        if let i = checks.firstIndex(where: { $0.id == check.id }) {
            if check.status != .notRun || checks[i].status == .notRun { checks[i] = check }
        } else {
            checks.append(check)
        }
    }

    public var failed: [Check] { checks.filter { $0.status == .fail && $0.gating } }

    public func redacted(_ redactor: Redactor) -> TrialReport {
        var copy = self
        copy.system = system.mapValues(redactor.redact)
        copy.checks = checks.map {
            var c = $0
            c.title = redactor.redact(c.title)
            c.detail = redactor.redact(c.detail)
            return c
        }
        return copy
    }

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) -> TrialReport? { try? JSONDecoder().decode(TrialReport.self, from: data) }

    private static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e12 ? String(Int(value)) : String(format: "%.1f", value)
    }

    /// `short` leaves out the details of checks that passed, unless they ask to be kept.
    public func markdown(short: Bool = false) -> String {
        var out = ["# CereaTrial report", ""]
        for key in system.keys.sorted() { out.append("- \(key): \(system[key] ?? "")") }
        if system["virtual machine"] == "yes" {
            out.append("")
            out.append("**Measured in a virtual machine: the timing and memory numbers are only indicative.**")
        }
        let count = { (s: Status) in checks.filter { $0.status == s }.count }
        out += ["", "\(count(.pass)) pass, \(count(.fail)) fail (\(failed.count) that count), \(count(.notRun)) not run."]
        for part in Part.allCases {
            let list = checks.filter { $0.part == part }
            if list.isEmpty { continue }
            out += ["", "## \(part.title)", ""]
            for c in list {
                let note = c.status == .fail && !c.gating ? " (a finding, not an error)" : ""
                var line = "- **\(c.status.rawValue)**\(note): \(c.title)"
                if !c.numbers.isEmpty {
                    line += " [" + c.numbers.keys.sorted().map { "\($0) \(Self.number(c.numbers[$0]!))" }.joined(separator: ", ") + "]"
                }
                if !c.detail.isEmpty && !(short && c.status == .pass && c.keepDetail != true) { line += ". " + c.detail.replacingOccurrences(of: "\n", with: " ") }
                out.append(line)
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    public static func load(from directory: String) -> TrialReport {
        (try? Data(contentsOf: URL(fileURLWithPath: directory + "/report.json"))).flatMap(decode) ?? TrialReport()
    }

    /// Writes report.json and report.md, redacted.
    public func save(to directory: String, redactor: Redactor) throws {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let clean = redacted(redactor)
        try clean.json().write(to: URL(fileURLWithPath: directory + "/report.json"), options: .atomic)
        try Data(clean.markdown().utf8).write(to: URL(fileURLWithPath: directory + "/report.md"), options: .atomic)
    }
}

/// Takes private things out of a text.
public struct Redactor: Sendable {
    public var home: String
    public var words: [String]

    /// The host names in addresses such as `https://chat.example.org/chat` or `chat.example.org:8443`,
    /// to be hidden wherever they appear, also without a scheme (a resolver's error names them so).
    /// This computer's loopback names are not private.
    public static func hosts(in addresses: [String?]) -> [String] {
        var hosts: [String] = []
        for address in addresses {
            guard let text = address?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  let host = URLComponents(string: text.contains("://") ? text : "https://" + text)?.host?.lowercased(),
                  !host.isEmpty, !["localhost", "127.0.0.1", "::1", "[::1]"].contains(host), !hosts.contains(host) else { continue }
            hosts.append(host)
        }
        return hosts
    }

    /// `words`: the user's and the computer's names, server hosts, and anything else to hide.
    public init(home: String, words: [String]) {
        self.home = home
        self.words = words.filter { $0.count >= 3 }.sorted { $0.count > $1.count }
    }

    public func redact(_ text: String) -> String {
        var s = text
        if home.count > 1 { s = s.replacingOccurrences(of: home, with: "~") }
        let patterns: [(String, String)] = [
            ("[A-Za-z][A-Za-z0-9+.-]*://[^\\s\"'<>)\\]]+", "<address>"),
            ("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", "<email>"),
            ("/(Users|home)/[^/\\s\"']+", "/$1/…"),
            ("\\b([0-9]{1,3}\\.){3}[0-9]{1,3}\\b", "<ip>"),
            ("eyJ[A-Za-z0-9_-]+\\.[A-Za-z0-9_.-]+", "<token>"),
            // Long random-looking strings. Plain hex (code hashes) stays.
            ("\\b(?![0-9a-fA-F]+\\b)(?=[A-Za-z0-9_-]*[0-9])(?=[A-Za-z0-9_-]*[A-Z])[A-Za-z0-9_-]{32,}\\b", "<token>"),
        ]
        for (pattern, replacement) in patterns {
            s = s.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        for word in words {
            let escaped = NSRegularExpression.escapedPattern(for: word)
            s = s.replacingOccurrences(of: "(?<![A-Za-z0-9])\(escaped)(?![A-Za-z0-9])", with: "<name>",
                                       options: [.regularExpression, .caseInsensitive])
        }
        return s
    }
}

/// Frame intervals measured on the main thread.
public enum FrameStats {
    /// `timestamps` in seconds, one per frame callback.
    public static func numbers(timestamps: [Double]) -> [String: Double] {
        guard timestamps.count > 1 else { return ["frames": Double(timestamps.count)] }
        let intervals = zip(timestamps.dropFirst(), timestamps).map { ($0 - $1) * 1000 }
        let sorted = intervals.sorted()
        func percentile(_ p: Double) -> Double { sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))] }
        return [
            "frames": Double(timestamps.count),
            "median ms": percentile(0.5),
            "p95 ms": percentile(0.95),
            "max ms": sorted.last!,
            "over 33 ms": Double(intervals.filter { $0 > 33 }.count),
            "over 100 ms": Double(intervals.filter { $0 > 100 }.count),
        ]
    }
}
