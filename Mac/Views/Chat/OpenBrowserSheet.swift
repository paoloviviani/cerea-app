import CereaCore
import SwiftUI

/// "Open Browser…": an optional address and the computers whose browser is ready, the default first.
struct OpenBrowserSheet: View {
    let store: MacStore
    let computers: [BrowserChoice]
    let close: () -> Void

    @State private var address = ""
    @State private var opening: String?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Open Browser")).textFont(17, .semibold)
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Address (optional)")).textFont(12).foregroundStyle(Color.inkMuted)
                TextField("example.com", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .onSubmit { if computers.count == 1, let only = computers.first { open(only) } }
            }
            if computers.count > 1 {
                Text(L("Which computer?")).textFont(12).foregroundStyle(Color.inkMuted)
            }
            ForEach(computers) { computer in
                Button { open(computer) } label: {
                    HStack {
                        Text(title(computer)).lineLimit(1)
                        Spacer()
                        if computer.default == true && computers.count > 1 {
                            Text(L("Default")).textFont(11).foregroundStyle(Color.inkMuted)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .disabled(opening != nil)
            }
            if let failure {
                Text(failure).textFont(12).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Text(store.selection == nil ? L("The page opens as one of your own tabs.")
                 : L("The page stays open and is tied to this chat: the next browsing task here continues on it."))
                .textFont(11).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Cancel"), action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func title(_ computer: BrowserChoice) -> String {
        if opening == computer.id { return L("Opening…") }
        return computers.count == 1 ? L("Open on \(computer.name)") : computer.name
    }

    private func open(_ computer: BrowserChoice) {
        guard opening == nil else { return }
        opening = computer.id
        failure = nil
        Task {
            let problem = await store.chatActions.openBrowser(computer.id, address)
            opening = nil
            guard let problem else { return close() }
            failure = problem.isEmpty ? L("Could not open the browser.") : problem
        }
    }
}
