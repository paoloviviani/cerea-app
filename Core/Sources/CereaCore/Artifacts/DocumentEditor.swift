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
    /// The version the text is at: the session's start, or what its own save made of it.
    public private(set) var base: Int
    public private(set) var message: String
    /// The assistant holds the document: nothing can be typed until it gives it back.
    public private(set) var held = false
    /// Known once a save was refused because the chat itself is deleted: nothing of it can be saved.
    @ObservationIgnored public private(set) var chatDeleted = false
    /// Takes into `text` what is still being typed somewhere else, such as a table's cell. While
    /// it is set there is something unsaved.
    public var pending: (@MainActor () -> Void)?
    @ObservationIgnored private var saved: String
    /// One for each editing session: the server keeps one version for each, and refuses a save
    /// when the document moved on from `start`, the version that session began on.
    @ObservationIgnored public private(set) var key = UUID().uuidString.lowercased()
    @ObservationIgnored private var start: Int
    @ObservationIgnored private var context: PageContext?
    @ObservationIgnored private var beating: Task<Void, Never>?
    @ObservationIgnored private var sending: Task<Bool, Never>?
    /// A newer version that arrived while a save was under way.
    @ObservationIgnored private var later: ArtifactVersion?
    /// Called after a version was made: the chat is read again.
    @ObservationIgnored public var changed: () -> Void = {}

    public init(_ context: PageContext, conversation: String, identifier: String, version: ArtifactVersion) {
        self.context = context; self.conversation = conversation; self.identifier = identifier
        kind = version.type; text = version.content; saved = version.content
        base = version.number; start = version.number; message = version.messageID
    }

    /// For sample screens: it saves nothing.
    public init(sample identifier: String, version: ArtifactVersion, state: State = .editing) {
        context = nil; conversation = ""; self.identifier = identifier
        kind = version.type; text = version.content; saved = version.content
        base = version.number; start = version.number; message = version.messageID
        self.state = state
    }

    public var dirty: Bool { pending != nil || text != saved }

    public func takePending() {
        let take = pending
        pending = nil
        take?()
    }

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

    /// No more beats; `start` begins them again.
    public func pause() {
        beating?.cancel()
        beating = nil
    }

    /// Goes on with the sign-in that holds now, after the one it was made with was closed. The
    /// caller sees to it that the account is the same: another account's edits are thrown away first.
    public func rebind(_ context: PageContext) {
        if self.context?.closed == true { self.context = context }
    }

    /// Puts a picture from a file into the chat's documents; returns what the Markdown is to hold.
    /// Nil: there is no account any more.
    public func addPicture(file: URL, name: String) async -> Result<String, LiveProblem>? {
        guard let context, !context.closed else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: file), let head = try? handle.read(upToCount: 12) else {
            return .failure(.other)
        }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.close()
        guard let type = RasterPicture.type(of: head) else { return .failure(.unsupportedFile) }
        guard size <= UInt64(RasterPicture.limit) else { return .failure(.tooLarge) }
        let client = context.client, conversation = conversation
        return await context.attempt {
            let upload = try await client.upload(file: file, name: name, type: type)
            return try await client.addDocumentPicture(conversation: conversation, uploadID: upload.id).ref
        }
    }

    public func beat() async {
        guard let context, !context.closed else { return }
        let client = context.client, conversation = conversation, identifier = identifier, key = key
        guard let answer = await context.attempt({
            try await client.documentEditor(conversation: conversation, identifier: identifier, key: key, .beat)
        }), case .success(let taken) = answer else { return }
        guard taken else {
            held = false
            if state == .locked { state = .editing }
            return
        }
        if !held {
            // Nothing more is typed, and what was typed is saved before the assistant writes.
            held = true
            takePending()
            if state != .conflict, await save(beforeAssistant: true) { state = .locked }
        }
        // Also when nothing could be saved, so that the assistant does not wait.
        let current = self.key
        _ = await context.attempt {
            try await client.documentEditor(conversation: conversation, identifier: identifier, key: current, .ack)
        }
    }

    /// The assistant's newer version, shown once it gave the turn back and nothing is unsaved.
    public func follow(_ version: ArtifactVersion) {
        guard version.number > base, version.complete, !version.deleted else { return }
        if state == .saving {
            later = version
        } else if text == version.content || !dirty {
            text = version.content; saved = version.content
            move(to: version)
            if state == .conflict { state = .editing }
        } else {
            state = .conflict
        }
    }

    /// The text now starts from a version this session did not make: that is a session of its own.
    private func move(to version: ArtifactVersion) {
        base = version.number; start = version.number; message = version.messageID
        let old = key
        key = UUID().uuidString.lowercased()
        if let context {
            let client = context.client, conversation = conversation, identifier = identifier
            Task {
                _ = await context.attempt {
                    try await client.documentEditor(conversation: conversation, identifier: identifier, key: old, .close)
                }
            }
        }
    }

    /// True when there is nothing left unsaved. A save under way is waited for first; who stops
    /// waiting stops that save too.
    /// `beforeAssistant`: the last words before the assistant's turn.
    @discardableResult
    public func save(beforeAssistant: Bool = false) async -> Bool {
        while let running = sending {
            await withTaskCancellationHandler { _ = await running.value } onCancel: { running.cancel() }
            if Task.isCancelled {
                takePending()
                return !dirty
            }
        }
        takePending()
        guard dirty else { return true }
        guard context != nil else { return false }
        let task = Task { () -> Bool in
            defer { sending = nil }
            return await send(beforeAssistant: beforeAssistant)
        }
        sending = task
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func send(beforeAssistant: Bool) async -> Bool {
        guard let context else { return false }
        let before = state
        state = .saving
        let client = context.client, conversation = conversation, identifier = identifier, key = key
        let message = message, start = start, content = text
        do {
            let answer = try await client.saveDocument(conversation: conversation, identifier: identifier, key: key,
                                                       message: message, baseVersion: start, content: content,
                                                       beforeAssistant: beforeAssistant)
            guard !context.closed else { state = before; return false }
            saved = content
            base = answer.version ?? base
            state = before == .locked || held ? .locked : .editing
            changed()
            if let version = later { later = nil; follow(version) }
            return !dirty
        } catch let error as APIError where error.code.known == .conflict {
            state = .conflict
            later = nil
            changed()
            return false
        } catch {
            later = nil
            guard !context.closed else { state = before; return false }
            state = .failed(.other)
            // The words of the failure, as everywhere else.
            if case .failure(let problem)? = await context.attempt({ () -> Bool in throw error }) { state = .failed(problem) }
            if Self.saysGone(error) {
                do { _ = try await client.conversation(conversation) } catch { chatDeleted = Self.saysGone(error) }
            }
            return false
        }
    }

    /// Cerea itself says that it isn't there, not something in front of it.
    private static func saysGone(_ error: any Error) -> Bool {
        guard let error = error as? APIError, error.named else { return false }
        return error.code.known == .not_found || error.code.known == .gone
    }

    /// Keeps what was typed on the newest version instead: the next save writes it over that one.
    public func keepMine(on version: ArtifactVersion) {
        saved = version.content
        move(to: version)
        state = .editing
    }

    /// Ends the session. `saving` false throws away what is unsaved.
    public func close(saving: Bool) async -> Bool {
        if saving, !(await save()) { return false }
        pause()
        pending = nil
        guard let context else { return true }
        let client = context.client, conversation = conversation, identifier = identifier, key = key
        _ = await context.attempt {
            try await client.documentEditor(conversation: conversation, identifier: identifier, key: key, .close)
        }
        return true
    }
}

/// Edits the panel left that are not saved: while a save is under way, and after one that failed.
/// The words stay until they are saved, taken up again or thrown away.
@MainActor
public final class UnsavedEdits {
    private var kept: [String: DocumentEditor] = [:]
    public nonisolated init() {}

    private func key(_ conversation: String, _ identifier: String) -> String { conversation + "\n" + identifier }

    public var hasUnsaved: Bool { kept.values.contains { $0.dirty } }

    /// The chat is deleted: no save of this can ever be taken, so it is not kept.
    private func lost(_ editor: DocumentEditor) -> Bool { editor.chatDeleted }

    /// Keeps the edit and saves it; once saved it is closed. False when it could not be saved and
    /// is kept for later.
    @discardableResult
    public func leave(_ editor: DocumentEditor) -> Task<Bool, Never> {
        editor.pause()
        let place = key(editor.conversation, editor.identifier)
        kept[place] = editor
        return Task {
            let saved = await editor.save()
            // Taken up again meanwhile: it is the panel's.
            guard kept[place] === editor else { return true }
            guard saved || lost(editor) else { return false }
            kept[place] = nil
            _ = await editor.close(saving: false)
            return true
        }
    }

    /// Another sign-in of the same account: what is kept is saved with it.
    public func rebind(_ context: PageContext) {
        for editor in kept.values { editor.rebind(context) }
    }

    /// The kept edit of this artifact, to go on with.
    public func take(conversation: String, identifier: String, context: PageContext) -> DocumentEditor? {
        guard let editor = kept.removeValue(forKey: key(conversation, identifier)) else { return nil }
        editor.rebind(context)
        return editor
    }

    /// True when nothing is left unsaved.
    public func saveAll() async -> Bool {
        for (place, editor) in kept {
            let saved = await editor.save()
            guard saved || lost(editor), kept[place] === editor else { continue }
            kept[place] = nil
            _ = await editor.close(saving: false)
        }
        return !hasUnsaved
    }

    public func discardAll() {
        let all = kept.values
        kept = [:]
        for editor in all { Task { _ = await editor.close(saving: false) } }
    }
}
#endif
