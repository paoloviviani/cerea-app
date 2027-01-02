import AppKit
import CereaCore
import SwiftUI

/// Settings, "Connection": connecting this Mac, what an earlier setup left, and the log.
@MainActor
struct ConnectionSettingsView: View {
    @Bindable var store: MacStore
    @State private var confirmingTakeOver = false
    @State private var confirmingDisconnect = false

    private var computer: ComputerState { store.computer }
    private var actions: (any ComputerActions)? { store.computerActions }
    private var connected: Bool { computer.isConnected }
    private var needsSignIn: Bool { computer.needsSignIn(store) }
    private var checkedOffline: Bool { computer.checkedOffline(store) }

    var body: some View {
        ComputerPage(store: store, page: .connection) {
            PagePart {
                Box {
                    // One row, whatever the state.
                    VStack(alignment: .leading, spacing: 10) {
                        if needsSignIn {
                            explanation(L("Sign in to Cerea first, then connect this Mac."))
                        } else if let install = computer.takeOverInstall {
                            installing(install)
                        } else {
                            header
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
            if let found = computer.leftovers, !needsSignIn { ComputerLeftoversSection(store: store, found: found) }
            if let twice = computer.listedTwice, connected && !needsSignIn && computer.takeOverInstall == nil {
                ComputerListedTwiceSection(store: store, twice: twice)
            }
            if !computer.log.isEmpty { log }
            if !computer.version.isEmpty && !needsSignIn {
                PageNote(L("Connection software \(computer.version), updated with the app."))
                    .textSelection(.enabled).padding(.top, 14)
            }
        }
        .confirmationDialog(L("Stop the other app's connection?"), isPresented: $confirmingTakeOver) {
            Button(L("Stop It and Use It Here")) { actions?.takeOver(stopOther: true) }
        } message: {
            Text(takeOverWarning)
        }
        .confirmationDialog(L("Disconnect this Mac?"), isPresented: $confirmingDisconnect) {
            Button(L("Disconnect"), role: .destructive) { actions?.disconnect() }
        } message: {
            Text(computer.codingAgents
                 ? L("Chats stop using its folders and connectors, and your server forgets this Mac. The folders and connectors chosen here are forgotten. Coding agents on this Mac stop working too.")
                 : L("Chats stop using its folders and connectors, and your server forgets this Mac. The folders and connectors chosen here are forgotten."))
        }
    }

    private var takeOverWarning: String {
        var codingAgents = computer.codingAgents
        if case .notConnected(let existing?) = computer.phase { codingAgents = existing.codingAgents }
        if codingAgents {
            return L("The other app stops connecting this Mac, and Cerea does it from here. Your coding agents keep working.")
        }
        return L("The other app stops connecting this Mac, and Cerea does it from here.")
    }

    // MARK: State

    @ViewBuilder private var header: some View {
        switch computer.phase {
        case .checking:
            if checkedOffline {
                let words = ComputerWords.problem(.offline)
                title(words.title, symbol: "exclamationmark.triangle")
                explanation(words.detail)
                Button(L("Try Again")) { actions?.dismissProblem(); actions?.refresh() }
                    .buttonStyle(AppButtonStyle(kind: .primary))
            } else {
                waiting(L("Checking this Mac…"))
            }
        case .unavailable:
            title(L("This Mac can't be connected with this copy of Cerea"), symbol: "exclamationmark.triangle")
            explanation(L("A part it needs is missing. Download the latest release of Cerea."))
            Link(L("Get Cerea"), destination: store.about.project).textFont(13)
        case .notAllowed:
            title(L("Connecting a computer isn't available to you"), symbol: "lock")
            explanation(L("Your server doesn't offer it. Ask whoever runs your server: it may need a newer version of Cerea."))
            Button(L("Check Again")) { actions?.refresh() }.buttonStyle(AppButtonStyle())
        case .notConnected(let existing):
            if let existing {
                title(L("This Mac is already set up"), symbol: "laptopcomputer")
                explanation(L("Another app, such as the Cerea desktop app or the command line, connected this Mac to your server. Cerea can use that connection, so your Mac is not listed twice."))
                if existing.inUse { explanation(L("That app is connected now.")) }
                if existing.codingAgents { explanation(L("It also runs coding agents, which keep working.")) }
                if let engine = existing.engine { explanation(installFirst(engine)) }
                if existing.opencodeMissing {
                    explanation(L("Its coding agents use opencode, which isn't installed on this Mac for this app to use. You can still press Use It, but agents won't work until opencode is installed."))
                    Link(L("How to Install It"), destination: ComputerLinks.opencode).textFont(12)
                }
                Flow(spacing: 8) {
                    Button(L("Use It")) {
                        if existing.inUse { confirmingTakeOver = true } else { actions?.takeOver(stopOther: false) }
                    }
                    .buttonStyle(AppButtonStyle(kind: .primary))
                    Button(L("Connect This Mac on Its Own")) { actions?.connect() }.buttonStyle(AppButtonStyle())
                    spinner
                }
                .disabled(computer.busy)
                explanation(L("With a connection of its own, this Mac is listed twice on your server, and the other app's connection stays as it is."))
            } else {
                title(L("This Mac is not connected"), symbol: "laptopcomputer")
                explanation(L("Connecting lets your chats use the folders and connectors you choose on this Mac. You sign in once in your browser."))
                HStack(spacing: 8) {
                    Button(L("Connect This Mac")) { actions?.connect() }.buttonStyle(AppButtonStyle(kind: .primary))
                    spinner
                }
                .disabled(computer.busy)
            }
        case .signingIn:
            waiting(L("Waiting for your browser"))
            explanation(L("Finish signing in there, then come back here."))
            Button(L("Cancel")) { actions?.cancelConnect() }.buttonStyle(AppButtonStyle())
                .keyboardShortcut(.cancelAction)
        case .connected(let run):
            running(run)
        }
    }

    private func installFirst(_ engine: String) -> String {
        engine == "vibe"
            ? L("Its coding agents use Vibe, so Use It installs Vibe first. This can take a few minutes, and Vibe needs the program uv. The other app's connection keeps working until then.")
            : L("Its coding agents use \(ComputerCoding.name(engine)), so Use It installs \(ComputerCoding.name(engine)) first. This can take a few minutes. The other app's connection keeps working until then.")
    }

    /// The engine installed before the other app's connection is stopped.
    @ViewBuilder private func installing(_ install: ComputerState.TakeOverInstall) -> some View {
        waiting(L("Installing \(ComputerCoding.name(install.engine))…"))
        if !install.line.isEmpty { explanation(ComputerWords.plain(install.line)) }
        explanation(L("The other app's connection keeps working meanwhile."))
        Button(L("Cancel")) { actions?.cancelConnect() }.buttonStyle(AppButtonStyle())
            .keyboardShortcut(.cancelAction)
    }

    @ViewBuilder private func running(_ run: ComputerState.Run) -> some View {
        let status = ComputerWords.status(run)
        let name = computer.name.isEmpty ? L("This Mac") : computer.name
        HStack(spacing: 10) {
            Image(systemName: "laptopcomputer").textFont(20).foregroundStyle(Color.inkMuted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).textFont(13, .semibold).textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 6) {
                    dot(status.tone)
                    Text(verbatim: status.words).textFont(12).foregroundStyle(Color.inkMuted)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("Status"))
                .accessibilityValue(status.words)
            }
            Spacer(minLength: 0)
            spinner
        }
        switch run {
        case .heldByAnother:
            explanation(L("Something else on this Mac holds this connection, such as the Cerea desktop app or a command in Terminal. It starts here again when that lets go."))
        case .failed(let line):
            explanation(L("The connection didn't start, or kept stopping. Press Start to try again. Its last message:"))
            if !line.isEmpty {
                Text(verbatim: ComputerWords.plain(line))
                    .textFont(12, design: .monospaced).foregroundStyle(Color.ink)
                    .textSelection(.enabled).lineLimit(4).truncationMode(.middle)
                    .environment(\.layoutDirection, .leftToRight)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.dangerSubtle, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }
        default:
            EmptyView()
        }
        Flow(spacing: 8) {
            switch run {
            case .off, .failed:
                Button(L("Start")) { actions?.start() }.buttonStyle(AppButtonStyle(kind: .primary))
            case .heldByAnother:
                Button(L("Stop It and Use It Here")) { confirmingTakeOver = true }
                    .buttonStyle(AppButtonStyle(kind: .primary))
                Button(L("Try Again")) { actions?.start() }.buttonStyle(AppButtonStyle())
            case .starting, .running:
                Button(L("Stop")) { actions?.stop() }.buttonStyle(AppButtonStyle())
            }
            Button(L("Disconnect…")) { confirmingDisconnect = true }.buttonStyle(AppButtonStyle(kind: .deny))
        }
        .disabled(computer.busy && !computer.confirming)
    }

    private func title(_ words: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).textFont(15).foregroundStyle(Color.inkMuted).accessibilityHidden(true)
            Text(verbatim: words).textFont(13, .semibold).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func explanation(_ words: String) -> some View {
        Text(verbatim: words).textFont(12).foregroundStyle(Color.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func waiting(_ words: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(verbatim: words).textFont(13, .semibold)
        }
    }

    /// Keeps its place while nothing is under way.
    private var spinner: some View {
        ProgressView().controlSize(.small)
            .opacity(computer.busy ? 1 : 0)
            .accessibilityLabel(L("Working…"))
            .accessibilityHidden(!computer.busy)
    }

    @ViewBuilder private func dot(_ tone: ComputerWords.Tone) -> some View {
        switch tone {
        case .busy: LiveDot().accessibilityHidden(true)
        case .good: circle(.ok)
        case .warn: circle(.warn)
        case .bad: circle(.danger)
        case .idle: circle(.inkFaint)
        }
    }

    private func circle(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
    }

    // MARK: Log

    private var log: some View {
        let text = computer.log.joined(separator: "\n")
        return PagePart {
            DisclosureGroup(isExpanded: $store.computerLogOpen) {
                VStack(alignment: .trailing, spacing: 6) {
                    ScrollView {
                        Text(verbatim: text)
                            .textFont(12, design: .monospaced).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .defaultScrollAnchor(.bottom)
                    .frame(height: 160)
                    .environment(\.layoutDirection, .leftToRight)
                    .background(Color.sunken, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .accessibilityLabel(L("Log"))
                    CopyButton(text: text, label: L("Copy the log"), showsTitle: true)
                }
            } label: {
                Text(L("Log")).textFont(13)
            }
        }
    }
}
