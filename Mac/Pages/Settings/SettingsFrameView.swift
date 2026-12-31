import AppKit
import CereaCore
import SwiftUI

/// Settings, a page of the window: the menu and one of its pages. It is there with or without a
/// server, with the rows that can be shown.
struct SettingsFrameView: View {
    let store: MacStore
    /// Nil: the list.
    let row: SettingsPage?
    /// For its row's value, which follows the choice.
    @AppStorage("appearance", store: AppDefaults.current) private var appearance = "system"

    var body: some View {
        MenuFrame(title: L("Settings"), sections: Menus.settings(store.settingsState), asked: row,
                  otherwise: row?.needsConnectedMac == true ? .connection : .general,
                  info: { info($0) }, choose: { choose($0) }, list: { store.showSettings(nil) }) { shown in
            page(shown)
        }
        // The values beside this Mac's rows are read again, also after the browser or the Finder.
        .onAppear { store.computerActions?.refresh() }
        .onChange(of: row) { _, now in
            if now == .connection || now?.needsConnectedMac == true { store.computerActions?.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.computerActions?.refresh()
            store.actions.readLoginItem()
        }
    }

    private func info(_ row: SettingsPage) -> MenuRowInfo {
        var info = MenuRowInfo(title: row.title, symbol: row.symbol, external: row.opensBrowser)
        let computer = store.computer
        switch row {
        case .appearance:
            info.value = appearance == "light" ? L("Light") : appearance == "dark" ? L("Dark") : L("System")
        case .connection:
            if case .connected(let run) = computer.phase {
                switch run {
                case .running, .starting: info.value = MenuValue.onOff(true).words
                default: info.value = MenuValue.onOff(false).words
                }
            } else if computer.phase != .checking {
                info.value = MenuValue.onOff(false).words
            }
        case .sharedFolders: info.value = computer.folders.count.formatted()
        case .macConnectors: info.value = computer.connectors.count.formatted()
        case .codingAgents: info.value = MenuValue.onOff(computer.codingAgents).words
        default: break
        }
        return info
    }

    private func choose(_ row: SettingsPage) {
        guard row.opensBrowser else {
            store.showSettings(row)
            return
        }
        let pages = store.pages
        let address: URL? = switch row {
        case .connectedApps: pages?.serverAddress.appendingPathComponent("settings/application")
        case .administration: pages?.webPages.administration
        case .console: pages?.webPages.console
        default: nil
        }
        if let address { store.actions.openLink(address) }
    }

    @ViewBuilder private func page(_ shown: SettingsPage) -> some View {
        switch shown {
        case .general: GeneralSettingsView(store: store)
        case .appearance: AppearanceSettingsView()
        case .notifications: NotificationSettingsView(store: store)
        case .connection: ConnectionSettingsView(store: store)
        case .sharedFolders: SharedFoldersSettingsView(store: store)
        case .macConnectors: MacConnectorsSettingsView(store: store)
        case .codingAgents: CodingAgentsSettingsView(store: store)
        case .account: AccountSettingsView(store: store)
        case .about: AboutSettingsView(store: store)
        case .language: withContext { LanguageSettingsView(context: $0) }
        case .chats: withContext { ChatSettingsView(store: store, context: $0) }
        case .sharedLinks: withContext { SharedLinksSettingsView(store: store, context: $0) }
        case .usage: withContext { UsageSettingsView(store: store, context: $0) }
        case .approvalLog: withContext { ApprovalLogView(store: store, context: $0) }
        // They open the browser.
        case .connectedApps, .administration, .console: EmptyView()
        }
    }

    /// The pages of the account, which are there only with its server.
    @ViewBuilder private func withContext<Content: View>(@ViewBuilder _ content: (PageContext) -> Content) -> some View {
        if let context = store.pages { content(context) }
    }
}
