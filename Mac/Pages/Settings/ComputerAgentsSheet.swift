import AppKit
import CereaCore
import SwiftUI

/// What coding agents may do on this Mac, chosen before they are switched on.
@MainActor
struct ComputerAgentsSheet: View {
    @Bindable var store: MacStore

    private var coding: ComputerCoding { store.computer.coding }
    private var options: ComputerCoding.Options { store.computerAgentsForm ?? ComputerCoding.Options() }

    private func value<T>(_ path: WritableKeyPath<ComputerCoding.Options, T>) -> Binding<T> {
        Binding(get: { options[keyPath: path] }, set: { store.computerAgentsForm?[keyPath: path] = $0 })
    }

    /// opencode can't be installed from here, so it has to be there.
    private var engineMissing: Bool {
        options.engine == "opencode" && coding.engines.first { $0.id == "opencode" }?.installed == false
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                engine
                if options.engine != "goose" { providers }
                billing
                permissions
                folders
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button(L("Cancel")) { store.computerAgentsForm = nil }.buttonStyle(AppButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(L("Turn On")) {
                    let chosen = options
                    store.computerAgentsForm = nil
                    store.computerActions?.enableAgents(chosen)
                }
                .buttonStyle(AppButtonStyle(kind: .primary))
                .keyboardShortcut(.defaultAction)
                .disabled(!options.isComplete || engineMissing || coding.engines.contains { $0.working != nil })
            }
            .padding(14)
        }
        .frame(width: 520, height: 540)
    }

    private var engine: some View {
        Section {
            Picker(L("Engine"), selection: Binding(get: { options.engine },
                                                   set: { store.computerAgentsForm?.choose(engine: $0) })) {
                ForEach(ComputerCoding.engineIDs, id: \.self) { Text(verbatim: ComputerCoding.name($0)).tag($0) }
            }
            if engineMissing {
                HStack {
                    Text(L("opencode is not installed on this Mac.")).textFont(12).foregroundStyle(Color.warn)
                    Spacer()
                    Link(L("How to Install It"), destination: ComputerLinks.opencode).textFont(12)
                }
            } else if coding.engines.first(where: { $0.id == options.engine })?.installed == false {
                note(L("It is installed first. This can take a few minutes."))
            }
        } footer: {
            Text(L("The program that does the coding."))
        }
    }

    /// Vibe has one switch for its own plan. Not shown for goose, which has no providers of its own.
    private var providers: some View {
        Section {
            switch options.engine {
            case "vibe":
                Toggle(L("Use my own Mistral plan"), isOn: value(\.ownProviders))
                note(ComputerWords.ownPlan)
                if options.ownProviders { noSearch(value(\.noVibeSearch)) }
            default:
                Toggle(L("Keep opencode's own providers"), isOn: value(\.ownProviders))
                    .disabled(options.projectConfig)
                note(L("opencode's built-in providers stay available beside your server's models, and their models, its free ones included, are listed too. Your server doesn't bill or track them. Not together with a project's own opencode setup."))
            }
        } header: {
            Text(L("Models"))
        }
    }

    private var billing: some View {
        Section {
            Picker(L("Who pays"), selection: Binding(
                get: { if case .group = options.billing { true } else { false } },
                set: { store.computerAgentsForm?.billing = $0 ? .group("") : .defaultGroup })) {
                Text(L("My default group")).tag(false)
                Text(L("Another group")).tag(true)
            }
            if case .group(let name) = options.billing {
                TextField(L("Group name"), text: Binding(get: { name },
                                                          set: { store.computerAgentsForm?.billing = .group($0) }))
            }
        }
    }

    private var permissions: some View {
        Section(L("What this Mac allows")) {
            Toggle(L("Terminals: open a shell on this Mac from Cerea"), isOn: value(\.terminals))
            Toggle(L("Use a project's own opencode setup, which can run programs"), isOn: value(\.projectConfig))
                .disabled(options.engine != "opencode" || options.ownProviders)
        }
    }

    private var folders: some View {
        Section {
            Picker(L("Folders agents may open"), selection: value(\.anyFolder)) {
                Text(L("Only these folders")).tag(false)
                Text(L("Any folder on this Mac")).tag(true)
            }
            .pickerStyle(.radioGroup)
            if !options.anyFolder {
                ForEach(options.folders, id: \.self) { folder in
                    HStack {
                        Image(systemName: "folder").textFont(13).foregroundStyle(Color.inkMuted).accessibilityHidden(true)
                        Text(verbatim: (folder as NSString).abbreviatingWithTildeInPath)
                            .textFont(12).lineLimit(1).truncationMode(.middle)
                            .environment(\.layoutDirection, .leftToRight)
                        Spacer()
                        IconButton(symbol: "minus.circle",
                                   label: L("Remove \((folder as NSString).lastPathComponent)")) {
                            store.computerAgentsForm?.folders.removeAll { $0 == folder }
                        }
                    }
                    .help(folder)
                }
                Button(L("Add Folder…")) { chooseFolders() }.buttonStyle(AppButtonStyle())
            }
        } footer: {
            Text(L("Next, you sign in once in your browser and confirm this Mac in the web interface. Chats can also read the folders your agents open."))
        }
    }

    private func note(_ words: String) -> some View {
        Text(verbatim: words).textFont(12).foregroundStyle(Color.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = true
        panel.prompt = L("Add")
        let store = store
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            MainActor.assumeIsolated {
                for url in panel.urls where store.computerAgentsForm?.folders.contains(url.path) == false {
                    store.computerAgentsForm?.folders.append(url.path)
                }
            }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) }
        else { panel.begin(completionHandler: done) }
    }
}

/// Under "Use my own Mistral plan", as in the web's pairing dialog.
@MainActor
private func noSearch(_ off: Binding<Bool>) -> some View {
    Toggle(isOn: off) { Text(L("Disable Vibe's web search")).textFont(12) }
        .toggleStyle(.switch).controlSize(.small)
        .padding(.leading, 20)
}

/// Pages outside the app.
enum ComputerLinks {
    static let opencode = URL(string: "https://opencode.ai/docs/#install") ?? URL(fileURLWithPath: "/")
}
