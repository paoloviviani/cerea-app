import CereaCore
import SwiftUI

/// A diagram or vector picture written in an answer: its source, and a button that opens it in the
/// side panel, where one view draws such things. Not drawn in the text, which would take a web view
/// for each block.
struct DiagramBlock: View {
    let language: String
    let code: String
    @Environment(\.showArtifact) private var show

    private var diagram: Bool { language.lowercased() == "mermaid" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CodeBlockView(language: language, code: code)
            Button(diagram ? L("Open Diagram") : L("Open Picture")) {
                show(ArtifactState(id: "code/\(language)/\(code.hashValue)", title: diagram ? L("Diagram") : L("Picture"),
                                   kind: language.lowercased(), language: language.lowercased(), content: code))
            }
            .buttonStyle(AppButtonStyle())
        }
    }
}
