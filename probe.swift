import PDFKit
func pdf(_ objects: [String]) -> PDFDocument {
    var out = "%PDF-1.4\n", at: [Int] = []
    for (i, o) in objects.enumerated() { at.append(out.utf8.count); out += "\(i + 1) 0 obj\n\(o)\nendobj\n" }
    let x = out.utf8.count
    out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + at.map { String(format: "%010d 00000 n \n", $0) }.joined()
    out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(x)\n%%EOF"
    return PDFDocument(data: Data(out.utf8))!
}
let text = "BT /F1 14 Tf 40 340 Td (Demand grows next quarter) Tj 0 -40 Td (Supply stays flat) Tj ET"
let d = pdf(["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
  "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 400] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
  "<< /Length \(text.utf8.count) >>\nstream\n\(text)\nendstream", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"])
let p = d.page(at: 0)!
let s = Array((p.string ?? "").utf16)
print("count", p.numberOfCharacters, "string", s.count, (p.string ?? "").debugDescription)
for i in 0..<p.numberOfCharacters {
    let one = p.selection(for: NSRange(location: i, length: 1))
    print(i, i < s.count ? String(utf16CodeUnits: [s[i]], count: 1).debugDescription : "-", p.characterBounds(at: i),
          (one?.string ?? "nil").debugDescription, one?.bounds(for: p) ?? .zero)
}
let r = d.findString("Supply", withOptions: []).first!.bounds(for: p)
print("Supply", r)
for x in [r.minX + 1, 60, 100, 140, 200, 390] as [CGFloat] { for y in [r.midY, 320, 340] as [CGFloat] {
    print(x, y, "index", p.characterIndex(at: CGPoint(x: x, y: y))) } }
