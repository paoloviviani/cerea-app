import CereaCore
import Foundation
import Observation

/// What the screens ask for. An adapter fills these; the views only call them.
struct MacActions {
    var submitServer: (String) -> Void = { _ in }
    var trustCertificate: () -> Void = {}
    var cancelSetup: () -> Void = {}
    var reopenSignIn: () -> Void = {}
    var cancelSignIn: () -> Void = {}
    var signOut: () -> Void = {}
    var changeServer: () -> Void = {}
    var switchAccount: () -> Void = {}

    var open: (String?) -> Void = { _ in }              // nil: a new chat
    var rename: (String, String) -> Void = { _, _ in }
    var move: (String, String?) -> Void = { _, _ in }   // to a project, or out of one
    var delete: (String) -> Void = { _ in }
    var reload: () -> Void = {}
    var loadMoreChats: () -> Void = {}
    var search: (String) -> Void = { _ in }
    var dismissNotice: () -> Void = {}
    var openFile: (String) -> Void = { _ in }         // file or image id
    var saveFile: (String) -> Void = { _ in }
    var notificationsChanged: () -> Void = {}
    var loadEarlier: () -> Void = {}

    /// False when it was not taken: the draft stays. The attachments are in `composer`.
    var send: (String) -> Bool = { _ in true }
    var stop: () -> Void = {}
    var retry: (String) -> Void = { _ in }              // message id
    var edit: (String, String) -> Void = { _, _ in }    // message id, new text
    var showBranch: (String, Int) -> Void = { _, _ in } // message id, -1 or +1
    /// Ask id, action id, and the values of its fields.
    var answer: (String, String, [String: [String]]) -> Void = { _, _, _ in }

    var selectModel: (String) -> Void = { _ in }
    var selectEffort: (String) -> Void = { _ in }
    var toggleConnector: (String) -> Void = { _ in }
    var attach: ([URL]) -> Void = { _ in }
    var attachData: (Data, String) -> Void = { _, _ in } // pasted picture, file name
    var removeAttachment: (String) -> Void = { _ in }
    var dictate: () -> Void = {}

    var openLink: (URL) -> Void = { _ in }
    var openSystemNotifications: () -> Void = {}
}

/// The state of the window, observed by the views.
@Observable
final class MacStore {
    var phase: Phase = .signedIn
    var connection: Connection = .online
    var account = AccountState(name: "", server: "")
    var sidebar = SidebarState()
    var transcript = TranscriptState()
    var composer = ComposerState()
    var starters: [StarterState] = []
    var notifications = NotificationSettings() {
        didSet { if notifications != oldValue { actions.notificationsChanged() } }
    }
    var notice: NoticeState? = nil
    var shownArtifact: ArtifactState? = nil
    /// A new chat gets its id from the server after it starts: the views keep their state.
    var renamedChats: [String: String] = [:]
    var about = AboutState(version: "0.1.0", project: URL(string: "https://github.com/paoloviviani/cerea-app")!)

    /// nil is a new chat.
    var selection: String? {
        didSet {
            if oldValue != selection {
                editing = nil
                shownArtifact = nil
                if persists { UserDefaults.standard.set(selection, forKey: "selectedChat") }
            }
        }
    }
    var drafts = Drafts() {
        didSet {
            if persists, drafts != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(drafts), forKey: "drafts") }
        }
    }
    var search = "" {
        didSet { if search != oldValue { actions.search(search) } }
    }
    /// The chat whose title is being edited in the sidebar.
    var renaming: String? = nil
    var confirmingDelete: String? = nil
    /// The user message being edited in place.
    var editing: String? = nil

    // Counters the views watch, so a menu command can reach them.
    var focusComposer = 0
    var focusSearch = 0
    var toBottom = 0

    /// Only for pictures: the message whose hover actions are shown.
    var hovered: String? = nil
    /// Only for pictures: files are being dragged over the chat.
    var dropTargeted = false
    var settingsTab = SettingsTab.general

    @ObservationIgnored var actions = MacActions()
    @ObservationIgnored var persists = false

    var selectedRow: ChatRowState? { sidebar.chats.first { $0.id == selection } }

    func restore() {
        persists = false
        if let data = UserDefaults.standard.data(forKey: "drafts"), let saved = try? JSONDecoder().decode(Drafts.self, from: data) {
            drafts = saved
        }
        let last = UserDefaults.standard.string(forKey: "selectedChat")
        persists = true
        guard let last else { return }
        // With a server, the list isn't there yet: the adapter opens it once it is signed in.
        if sidebar.phase == .loading { selection = last }
        else if sidebar.chats.contains(where: { $0.id == last }) { select(last) }
    }

    func select(_ id: String?) {
        selection = id
        actions.open(id)
        focusComposer += 1
    }

    /// The chats as the sidebar lists them without a search: projects first, then by day.
    var chatOrder: [String] {
        let loose = sidebar.chats.filter { $0.projectID == nil }
        return DayBucket.group(loose, date: \.updated).flatMap { $0.items.map(\.id) }
    }

    func step(_ by: Int) {
        let order = chatOrder
        guard !order.isEmpty else { return }
        guard let selection, let i = order.firstIndex(of: selection) else {
            select(by > 0 ? order.first : order.last)
            return
        }
        select(order[min(max(i + by, 0), order.count - 1)])
    }

    func send() {
        let text = drafts[selection].trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        let chat = selection
        drafts[chat] = ""
        toBottom += 1
        if !actions.send(text) { drafts[chat] = text }
    }

    var canSend: Bool {
        connection == .online && !composer.streaming && composer.attachments.allSatisfy { $0.failed == nil && !$0.uploading }
            && (!drafts[selection].allSatisfy(\.isWhitespace) || !composer.attachments.isEmpty)
    }
}

enum SettingsTab: Hashable { case general, appearance, notifications, about }
