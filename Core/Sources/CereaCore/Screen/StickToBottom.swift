import Foundation

/// Whether a transcript follows new text. It follows while the user is at the bottom, stops when they
/// scroll up, and starts again when they come back. Text growing below never counts as scrolling.
public struct StickToBottom: Equatable, Sendable {
    public private(set) var following = true
    /// Whether to offer "Jump to latest".
    public private(set) var showsJump = false
    private var lastOffset: Double = 0
    private var lastMaxOffset: Double = 0
    /// How close to the end still counts as being there.
    public var slack: Double

    public init(slack: Double = 24) { self.slack = slack }

    /// The view moved, or its content or size changed. `offset` is how far down it is scrolled.
    /// Returns the offset to scroll to, when the view has to be moved to keep following.
    public mutating func observe(offset: Double, content: Double, viewport: Double) -> Double? {
        let maxOffset = max(0, content - viewport)
        let distance = maxOffset - offset
        // Up, and not only because the content or window got smaller under it.
        let movedUp = offset < lastOffset - 0.5 && offset < min(lastOffset, maxOffset) - 0.5
        if distance <= slack { following = true }
        else if movedUp { following = false }
        lastOffset = offset
        lastMaxOffset = maxOffset
        showsJump = !following && distance > max(slack, viewport * 0.25)
        guard following, distance > 0.5 else { return nil }
        lastOffset = maxOffset
        return maxOffset
    }

    /// The user asked for the latest, or sent a message.
    public mutating func jump() -> Double {
        following = true
        showsJump = false
        lastOffset = lastMaxOffset
        return lastMaxOffset
    }
}
