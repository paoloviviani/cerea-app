import Foundation

/// Whether a transcript follows new text. It follows while the user is at the bottom, stops when they
/// scroll up, and starts again when they come back. Text growing below never counts as scrolling.
public struct StickToBottom: Equatable, Sendable {
    public private(set) var following = true
    /// Whether to offer "Jump to latest".
    public private(set) var showsJump = false
    private var lastOffset: Double = 0
    private var lastMaxOffset: Double = 0
    private var lastContent: Double = -1
    private var lastViewport: Double = -1
    /// How close to the end still counts as being there.
    public var slack: Double

    public init(slack: Double = 24) { self.slack = slack }

    /// The view moved, or its content or size changed. `offset` is how far down it is scrolled.
    /// Returns the offset to scroll to, when the view has to be moved to keep following.
    /// `byUser` says the user is scrolling right now; then nothing is moved under their hand.
    /// `settling` says the window was just resized and the view is still being laid out again.
    public mutating func observe(offset: Double, content: Double, viewport: Double, byUser: Bool = false, settling: Bool = false) -> Double? {
        // When the sizes changed and nobody is scrolling, the view moved because of them.
        let resized = settling || abs(content - lastContent) > 0.5 || abs(viewport - lastViewport) > 0.5
        lastContent = content
        lastViewport = viewport
        let maxOffset = max(0, content - viewport)
        let distance = maxOffset - offset
        // Up, and not only because the content or window got smaller under it.
        let movedUp = (byUser || !resized) && offset < lastOffset - 0.5 && offset < min(lastOffset, maxOffset) - 0.5
        if movedUp && distance > slack { following = false }
        else if distance <= slack && !(byUser && offset < lastOffset) { following = true }
        lastOffset = offset
        lastMaxOffset = maxOffset
        showsJump = !following && distance > max(slack, viewport * 0.25)
        guard following, !byUser, distance > 0.5 else { return nil }
        return maxOffset
    }

    /// Where a scroll this asked for really ended: a view still laying out can stop it short, and
    /// that must not look like the user going up.
    public mutating func moved(to offset: Double) {
        lastOffset = offset
    }

    /// The user asked for the latest, or sent a message.
    public mutating func jump() -> Double {
        following = true
        showsJump = false
        return lastMaxOffset
    }
}
