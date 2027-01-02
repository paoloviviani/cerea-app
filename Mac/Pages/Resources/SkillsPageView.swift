import AppKit
import CereaCore
import SwiftUI
import UniformTypeIdentifiers

/// Saved ways of doing things that the assistant can follow.
struct SkillsPageView: View {
    let store: MacStore
    let context: PageContext

    private var page: SkillsPageModel {
        store.resourceView.model(context, "skills") { SkillsPageModel($0) }
    }

    var body: some View {
        let page = page
        Group {
            if let open = store.resourceView.skillForm {
                SkillFormView(store: store, page: page, open: open)
            } else if let skill = page.open {
                SkillDetailView(store: store, page: page, skill: skill)
            } else {
                list(page)
            }
        }
        .task(id: ObjectIdentifier(page)) { await page.load() }
    }

    private func list(_ page: SkillsPageModel) -> some View {
        PageScaffold(title: ResourcePage.skills.title,
                     subtitle: L("Type @name in a chat to use a skill. Otherwise the assistant picks one when it fits."),
                     actions: {
            Button(L("Import a Zip…")) { choose(page) }.disabled(page.busy)
            Button(L("New Skill")) {
                store.resourceView.skillForm = SkillForm(id: nil,
                    form: ResourceForm(page.context, SkillsPageModel.template))
            }
            .buttonStyle(AppButtonStyle(kind: .primary))
        }) {
            ResourceProblemLine(problem: page.problem)
            ListStates(phase: page.phase, empty: page.skills.isEmpty,
                       nothing: L("No skills yet. Write one as a SKILL.md file: a short header, then the steps."),
                       retry: { Task { await page.load() } }) {
                VStack(alignment: .leading, spacing: 0) {
                    if !page.own.isEmpty {
                        PagePart { Box(lazy: true) { ForEach(page.own) { row(page, $0) } } }
                    }
                    if !page.provided.isEmpty {
                        PagePart {
                            providedHeading(page)
                            if page.providedShown { Box { ForEach(page.provided) { row(page, $0) } } }
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private func providedHeading(_ page: SkillsPageModel) -> some View {
        Button { page.providedShown.toggle() } label: {
            HStack(spacing: 6) {
                Text(L("Built-in skills (\(page.provided.count)) — read-only")).textFont(15, .semibold)
                Image(systemName: "chevron.right").textFont(10, .semibold).foregroundStyle(Color.inkFaint)
                    .rotationEffect(.degrees(page.providedShown ? 90 : 0)).accessibilityHidden(true)
            }
            .padding(.vertical, 3).padding(.horizontal, 6)
        }
        .buttonStyle(QuietButtonStyle())
        .padding(.leading, -6)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(page.providedShown ? L("Expanded") : L("Collapsed"))
    }

    private func row(_ page: SkillsPageModel, _ skill: Skill) -> some View {
        var tags: [ResourceTag] = []
        if !skill.enabled { tags.append(ResourceTag(text: L("Off"))) }
        if !skill.files.isEmpty { tags.append(ResourceTag(text: skill.files.count == 1 ? L("1 file") : L("\(skill.files.count) files"))) }
        return BoxRow(title: skill.name, detail: skill.description, theirs: true, tags: tags,
                      open: { Task { await page.show(skill.id) } }) {
            if skill.own {
                RowSwitch(name: L("Use \(skill.name)"),
                          isOn: Binding(get: { skill.enabled },
                                        set: { on in Task { await page.setEnabled(skill.id, on) } }))
            }
        }
    }

    private func choose(_ page: SkillsPageModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { Task { await page.importZip(url) } }
    }
}

private struct SkillDetailView: View {
    let store: MacStore
    let page: SkillsPageModel
    let skill: Skill
    @State private var deleting = false
    @State private var removing: String?

    var body: some View {
        PageScaffold(title: skill.name, subtitle: skill.description,
                     detail: DetailBack(title: L("All Skills"), back: { Task { await page.show(nil) } })) {
            VStack(alignment: .leading, spacing: 0) {
                head
                PagePart(title: L("Instructions")) { instructions }
                files
            }
        }
        .confirmationDialog(L("Delete “\(skill.name)”?"), isPresented: $deleting) {
            Button(L("Delete"), role: .destructive) { Task { await page.delete(skill.id) } }
            Button(L("Cancel"), role: .cancel) {}
        }
        .confirmationDialog(L("Remove “\(removing ?? "")”?"), isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { path in
            Button(L("Remove"), role: .destructive) { Task { await page.removeFile(path) } }
            Button(L("Cancel"), role: .cancel) {}
        }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 8) {
            ResourceProblemLine(problem: page.problem)
            if skill.own {
                PagePart {
                    Box {
                        SwitchBoxRow(title: L("Use this skill"),
                                     isOn: Binding(get: { skill.enabled },
                                                   set: { on in Task { await page.setEnabled(skill.id, on) } }))
                    }
                    HStack(spacing: 8) {
                        Button(L("Edit")) {
                            if let content = page.detail?.content {
                                store.resourceView.skillForm = SkillForm(id: skill.id,
                                    form: ResourceForm(page.context, content))
                            }
                        }
                        .disabled(page.detail?.content == nil)
                        Button(L("Delete…"), role: .destructive) { deleting = true }.disabled(page.busy)
                    }
                }
            } else {
                PageNote(L("Built in. It can't be changed here.")).padding(.top, 8)
            }
        }
    }

    @ViewBuilder private var instructions: some View {
        if let content = page.detail?.content {
            Text(verbatim: content).textFont(12, design: .monospaced).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        } else if page.problem == nil {
            ProgressView().controlSize(.small)
        } else {
            Button(L("Try Again")) { Task { await page.show(skill.id) } }
        }
    }

    @ViewBuilder private var files: some View {
        let paths = page.detail?.files ?? skill.files
        if !paths.isEmpty {
            PagePart(title: L("Bundled files (\(paths.count))")) {
                Box {
                    ForEach(paths, id: \.self) { path in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(verbatim: path).textFont(12, design: .monospaced).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 8)
                                Button(page.file?.path == path ? L("Hide") : L("View")) {
                                    Task { await page.showFile(page.file?.path == path ? nil : path) }
                                }
                                if skill.own {
                                    Button(L("Remove…"), role: .destructive) { removing = path }.disabled(page.busy)
                                }
                            }
                            if let file = page.file, file.path == path {
                                fileText(file)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func fileText(_ file: SkillFile) -> some View {
        if file.isText {
            ScrollView([.horizontal, .vertical]) {
                Text(verbatim: String(file.content.prefix(50_000))).textFont(12, design: .monospaced)
                    .textSelection(.enabled).padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: 260, alignment: .leading)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        } else {
            Text(L("This file is not text.")).textFont(12).foregroundStyle(Color.inkMuted)
        }
    }
}

private struct SkillFormView: View {
    let store: MacStore
    let page: SkillsPageModel
    let open: SkillForm

    var body: some View {
        @Bindable var form = open.form
        return PageScaffold(title: open.id == nil ? L("New Skill") : L("Edit Skill"),
                            detail: DetailBack(title: L("All Skills"), asks: form.dirty, back: { close() })) {
            VStack(alignment: .leading, spacing: 14) {
                ResourceFormField(title: "SKILL.md",
                                  help: L("Start with a header holding the name and the description, then write the steps."),
                                  problem: form.refused("content") ? L("Check the header and the name.") : nil) {
                    ResourceTextArea(label: "SKILL.md", text: $form.value, height: 320, monospaced: true)
                }
                ResourceFormBar(save: open.id == nil ? L("Create") : L("Save"),
                                canSave: !form.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    && (open.id == nil || form.dirty),
                                canDiscard: true, saving: form.saving, problem: form.failure,
                                onSave: { save() }, discard: form.dirty ? L("Discard") : L("Close"),
                                onDiscard: { close() })
            }
            .padding(.top, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func close() { store.resourceView.skillForm = nil }

    private func save() {
        let id = open.id
        Task { @MainActor in
            let saved = await open.form.save { try await page.save($0, id: id) }
            if saved, store.resourceView.skillForm?.form === open.form { store.resourceView.skillForm = nil }
        }
    }
}
