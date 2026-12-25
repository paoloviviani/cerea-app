import AppKit
import CereaCore
import SwiftUI

/// Beside a session: a file the agent showed, with the copies the server kept of it. Its content is
/// untrusted: a page is drawn sealed, and reaches nothing of this Mac or of the network.
struct ShownFilePane: View {
    let store: MacStore
    let file: PresentedFile
    let ref: AgentRef
    let workspace: String

    var body: some View {
        if let context = store.pages {
            let key = "shown/" + ref.draftKey + "/" + file.callID
            ShownFileContent(store: store, model: store.code.model(context, key) {
                ShownFileModel($0, ref: ref, workspace: workspace, file: file)
            })
        } else {
            PanelMessage(text: L("Sign in to open this file."), symbol: "person.crop.circle.badge.questionmark")
        }
    }
}

private struct ShownFileContent: View {
    let store: MacStore
    @Bindable var model: ShownFileModel
    @State private var source = false
    @State private var sharing = false
    @State private var saveFailed: String? = nil
    /// The bytes of a picture or document, as a file for the views that draw one.
    @State private var drawn: URL? = nil

    private var file: PresentedFile { model.file }
    private var writable: Bool {
        let computer = store.agents.computers.first { $0.id == model.ref.computer }
        let readOnly = [store.agentSession, store.agentBeside].compactMap { $0 }
            .first { $0.ref == model.ref }?.readOnly == true
        return computer?.status == .online && computer?.abilities.write == true && !readOnly
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            notes
            content
        }
        .task { if model.draft == nil { await model.load() } }
        .onChange(of: model.data, initial: true) { _, data in write(data) }
        .onDisappear { forget() }
    }

    private var bar: some View {
        Flow(spacing: 8) {
            if model.versions.count > 1 {
                Picker(L("Version"), selection: Binding(get: { model.version?.id ?? "" },
                                                        set: { id in Task { await model.choose(id) } })) {
                    ForEach(Array(model.versions.enumerated()).reversed(), id: \.element.id) { index, version in
                        Text(version.author == "user" ? L("Version \(index + 1), your edit") : L("Version \(index + 1)"))
                            .tag(version.id)
                    }
                }
                .fixedSize().disabled(model.draft != nil)
            }
            if model.page != nil, model.draft == nil {
                Toggle(L("Source"), isOn: $source).toggleStyle(.button)
            }
            if model.draft != nil {
                Button(L("Save to the Computer")) { Task { await model.saveDraft() } }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(model.saving || !writable)
                Button(L("Discard")) { model.discard() }.disabled(model.saving)
                if model.saving { ProgressView().controlSize(.small) }
            } else if model.canEdit(writable: writable) {
                Button(L("Edit")) { model.edit(writable: writable) }
            }
            if model.canShare {
                Button(L("Share Link…")) { model.closeShare(); sharing = true }
                    .popover(isPresented: $sharing) { ShownShareForm(model: model) }
            }
            if model.phase == .ready, model.draft == nil {
                Button(L("Save…")) { saveAs() }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var notes: some View {
        if let note = file.note { PanelNote(text: note, symbol: "text.bubble") }
        switch model.note {
        case .notKept(let reason):
            PanelNote(text: reason == "too_large" || reason == "cap"
                        ? L("Cerea keeps no copy of this file, so it opens only while the computer is on.")
                        : L("This file stays on the computer: it opens only while the computer is on."),
                      symbol: "desktopcomputer")
        case .earlierCopy:
            PanelNote(text: L("The computer can't be asked right now: this is an earlier copy."),
                      symbol: "clock.arrow.circlepath")
        case .tooLarge, nil: EmptyView()
        }
        if let problem = model.saveProblem {
            PanelNote(text: problem == .fileChanged
                        ? L("The file changed on the computer. Your text is kept here; nothing was overwritten.")
                        : LiveMapping.words(problem), symbol: "exclamationmark.triangle") {
                if problem == .fileChanged {
                    Button(L("Copy My Text")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.draft ?? "", forType: .string)
                    }
                }
            }
        }
        if model.savedUnrecorded {
            PanelNote(text: L("Saved on the computer. The copy here could not be updated."), symbol: "info.circle")
        }
        if let saveFailed { PanelNote(text: saveFailed, symbol: "exclamationmark.triangle") }
        if let left = model.page?.notLoaded, !left.isEmpty, model.draft == nil {
            PanelNote(text: L("Not loaded: \(left.prefix(6).map(\.ref).joined(separator: ", "))"), symbol: "eye.slash")
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let problem):
            PanelMessage(text: problem == .notFound ? L("The file is gone.") : LiveMapping.words(problem),
                         symbol: "doc.questionmark") {
                Button(L("Try Again")) { Task { await model.load() } }
            }
        case .ready:
            if model.draft != nil {
                CodeTextView(text: model.draft ?? "", language: ending, wrap: true, edit: { model.draft = $0 })
            } else if model.note == .tooLarge {
                PanelMessage(text: L("This file is too large to show here."), symbol: "doc") {
                    Button(L("Save…")) { saveAs() }
                }
            } else if let page = model.page {
                if source { CodeTextView(text: model.text ?? "", language: "html") }
                else { SealedArtifactPane(store: store, kind: .html, content: page.html).id(model.version?.id) }
            } else if let kind = file.artifactKind, !file.isPage, let text = model.text {
                ArtifactPane(store: store, artifact: .loose(kind: kind, title: file.name, language: ending,
                                                            content: text, complete: true), chosen: nil)
                    .id(model.version?.id)
            } else if let drawn {
                FileView(store: store, url: drawn, name: file.fileName).id(drawn)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var ending: String { (file.fileName as NSString).pathExtension.lowercased() }

    private func write(_ data: Data?) {
        forget()
        // A name from the computer: used only when it is a plain file name.
        let name = (file.fileName as NSString).lastPathComponent
        guard let data, !name.isEmpty, name != ".", name != "..", file.artifactKind == nil else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cerea-shown-" + UUID().uuidString)
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url)
            drawn = url
        } catch {
            drawn = nil
        }
    }

    private func forget() {
        if let drawn { try? FileManager.default.removeItem(at: drawn.deletingLastPathComponent()) }
        drawn = nil
    }

    private func saveAs() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.fileName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let failed = await model.save(to: url)
            saveFailed = failed.map { LiveMapping.words($0) }
        }
    }
}

/// Who may see the link and for how long, then the address, which the server tells only once.
private struct ShownShareForm: View {
    let model: ShownFileModel
    @State private var anyone = false
    @State private var days = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let link = model.link {
                Text(L("The address is shown only now. Copy it.")).textFont(12).foregroundStyle(Color.inkMuted)
                Text(verbatim: link.absoluteString).textFont(12).textSelection(.enabled).lineLimit(3)
                Button(L("Copy Link")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link.absoluteString, forType: .string)
                }
            } else {
                Picker(L("Who can see it"), selection: $anyone) {
                    Text(L("Signed-in users")).tag(false)
                    Text(L("Anyone with the link")).tag(true)
                }
                Picker(L("Expires"), selection: $days) {
                    Text(L("In 7 days")).tag(7)
                    Text(L("In 30 days")).tag(30)
                    Text(L("In 90 days")).tag(90)
                    Text(L("Never")).tag(0)
                }
                Text(L("Everyone the link is for sees a frozen copy of this version, and your name."))
                    .textFont(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                if let problem = model.shareProblem {
                    Text(verbatim: LiveMapping.words(problem)).textFont(12).foregroundStyle(Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(L("Create Link")) {
                    Task { await model.share(audience: anyone ? "anyone" : "signed_in", days: days == 0 ? nil : days) }
                }
                .disabled(model.sharing)
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}
