import AppKit
import CereaCore
import SwiftUI

/// A file in the panel: one a tool made, with its versions, or one that was attached.
struct FilePane: View {
    let store: MacStore
    /// Set for a file a tool made.
    var made: MadeFile? = nil
    var attached: LiveFile? = nil
    /// Nil follows the latest.
    var chosen: String? = nil

    @State private var listed: ConversationFile? = nil
    @State private var url: URL? = nil
    /// Counts the fetches: a file fetched again has the same address and is drawn anew.
    @State private var fetches = 0
    @State private var loading = true
    @State private var tries = 0
    @State private var preview = true

    private var versions: MadeFile? {
        guard let made else { return nil }
        return listed.map { made.listed(by: $0) } ?? made
    }

    private var version: MadeVersion? {
        guard let versions else { return nil }
        return versions.versions.first { $0.id == chosen } ?? versions.latest
    }

    private var file: LiveFile? {
        if let attached { return attached }
        guard let made, let version else { return nil }
        return version.file(named: made.name, conversation: store.transcript.chat ?? "")
    }

    /// Another for each content: a reply that writes a file again keeps the version's id.
    private var contentKey: String {
        let listedKey = listed?.versions.first { $0.id == version?.versionID }?.contentKey ?? ""
        return "\(file?.ref?.versionID ?? "")/\(version?.writes ?? 0)/\(listedKey)/\(tries)"
    }

    private var name: String { ((made?.name ?? attached?.name ?? "") as NSString).lastPathComponent }
    private var ending: String { (name as NSString).pathExtension.lowercased() }
    private var markdown: Bool { ["md", "markdown"].contains(ending) }

    var body: some View {
        VStack(spacing: 0) {
            controls
            if let versions, let version, let at = versions.versions.firstIndex(where: { $0.id == version.id }),
               at < versions.versions.count - 1 {
                PanelNote(text: L("This is an earlier version."), symbol: "clock.arrow.circlepath") {
                    Button(L("Open the Current Version")) { show(versions.versions.count - 1) }.controlSize(.small)
                }
            }
            if listed?.versions.first(where: { $0.id == version?.versionID })?.author == "user" {
                PanelNote(text: L("You changed this version."), symbol: "pencil")
            }
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: made.map { "\($0.latest.id)/\($0.latest.writes)" }) { await list() }
        .task(id: contentKey) { await fetch() }
    }

    /// Who wrote the shown version, once the server's list says it.
    private var author: String? {
        switch listed?.versions.first(where: { $0.id == version?.versionID })?.author {
        case "user": L("Your edits")
        case "assistant": L("The assistant")
        case "tool": L("A tool")
        default: nil
        }
    }

    private var controls: some View {
        Flow(spacing: 8) {
            Image(systemName: "doc").textFont(14).foregroundStyle(Color.inkMuted).frame(width: 22, height: 24)
                .onDrag { url.flatMap { store.actions.copyFile(name, $0) }.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
                .help(L("Drag to the Finder or another app"))
                .accessibilityLabel(L("Drag \(name)"))
            if markdown {
                Picker(L("View"), selection: $preview) {
                    Text(L("Preview")).tag(true)
                    Text(L("Source")).tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if let versions, let version, versions.versions.count > 1,
               let at = versions.versions.firstIndex(where: { $0.id == version.id }) {
                HStack(spacing: 2) {
                    IconButton(symbol: "chevron.left", label: L("Earlier Version"), size: 10) { show(at - 1) }.disabled(at == 0)
                    Text(L("Version \(at + 1) of \(versions.versions.count)")).textFont(11).foregroundStyle(Color.inkMuted)
                        .monospacedDigit().fixedSize()
                    IconButton(symbol: "chevron.right", label: L("Later Version"), size: 10) { show(at + 1) }
                        .disabled(at == versions.versions.count - 1)
                    if let author {
                        Text(verbatim: author).textFont(11).foregroundStyle(Color.inkFaint).lineLimit(1)
                            .fixedSize().padding(.leading, 6)
                    }
                }
            }
            HStack(spacing: 2) {
                OpenInMenu(store: store, name: name, url: url)
                IconButton(symbol: "arrow.down.circle", label: L("Save to This Mac…"), size: 12) {
                    if let file { store.actions.saveLive(file) }
                }
                .disabled(file?.ref == nil)
                ShareButton { url.flatMap { store.actions.copyFile(name, $0) } }
                    .frame(width: 26, height: 24)
                    .disabled(url == nil)
                if let target = linkTarget {
                    IconButton(symbol: "link", label: L("Share Link…"), size: 12) {
                        store.shareLink(target, subtitle: L("File, \(ending.uppercased())"))
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Only a file a run or a tool made can be shared, not an attached one.
    private var linkTarget: ShareTarget? {
        guard store.canShareLinks, let made, let version, version.kept, !version.withheld,
              let fileID = version.fileID, let versionID = version.versionID, let chat = store.transcript.chat else { return nil }
        return ShareTarget(.file(conversation: chat, name: made.name, fileID: fileID, versionID: versionID), title: name)
    }

    @ViewBuilder private var content: some View {
        if file?.withheld == true {
            PanelMessage(text: L("This file was held back and can't be opened."), symbol: "hand.raised")
        } else if file?.ref == nil {
            PanelMessage(text: L("The chat no longer keeps this file."), symbol: "doc.badge.ellipsis")
        } else if let url {
            FileView(store: store, url: url, name: name, preview: preview).id(fetches)
        } else if loading {
            ProgressView(L("Opening…")).controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            PanelMessage(text: L("The file could not be loaded."), symbol: "exclamationmark.triangle") {
                Button(L("Try Again")) { tries += 1 }
            }
        }
    }

    private func show(_ index: Int) {
        guard let versions, let made, versions.versions.indices.contains(index) else { return }
        store.present(.file(made.name, version: index == versions.versions.count - 1 ? nil : versions.versions[index].id))
    }

    /// All versions the server has, also ones the messages shown do not name.
    private func list() async {
        guard let made, store.documentCalls, let context = store.pages, let chat = store.transcript.chat,
              let id = made.latest.fileID else { return }
        let client = context.client
        if case .success(let file)? = await context.attempt({ try await client.file(conversation: chat, file: id) }) {
            listed = file
        }
    }

    private func fetch() async {
        url = nil
        guard let file, file.ref != nil else { return }
        loading = true
        let fetched = await store.actions.fetch(file)
        guard !Task.isCancelled else { return }
        url = fetched
        fetches += 1
        loading = false
    }
}

/// "Open in…": the Mac's apps for this kind of file. A kind that could run something is only shown
/// in the Finder.
private struct OpenInMenu: View {
    let store: MacStore
    let name: String
    let url: URL?

    private var safe: Bool { LiveSystem.opens.contains((name as NSString).pathExtension.lowercased()) }

    var body: some View {
        if let url {
            Menu(L("Open in")) {
                if safe {
                    ForEach(NSWorkspace.shared.urlsForApplications(toOpen: url), id: \.self) { app in
                        Button(FileManager.default.displayName(atPath: app.path)) {
                            guard let copy = store.actions.copyFile(name, url) else { return }
                            NSWorkspace.shared.open([copy], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                        }
                    }
                    Divider()
                }
                Button(L("Show in Finder")) {
                    guard let copy = store.actions.copyFile(name, url) else { return }
                    NSWorkspace.shared.activateFileViewerSelecting([copy])
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}
