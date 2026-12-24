#if os(macOS) || os(Linux)
import Foundation
import Observation

/// A hand edit of a Markdown or table artifact while it is made. Saving makes a new version; the
/// assistant and the user take turns, so while a reply holds the document it is saved and locked.
@MainActor
@Observable
public final class DocumentEditor {
    public enum State: Equatable, Sendable {
        case editing, saving
        /// The assistant is writing: nothing can be typed.
        case locked
        /// Changed by someone else since it was opened; what was typed is still here.
        case conflict
        case failed(LiveProblem)
    }

    public let conversation: String
    public let identifier: String
    public let kind: ArtifactKind
    public var text: String
    public private(set) var state = State.editing
    /// The version the text started from.
    public private(set) var base: Int
    public private(set) var message: String
    @ObservationIgnored private var saved: String
    @ObservationIgnored public let key = UUID().uuidString.lowercased()
    @ObservationIgnored private let context: PageContext?
    @ObservationIgnored private var beating: Task<Void, Never>?
    /// Called after a version was made: the chat is read again.
    @ObservationIgnored public var changed: () -> Void = {}

    public init(_ context: PageContext, conversation: String, identifier: String, version: ArtifactVersion) {
        self.context = context; self.conversation = conversation; self.identifier = identifier
        kind = version.type; text = version.content; saved = version.content
        base = version.number; message = version.messageID
    }

    /// For sample screens: it saves nothing.
    public init(sample identifier: String, version: ArtifactVersion, state: State = .editing) {
        context = nil; conversation = ""; self.identifier = identifier
        kind = version.type; text = version.content; saved = version.content
        base = version.number; message = version.messageID
        self.state = state
    }

    public var dirty: Bool { text != saved }

    /// Says every few seconds that the editor is open, and hears whether the assistant took the turn.
    public func start(every interval: Duration = .seconds(3)) {
        beating?.cancel()
        beating = Task { [weak self] in
            while !Task.isCancelled {
                await self?.beat()
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func beat() async {
        guard let context, !context.closed else { return }
        let client = context.client, conversation = conversation, identifier = identifier, key = key
        guard let answer = await context.attempt({
            try await client.documentEditor(conversation: conversation, identifier: identifier, key: key, .beat)
        }), case .success(let held) = answer else { return }
        if held, state == .editing {
            // What was typed is saved before the assistant writes.
            guard await save() else { return }
            state = .locked
            _ = await context.attempt {
                try await client.documentEditor(conversation: conversation, identifier: identifier, key: key, .ack)
            }
        } else if !held, state == .locked {
            state = .editing
        }
    }

    /// The assistant's newer version, shown once it gave the turn back and nothing is unsaved.
    public func follow(_ version: ArtifactVersion) {
        guard version.number > base, version.complete, !version.deleted else { return }
        if text == version.content || !dirty {
            text = version.content; saved = version.content
            base = version.number; message = version.messageID
        } else if state != .saving {
            state = .conflict
        }
    }

    /// True when there is nothing left unsaved.
    @discardableResult
    public func save() async -> Bool {
        guard dirty else { return true }
        guard state != .saving, let context else { return false }
        let before = state
        state = .saving
        let client = context.client, conversation = conversation, identifier = identifier, key = key
        let message = message, base = base, content = text
        do {
            let answer = try await client.saveDocument(conversation: conversation, identifier: identifier, key: key,
                                                       message: message, baseVersion: base, content: content)
            guard !context.closed else { return false }
            saved = content
            self.base = answer.version ?? base
            state = before == .locked ? .locked : .editing
            changed()
            return text == content
        } catch let error as APIError where error.code.known == .conflict {
            state = .conflict
            changed()
            return false
        } catch {
            guard !context.closed else { return false }
            state = .failed(.other)
            // The words of the failure, as everywhere else.
            if case .failure(let problem)? = await context.attempt({ () -> Bool in throw error }) { state = .failed(problem) }
            return false
        }
    }

    /// Keeps what was typed on the newest version instead: the next save writes it over that one.
    public func keepMine(on version: ArtifactVersion) {
        saved = version.content
        base = version.number; message = version.messageID
        state = .editing
    }

    /// Ends the session. `saving` false throws away what is unsaved.
    public func close(saving: Bool) async -> Bool {
        if saving, !(await save()) { return false }
        beating?.cancel()
        beating = nil
        guard let context else { return true }
        let client = context.client, conversation = conversation, identifier = identifier, key = key
        _ = await context.attempt {
            try await client.documentEditor(conversation: conversation, identifier: identifier, key: key, .close)
        }
        return true
    }
}
#endif
