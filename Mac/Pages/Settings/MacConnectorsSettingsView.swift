import AppKit
import CereaCore
import SwiftUI

/// Settings, "Connectors": the connectors that run on this Mac.
@MainActor
struct MacConnectorsSettingsView: View {
    let store: MacStore
    @State private var connectorsFileFailed = false

    private var computer: ComputerState { store.computer }
    private var actions: (any ComputerActions)? { store.computerActions }

    var body: some View {
        ComputerPage(store: store, page: .macConnectors,
                     subtitle: L("Connectors that run on this Mac, for your chats."),
                     actions: {
            Button(L("Edit Connectors File…")) { editConnectors() }
        }) {
            PagePart {
                if computer.connectors.isEmpty {
                    PageNote(L("No connectors yet. Add them in the connectors file."))
                } else {
                    Box { ForEach(computer.connectors) { connectorRow($0) } }
                }
            }
        }
        .alert(L("The connectors file couldn't be opened."), isPresented: $connectorsFileFailed) {
            Button(L("OK"), role: .cancel) {}
        }
    }

    private func connectorRow(_ connector: ComputerState.Connector) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: connector.name).textFont(13, .medium)
                if !connector.summary.isEmpty {
                    Text(verbatim: ComputerWords.plain(connector.summary)).textFont(12).foregroundStyle(Color.inkMuted)
                        .lineLimit(2)
                }
                connectorStatus(connector.status)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            if connector.status == .signInNeeded {
                Button(L("Sign In")) { actions?.signInConnector(connector.id) }
                    .accessibilityLabel(L("Sign in to \(connector.name)"))
                    .disabled(connector.changing)
            }
            if connector.status == .signingIn {
                Button(L("Cancel")) { actions?.cancelConnectorSignIn(connector.id) }
                    .accessibilityLabel(L("Cancel the sign-in to \(connector.name)"))
            }
            ProgressView().controlSize(.small)
                .opacity(connector.changing || connector.status == .signingIn ? 1 : 0)
                .accessibilityHidden(true)
            Toggle(connector.name, isOn: Binding(get: { connector.enabled },
                                                 set: { actions?.setConnector(connector.id, enabled: $0) }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                .disabled(connector.changing)
        }
    }

    @ViewBuilder private func connectorStatus(_ status: ComputerState.Connector.Status) -> some View {
        switch status {
        // Said only when something is up.
        case .ready:
            EmptyView()
        case .signInNeeded:
            connectorLine(L("Sign in to use it"), color: .warn)
        case .signingIn:
            connectorLine(L("Waiting for your browser"), color: .inkMuted)
        case .failed(let why):
            connectorLine(ComputerWords.plain(why), color: .danger)
        }
    }

    private func connectorLine(_ words: String, color: Color) -> some View {
        Text(verbatim: words).textFont(12).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }

    /// The user's editor for this kind of file, or TextEdit when none is set.
    private func editConnectors() {
        guard let actions else { return }
        guard let path = actions.connectorsFile() else {
            connectorsFileFailed = true
            return
        }
        let url = URL(fileURLWithPath: path)
        let workspace = NSWorkspace.shared
        if workspace.urlForApplication(toOpen: url) != nil {
            workspace.open(url)
        } else if let editor = workspace.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            workspace.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
