import AppKit
import CereaCore
import SwiftUI

/// Settings, "Shared folders": what chats may read, and change, on this Mac. Folders are also dropped here.
@MainActor
struct SharedFoldersSettingsView: View {
    let store: MacStore
    @State private var dropping = false

    private var computer: ComputerState { store.computer }
    private var actions: (any ComputerActions)? { store.computerActions }

    var body: some View {
        ComputerPage(store: store, page: .sharedFolders,
                     subtitle: computer.foldersOn || computer.folders.isEmpty
                         ? L("Chats can read these folders. Choose Read and change to let them edit the files too.")
                         : L("Chats don't use these folders now. Turn on Use shared folders in chats to use them."),
                     actions: {
            Button(L("Add Folder…")) { chooseFolders() }.buttonStyle(AppButtonStyle(kind: .primary))
                .disabled(computer.busy)
        }) {
            PagePart {
                Box {
                    SwitchBoxRow(title: L("Use shared folders in chats"),
                                 isOn: Binding(get: { computer.foldersOn }, set: { actions?.setFoldersOn($0) }))
                        .disabled(computer.busy || computer.folders.isEmpty)
                }
                if computer.foldersHeld {
                    PageNote(L("Your shared folders come back when the server has confirmed this Mac."))
                } else if computer.folders.isEmpty {
                    PageNote(L("No folders yet. Add one, or drop it here."))
                }
                if !computer.folders.isEmpty {
                    Box { ForEach(computer.folders) { folderRow($0) } }
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in add(urls) } isTargeted: { dropping = $0 }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .strokeBorder(Color.brand, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .overlay(alignment: .bottom) {
                        Text(L("Drop folders to share them"))
                            .textFont(12, .medium).padding(.horizontal, 12).padding(.vertical, 7)
                            .card(radius: Radius.md).padding(.bottom, 14)
                    }
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }

    private func folderRow(_ folder: ComputerState.Folder) -> some View {
        let name = URL(fileURLWithPath: folder.path).lastPathComponent
        let path = (folder.path as NSString).abbreviatingWithTildeInPath
        return BoxRow(title: name,
                      detail: folder.missing ? path + "\n" + L("Not found. Put it back, or remove it.") : path,
                      detailColor: folder.missing ? .warn : .inkMuted,
                      icon: folder.missing ? "exclamationmark.triangle" : "folder",
                      iconColor: folder.missing ? .warn : .inkMuted) {
            Picker(L("Access to \(name)"), selection: Binding(get: { folder.write },
                                                              set: { actions?.setFolder(folder.path, write: $0) })) {
                Text(L("Read only")).tag(false)
                Text(L("Read and change")).tag(true)
            }
            .labelsHidden().fixedSize()
            .disabled(computer.busy || folder.missing)
            IconButton(symbol: "minus.circle", label: L("Remove \(name)")) { actions?.removeFolder(folder.path) }
                .disabled(computer.busy)
        }
        .help(folder.path)
    }

    private func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = true
        panel.prompt = L("Add")
        let target = store.computerActions
        let done: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            MainActor.assumeIsolated {
                for url in panel.urls { target?.addFolder(url.path, write: false) }
            }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) }
        else { panel.begin(completionHandler: done) }
    }

    /// Folders only; files and links are left out.
    private func add(_ urls: [URL]) -> Bool {
        let folders = urls.filter { url in
            var directory: ObjCBool = false
            return url.isFileURL && FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
                && directory.boolValue
        }
        for url in folders { actions?.addFolder(url.path, write: false) }
        return !folders.isEmpty
    }
}
