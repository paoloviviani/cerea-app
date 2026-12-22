import CereaCore
import Foundation

// Everything the screens show, as plain values. Nothing here knows about the server or its API.

// MARK: - App

enum Phase: Equatable {
    case setup(SetupState)
    case signingIn(server: String)
    case signedIn
}

struct SetupState: Equatable {
    var address = ""
    var checking = false
    var problem: SetupProblem? = nil
    /// Set when the server's certificate must be trusted first.
    var certificate: CertificateState? = nil
}

enum SetupProblem: Equatable {
    case invalidAddress, unreachable, notCerea, needsUpdate, insecure
    case signInRefused, signInTimedOut
}

struct CertificateState: Equatable {
    var host: String
    var fingerprint: String
    var changed: Bool
}

enum Connection: Equatable { case online, connecting, offline }

struct AccountState: Equatable {
    var name: String
    var server: String
    var email: String = ""
}

// MARK: - Sidebar

enum ListPhase: Equatable { case loading, loaded, failed }

struct ProjectState: Identifiable, Equatable {
    var id: String
    var name: String
}

struct ChatRowState: Identifiable, Equatable {
    enum Mark: Equatable { case none, live, waiting }
    var id: String
    var title: String
    var projectID: String? = nil
    var updated: Date? = nil
    var mark: Mark = .none
}

struct SidebarState: Equatable {
    var phase: ListPhase = .loaded
    var projects: [ProjectState] = []
    var chats: [ChatRowState] = []
}

// MARK: - Transcript

enum TranscriptPhase: Equatable { case loading, failed, ready }

struct TranscriptState: Equatable {
    var phase: TranscriptPhase = .ready
    var messages: [MessageState] = []
    /// Older messages that are not loaded yet.
    var hasEarlier = false
}

struct MessageState: Identifiable, Equatable {
    enum Role: Equatable { case user, assistant }
    var id: String
    var role: Role
    var blocks: [BlockState]
    var time: Date? = nil
    var model: String? = nil
    var branch: BranchState? = nil
    var streaming = false

    /// The written text, without reasoning, tools and cards: what "Copy" takes.
    var text: String {
        var parts: [String] = []
        for block in blocks { if case .markdown(let part) = block { parts.append(part) } }
        return parts.joined(separator: "\n\n")
    }
}

/// "2 of 3": `index` counts from 1.
struct BranchState: Equatable {
    var index: Int
    var count: Int
}

enum BlockState: Equatable {
    case markdown(String)
    case reasoning(ReasoningState)
    case tool(ToolCallState)
    case sources([SourceState])
    case images([ImageState])
    case files([FileState])
    case subAgent(SubAgentState)
    case task(TaskCardState)
    case approval(ApprovalState)
    case question(QuestionState)
    case failure(FailureState)
    /// A quiet line such as "Stopped".
    case stopped
}

struct ReasoningState: Equatable {
    var text: String
    var running = false
    var seconds: Int? = nil
    var startsOpen = false
}

enum RunState: Equatable { case running, waiting, done, failed }

struct ToolCallState: Identifiable, Equatable {
    var id: String
    var name: String
    var state: RunState
    /// What it was about, in a few words.
    var summary: String? = nil
    var arguments: String? = nil
    var result: String? = nil
    var startsOpen = false
}

struct SourceState: Identifiable, Equatable {
    var id: String
    var title: String
    var url: URL
}

struct ImageState: Identifiable, Equatable {
    var id: String
    var name: String
    var data: Data?
}

struct FileState: Identifiable, Equatable {
    var id: String
    var name: String
    var detail: String
}

struct SubAgentState: Identifiable, Equatable {
    var id: String
    var title: String
    var state: RunState
    var steps: [ToolCallState] = []
    var report: String? = nil
    var startsOpen = false
}

struct TaskCardState: Identifiable, Equatable {
    var id: String
    var title: String
    var state: RunState
    var detail: String? = nil
}

struct FailureState: Equatable {
    /// The reason in the user's words, as the server gives it.
    var reason: String
    var canRetry = true
}

// MARK: - Asks

struct FactState: Equatable {
    var label: String
    var value: String
}

struct ActionState: Identifiable, Equatable {
    enum Role: Equatable { case deny, allow, primary }
    var id: String
    var label: String
    var help: String? = nil
    var role: Role = .allow
}

/// What became of an ask.
enum AskStatus: Equatable { case open, sending, answered(String), expired }

struct ApprovalState: Identifiable, Equatable {
    var id: String
    var title: String
    var askedBy: String? = nil
    var notes: [String] = []
    var facts: [FactState] = []
    var risks: [String] = []
    var message: String? = nil
    var arguments: String? = nil
    var url: String? = nil
    var picture: Data? = nil
    var actions: [ActionState]
    var expires: Date? = nil
    var status: AskStatus = .open
}

struct FieldState: Identifiable, Equatable {
    enum Kind: Equatable {
        case text(placeholder: String)
        case choice(options: [String], multiple: Bool, other: String?)
        case toggle
    }
    var id: String
    var label: String
    var kind: Kind
    var required = true
}

struct QuestionState: Identifiable, Equatable {
    var id: String
    var title: String
    var askedBy: String? = nil
    var message: String? = nil
    var url: String? = nil
    var fields: [FieldState] = []
    var actions: [ActionState]
    var status: AskStatus = .open
}

// MARK: - Composer

struct ModelState: Identifiable, Equatable {
    var id: String
    var name: String
    var detail: String = ""
    var efforts: [String] = []
}

struct ConnectorState: Identifiable, Equatable {
    var id: String
    var name: String
    var on: Bool
    var needsSignIn = false
}

struct AttachmentState: Identifiable, Equatable {
    var id: String
    var name: String
    var detail: String
    var thumbnail: Data? = nil
    var failed: String? = nil
}

enum DictationState: Equatable { case hidden, ready, recording }

struct ComposerState: Equatable {
    var models: [ModelState] = []
    var modelID: String? = nil
    var effort: String? = nil
    var connectors: [ConnectorState] = []
    var attachments: [AttachmentState] = []
    var streaming = false
    var dictation: DictationState = .hidden

    var model: ModelState? { models.first { $0.id == modelID } }
}

struct StarterState: Identifiable, Equatable {
    var id: String
    var title: String
    var symbol: String
    var prompt: String
}

// MARK: - Settings

struct NotificationSettings: Equatable {
    var replies = true
    var approvals = true
    var sessions = false
    var sound = true
    /// Turned off for Cerea in System Settings.
    var blocked = false
}

struct AboutState: Equatable {
    var version: String
    var project: URL
}
