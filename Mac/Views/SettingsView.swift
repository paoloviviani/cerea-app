import AppKit
import SwiftUI

struct MacSettingsView: View {
    @Bindable var store: MacStore
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("textSize") private var textSize = TextSize.normal.rawValue

    var body: some View {
        TabView(selection: $store.settingsTab) {
            general.tabItem { Label(L("General"), systemImage: "gearshape") }.tag(SettingsTab.general)
            look.tabItem { Label(L("Appearance"), systemImage: "circle.lefthalf.filled") }.tag(SettingsTab.appearance)
            notifications.tabItem { Label(L("Notifications"), systemImage: "bell") }.tag(SettingsTab.notifications)
            about.tabItem { Label(L("About"), systemImage: "info.circle") }.tag(SettingsTab.about)
        }
        .frame(width: 480)
        .tint(.brandSolid)
        .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
    }

    private var general: some View {
        Form {
            Section(L("Account")) {
                LabeledContent(L("Name"), value: store.account.name)
                if !store.account.email.isEmpty { LabeledContent(L("Email"), value: store.account.email) }
                LabeledContent(L("Server"), value: store.account.server)
            }
            Section {
                HStack {
                    Button(L("Change Server…")) { store.actions.changeServer() }
                    Spacer()
                    Button(L("Sign Out")) { store.actions.signOut() }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var look: some View {
        Form {
            Section {
                Picker(L("Theme"), selection: $appearance) {
                    Text(L("System")).tag("system")
                    Text(L("Light")).tag("light")
                    Text(L("Dark")).tag("dark")
                }
                .pickerStyle(.segmented)
                Picker(L("Text size"), selection: $textSize) {
                    ForEach(TextSize.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
            } footer: {
                Text(L("Contrast and motion follow System Settings, under Accessibility."))
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var notifications: some View {
        Form {
            if store.notifications.blocked {
                Section {
                    HStack {
                        Label(L("Notifications are off for Cerea."), systemImage: "bell.slash")
                        Spacer()
                        Button(L("Open System Settings")) { store.actions.openSystemNotifications() }
                    }
                }
            }
            Section(L("Notify me when")) {
                Toggle(L("A reply is ready"), isOn: $store.notifications.replies)
                Toggle(L("Something waits for my approval or answer"), isOn: $store.notifications.approvals)
                Toggle(L("An agent session finishes"), isOn: $store.notifications.sessions)
            }
            Section {
                Toggle(L("Play a sound"), isOn: $store.notifications.sound)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Read from the bundle: asking the system's icon service waited for ever on the CI Mac.
    private static let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap(NSImage.init(contentsOf:)) ?? NSImage()

    private var about: some View {
        VStack(spacing: 8) {
            Image(nsImage: Self.icon).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
            Text(verbatim: "Cerea").font(.title2.weight(.semibold))
            Text(L("Version \(store.about.version)")).foregroundStyle(.secondary).textSelection(.enabled)
            Link(L("Source code and updates"), destination: store.about.project)
            Text(L("Apache License 2.0")).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}
