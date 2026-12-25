import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The character of a PDF page that a point belongs to, also where none is under it: in a margin,
/// past a line's end or between two lines.
public enum TextUnderPoint {
    /// `characters` are the characters' rectangles in the page's own coordinates; empty ones (line
    /// breaks) are passed over. The nearest line comes first, as seen, then the nearest in it.
    public static func index(of point: CGPoint, in characters: [CGRect], turn: PageTurn) -> Int? {
        let upright = turn.degrees == 0 || turn.degrees == 180
        func away(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            max(low - value, value - high, 0)
        }
        var best: (line: CGFloat, along: CGFloat, index: Int)? = nil
        for (index, rect) in characters.enumerated() where rect.width > 0 && rect.height > 0 {
            let x = away(point.x, rect.minX, rect.maxX), y = away(point.y, rect.minY, rect.maxY)
            let line = upright ? y : x, along = upright ? x : y
            if let now = best, (line, along) >= (now.line, now.along) { continue }
            best = (line, along, index)
        }
        return best?.index
    }
}
