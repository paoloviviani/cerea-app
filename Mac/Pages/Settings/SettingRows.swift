import CereaCore
import SwiftUI

/// What stands where the account's settings go while they are read, or when they can't be.
struct AccountSettingsState: View {
    let store: SettingsStore

    var body: some View {
        if case .failed(let problem) = store.phase {
            HStack(spacing: 10) {
                Label(LiveMapping.words(problem), systemImage: "exclamationmark.circle").textFont(12)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(L("Try Again")) { Task { await store.load() } }
            }
        } else {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("Reading your settings…")).textFont(12).foregroundStyle(Color.inkMuted)
            }
        }
    }
}

/// Said under a choice the server refused: what is shown is what it still holds.
struct SettingFailure: View {
    let store: SettingsStore
    let field: String

    var body: some View {
        if let problem = store.failures[field] {
            Label(L("Not saved.") + " " + LiveMapping.words(problem), systemImage: "exclamationmark.circle")
                .textFont(12).foregroundStyle(Color.danger).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A switch of the account as a row, with a line that says what it does.
struct AccountToggle: View {
    let store: SettingsStore
    let title: String
    var help: String? = nil
    let isOn: Bool
    let change: (Bool) -> SettingsStore.Change
    let field: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SwitchBoxRow(title: title, detail: help,
                         isOn: Binding(get: { isOn }, set: { store.change(change($0)) }))
            SettingFailure(store: store, field: field)
        }
    }
}
