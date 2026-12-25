import Foundation

/// When a transcript asks for older messages by itself: the user is within a screen of the top (as in
/// the web interface), there are more, and none are on their way. After a failure only the button does.
public enum EarlierMessages {
    public static func wanted(offset: Double, viewport: Double, more: Bool, loading: Bool, failed: Bool) -> Bool {
        more && !loading && !failed && viewport > 0 && offset <= viewport
    }

    /// Where to scroll to once older messages are above `first`, which stood `first - offset` down the
    /// view before: `moved` is where it stands now.
    public static func kept(moved: Double, first: Double, offset: Double) -> Double {
        max(0, moved - (first - offset))
    }
}
