import CereaCore
import Foundation

/// The pages of the window besides a chat and a session, as the web interface has them.
enum AppPage: Hashable {
    case chats
    case projects
    case project(String)
    /// The start page of coding agents.
    case agentsStart
    /// A folder of a computer.
    case folder(computer: String, folder: String)
    /// The list of a menu, where the pane has no room for it beside a page.
    case menu(MenuArea)
    case tools(ToolPage)
    case resources(ResourcePage)
    case settings(SettingsPage)

    /// The menu the page belongs to.
    var area: MenuArea? {
        switch self {
        case .menu(let area): area
        case .tools: .tools
        case .resources: .resources
        case .settings: .settings
        default: nil
        }
    }
}

/// The three pages with a menu of their own.
enum MenuArea: Hashable { case resources, tools, settings }

extension PageContext {
    /// What the menus need to know of the server.
    var menuServer: MenuServer {
        MenuServer(revision: revision, features: features, administration: webPages.administration,
                   console: webPages.console)
    }
}

extension AppPage {
    /// Whether the app has the page and the server what it needs. A page that is not there has no row.
    /// Each page adds itself here once it works.
    @MainActor func available(_ context: PageContext) -> Bool {
        switch self {
        case .chats, .projects, .project: true
        case .folder: context.revision >= 2
        case .agentsStart: context.has("agents") && context.revision >= 2
        case .resources(let kind): kind.available(context)
        case .tools(let tool): tool.available(context)
        case .menu(.resources): ResourcePage.allCases.contains { $0.available(context.menuServer) }
        case .menu(.tools): ToolPage.allCases.contains { $0.available(context.menuServer) }
        // Settings has rows for this app with or without a server.
        case .menu(.settings), .settings: true
        }
    }
}

extension MacStore {
    func pageOpened() {
        // Settings is looked at and left: the chat or session and what is open in it wait underneath.
        if page?.area == .settings {
            hint = nil
            keyboard.wentElsewhere()
            return
        }
        editing = nil
        hint = nil
        panel = nil
        // Also one asked for that is not on screen yet.
        leaveSession()
        keyboard.wentElsewhere()
    }

    @MainActor func can(_ page: AppPage) -> Bool { pages.map { page.available($0) } ?? false }

    /// Settings, asked for from anywhere: the menu, the palette, another page. One already open stays.
    @MainActor func openSettings(_ row: SettingsPage? = nil) {
        if row == nil, (phase == .signedIn ? page : outsideSettings)?.area == .settings { return }
        showSettings(row)
    }

    /// A row of Settings, or nil for its list.
    @MainActor func showSettings(_ row: SettingsPage?) {
        let wanted = row.map(AppPage.settings) ?? .menu(.settings)
        if phase == .signedIn { page = wanted } else { outsideSettings = wanted }
    }

    /// What Settings' rows depend on.
    @MainActor var settingsState: SettingsState {
        let signedIn = phase == .signedIn
        return SettingsState(server: signedIn ? pages?.menuServer : nil,
                             accountHeld: signedIn || !account.name.isEmpty, macConnected: computer.isConnected)
    }
}

extension MacStore {
    /// The server decides what Auto does by fixed rules (API revision 9). Older ones leave it to the
    /// user's settings, so the app's words say less there.
    @MainActor var fixedAutoPolicy: Bool { (pages?.revision ?? 0) >= AutoApproval.fixedAutoPolicyRevision }
}

extension ResourcePage {
    @MainActor func available(_ context: PageContext) -> Bool {
        available(context.menuServer)
    }
}

extension ToolPage {
    @MainActor func available(_ context: PageContext) -> Bool {
        available(context.menuServer)
    }
}
