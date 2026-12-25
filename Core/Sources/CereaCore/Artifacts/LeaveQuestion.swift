#if os(macOS) || os(Linux)
import Foundation
import Observation

/// Leaving a changed file asks first: save, discard or stay, as in the web interface, which saves
/// only when the user says so.
@MainActor
@Observable
public final class LeaveQuestion {
    public private(set) var asking = false
    @ObservationIgnored private var waiting: (edit: FileEdit, then: @MainActor () -> Void)?

    public nonisolated init() {}

    /// True: go on now. False: the question is up, and `then` runs once the user saved or
    /// discarded. A later place to go takes the place of an earlier one.
    public func ask(_ edit: FileEdit?, then: @escaping @MainActor () -> Void) -> Bool {
        guard let edit else { return true }
        // What is still being typed counts.
        edit.content.commit()
        guard edit.unsaved else { return true }
        waiting = (edit, then)
        asking = true
        return false
    }

    private func take() -> (edit: FileEdit, then: @MainActor () -> Void)? {
        defer { waiting = nil }
        asking = false
        return waiting
    }

    /// Saves, then goes on. A save that fails leaves the user where the file is.
    @discardableResult
    public func save() -> Task<Bool, Never> {
        guard let taken = take() else { return Task { false } }
        return Task {
            guard await taken.edit.save() else { return false }
            taken.then()
            return true
        }
    }

    /// Throws the changes away, then goes on.
    public func discard() {
        guard let taken = take() else { return }
        taken.edit.discard()
        taken.then()
    }

    public func cancel() { _ = take() }

    /// The file was taken away meanwhile: there is nothing to ask about it.
    public func forget(_ edit: FileEdit) {
        if waiting?.edit === edit { cancel() }
    }
}
#endif
