import CereaCore
import AppKit
import SwiftUI

/// The user's computers, as connectors: each with what it offers.
struct ComputersSectionView: View {
    let store: MacStore
    let page: ConnectorsPageModel
    @State private var removing: ComputerListing?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if page.computers.isEmpty {
                PagePart { PageNote(L("No computer is connected yet.")) }
            }
            ForEach(page.computers) { part($0) }
            if page.browserExtensionOffered { BrowserExtensionCard(store: store, context: page.context) }
        }
        .confirmationDialog(removing?.pending == true ? L("Reject “\(removing?.name ?? "")”?")
                                                      : L("Remove “\(removing?.name ?? "")”?"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { computer in
            Button(computer.pending == true ? L("Reject") : L("Remove"), role: .destructive) {
                Task { await page.remove(computer: computer.id) }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: { computer in
            Text(computer.agents?.used == true
                 ? L("This also ends coding agents on that computer. Its connectors leave your chats and it must be enrolled again.")
                 : L("Its connectors leave your chats and it must be enrolled again. If the computer is lost, also end its sign-in where you sign in to Cerea."))
        }
    }

    private func state(_ computer: ComputerListing) -> (String, Color) {
        if computer.pending == true { return (L("Waiting for your approval"), .warn) }
        return computer.online == true ? (L("Online"), .ok) : (L("Offline"), .inkMuted)
    }

    private func part(_ computer: ComputerListing) -> some View {
        let busy = page.busy.contains(computer.id)
        let (words, color) = state(computer)
        let connectors = page.connectors(on: computer)
        let browser = page.context.has("browser") ? computer.connectors?.browser : nil
        let forAgents = computer.agents?.used == false && computer.agents?.switchable == true
        return PagePart(title: computer.name, status: words, statusColor: color,
                        icon: computer.kind == "browser" ? "globe"
                            : computer.kind == "cloud_environment" ? "cloud" : "laptopcomputer",
                        actions: {
            if busy { ProgressView().controlSize(.small) }
            if computer.removable != false && computer.pending != true {
                Button(L("Remove…")) { removing = computer }.buttonStyle(AppButtonStyle(kind: .deny)).disabled(busy)
                    .accessibilityLabel(L("Remove \(computer.name)"))
            }
        }) {
            ResourceProblemLine(problem: page.problems[computer.id])
            if computer.enrollAgain != nil {
                PageNote(L("Must be enrolled again: run “galopin enroll” on it."), color: .warn)
            }
            if computer.pending == true || browser != nil || forAgents || !connectors.isEmpty {
                Box(lazy: true) {
                    if computer.pending == true { approval(computer, busy) }
                    if let browser { browserRow(computer, browser, busy) }
                    if browser != nil {
                        BoxRow(title: L("Use for browsing by default"),
                               detail: page.openedBrowser == computer.id ? L("Opened on \(computer.name).") : nil) {
                            RowSwitch(name: L("Use for browsing by default"), isOn: Binding(
                                get: { computer.connectors?.browserDefault == true },
                                set: { on in Task { await page.setBrowserDefault(computer: computer.id, on) } }))
                                .disabled(busy)
                        }
                    }
                    if forAgents {
                        BoxRow(title: L("Coding agents")) {
                            Button(L("Use for Coding Agents")) { Task { await page.useForAgents(computer: computer.id) } }
                                .disabled(busy)
                        }
                    }
                    ForEach(connectors) {
                        ConnectorRow(store: store, page: page, connector: $0, title: $0.computer?.server ?? $0.name)
                    }
                }
            }
        }
    }

    @ViewBuilder private func approval(_ computer: ComputerListing, _ busy: Bool) -> some View {
        if computer.agents?.used == true {
            BoxRow(title: L("Approval"), detail: L("A computer that runs coding agents is approved in the web interface.")) {
                Button(L("Open the Web Interface")) { store.actions.openAgentsOnTheWeb() }
                Button(L("Reject…")) { removing = computer }.buttonStyle(AppButtonStyle(kind: .deny)).disabled(busy)
            }
        } else {
            BoxRow(title: L("Approval"), detail: L("Approve it only if you connected it yourself.")) {
                Button(L("Approve")) { Task { await page.confirm(computer: computer.id) } }.disabled(busy)
                Button(L("Reject…")) { removing = computer }.buttonStyle(AppButtonStyle(kind: .deny)).disabled(busy)
            }
        }
    }

    private func browserRow(_ computer: ComputerListing, _ state: String, _ busy: Bool) -> some View {
        BoxRow(title: L("Browser"), detail: browserWords(state, computer.connectors?.browserReason)) {
            Button(L("Open Browser")) { Task { await page.openBrowser(computer: computer.id) } }
                .disabled(busy || (state != "ready" && state != "busy"))
        }
    }

    private func browserWords(_ state: String, _ reason: String?) -> String {
        // Only older servers say this.
        if reason == "outdated" { return L("An old version. Update galopin on that computer.") }
        return switch state {
        case "ready": L("Ready")
        case "busy": L("In use by a task")
        case "offline": L("Set up but not running")
        default: L("Not responding")
        }
    }
}

/// The commands that connect another computer, to copy there.
struct AddComputerView: View {
    let store: MacStore
    let server: URL

    private var address: String {
        var text = server.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("On that computer, in a terminal:")).textFont(13, .semibold)
            command(L("Install galopin"), "curl -fsSL '\(address)/galopin/install.sh' | sh")
            command(L("Enroll it for connectors"), "~/.local/bin/galopin enroll --connectors-only --cerea '\(address)'")
            command(L("Keep it running"), "~/.local/bin/galopin run")
            Text(L("This Mac is connected from Settings, under This Mac.")).textFont(12).foregroundStyle(Color.inkMuted)
            if let guide = URL(string: "https://paoloviviani.github.io/Cerea/docs/local-connectors/") {
                Button(L("Guide")) { store.actions.openLink(guide) }.buttonStyle(.link).textFont(12)
            }
        }
        .padding(14)
        .frame(width: 440)
    }

    private func command(_ title: String, _ text: String) -> some View {
        CommandBox(title: title, text: text, what: title)
    }
}

/// The browser extension: what it is for, its download, and how to load it into Chrome or Edge.
struct BrowserExtensionCard: View {
    let store: MacStore
    let context: PageContext
    @State private var stepsShown = false

    var body: some View {
        PagePart(title: L("Your browser")) {
            Box {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Let the assistant use your browser")).textFont(13, .medium)
                    Text(L("Add the Cerea extension to Chrome or Edge. The assistant can then do tasks in one group of tabs, signed in to sites as you are, and asks you before anything that commits."))
                        .textFont(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                    Text(L("Needs Chrome or Edge 125 or newer on a computer.")).textFont(12).foregroundStyle(Color.inkMuted)
                    HStack(spacing: 8) {
                        Button(L("Download the Extension")) {
                            store.actions.openLink(context.client.webPage("api/v2/browser-extension/download"))
                        }
                        Button(stepsShown ? L("Hide the Steps") : L("How to Install")) { stepsShown.toggle() }
                    }
                    if stepsShown { steps }
                }
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 6) {
            step(1, L("Unzip the file into a folder of its own and keep it: the browser reads the extension from there."))
            step(2, L("Open the extensions page of Chrome or Edge and turn on Developer mode."))
            CommandBox(text: "chrome://extensions", what: "chrome://extensions")
            CommandBox(text: "edge://extensions", what: "edge://extensions")
            step(3, L("Choose Load unpacked and pick the unzipped folder."))
            step(4, L("Click the Cerea button in the toolbar, enter this address and sign in."))
            CommandBox(text: context.serverAddress.absoluteString, what: L("The server's address"))
            Text(L("The browser then appears on this page.")).textFont(12).foregroundStyle(Color.inkMuted)
            Text(L("To update, download it again, replace the files in the folder and choose Reload on the extensions page."))
                .textFont(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            if let guide = URL(string: "https://paoloviviani.github.io/Cerea/docs/browser-extension/") {
                Button(L("Browser Extension Guide")) { store.actions.openLink(guide) }.buttonStyle(.link).textFont(12)
            }
        }
        .padding(.top, 4)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: "\(number).").textFont(12, .semibold)
            Text(verbatim: text).textFont(12).fixedSize(horizontal: false, vertical: true)
        }
    }
}
