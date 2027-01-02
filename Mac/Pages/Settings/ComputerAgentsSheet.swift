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

    private var modelsForced: Bool { store.pages?.ownModelsOff == true }

    /// A choice made before stays: the server holds it back while the administrator doesn't allow it.
    private var providersLocked: Bool { modelsForced && !coding.options.ownProviders }

    /// opencode can't be installed from here, so it has to be there. Automatic needs one agent.
    private var engineMissing: Bool {
        switch options.engine {
        case "opencode": coding.engines.first { $0.id == "opencode" }?.installed == false
        case "auto": coding.autoEngine == nil && !coding.lookingForAgents
        default: false
        }
    }

    /// The agent that pairing will take, as far as this Mac shows it.
    private var expected: String {
        options.engine == "auto" ? coding.autoEngine ?? "opencode" : options.engine
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                engine
                if expected != "goose" { providers }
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
                ForEach(ComputerCoding.choosableEngines, id: \.self) { id in
                    Text(verbatim: id == "auto" ? L("Automatic") : ComputerCoding.name(id)).tag(id)
                }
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
            Text(options.engine == "auto" ? L("Uses the coding agents already on this Mac.")
                 : L("The program that does the coding."))
        }
    }

    /// Vibe has one switch for its own plan. Not shown for goose, which has no providers of its own.
    private var providers: some View {
        Section {
            switch expected {
            case "vibe":
                Toggle(L("Use my own Mistral plan"), isOn: value(\.ownProviders)).disabled(providersLocked)
                note(ComputerWords.ownPlan)
            default:
                Toggle(L("Keep opencode's own providers"), isOn: value(\.ownProviders)).disabled(providersLocked)
                note(L("opencode's built-in providers stay available beside your server's models, and their models, its free ones included, are listed too. Your server doesn't bill or track them."))
            }
            if modelsForced { note(options.ownProviders ? ComputerWords.ownModelsHeld : L("Your administrator allows only Pystino's models.")) }
            if options.engine == "auto" {
                note(L("All the coding agents found on this Mac run, and this switch covers each of them."))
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
            note(L("Pairing lets this computer run terminals, slash commands that run shell, agent tools and background subagents."))
            if options.engine == "opencode" || options.engine == "auto" {
                note(L("Each project's own opencode setup is always loaded."))
            }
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

/// Pages outside the app.
enum ComputerLinks {
    static let opencode = URL(string: "https://opencode.ai/docs/#install") ?? URL(fileURLWithPath: "/")
}
