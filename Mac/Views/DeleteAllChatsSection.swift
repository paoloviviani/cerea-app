import SwiftUI

/// In Settings: every chat of the user's at once, asked about first.
struct DeleteAllChatsSection: View {
    let store: MacStore
    @State private var asking = false

    var body: some View {
        Section {
            HStack {
                Text(L("Delete all chats"))
                Spacer()
                Button(L("Delete All…"), role: .destructive) { asking = true }.disabled(store.connection != .online)
            }
        } footer: {
            Text(L("Archived chats and chats in projects are deleted too."))
        }
        .confirmationDialog(L("Delete all chats?"), isPresented: $asking) {
            Button(L("Delete All"), role: .destructive) { store.actions.deleteAllChats() }
        } message: {
            Text(L("Every chat of yours will be deleted on all your devices. This can't be undone."))
        }
    }
}
