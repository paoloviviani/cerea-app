// The menus of Resources, Tools and Settings, as in the web interface: which rows there are, what a row
// says beside its name, and whether the pane has room for the menu beside the page.
import Foundation

/// The rows of Resources.
public enum ResourcePage: String, CaseIterable, Hashable, Sendable {
    case models, memory, knowledge, skills
    /// Remote connectors.
    case connectors
    case localConnectors
    case sessions, approval, coordination, agentConnectors
}

/// The rows of Tools.
public enum ToolPage: String, CaseIterable, Hashable, Sendable { case schedules, extraction, transcription, speech }

/// The rows of Settings.
public enum SettingsPage: String, CaseIterable, Hashable, Sendable {
    case general, appearance, language, notifications
    case connection, sharedFolders, macConnectors, codingAgents
    case chats, sharedLinks, approvalLog
    case account, usage, connectedApps, about
    case administration, console

    /// A row that leaves the app for the web interface: it has no page here.
    public var opensBrowser: Bool { self == .connectedApps || self == .administration || self == .console }

    /// Rows about what this Mac offers: there once it is connected.
    public var needsConnectedMac: Bool { self == .sharedFolders || self == .macConnectors || self == .codingAgents }
}

/// The heading over a group of rows.
public enum MenuGroup: Hashable, Sendable {
    case forChats, forAgents, thisApp, thisMac, chatsAndAgents, accountAndServer, administrators
}

public struct MenuSection<Row: Hashable & Sendable>: Equatable, Sendable {
    public var group: MenuGroup?
    public var rows: [Row]
    public init(_ group: MenuGroup?, _ rows: [Row]) { self.group = group; self.rows = rows }
}

/// What the server and the account have, for the rows.
public struct MenuServer: Equatable, Sendable {
    public var revision: Int
    public var features: [String: Bool]
    public var administration: URL?
    public var console: URL?

    public init(revision: Int, features: [String: Bool], administration: URL? = nil, console: URL? = nil) {
        self.revision = revision; self.features = features
        self.administration = administration; self.console = console
    }

    func has(_ feature: String) -> Bool { features[feature] == true }
    var hasAgents: Bool { revision >= 2 && has("agents") }
}

extension ResourcePage {
    public func available(_ server: MenuServer) -> Bool {
        switch self {
        case .models, .connectors: true
        case .memory: server.revision >= 2 && server.has("memory")
        case .knowledge: server.revision >= 2 && server.has("knowledge")
        case .skills: server.revision >= 2
        // As the computers were listed under Connectors.
        case .localConnectors: server.revision >= 2 && ["localConnectors", "browser", "agents"].contains(where: server.has)
        case .sessions, .approval, .coordination, .agentConnectors: server.hasAgents
        }
    }

    /// The row a `?tab=` of an address means: what a tab of the web took in is where it went.
    public init(_ section: AppLink.Section) {
        self = switch section {
        case .models: .models
        case .memory: .memory
        case .knowledge: .knowledge
        case .skills: .skills
        case .connectors: .connectors
        case .agents: .approval
        }
    }

    /// Where a link lands: its row, or the models where the user does not have it, as on the web.
    public static func landing(_ section: AppLink.Section, _ server: MenuServer) -> ResourcePage {
        let wanted = ResourcePage(section)
        return wanted.available(server) ? wanted : .models
    }
}

extension ToolPage {
    public func available(_ server: MenuServer) -> Bool {
        switch self {
        case .schedules: server.revision >= 2 && (server.has("schedules") || server.has("agentSchedules"))
        case .extraction, .transcription, .speech: server.revision >= 2
        }
    }
}

/// What Settings' rows depend on.
public struct SettingsState: Equatable, Sendable {
    /// Nil when no account's pages can be read: signed out, or the first sign-in.
    public var server: MenuServer?
    /// An account is still held, also while a changed certificate is asked about.
    public var accountHeld: Bool
    public var macConnected: Bool

    public init(server: MenuServer?, accountHeld: Bool, macConnected: Bool) {
        self.server = server; self.accountHeld = accountHeld; self.macConnected = macConnected
    }
}

extension SettingsPage {
    public func available(_ state: SettingsState) -> Bool {
        switch self {
        case .general, .appearance, .notifications, .about, .connection: true
        case .sharedFolders, .macConnectors, .codingAgents: state.macConnected
        case .account: state.server != nil || state.accountHeld
        case .language, .chats, .connectedApps: state.server != nil
        case .sharedLinks: (state.server?.revision ?? 0) >= 2
        case .approvalLog: state.server?.hasAgents == true
        case .usage: state.server.map { $0.revision >= 2 && $0.has("usage") } == true
        case .administration: state.server?.administration != nil
        case .console: state.server?.console != nil
        }
    }
}

public enum Menus {
    private static func sections<Row: Hashable & Sendable>(
        _ all: [(MenuGroup?, [Row])], _ has: (Row) -> Bool
    ) -> [MenuSection<Row>] {
        all.compactMap { group, rows in
            let there = rows.filter(has)
            return there.isEmpty ? nil : MenuSection(group, there)
        }
    }

    public static func resources(_ server: MenuServer) -> [MenuSection<ResourcePage>] {
        sections([(.forChats, [.models, .memory, .knowledge, .skills, .connectors, .localConnectors]),
                  (.forAgents, [.sessions, .approval, .coordination, .agentConnectors])]) { $0.available(server) }
    }

    public static func tools(_ server: MenuServer) -> [MenuSection<ToolPage>] {
        sections([(nil, ToolPage.allCases)]) { $0.available(server) }
    }

    public static func settings(_ state: SettingsState) -> [MenuSection<SettingsPage>] {
        sections([(.thisApp, [.general, .appearance, .language, .notifications]),
                  (.thisMac, [.connection, .sharedFolders, .macConnectors, .codingAgents]),
                  (.chatsAndAgents, [.chats, .sharedLinks, .approvalLog]),
                  (.accountAndServer, [.account, .usage, .connectedApps, .about]),
                  (.administrators, [.administration, .console])]) { $0.available(state) }
    }

    /// The row to show for the one asked for: a row that went, such as this Mac's once it is
    /// disconnected, gives way to another.
    public static func shown<Row: Hashable & Sendable>(_ asked: Row?, in sections: [MenuSection<Row>],
                                                       otherwise: Row? = nil) -> Row? {
        let rows = sections.flatMap(\.rows)
        if let asked, rows.contains(asked) { return asked }
        if let otherwise, rows.contains(otherwise) { return otherwise }
        return rows.first
    }
}

/// What a row says at its right, besides its name. The app has the words.
public enum MenuValue: Equatable, Sendable {
    case onOff(Bool)
    /// How new coding sessions start: `deny`, `ask`, `auto` or `allow`.
    case step(String)
    case count(Int)
    case none

    /// Switched off and no model are both off.
    public static func approval(_ approval: AutoApproval?) -> MenuValue? {
        approval.map { .onOff(!AutoApprovalDraft($0).approvalModel.isEmpty) }
    }

    public static func sessions(_ approval: AutoApproval?) -> MenuValue? {
        approval.map { .step($0.settings.sessionStartStep ?? "ask") }
    }

    public static func agentConnectors(_ choices: AgentConnectorChoices?) -> MenuValue? {
        choices.map { $0.selected.isEmpty ? MenuValue.none : .count($0.selected.count) }
    }
}

/// The menu beside the page, or the list first and then the page.
public enum MenuLayout {
    static let narrowest = 274.0, widestMenu = 340.0, narrowestPage = 440.0

    /// The menu grows with the text, up to a point: long names wrap beyond it.
    public static func menuWidth(textScale: Double) -> Double {
        min(narrowest * max(1, textScale), widestMenu)
    }

    /// Decided by the pane's width, not the window's: the sidebar takes its share of that.
    public static func sideBySide(pane: Double, textScale: Double) -> Bool {
        pane >= menuWidth(textScale: textScale) + narrowestPage
    }
}

/// What the menu of a session's row offers, in the sidebar and on Computers.
public enum SessionAction: Hashable, Sendable {
    case rename, schedule, copyLink, permissions, keep, delete

    /// `canSchedule`: the server runs agent schedules. `hasServer`: the account's pages can be read.
    /// `canKeep`: a chat started the session and it may stand on its own.
    public static func offered(canSchedule: Bool, hasServer: Bool, canKeep: Bool) -> [SessionAction] {
        var actions: [SessionAction] = [.rename]
        if canSchedule { actions.append(.schedule) }
        if hasServer { actions += [.copyLink, .permissions] }
        if canKeep { actions.append(.keep) }
        return actions + [.delete]
    }
}
