import AppKit
import CereaCore

extension MacStore {
    /// A `cerea://` link: opens or fills in, and does nothing else. One that arrives before the
    /// sign-in waits for it.
    @MainActor func openLink(_ url: URL) {
        guard let pages else {
            pendingLink = url
            return
        }
        pendingLink = nil
        switch AppLink.parse(url, server: pages.serverAddress) {
        case .failure(.otherServer): hint = L("This link is for another server.")
        case .failure(.unknown): hint = L("The app can't open this link.")
        case .success(let link): open(link)
        }
    }

    @MainActor private func open(_ link: AppLink) {
        switch link {
        case .chat(let id, let artifact):
            // The question about a changed file comes before anything acts.
            if id != selection, !mayLeaveFile({ [weak self] in self?.open(link) }) { return }
            select(id)
            if let artifact { present(.artifact(artifact, version: nil)) }
        case .project(let id): showProject(id)
        case .model(let id):
            guard can(.resources(.models)) else { return }
            if page != .resources(.models), !mayLeaveFile({ [weak self] in self?.open(link) }) { return }
            page = .resources(.models)
            resourceView.modelsTab = .models
            resourceView.openModel = id
        case .resources(let tab):
            if let found = ResourcePage(rawValue: tab), can(.resources(found)) { page = .resources(found) }
            else { hint = L("The app can't open this link.") }
        case .session(let computer, let agent): openSession(AgentRef(computer: computer, agent: agent))
        case .newChat(let prompt):
            if selection != nil, !mayLeaveFile({ [weak self] in self?.open(link) }) { return }
            newChat()
            guard let prompt else { return }
            if drafts[nil].isEmpty { drafts[nil] = prompt }
            else { hint = L("The link's text was left out: the message field already has text.") }
        }
    }

    /// The web address, for someone else or for later.
    @MainActor func copyLink(_ link: AppLink) {
        guard let server = pages?.serverAddress, let url = link.webURL(server: server) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }
}
