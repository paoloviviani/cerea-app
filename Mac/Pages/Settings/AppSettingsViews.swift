import AppKit
import CereaCore
import SwiftUI

// The pages about this app.

struct GeneralSettingsView: View {
    let store: MacStore
    @AppStorage("menuBarIcon", store: AppDefaults.current) private var menuBarIcon = true

    var body: some View {
        PageScaffold(title: SettingsPage.general.title) {
            PagePart {
                Box {
                    SwitchBoxRow(title: L("Start Cerea when you log in"), detail: L("It starts without opening a window."),
                                 isOn: Binding(get: { store.loginItem == .on || store.loginItem == .needsApproval },
                                               set: { store.actions.setStartAtLogin($0) }))
                    if store.loginItem == .needsApproval { approval(L("Allow Cerea in System Settings to finish.")) }
                    if store.loginItemRefused { approval(L("macOS didn't accept the change.")) }
                    SwitchBoxRow(title: L("Show Cerea in the menu bar"), isOn: $menuBarIcon)
                }
            }
        }
        // The user may have changed it in System Settings.
        .onAppear { store.actions.readLoginItem() }
    }

    private func approval(_ words: String) -> some View {
        BoxRow(title: words, icon: "exclamationmark.circle", iconColor: .warn) {
            Button(L("Open System Settings")) { store.actions.openLoginItems() }
        }
    }
}

struct AppearanceSettingsView: View {
    @AppStorage("appearance", store: AppDefaults.current) private var appearance = "system"
    @AppStorage("textSize", store: AppDefaults.current) private var textSize = TextSize.normal.rawValue
    @AppStorage("chatBackground", store: AppDefaults.current) private var background = ChatBackdrop.Choice.none.rawValue
    @AppStorage(SidebarSurface.key, store: AppDefaults.current) private var sidebarStyle = SidebarSurface.Choice.material.rawValue

    var body: some View {
        PageScaffold(title: SettingsPage.appearance.title) {
            PagePart {
                Box {
                    BoxRow(title: L("Theme")) {
                        Picker(L("Theme"), selection: $appearance) {
                            Text(L("System")).tag("system")
                            Text(L("Light")).tag("light")
                            Text(L("Dark")).tag("dark")
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    BoxRow(title: L("Text size")) {
                        Picker(L("Text size"), selection: $textSize) {
                            ForEach(TextSize.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                        }
                        .labelsHidden().fixedSize()
                    }
                    BoxRow(title: L("Background")) {
                        Picker(L("Background"), selection: $background) {
                            Text(L("None")).tag(ChatBackdrop.Choice.none.rawValue)
                            Text(L("Glow")).tag(ChatBackdrop.Choice.glow.rawValue)
                            Text(L("Bold")).tag(ChatBackdrop.Choice.bold.rawValue)
                            Text(L("Starlight")).tag(ChatBackdrop.Choice.starlight.rawValue)
                        }
                        .labelsHidden().fixedSize()
                    }
                    BoxRow(title: L("Sidebar style")) {
                        Picker(L("Sidebar style"), selection: $sidebarStyle) {
                            Text(L("Translucent")).tag(SidebarSurface.Choice.material.rawValue)
                            Text(L("Contrast")).tag(SidebarSurface.Choice.contrast.rawValue)
                            Text(L("Flat")).tag(SidebarSurface.Choice.flat.rawValue)
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                PageNote(L("Contrast and motion follow System Settings, under Accessibility."))
            }
        }
    }
}

struct NotificationSettingsView: View {
    @Bindable var store: MacStore

    var body: some View {
        PageScaffold(title: SettingsPage.notifications.title) {
            if store.notifications.blocked {
                PagePart {
                    Box {
                        BoxRow(title: L("Notifications are off for Cerea."), icon: "bell.slash", iconColor: .warn) {
                            Button(L("Open System Settings")) { store.actions.openSystemNotifications() }
                        }
                    }
                }
            }
            PagePart(title: L("Notify me when")) {
                Box {
                    SwitchBoxRow(title: L("A reply is ready"), isOn: $store.notifications.replies)
                    SwitchBoxRow(title: L("Something waits for your approval"), isOn: $store.notifications.approvals)
                    if store.notifications.hasSessions {
                        SwitchBoxRow(title: L("An agent session finishes"), isOn: $store.notifications.sessions)
                    }
                    if store.pages.map({ $0.has("schedules") || $0.has("agentSchedules") }) == true {
                        SwitchBoxRow(title: L("A scheduled run ends or is missed"), isOn: $store.notifications.scheduledRuns)
                    }
                    if store.pages?.has("backgroundTasks") == true {
                        SwitchBoxRow(title: L("A background task ends"), isOn: $store.notifications.backgroundTasks)
                    }
                }
            }
            PagePart {
                Box {
                    SwitchBoxRow(title: L("Play a sound"), isOn: $store.notifications.sound)
                    BoxRow(title: L("Try them")) {
                        Button(L("Send a Test Notification")) { store.actions.testNotification() }
                            .disabled(store.notifications.blocked)
                    }
                }
            }
            if let context = store.pages { BrowserNotificationsPart(store: store, context: context) }
        }
    }
}

/// What the account is told about where notifications are on in a browser.
private struct BrowserNotificationsPart: View {
    let store: MacStore
    let context: PageContext

    var body: some View {
        let settings = context.userSettings
        Group {
            if let current = settings.settings {
                if let choices = current.notifications { part(settings, choices) }
            } else {
                AccountSettingsState(store: settings).padding(.top, 18)
            }
        }
        .task { await settings.load() }
    }

    private func part(_ settings: SettingsStore, _ choices: CereaCore.Settings.Notifications) -> some View {
        PagePart(title: L("In your browsers"), actions: {
            Button(L("Use These on This Mac")) {
                func on(_ event: NotificationEvent) -> Bool { choices[event] ?? (event != .chatTurn) }
                store.notifications.approvals = on(.permission)
                store.notifications.sessions = on(.agentTurn)
                store.notifications.scheduledRuns = on(.scheduleRun)
                store.notifications.backgroundTasks = on(.backgroundTask)
                store.notifications.replies = on(.chatTurn)
            }
        }) {
            PageNote(L("For the browsers where you turned notifications on in the web interface. The choices above are for this Mac."))
            Box {
                ForEach(NotificationEvent.allCases, id: \.self) { event in
                    AccountToggle(store: settings, title: Self.title(event), help: Self.help(event),
                                  isOn: choices[event] ?? (event != .chatTurn),
                                  change: { .notification(event, $0) }, field: "notifications/" + event.rawValue)
                }
            }
        }
    }

    static func title(_ event: NotificationEvent) -> String {
        switch event {
        case .permission: L("An agent needs you")
        case .agentTurn: L("A long agent turn finishes")
        case .scheduleRun: L("A scheduled run finishes")
        case .backgroundTask: L("A background task fails")
        case .chatTurn: L("A long chat reply is ready")
        }
    }

    static func help(_ event: NotificationEvent) -> String {
        switch event {
        case .permission: L("A coding agent waits for your approval or an answer.")
        case .agentTurn: L("A coding agent worked for more than a minute and a half and stopped.")
        case .scheduleRun: L("A scheduled action ran to its end, or could not run.")
        case .backgroundTask: L("A task an agent started in the background ended with an error.")
        case .chatTurn: L("A chat reply that took more than a minute and a half finished.")
        }
    }
}

/// The server's language, and the place said with each message.
struct LanguageSettingsView: View {
    let context: PageContext

    var body: some View {
        let settings = context.userSettings
        PageScaffold(title: SettingsPage.language.title) {
            if let current = settings.settings {
                if !current.languages.isEmpty {
                    PagePart {
                        Box {
                            BoxRow(title: L("Language"),
                                   detail: L("For the web interface and for what the server writes to you. This app follows the language in System Settings.")) {
                                Picker(L("Language"), selection: Binding(
                                    get: { current.language ?? "" },
                                    set: { settings.change(.language($0.isEmpty ? nil : $0)) })) {
                                    Text(L("Same as this device")).tag("")
                                    ForEach(current.languages, id: \.self) { Text(verbatim: name($0)).tag($0) }
                                }
                                .labelsHidden().fixedSize()
                            }
                        }
                        SettingFailure(store: settings, field: "language")
                    }
                }
                LocationSection(store: settings, current: current)
            } else {
                AccountSettingsState(store: settings).padding(.top, 18)
            }
        }
        .task { await settings.load() }
    }

    private func name(_ code: String) -> String {
        Locale(identifier: code).localizedString(forIdentifier: code) ?? code
    }
}

struct AccountSettingsView: View {
    let store: MacStore

    var body: some View {
        PageScaffold(title: SettingsPage.account.title) {
            // Also while a changed certificate is asked about: the account is still held.
            if store.phase == .signedIn || !store.account.name.isEmpty {
                PagePart {
                    Box {
                        fact(L("Name"), store.account.name)
                        if !store.account.email.isEmpty { fact(L("Email"), store.account.email) }
                        fact(L("Server"), store.account.server)
                    }
                    HStack(spacing: 8) {
                        Button(L("Change Server…")) { store.actions.changeServer() }
                        Spacer()
                        Button(L("Sign Out")) { store.actions.signOut() }
                    }
                }
            } else {
                PagePart { PageNote(L("Not signed in")) }
            }
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        BoxRow(title: name) {
            Text(verbatim: value).textFont(13).foregroundStyle(Color.inkMuted).textSelection(.enabled)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct AboutSettingsView: View {
    let store: MacStore

    var body: some View {
        PageScaffold(title: SettingsPage.about.title) {
            VStack(spacing: 8) {
                Image("Mountain").resizable().scaledToFit().frame(width: 128, height: 42).accessibilityHidden(true)
                Text(verbatim: "Cerea").textFont(22, .semibold)
                Text(L("Version \(store.about.version)")).textFont(13).foregroundStyle(Color.inkMuted)
                    .textSelection(.enabled)
                Link(L("Source code and updates"), destination: store.about.project).textFont(13)
                Text(L("Apache License 2.0")).textFont(12).foregroundStyle(Color.inkMuted)
            }
            .padding(.top, 18)
            .frame(maxWidth: .infinity)
            if let server = store.pages?.serverAddress {
                PagePart {
                    Box {
                        BoxRow(title: L("Privacy")) {
                            Button(L("Open in the Browser")) {
                                store.actions.openLink(server.appendingPathComponent("privacy"))
                            }
                        }
                    }
                }
            }
        }
    }
}
