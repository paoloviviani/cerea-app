import AppKit
import CereaCore
import SwiftUI
import UniformTypeIdentifiers

/// The panel beside the chat: an artifact, a file, or the list of everything the chat holds.
struct FilePanel: View {
    @Bindable var store: MacStore
    let content: PanelContent
    @Environment(\.sidePanelAlone) private var alone

    private var items: ChatItems { store.transcript.items }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch content {
            case .artifact(let identifier, let version):
                if let artifact = items.artifact(identifier) {
                    ArtifactPane(store: store, artifact: artifact, chosen: version).id("artifact/" + identifier)
                } else {
                    missing
                }
            case .loose(let card):
                ArtifactPane(store: store, artifact: .loose(kind: card.kind, title: card.title, language: card.language,
                                                            content: card.content, complete: card.complete), chosen: nil)
                    .id("loose/" + card.id)
            case .file(let name, let version):
                if let made = items.file(name) {
                    FilePane(store: store, made: made, chosen: version).id("file/" + name)
                } else {
                    missing
                }
            case .attached(let file):
                FilePane(store: store, attached: file).id("attached/" + file.id)
            case .shown(let file, let ref, let workspace):
                ShownFilePane(store: store, file: file, ref: ref, workspace: workspace).id("shown/" + file.callID)
            case .list:
                ChatItemsList(store: store)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page)
        // Earlier messages hold earlier versions.
        // One page after the other: one can bring only messages of other branches.
        .task(id: "\(store.transcript.hasEarlier) \(store.transcript.loadingEarlier) \(store.transcript.messages.count)") {
            let transcript = store.transcript
            if transcript.hasEarlier && !transcript.loadingEarlier && !transcript.earlierFailed { store.actions.loadEarlier() }
        }
        // Opening something is asking again for what could not be read before.
        .onChange(of: store.awaitedCard, initial: true) {
            let transcript = store.transcript
            if transcript.hasEarlier && !transcript.loadingEarlier && transcript.earlierFailed { store.actions.loadEarlier() }
        }
        .onChange(of: store.arrivedCard, initial: true) { _, card in if let card { store.showArrived(card) } }
        .onExitCommand {
            guard store.editor == nil, store.fileEdit == nil else { return }
            if store.artifactFills && !alone { store.artifactFills = false } else { store.closePage() }
        }
        .sheet(item: $store.sharing) { request in
            ShareLinkSheet(request: request) { store.sharing = nil }
        }
        .confirmationDialog(L("Discard your edits?"), isPresented: $store.discardAsked) {
            Button(L("Discard"), role: .destructive) { store.discardEdits() }
            if store.editor != nil {
                Button(L("Copy My Text")) {
                    store.editor?.takePending()
                    guard let text = store.editor?.text else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("They could not be saved."))
        }
    }

    /// The chat is still being read, as when the panel was opened from a list of artifacts.
    private var reading: Bool {
        let transcript = store.transcript
        return transcript.chat != store.selection || transcript.phase == .loading
            || (transcript.hasEarlier && !transcript.earlierFailed)
    }

    @ViewBuilder private var missing: some View {
        if reading {
            ProgressView(L("Opening…")).controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            PanelMessage(text: L("This isn't in the messages shown here."), symbol: "questionmark.folder") {
                if !items.order.isEmpty { Button(L("Show All")) { store.present(.list) } }
            }
        }
    }

    private var title: String {
        switch content {
        case .artifact(let identifier, let version):
            let artifact = items.artifact(identifier)
            return artifact?.shown(version).title ?? L("Artifact")
        case .loose(let card): return card.title
        case .file(let name, _): return (name as NSString).lastPathComponent
        case .attached(let file): return file.name
        case .shown(let file, _, _): return file.name
        case .list: return L("In This Chat")
        }
    }

    private var kind: String? {
        func ofFile(_ name: String) -> String? {
            let ending = (name as NSString).pathExtension
            return ending.isEmpty ? nil : UTType(filenameExtension: ending)?.localizedDescription
        }
        switch content {
        case .artifact(let identifier, _): return items.artifact(identifier)?.latest.type.label
        case .loose(let card): return ArtifactKind.normalize(card.kind).label
        case .file(let name, _): return ofFile(name)
        case .attached(let file): return ofFile(file.name)
        case .shown(let file, _, _): return ofFile(file.fileName)
        case .list: return nil
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            if let before = store.panelBack.last {
                IconButton(symbol: "chevron.backward", label: L("Back"), size: 12) { store.present(before) }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title).textFont(13, .semibold).lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                if let kind { Text(verbatim: kind).textFont(11).foregroundStyle(Color.inkFaint).lineLimit(1) }
            }
            .help(title)
            .onDrag { drag() }
            Spacer(minLength: 4)
            if let item = store.panelItem, items.order.count > 1, let at = items.order.firstIndex(of: item) {
                IconButton(symbol: "chevron.up", label: L("Previous Item"), size: 10) { step(item, -1) }
                    .disabled(at == 0)
                Text(L("\(at + 1) of \(items.order.count)")).textFont(11).foregroundStyle(Color.inkFaint)
                    .monospacedDigit().fixedSize()
                IconButton(symbol: "chevron.down", label: L("Next Item"), size: 10) { step(item, 1) }
                    .disabled(at == items.order.count - 1)
            }
            if content != .list && !items.order.isEmpty {
                IconButton(symbol: "list.bullet", label: L("In This Chat"), size: 12) { store.present(.list) }
            }
            if alone {
                // It has all the room there is.
            } else if store.artifactFills {
                IconButton(symbol: "arrow.down.right.and.arrow.up.left", label: L("Show Beside the Chat"), size: 11) {
                    store.artifactFills = false
                }
            } else {
                IconButton(symbol: "arrow.up.left.and.arrow.down.right", label: L("Enlarge"), size: 11) {
                    store.artifactFills = true
                }
            }
            IconButton(symbol: "xmark", label: L("Close Panel"), size: 11) { store.closePage() }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func step(_ item: ChatItem, _ by: Int) {
        guard let next = items.item(item, moved: by) else { return }
        // Stepping through the chat's things is not a way to go back along.
        let before = store.panelBack
        store.open(next)
        store.panelBack = before
    }

    /// An artifact drags out of its title as the file it would be saved as.
    private func drag() -> NSItemProvider {
        guard case .artifact(let identifier, let pick) = content, let artifact = items.artifact(identifier) else {
            return NSItemProvider()
        }
        let version = artifact.shown(pick)
        guard version.complete, !version.deleted, !version.partial else { return NSItemProvider() }
        let name = artifactFileName(identifier: identifier, kind: version.type, language: version.language,
                                    content: version.content)
        return store.actions.copyData(name, Data(version.content.utf8)).flatMap { NSItemProvider(contentsOf: $0) }
            ?? NSItemProvider()
    }
}

/// "In this chat": everything made here, in the order it first appeared.
private struct ChatItemsList: View {
    let store: MacStore
    private var items: ChatItems { store.transcript.items }

    var body: some View {
        if items.order.isEmpty && items.dashboards.isEmpty {
            PanelMessage(text: L("Nothing has been made in this chat yet."), symbol: "tray")
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(items.order, id: \.self) { row($0) }
                    ForEach(items.dashboards) { dashboard($0) }
                }
                .padding(8)
            }
        }
    }

    @ViewBuilder private func row(_ item: ChatItem) -> some View {
        switch item {
        case .artifact(let identifier):
            if let artifact = items.artifact(identifier) {
                let version = artifact.latest
                line(item, symbol: version.type.symbol, title: version.title,
                     detail: detail(item, version.type.label, artifact.versions.count, deleted: version.deleted),
                     save: version.deleted || !version.complete
                        || (version.partial && items.wholeKey(identifier) == nil) ? nil : { save(identifier, version) })
            }
        case .file(let name):
            if let made = items.file(name) {
                let file = made.latest.file(named: made.name, conversation: store.transcript.chat ?? "")
                line(item, symbol: "doc", title: (name as NSString).lastPathComponent,
                     detail: detail(item, L("File"), made.versions.count, deleted: false),
                     save: file.ref == nil ? nil : { store.actions.saveLive(file) })
            }
        }
    }

    /// One that builds on a deleted version is asked of the server first.
    private func save(_ identifier: String, _ version: ArtifactVersion) {
        func write(_ content: String) {
            store.actions.saveData(artifactFileName(identifier: identifier, kind: version.type,
                                                    language: version.language, content: content), Data(content.utf8))
        }
        guard version.partial else { return write(version.content) }
        Task {
            if let content = await store.chatActions.wholeArtifact?(identifier) {
                write(content)
            } else {
                store.hint = L("The whole text of this version couldn't be loaded.")
            }
        }
    }

    private func detail(_ item: ChatItem, _ kind: String, _ versions: Int, deleted: Bool) -> String {
        var parts = [kind]
        if let size = items.size(of: item) {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        }
        if let date = items.date(of: item) { parts.append(date.formatted(.relative(presentation: .named))) }
        if versions > 1 { parts.append(L("\(versions) versions")) }
        if deleted { parts.append(L("Deleted")) }
        return parts.joined(separator: " · ")
    }

    /// A dashboard is a site of its own with its own sign-in: it opens in the browser.
    private func dashboard(_ dashboard: Dashboard) -> some View {
        Button { store.actions.openLink(dashboard.url) } label: {
            HStack(spacing: 10) {
                Image(systemName: "chart.xyaxis.line").textFont(14).foregroundStyle(Color.inkMuted).frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: dashboard.label).textFont(13).lineLimit(1).truncationMode(.middle)
                    Text(L("Experiment dashboard, opens in the browser")).textFont(11)
                        .foregroundStyle(Color.inkFaint).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right.square").textFont(12).foregroundStyle(Color.inkFaint)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
        .help(dashboard.url.absoluteString)
    }

    private func line(_ item: ChatItem, symbol: String, title: String, detail: String, save: (() -> Void)?) -> some View {
        HStack(spacing: 4) {
            Button { store.open(item) } label: {
                HStack(spacing: 10) {
                    Image(systemName: symbol).textFont(14).foregroundStyle(Color.inkMuted).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: title).textFont(13).lineLimit(1).truncationMode(.middle)
                        Text(verbatim: detail).textFont(11).foregroundStyle(Color.inkFaint).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            if let save {
                IconButton(symbol: "arrow.down.circle", label: L("Save \(title)"), size: 13, action: save)
            }
        }
    }
}
