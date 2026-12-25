import AppKit
import CereaCore
import PDFKit

// What the user writes onto a PDF, as PDFKit's own annotations: highlights, text, drawings,
// pictures, comments and the values of form fields. The web interface's editor writes the same kinds
// (pdf.js), so a file marked here opens there and the reverse.

/// A colour of the tools, with the web's values.
struct PDFInk: Identifiable, Equatable {
    var id: String
    var hex: Int

    var color: NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    var name: String {
        switch id {
        case "yellow": L("Yellow")
        case "green": L("Green")
        case "blue": L("Blue")
        case "pink": L("Pink")
        case "red": L("Red")
        default: L("Black")
        }
    }

    static let highlight = [PDFInk(id: "yellow", hex: 0xFFFF98), PDFInk(id: "green", hex: 0x53FFBC),
                            PDFInk(id: "blue", hex: 0x80EBFF), PDFInk(id: "pink", hex: 0xFFCBE6),
                            PDFInk(id: "red", hex: 0xFF4F5F)]
    static let pen = [PDFInk(id: "black", hex: 0x000000), PDFInk(id: "blue", hex: 0x1C4FD8),
                      PDFInk(id: "red", hex: 0xD11A1A), PDFInk(id: "green", hex: 0x0F7A3D)]
    static let textSizes: [CGFloat] = [10, 12, 16, 24]
    static let widths: [CGFloat] = [1, 3, 6, 12]
}

enum PDFTool: String, CaseIterable, Identifiable {
    case select, highlight, text, draw

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .highlight: "highlighter"
        case .text: "character.textbox"
        case .draw: "pencil.tip"
        }
    }
    var label: String {
        switch self {
        case .select: L("Select and fill in")
        case .highlight: L("Highlight")
        case .text: L("Text")
        case .draw: L("Draw")
        }
    }
}

/// A picture or a signature on a page. PDFKit keeps what is drawn here as the annotation's
/// appearance in the saved file.
final class PictureStamp: PDFAnnotation {
    private var picture: CGImage? = nil

    convenience init(picture: CGImage, bounds: CGRect) {
        self.init(bounds: bounds, forType: .stamp, withProperties: nil)
        self.picture = picture
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let picture else { return super.draw(with: box, in: context) }
        context.saveGState()
        context.draw(picture, in: bounds)
        context.restoreGState()
    }
}

/// One thing that was done, so that it can be taken back.
struct PDFStep {
    enum Kind {
        case added([(PDFAnnotation, PDFPage)])
        case removed([(PDFAnnotation, PDFPage)])
        case moved(PDFAnnotation, from: CGRect, to: CGRect)
        /// A comment, or the words of a text box.
        case worded(PDFAnnotation, from: String, to: String)
    }
    var number: Int
    var kind: Kind
}

/// A PDF while it is edited.
@MainActor
final class PDFMarks: FileEditContent {
    let document: PDFDocument
    private var history = EditHistory<PDFStep>()
    private var numbers = 0
    /// Those made here: only these can be moved.
    private var made: [PDFAnnotation] = []
    private var fields: [(key: String, field: PDFAnnotation, before: String)] = []
    /// Ends what is still typed in a field of the view.
    var endTyping: () -> Void = {}
    /// Called after each change, for the view to draw again.
    var redraw: () -> Void = {}

    init(_ document: PDFDocument) {
        self.document = document
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for (place, annotation) in page.annotations.enumerated() where annotation.type == "Widget" {
                fields.append(("\(index)/\(place)", annotation, Self.value(annotation)))
            }
        }
    }

    private static func value(_ field: PDFAnnotation) -> String {
        field.widgetFieldType == .button ? "\(field.buttonWidgetState.rawValue)" : field.widgetStringValue ?? ""
    }

    var changes: String {
        var out = "\(history.last?.number ?? 0)"
        for field in fields {
            let now = Self.value(field.field)
            if now != field.before { out += "\u{1}\(field.key)=\(now)" }
        }
        return out
    }

    func commit() { endTyping() }
    func bytes() -> Data? { document.dataRepresentation() }

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    func isMine(_ annotation: PDFAnnotation) -> Bool { made.contains { $0 === annotation } }

    /// The marks that can be chosen, commented and deleted: not links, fields or popups.
    static func isMark(_ annotation: PDFAnnotation) -> Bool {
        ["Highlight", "FreeText", "Ink", "Stamp", "Text", "Underline", "StrikeOut", "Square", "Circle", "Line"]
            .contains(annotation.type ?? "")
    }

    private func record(_ kind: PDFStep.Kind) {
        numbers += 1
        history.record(PDFStep(number: numbers, kind: kind))
        redraw()
    }

    private func add(_ annotations: [(PDFAnnotation, PDFPage)]) {
        for (annotation, page) in annotations {
            page.addAnnotation(annotation)
            if !isMine(annotation) { made.append(annotation) }
        }
        record(.added(annotations))
    }

    func remove(_ annotation: PDFAnnotation) {
        guard let page = annotation.page else { return }
        page.removeAnnotation(annotation)
        record(.removed([(annotation, page)]))
    }

    /// Highlights the lines of the selection, one annotation for each page. `comment` is what the
    /// user wrote about them.
    @discardableResult
    func highlight(_ selection: PDFSelection, color: NSColor, comment: String? = nil) -> Bool {
        var lines: [(page: PDFPage, rects: [CGRect])] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let rect = line.bounds(for: page)
                guard rect.width > 0.5, rect.height > 0.5 else { continue }
                if let at = lines.firstIndex(where: { $0.page === page }) {
                    lines[at].rects.append(rect)
                } else {
                    lines.append((page, [rect]))
                }
            }
        }
        var out: [(PDFAnnotation, PDFPage)] = []
        for (page, rects) in lines {
            let bounds = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
            let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
            annotation.color = color
            // Each line's corners, measured from the annotation's: top left, top right, bottom left, right.
            var points: [NSValue] = []
            for rect in rects {
                let left = rect.minX - bounds.minX, right = rect.maxX - bounds.minX
                let bottom = rect.minY - bounds.minY, top = rect.maxY - bounds.minY
                for point in [CGPoint(x: left, y: top), CGPoint(x: right, y: top),
                              CGPoint(x: left, y: bottom), CGPoint(x: right, y: bottom)] {
                    points.append(NSValue(point: point))
                }
            }
            annotation.quadrilateralPoints = points
            if let comment { annotation.contents = comment }
            out.append((annotation, page))
        }
        guard !out.isEmpty else { return false }
        add(out)
        return true
    }

    func draw(_ points: [CGPoint], on page: PDFPage, color: NSColor, width: CGFloat) {
        guard let first = points.first else { return }
        var box = CGRect(origin: first, size: .zero)
        for point in points { box = box.union(CGRect(origin: point, size: .zero)) }
        box = box.insetBy(dx: -width, dy: -width)
        let annotation = PDFAnnotation(bounds: box, forType: .ink, withProperties: nil)
        let path = NSBezierPath()
        path.move(to: CGPoint(x: first.x - box.minX, y: first.y - box.minY))
        // A click without a drag is a dot.
        for point in points.count > 1 ? Array(points.dropFirst()) : [first] {
            path.line(to: CGPoint(x: point.x - box.minX, y: point.y - box.minY))
        }
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = width
        let border = PDFBorder()
        border.lineWidth = width
        annotation.border = border
        annotation.color = color
        annotation.add(path)
        add([(annotation, page)])
    }

    private static func box(of text: String, size: CGFloat) -> CGSize {
        let font = NSFont(name: "Helvetica", size: size) ?? NSFont.systemFont(ofSize: size)
        let used = (text as NSString).boundingRect(with: CGSize(width: 400, height: 2000),
                                                   options: [.usesLineFragmentOrigin], attributes: [.font: font])
        return CGSize(width: ceil(used.width) + 10, height: ceil(used.height) + 8)
    }

    /// A text box whose top left is at `point`.
    func write(_ text: String, at point: CGPoint, on page: PDFPage, color: NSColor, size: CGFloat) {
        let box = Self.box(of: text, size: size)
        let bounds = CGRect(x: point.x, y: point.y - box.height, width: box.width, height: box.height)
        let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.font = NSFont(name: "Helvetica", size: size) ?? NSFont.systemFont(ofSize: size)
        annotation.fontColor = color
        annotation.color = .clear
        annotation.contents = text
        let border = PDFBorder()
        border.lineWidth = 0
        annotation.border = border
        add([(annotation, page)])
    }

    /// A picture in the middle of `centre`, moved a little when another one is there already.
    func stamp(_ picture: CGImage, size: CGSize, centre: CGPoint, on page: PDFPage) -> PDFAnnotation {
        let paper = page.bounds(for: .cropBox)
        var middle = centre
        for _ in 0..<6 where page.annotations.contains(where: {
            $0.type == "Stamp" && hypot($0.bounds.midX - middle.x, $0.bounds.midY - middle.y) < 16
        }) {
            middle.x += 18
            middle.y -= 18
        }
        var bounds = CGRect(x: middle.x - size.width / 2, y: middle.y - size.height / 2,
                            width: size.width, height: size.height)
        bounds.origin.x = min(max(bounds.minX, paper.minX), max(paper.maxX - size.width, paper.minX))
        bounds.origin.y = min(max(bounds.minY, paper.minY), max(paper.maxY - size.height, paper.minY))
        let annotation = PictureStamp(picture: picture, bounds: bounds)
        add([(annotation, page)])
        return annotation
    }

    /// The comment of a mark, or the words of a text box.
    func reword(_ annotation: PDFAnnotation, to text: String) {
        let old = annotation.contents ?? ""
        guard old != text else { return }
        set(annotation, words: text)
        record(.worded(annotation, from: old, to: text))
    }

    private func set(_ annotation: PDFAnnotation, words: String) {
        annotation.contents = words
        // A text box is as large as its words; one that was in the file keeps its place.
        if annotation.type == "FreeText", isMine(annotation) {
            let box = Self.box(of: words, size: annotation.font?.pointSize ?? 12)
            let old = annotation.bounds
            annotation.bounds = CGRect(x: old.minX, y: old.maxY - box.height, width: box.width, height: box.height)
        }
    }

    /// The end of a drag: `from` is where it began.
    func moved(_ annotation: PDFAnnotation, from: CGRect) {
        guard annotation.bounds != from else { return }
        record(.moved(annotation, from: from, to: annotation.bounds))
    }

    func undo() {
        guard let step = history.undo() else { return }
        apply(step.kind, forward: false)
    }

    func redo() {
        guard let step = history.redo() else { return }
        apply(step.kind, forward: true)
    }

    private func apply(_ kind: PDFStep.Kind, forward: Bool) {
        switch kind {
        case .added(let list), .removed(let list):
            let adding: Bool
            if case .added = kind { adding = forward } else { adding = !forward }
            for (annotation, page) in list {
                if adding { page.addAnnotation(annotation) } else { page.removeAnnotation(annotation) }
            }
        case .moved(let annotation, let from, let to): annotation.bounds = forward ? to : from
        case .worded(let annotation, let from, let to): set(annotation, words: forward ? to : from)
        }
        redraw()
    }
}
