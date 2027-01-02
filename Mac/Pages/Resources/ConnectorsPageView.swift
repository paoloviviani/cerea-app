import CereaCore
import AppKit
import SwiftUI

/// Resources, "Remote connectors" and "Local connectors": one list of the server's, split by where each
/// one runs.
struct ConnectorsPageView: View {
    let store: MacStore
    let context: PageContext
    let local: Bool

    var body: some View {
        let page = store.resourceView.model(context, "connectors") { ConnectorsPageModel($0) }
        let view = store.resourceView
        Group {
            if !local, let form = view.connectorForm {
                ConnectorFormView(store: store, page: page, open: form)
            } else if let id = view.openConnector, let connector = page.connector(id),
                      (connector.kind == "computer") == local {
                ConnectorDetailView(store: store, page: page, connector: connector)
            } else if local {
                LocalConnectorsView(store: store, page: page)
            } else {
                RemoteConnectorsView(store: store, page: page)
            }
        }
        .task { await page.load() }
        // Coming back from the browser.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await page.load() }
        }
    }
}

extension ConnectorInfo {
    /// The state in the user's words.
    var stateWords: String {
        switch status {
        case "ready": L("Ready")
        case "needs_sign_in": detail?.auth?.type == "own_key" ? L("No key yet") : L("Needs sign-in")
        case "name_clash": L("Same name as another connector: rename it")
        case "unavailable": L("Unavailable")
        default: L("Unknown")
        }
    }

    var stateColor: Color {
        switch status {
        case "ready": .ok
        case "needs_sign_in", "name_clash": .warn
        default: .inkMuted
        }
    }

    /// What the row says instead of the connector's description, when something needs the user.
    var needs: String? {
        switch status {
        case "ready": nil
        case "needs_sign_in":
            detail?.auth?.type == "own_key" ? L("Add your own key to use it") : L("Sign in to use it")
        default: stateWords
        }
    }

    var canSignIn: Bool {
        if let can = detail?.canSignIn { return can }
        return kind == "computer" && status == "needs_sign_in"
    }
}

private struct RemoteConnectorsView: View {
    let store: MacStore
    let page: ConnectorsPageModel

    var body: some View {
        PageScaffold(title: ResourcePage.connectors.title,
                     subtitle: L("Connect Cerea to other apps and services so the assistant can use them."),
                     actions: {
            Button(L("Add Connector…")) {
                let draft = ConnectorDraft()
                store.resourceView.connectorForm = ConnectorForm(id: nil, before: draft, form: ResourceForm(page.context, draft))
            }
            .buttonStyle(AppButtonStyle(kind: .primary))
        }) {
            ListStates(phase: page.phase, empty: page.own.isEmpty && page.provided.isEmpty,
                       nothing: L("No connectors yet. Add one and sign in to it."),
                       retry: { Task { await page.load() } }) {
                VStack(alignment: .leading, spacing: 0) {
                    section(L("Your connectors"), page.own)
                    section(L("Provided by your administrator"), page.provided)
                }
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder private func section(_ title: String, _ connectors: [ConnectorInfo]) -> some View {
        if !connectors.isEmpty {
            PagePart(title: title) {
                Box(lazy: true) { ForEach(connectors) { ConnectorRow(store: store, page: page, connector: $0, title: $0.name) } }
            }
        }
    }
}

private struct LocalConnectorsView: View {
    let store: MacStore
    let page: ConnectorsPageModel
    @State private var adding = false

    var body: some View {
        PageScaffold(title: ResourcePage.localConnectors.title,
                     subtitle: L("Connectors that run on your own computers, used in your chats while the computer is connected. Only you see them."),
                     actions: {
            if page.canAddComputer {
                Button(L("Add a Computer…")) { adding.toggle() }
                    .buttonStyle(AppButtonStyle(kind: .primary))
                    .popover(isPresented: $adding, arrowEdge: .bottom) {
                        AddComputerView(store: store, server: page.context.serverAddress)
                    }
            }
        }) {
            // Also shown while there is no computer: how to add one is above.
            ListStates(phase: page.phase, empty: false, nothing: "", retry: { Task { await page.load() } }) {
                ComputersSectionView(store: store, page: page)
            }
            .padding(.top, 4)
        }
    }
}

/// A connector in a list: what it needs, its switch and the way to its detail.
struct ConnectorRow: View {
    let store: MacStore
    let page: ConnectorsPageModel
    let connector: ConnectorInfo
    let title: String

    private var ownKey: Bool { connector.status == "needs_sign_in" && connector.detail?.auth?.type == "own_key" }

    var body: some View {
        let needs = connector.needs
        VStack(alignment: .leading, spacing: 4) {
            BoxRow(title: title,
                   detail: needs ?? connector.detail?.description ?? connector.computer?.description
                       ?? connector.detail?.url,
                   detailColor: needs == nil ? .inkMuted : connector.stateColor,
                   theirs: true,
                   open: { store.resourceView.openConnector = connector.id }) {
                ConnectorSignInButton(store: store, page: page, connector: connector)
                if ownKey, !connector.canSignIn {
                    Button(L("Add Key…")) { store.resourceView.openConnector = connector.id }
                        .accessibilityLabel(L("Add your key for \(connector.name)"))
                }
                if connector.locked == true {
                    Text(L("Always on")).textFont(12).foregroundStyle(Color.inkMuted)
                        .help(L("Your administrator keeps this on for everyone."))
                } else {
                    RowSwitch(name: L("Use \(title) in your chats"),
                              isOn: Binding(get: { connector.enabled }, set: { page.setEnabled(connector.id, $0) }))
                }
            }
            ResourceProblemLine(problem: page.problems[connector.id])
        }
    }
}

struct ConnectorSignInButton: View {
    let store: MacStore
    let page: ConnectorsPageModel
    let connector: ConnectorInfo

    var body: some View {
        if page.signingIn.contains(connector.id) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L("Waiting for your browser…")).textFont(12).foregroundStyle(Color.inkMuted)
                Button(L("Cancel")) { page.cancelSignIn(connector.id) }
            }
        } else if connector.status == "needs_sign_in" && connector.canSignIn {
            Button(L("Sign In")) { page.signIn(connector.id) { store.actions.openLink($0) } }
                .accessibilityLabel(L("Sign in to \(connector.name)"))
        }
    }
}
