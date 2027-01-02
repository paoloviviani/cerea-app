import CereaCore
import SwiftUI

/// ⌘K: type part of a name and jump to a page, a chat, a project or a session, or run a command.
struct CommandPalette: View {
    let store: MacStore
    /// Chats the server found for the words, beyond those listed here.
    @State private var found: [ChatRowState] = []
    @State private var search: Task<Void, Never>? = nil

    var body: some View {
        SearchChooser(placeholder: L("Search chats, projects, pages and commands…"), nothing: L("Nothing matches."),
                      rows: rows, choose: choose, cancel: { store.paletteShown = false }, typed: ask)
            .onDisappear { search?.cancel() }
            .task { await schedules?.load() }
    }

    private var schedules: SchedulesModel? {
        store.pages.flatMap { ToolPage.schedules.available($0) ? store.schedules($0) : nil }
    }

    private func close() { store.paletteShown = false }

    /// Titles of older chats, which only the server knows.
    private func ask(_ words: String) {
        search?.cancel()
        found = []
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count >= 2, let context = store.pages else { return }
        search = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled,
                  case .success(let page)? = await context.attempt({ try await context.client.conversations(search: words, content: false) }),
                  !Task.isCancelled else { return }
            found = page.items.filter { $0.archivedAt == nil }.map(ChatRowState.init)
        }
    }

    // MARK: What there is

    private struct Command {
        let id: String, title: String, symbol: String
        let run: () -> Void
    }

    private struct Destination {
        let id: String, title: String, symbol: String
        let page: AppPage
        /// The menu it is a row of.
        var area: String? = nil
    }

    private var commands: [Command] {
        var out: [Command] = [Command(id: "command:new", title: L("New Chat"), symbol: "square.and.pencil") { store.newChat() }]
        if store.agents.ready {
            out.append(Command(id: "command:session", title: L("New Coding Session…"), symbol: "apple.terminal") {
                store.startSession()
            })
        }
        if store.can(.chats) {
            out.append(Command(id: "command:archived", title: L("Archived Chats"), symbol: "archivebox") {
                store.chatsTab = .archived
                store.page = .chats
            })
        }
        out.append(Command(id: "command:settings", title: L("Settings…"), symbol: "gearshape") {
            store.openSettings()
        })
        out.append(Command(id: "command:reload", title: L("Reload"), symbol: "arrow.clockwise") {
            store.actions.reload()
            store.agentsActions?.reload()
        })
        return out
    }

    /// The pages, one for each row of the three menus.
    private var pages: [Destination] {
        var all: [Destination] = [Destination(id: "page:chats", title: L("All Chats"), symbol: "tray.full", page: .chats),
                                  Destination(id: "page:agentsStart", title: L("Computers"),
                                              symbol: "desktopcomputer", page: .agentsStart)]
        for tool in ToolPage.allCases {
            all.append(Destination(id: "page:tools/" + tool.rawValue, title: tool.title, symbol: tool.symbol,
                                   page: .tools(tool), area: L("Tools")))
        }
        for row in ResourcePage.allCases {
            all.append(Destination(id: "page:resources/" + row.rawValue, title: row.title, symbol: row.symbol,
                                   page: .resources(row), area: L("Resources")))
        }
        all = all.filter { store.can($0.page) }
        for row in Menus.settings(store.settingsState).flatMap(\.rows) {
            all.append(Destination(id: "page:settings/" + row.rawValue, title: row.title, symbol: row.symbol,
                                   page: .settings(row), area: L("Settings")))
        }
        return all
    }

    /// Administration, the console and connected apps are in the web interface.
    private func open(_ page: AppPage) {
        guard case .settings(let row) = page, row.opensBrowser else {
            if page == .resources(.models) { store.resourceView.showModels() }
            store.page = page
            return
        }
        let address: URL? = switch row {
        case .connectedApps: store.pages?.serverAddress.appendingPathComponent("settings/application")
        case .administration: store.pages?.webPages.administration
        case .console: store.pages?.webPages.console
        default: nil
        }
        if let address { store.actions.openLink(address) }
    }

    private var chats: [ChatRowState] {
        let listed = Set(store.sidebar.chats.map(\.id))
        return store.sidebar.chats + found.filter { !listed.contains($0.id) }
    }

    private func projectName(_ id: String?) -> String? { store.sidebar.projects.first { $0.id == id }?.name }

    private static func sessionID(_ row: AgentRow) -> String { "session:" + row.id.computer + "/" + row.id.agent }

    private func rows(_ query: String) -> [ChooserRow] {
        var items: [QuickSearch.Item] = []
        var symbols: [String: String] = [:]
        for page in pages {
            items.append(QuickSearch.Item(id: page.id, kind: .page, title: page.title, detail: page.area))
            symbols[page.id] = page.symbol
        }
        for command in commands {
            items.append(QuickSearch.Item(id: command.id, kind: .command, title: command.title))
            symbols[command.id] = command.symbol
        }
        for chat in chats {
            items.append(QuickSearch.Item(id: "chat:" + chat.id, kind: .chat, title: chat.title,
                                          detail: projectName(chat.projectID)))
        }
        for project in store.sidebar.projects {
            items.append(QuickSearch.Item(id: "project:" + project.id, kind: .project, title: project.name))
        }
        for session in store.knownSessions {
            items.append(QuickSearch.Item(id: Self.sessionID(session), kind: .session, title: session.title,
                                          detail: session.computer))
        }
        for schedule in schedules?.schedules ?? [] {
            items.append(QuickSearch.Item(id: "schedule:" + schedule.id, kind: .schedule, title: schedule.name,
                                          detail: schedule.targetLabel))
        }
        return QuickSearch.results(items, query).map { item in
            let symbol: String, group: String
            switch item.kind {
            case .page: (symbol, group) = (symbols[item.id] ?? "doc", L("Pages"))
            case .command: (symbol, group) = (symbols[item.id] ?? "command", L("Commands"))
            case .chat: (symbol, group) = ("bubble.left", L("Chats"))
            case .project: (symbol, group) = ("folder", L("Projects"))
            case .session: (symbol, group) = ("desktopcomputer", L("Agent Sessions"))
            case .schedule: (symbol, group) = ("calendar.badge.clock", L("Schedules"))
            }
            return ChooserRow(id: item.id, title: item.title, detail: item.detail, symbol: symbol, group: group)
        }
    }

    private func choose(_ row: ChooserRow) {
        close()
        // After the sheet has gone, so that what is asked for gets the keyboard.
        DispatchQueue.main.async { go(row.id) }
    }

    private func go(_ id: String) {
        if let command = commands.first(where: { $0.id == id }) { command.run() }
        else if let page = pages.first(where: { $0.id == id }) { open(page.page) }
        else if id.hasPrefix("chat:") { store.select(String(id.dropFirst(5))) }
        else if id.hasPrefix("project:") { store.showProject(String(id.dropFirst(8))) }
        else if id.hasPrefix("schedule:") { store.openSchedules { $0.open(String(id.dropFirst(9))) } }
        else if let session = store.knownSessions.first(where: { Self.sessionID($0) == id }) {
            store.openSession(session.id)
        }
    }
}

/// ⌘K over the window.
struct PaletteSheet: ViewModifier {
    @Bindable var store: MacStore

    func body(content: Content) -> some View {
        content.sheet(isPresented: $store.paletteShown) {
            CommandPalette(store: store).environment(store)
        }
    }
}
