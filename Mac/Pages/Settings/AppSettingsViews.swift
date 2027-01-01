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
                Link(L("Source code"), destination: store.about.project).textFont(13)
                Text(L("Apache License 2.0")).textFont(12).foregroundStyle(Color.inkMuted)
            }
            .padding(.top, 18)
            .frame(maxWidth: .infinity)
            UpdatePart(store: store)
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

/// Whether there is a newer app, the way to it, and the Terminal command where the app can't.
private struct UpdatePart: View {
    let store: MacStore

    private var update: UpdateStatus { store.update }

    var body: some View {
        PagePart {
            Box {
                BoxRow(title: title, detail: detail, icon: icon, iconColor: iconColor) { controls }
                if case .downloading(_, let part) = update.phase {
                    HStack(spacing: 10) {
                        ProgressView(value: part).accessibilityLabel(title)
                        Button(L("Cancel")) { store.actions.cancelUpdate() }
                    }
                }
                if case .preparing = update.phase {
                    ProgressView().progressViewStyle(.linear).accessibilityLabel(title)
                }
                if update.installFailed {
                    BoxRow(title: L("The update could not be installed."), detail: L("This is still the version you had."),
                           icon: "exclamationmark.circle", iconColor: .warn)
                }
                if let blocker = update.blocker {
                    BoxRow(title: words(blocker), icon: "exclamationmark.circle", iconColor: .warn)
                }
                if needsCommand { command }
            }
        }
        // The only times GitHub is asked: this page is opened, or "Check for Updates…" or "Check Again".
        .task { store.actions.checkForUpdates() }
        .onAppear { if update.installFailed { store.actions.updateFailureShown() } }
    }

    /// The version on offer, once one is.
    private var offered: ReleaseVersion? {
        switch update.phase {
        case .available(let version), .downloading(let version, _), .preparing(let version), .ready(let version): version
        default: nil
        }
    }

    private var title: String {
        switch update.phase {
        case .idle: return L("Updates")
        case .checking: return L("Checking for updates…")
        case .upToDate: return L("Cerea is up to date.")
        case .available(let version):
            let name = version.description
            return L("Cerea \(name) is available.")
        case .downloading(let version, _):
            let name = version.description
            return L("Downloading Cerea \(name)…")
        case .preparing: return L("Checking the download…")
        case .ready(let version):
            let name = version.description
            return L("Cerea \(name) is ready.")
        case .failed(let problem):
            switch problem {
            case .check: return L("Cerea couldn't check for updates.")
            case .download: return L("The download didn't finish.")
            case .unpack: return L("The download couldn't be unpacked.")
            case .refused(let refusal): return words(refusal)
            }
        }
    }

    private var detail: String? {
        switch update.phase {
        case .ready: L("Press Restart Now to install it. Coding sessions running on this Mac stop during the restart. If you quit another way, the download starts over.")
        case .failed(.check): L("GitHub didn't answer as expected. Check your connection and try again.")
        case .failed: L("Nothing was changed.")
        default: nil
        }
    }

    private var icon: String? {
        if case .failed = update.phase { "exclamationmark.circle" } else { nil }
    }

    private var iconColor: Color {
        if case .failed = update.phase { .warn } else { .inkMuted }
    }

    @ViewBuilder private var controls: some View {
        if let offered { Link(L("What's New"), destination: UpdateSource.page(offered)).textFont(13).fixedSize() }
        switch update.phase {
        case .idle, .upToDate, .failed:
            Button(L("Check Again")) { store.actions.checkForUpdates() }
        case .available:
            if update.blocker == nil {
                Button(L("Update Cerea")) { store.actions.startUpdate() }.buttonStyle(.borderedProminent).fixedSize()
            } else {
                Button(L("Check Again")) { store.actions.checkForUpdates() }
            }
        case .ready:
            Button(L("Restart Now")) { store.actions.restartToUpdate() }.buttonStyle(.borderedProminent).fixedSize()
        case .checking, .preparing:
            ProgressView().controlSize(.small)
        case .downloading:
            EmptyView()
        }
    }

    private var needsCommand: Bool {
        if update.blocker != nil || update.installFailed { return true }
        switch update.phase {
        // The command would install an app this macOS can't open.
        case .failed(.refused(.system)): return false
        case .failed: return true
        default: return false
        }
    }

    private var command: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("You can install the latest version with this command in Terminal."))
                .textFont(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 10) {
                Text(verbatim: UpdateSource.installCommand).textFont(11).monospaced().textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                CopyButton(text: UpdateSource.installCommand, showsTitle: true)
            }
        }
    }

    private func words(_ blocker: UpdateBlocker) -> String {
        switch blocker {
        case .translocated:
            L("macOS is running this copy from a temporary place, so it can't update itself.")
        case .folderNotWritable:
            L("You aren't allowed to change Cerea or the folder it is in, so it can't update itself.")
        case .noCertificate:
            L("This copy isn't signed with the project's certificate, so it can't update itself.")
        }
    }

    private func words(_ refusal: UpdateRefusal) -> String {
        switch refusal {
        case .signature: return L("The downloaded app isn't signed as this one is.")
        case .otherApp: return L("The download holds another app.")
        case .wrongVersion: return L("The downloaded app isn't the version that was offered.")
        case .notNewer: return L("The downloaded app isn't newer than this one.")
        case .system(let needed): return L("This update needs macOS \(needed) or newer.")
        }
    }
}
