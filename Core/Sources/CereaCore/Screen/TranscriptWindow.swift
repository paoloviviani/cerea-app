import Foundation

/// How much of a long chat is laid out: the newest messages that fill a view, and older ones as the
/// user scrolls up to them. A message weighs about the characters it shows.
public enum TranscriptWindow {
    /// What fills a view and some more when a chat opens, and what one scroll up adds.
    public static let opening = 8_000, step = 12_000

    /// Where the messages to list begin when those from `end` on are listed: at least `least` more,
    /// and back until they weigh `weight`.
    public static func start(before end: Int, least: Int = 4, weight: Int, of: (Int) -> Int) -> Int {
        var start = end, sum = 0
        while start > 0, end - start < least || sum < weight {
            start -= 1
            sum += of(start)
        }
        return start
    }
}
