import CereaCore
import AppKit
import SwiftUI

/// A command to copy to a terminal elsewhere.
struct CommandBox: View {
    var title: String? = nil
    let text: String
    /// Said by the copy button.
    let what: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let title { Text(verbatim: title).textFont(11).foregroundStyle(Color.inkMuted) }
            HStack(alignment: .top, spacing: 6) {
                Text(verbatim: text).textFont(11, design: .monospaced).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless).help(L("Copy")).accessibilityLabel(L("Copy the command: \(what)"))
            }
            .padding(8)
            .background(Color.sunken, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
    }
}

/// Adds a computer for coding agents: the commands to run there, with the options of the web
/// interface, and how to keep it running. The computer is approved in the web interface, unless the
/// command carries a one-time code (from `severalAgentsRevision` on).
struct PairComputerView: View {
    let store: MacStore
    let server: URL
    let close: () -> Void
    @State private var choices = AgentEnrollment()
    @State private var advancedShown = false
    @State private var downloadShown = false
    @State private var linux = false
    @State private var pairing: PairingModel?
    /// The computers that were paired when the sheet opened.
    @State private var known: Set<String>?

    private var several: Bool { (store.pages?.revision ?? 0) >= CereaClient.severalAgentsRevision }
    private var paired: Set<String> {
        Set(store.agents.computers.filter { $0.status != .unconfirmed && !$0.cloud }.map(\.id))
    }

    private var address: String { server.absoluteString }

    private var waiting: [AgentComputer] { store.agents.computers.filter { $0.status == .unconfirmed } }

    var body: some View {
        CodeSheetFrame(title: L("Pair a Computer"), width: 560) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(several ? L("Run these on the computer your coding agents run on.")
                         : L("Run these on the computer your coding agents run on, then confirm it."))
                        .textFont(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                    if several {
                        if let pairing {
                            AgentPairingForm(pairing: pairing, server: address, startsOpen: store.samplePairingAdvanced) {
                                downloads
                            }
                        }
                    } else {
                        install
                        options
                    }
                    arrived
                    keep
                    Text(L("This Mac is connected from Settings, under This Mac."))
                        .textFont(11).foregroundStyle(Color.inkFaint).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8)
            }
            // A picture with "Advanced" open takes the whole of it.
            .frame(height: store.samplePairingAdvanced ? 920 : 480)
        } buttons: {
            Button(L("Close"), action: close).keyboardShortcut(.cancelAction)
        }
        // A computer that checks in is shown without asking for it.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { store.agentsActions?.readComputers() }
            }
        }
        .task {
            guard several, let context = store.pages else { return }
            let made = pairing ?? PairingModel(context)
            pairing = made
            await made.watch()
        }
        // One that the code paired needs nothing more here.
        .onChange(of: paired, initial: true) { _, now in
            guard several, store.agents.phase == .ready || store.agents.phase == .hidden else { return }
            if let known { if !now.isSubset(of: known) { close() } } else { known = now }
        }
    }

    private var install: some View {
        VStack(alignment: .leading, spacing: 6) {
            CommandBox(title: L("Install, enroll and run"), text: choices.command(server: address),
                       what: L("Install, enroll and run"))
            Text(L("“enroll” signs the computer into your account. “run” starts the agent, which connects from there and appears below."))
                .textFont(11).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            downloads
        }
    }

    private var downloads: some View {
        DisclosureGroup(L("Download manually"), isExpanded: $downloadShown) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(AgentEnrollment.downloads, id: \.self) { download($0) }
            }
            .padding(.top, 4)
        }
        .textFont(11)
    }

    private func download(_ name: String) -> some View {
        Button(name) {
            if let url = URL(string: AgentEnrollment.download(name, server: address)) { store.actions.openLink(url) }
        }
        .buttonStyle(.link).textFont(11)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Options for this computer")).textFont(12, .semibold).accessibilityAddTraits(.isHeader)
            option(L("Use a project's own opencode setup"),
                   L("Off (recommended): a project's own opencode settings, extensions and instructions are ignored. On: code that came with the project can run as soon as a session starts there."),
                   $choices.allowProjectConfig, risky: true)
                .disabled(choices.keepsOwnProviders)
            if choices.engine == .opencode {
                option(L("Install opencode"), L("For a computer that does not have it yet."), $choices.installOpencode)
            }
            DisclosureGroup(isExpanded: $advancedShown) { advanced.padding(.top, 8) } label: {
                Text(verbatim: advancedTitle).textFont(12)
            }
        }
    }

    private var advancedTitle: String {
        let changed = String(choices.advancedChanged)
        return choices.advancedChanged == 0 ? L("Advanced") : L("Advanced (\(changed) changed)")
    }

    private var advanced: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("Coding engine"), selection: $choices.engine) {
                Text(verbatim: "opencode").tag(AgentEnrollment.Engine.opencode)
                Text(verbatim: "goose").tag(AgentEnrollment.Engine.goose)
                Text(verbatim: "Mistral Vibe").tag(AgentEnrollment.Engine.vibe)
            }
            .fixedSize()
            billingAndTerminals
            agentOptions
            fileOptions
        }
    }

    @ViewBuilder private var billingAndTerminals: some View {
        option(L("Bill to my default group"),
               L("Follows the group you pick in the console, instead of one fixed group for this computer."),
               $choices.billToDefault)
        option(L("Terminals"),
               L("A real shell on this computer: anyone who controls your session can run commands as you, with no permission rule in the way."),
               $choices.allowTerminal, risky: true)
        if choices.allowTerminal {
            Stepper(value: $choices.maxTerminals, in: 1...64) {
                let most = String(choices.maxTerminals)
                Text(L("At most \(most) terminals open at once")).textFont(12)
            }
            .padding(.leading, 20).fixedSize()
        }
    }

    @ViewBuilder private var agentOptions: some View {
        option(L("Slash commands that run shell"),
               L("A slash command may run a shell snippet from the project before any permission is asked."),
               $choices.allowCommandShell, risky: true)
        option(L("Background subagents"), L("A task can keep running after its turn ends."),
               $choices.allowBackgroundSubagents)
        option(L("No agent tools"),
               L("Sessions cannot find, read, start or message each other, or manage your schedules."),
               $choices.noAgentTools)
        if choices.engine != .goose {
            option(L("Keep the engine's own providers"),
                   // An older server's galopin lists them only with a flag that is gone.
                   choices.engine == .opencode && (store.pages?.revision ?? 0) >= 6
                       ? L("Leaves opencode's built-in providers enabled beside the server's models, its free models included.")
                       : L("Leaves the coding engine's built-in providers enabled beside the server's models."),
                   $choices.allowOpencodeProvider)
                .disabled(choices.allowProjectConfig)
        }
        // The galopin of an older server doesn't know the flag.
        if choices.engine == .vibe, choices.allowOpencodeProvider, (store.pages?.revision ?? 0) >= 6 {
            option(L("Disable Vibe's web search"),
                   L("Vibe does not search the web with your Mistral account."), $choices.noVibeSearch)
                .padding(.leading, 20)
        }
    }

    @ViewBuilder private var fileOptions: some View {
        lines(L("Workspace folders"),
              L("Only these folders, and what is below them, can be opened; with none listed, any can. One a line."),
              $choices.workspaceRoots)
        lines(L("Hide files"),
              L("Files matching these patterns are hidden too, besides the built-in list of secrets. One a line."),
              $choices.fileDeny)
        option(L("Drop the built-in secret list"),
               L("Stops hiding .env files and private keys in the explorer."), $choices.noDefaultFileDeny, risky: true)
    }

    private var arrived: some View {
        VStack(alignment: .leading, spacing: 6) {
            if waiting.isEmpty {
                Text(L("A computer that checks in shows here.")).textFont(12).foregroundStyle(Color.inkMuted)
            }
            ForEach(waiting) { computer in
                HStack(spacing: 8) {
                    Image(systemName: "laptopcomputer").foregroundStyle(Color.inkMuted).accessibilityHidden(true)
                    Text(verbatim: computer.name).textFont(12, .medium).lineLimit(1)
                    ResourceTag(text: L("Waiting for your approval"), color: .warn)
                    Spacer(minLength: 8)
                    Button(L("Approve on the Web…")) { store.actions.openAgentsOnTheWeb() }.controlSize(.small)
                }
            }
        }
    }

    private var keep: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Keep it running")).textFont(12, .semibold).accessibilityAddTraits(.isHeader)
            Text(L("Once the computer is confirmed, run this once. It starts galopin when you log in and restarts it if it stops."))
                .textFont(11).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            Picker(L("Operating system"), selection: $linux) {
                Text(verbatim: "macOS").tag(false)
                Text(verbatim: "Linux").tag(true)
            }
            .pickerStyle(.segmented).fixedSize()
            CommandBox(text: AgentEnrollment.keepRunning, what: L("Keep it running"))
            CommandBox(title: L("To undo it"), text: AgentEnrollment.stopKeeping, what: L("To undo it"))
            if linux {
                CommandBox(title: L("On a server that runs with nobody logged in, also once (it may need sudo)"),
                           text: AgentEnrollment.linger, what: L("Keep running with nobody logged in"))
            } else {
                Text(L("Its log is \(AgentEnrollment.macLog)")).textFont(11).foregroundStyle(Color.inkMuted)
                    .textSelection(.enabled)
            }
        }
    }
}

@MainActor
private func option(_ title: String, _ text: String, _ on: Binding<Bool>, risky: Bool = false) -> some View {
    Toggle(isOn: on) {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                if risky { Image(systemName: "exclamationmark.triangle").textFont(10).accessibilityLabel(L("Warning")) }
                Text(verbatim: title).textFont(12, .medium)
            }
            .foregroundStyle(risky ? Color.warn : Color.ink)
            Text(verbatim: text).textFont(11).foregroundStyle(Color.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    .toggleStyle(.checkbox)
}

@MainActor
private func lines(_ title: String, _ help: String, _ text: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 3) {
        Text(verbatim: title).textFont(12, .medium)
        Text(verbatim: help).textFont(11).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
        ResourceTextArea(label: title, text: text, height: 52, monospaced: true)
    }
}

/// The command and its options from `severalAgentsRevision` on, as in the web's pairing dialog.
private struct AgentPairingForm<Downloads: View>: View {
    @Bindable var pairing: PairingModel
    let server: String
    /// Pictures: "Advanced" is open.
    let startsOpen: Bool
    @State private var advancedShown = false
    @ViewBuilder var downloads: () -> Downloads

    private var defaultGroup: BillingGroup? { pairing.groups.first(where: \.isDefault) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            command
            allows
            options
        }
        .onAppear { advancedShown = startsOpen }
    }

    private var command: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !pairing.groupsRead {
                note(L("Reading your billing groups…"))
            } else if let command = pairing.command(server: server) {
                CommandBox(title: L("Install, enroll and run"), text: command, what: L("Install, enroll and run"))
                if pairing.code != nil {
                    note(L("With this command the computer needs no confirmation. That works once, within 10 minutes of copying it, and only on your account, so do not share it."))
                }
            } else {
                Text(L("Choose which group to bill, below, to get the command.")).textFont(11)
                    .foregroundStyle(Color.warn).fixedSize(horizontal: false, vertical: true)
            }
            note(L("“enroll” signs the computer into your account. “run” starts the agent, which connects from there. A computer that needs confirming appears below."))
            downloads()
        }
    }

    private var allows: some View {
        VStack(alignment: .leading, spacing: 4) {
            note(L("Pairing lets this computer run terminals, slash commands that run shell, agent tools and background subagents. Turn one off on the computer with “galopin policy set”."))
            if pairing.choices.loadsProjectSetup { note(L("Each project's own opencode setup is always loaded.")) }
            note(L("Pairing this computer again turns all of these on again and uses the agent, billing group and models chosen here. It keeps the other settings, unless you set them here."))
            note(L("To return its permissions and features to the defaults, run “galopin reset” first."))
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Options for this computer")).textFont(12, .semibold).accessibilityAddTraits(.isHeader)
            Picker(L("Install and configure"), selection: $pairing.choices.install) {
                Text(L("Automatic")).tag(AgentPairing.Install.auto)
                Text(verbatim: "opencode").tag(AgentPairing.Install.opencode)
                Text(verbatim: "Mistral Vibe").tag(AgentPairing.Install.vibe)
                Text(verbatim: "goose").tag(AgentPairing.Install.goose)
                Text(L("Nothing: opencode is already on this computer")).tag(AgentPairing.Install.present)
            }
            .fixedSize()
            note(pairing.choices.install == .auto
                 ? L("Uses the agents already on the computer, and installs opencode if there are none.")
                 : L("The coding agent this computer runs. Mistral Vibe needs uv to install."))
            if pairing.groups.count > 1 && defaultGroup == nil { group }
            DisclosureGroup(isExpanded: $advancedShown) { advanced.padding(.top, 8) } label: {
                Text(verbatim: advancedTitle).textFont(12)
            }
        }
    }

    private var advancedTitle: String {
        let count = pairing.choices.advancedChanged(pairing.groups)
        let changed = String(count)
        return count == 0 ? L("Advanced") : L("Advanced (\(changed) changed)")
    }

    private var advanced: some View {
        VStack(alignment: .leading, spacing: 8) {
            if pairing.groups.count > 1 && defaultGroup != nil { group }
            // goose has no providers of its own to keep.
            if pairing.choices.engine != "goose" {
                option(L("Force Pystino models"),
                       pairing.choices.engine == "vibe"
                           ? L("On: the agent uses only the models provided here. Turn off to also keep Vibe's built-in Mistral provider. Sign in to Mistral on this computer with “galopin launch vibe -- --setup”: its models are listed once you have. The sign-in is kept in the system keyring or, on a Linux computer without one, in files that commands the agent runs can read. Usage is billed to your own Mistral account and not tracked here. Vibe can then search the web with that account, under the “Fetch or search the web” rule. For your personal use under Mistral's terms: don't share the account.")
                           : L("On: the agent uses only the models provided here. Turn off to also keep opencode's own providers, including opencode's free models; their usage is not tracked here."),
                       $pairing.choices.forceModels)
            }
            lines(L("Workspace folders"),
                  L("Only these folders, and anything below them, can be opened as a workspace; with none listed, anywhere can. One a line."),
                  $pairing.choices.workspaceRoots)
            lines(L("Hide files"),
                  L("Hides files matching these names or paths (like *.secret or config/prod.yml) from the file browser and from agents' shared folders. One a line."),
                  $pairing.choices.fileDeny)
        }
    }

    private var group: some View {
        VStack(alignment: .leading, spacing: 3) {
            Picker(L("Bill to group"), selection: $pairing.choices.group) {
                if let found = defaultGroup {
                    let name = found.id
                    Text(L("\(name) (your default group)")).tag("")
                } else {
                    Text(L("Choose a group")).tag("")
                }
                ForEach(pairing.groups.filter { !$0.isDefault }) { other in Text(verbatim: other.id).tag(other.id) }
            }
            .fixedSize()
            note(L("With your default group, this computer follows the default you set, even after you change it. Any other group stays fixed until you pair again or run “galopin auth group”."))
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).textFont(11).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
    }
}
