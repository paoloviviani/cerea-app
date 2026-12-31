import AppKit
import CereaCore
import SwiftUI

/// A page about this Mac: what is wrong is said first, on each of the four, so that the answer to
/// something done there is not on another page.
struct ComputerPage<Actions: View, Content: View>: View {
    let store: MacStore
    let page: SettingsPage
    var subtitle: String? = nil
    @ViewBuilder var actions: () -> Actions
    @ViewBuilder var content: () -> Content

    private var computer: ComputerState { store.computer }

    var body: some View {
        PageScaffold(title: page.title, subtitle: subtitle, actions: actions) {
            if let problem = computer.problem, !computer.checkedOffline(store) {
                PagePart { Box { problemRow(problem) } }
            }
            content()
        }
    }

    private func problemRow(_ problem: ComputerState.Problem) -> some View {
        let words = ComputerWords.problem(problem)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill").textFont(13).foregroundStyle(Color.danger)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: words.title).textFont(13, .medium)
                PageNote(words.detail)
                if problem == .offline {
                    Button(L("Try Again")) {
                        store.computerActions?.dismissProblem()
                        store.computerActions?.refresh()
                    }
                }
                if problem == .signInAgain {
                    Button(L("Sign In Again")) { store.signInForComputer() }
                }
            }
            .textSelection(.enabled)
            Spacer(minLength: 0)
            IconButton(symbol: "xmark", label: L("Dismiss"), size: 9) { store.computerActions?.dismissProblem() }
        }
    }
}

extension ComputerPage where Actions == EmptyView {
    init(store: MacStore, page: SettingsPage, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(store: store, page: page, subtitle: subtitle, actions: { EmptyView() }, content: content)
    }
}

extension ComputerState {
    var isConnected: Bool {
        if case .connected = phase { return true }
        return false
    }

    /// Nothing can be connected without a server signed in to.
    @MainActor func needsSignIn(_ store: MacStore) -> Bool {
        store.phase != .signedIn && store.account.name.isEmpty && !isConnected && phase != .unavailable
    }

    /// The first look ended without the server. The state's row says so and offers the way on, so there
    /// is no message above it that could be dismissed.
    @MainActor func checkedOffline(_ store: MacStore) -> Bool {
        phase == .checking && problem == .offline && !needsSignIn(store)
    }
}
