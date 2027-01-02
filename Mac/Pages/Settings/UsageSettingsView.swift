import CereaCore
import SwiftUI

/// Settings, Usage: the quotas, the spending and the group that pays.
struct UsageSettingsView: View {
    let store: MacStore
    let context: PageContext

    private var page: UsagePageModel {
        store.resourceView.model(context, "usage") { UsagePageModel($0) }
    }

    var body: some View {
        let page = page
        PageScaffold(title: SettingsPage.usage.title) {
            billing(page)
            switch page.phase {
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("Reading your usage…")).textFont(12).foregroundStyle(Color.inkMuted)
                }
                .padding(.top, 18)
            case .failed(let problem):
                PagePart {
                    Label(LiveMapping.words(problem), systemImage: "exclamationmark.circle").textFont(12)
                    Button(L("Try Again")) { Task { await page.load() } }
                }
            case .loaded:
                if page.sections.isEmpty {
                    PagePart { PageNote(L("No usage information to show.")) }
                }
                ForEach(Array(page.sections.enumerated()), id: \.offset) { _, section in
                    part(page, section)
                }
            }
        }
        .task(id: ObjectIdentifier(page)) { await page.load() }
    }

    @ViewBuilder private func billing(_ page: UsagePageModel) -> some View {
        if !page.groups.isEmpty, let settings = page.settings.settings {
            PagePart {
                Box {
                    BoxRow(title: L("Billing group"),
                           detail: L("Which group your usage is charged to. You can only choose groups you belong to.")) {
                        Picker(L("Billing group"), selection: Binding(
                            get: { settings.billingAccountId ?? "" },
                            set: { page.settings.change(.billingAccount($0.isEmpty ? nil : $0)) })) {
                            Text(L("None")).tag("")
                            ForEach(page.groups) { Text(verbatim: $0.name).tag($0.id) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                SettingFailure(store: page.settings, field: "billingAccount")
            }
            // The models and the figures are those of the group that pays.
            .onChange(of: page.settings.saving("billingAccount")) {
                if !page.settings.saving("billingAccount") {
                    page.context.choicesChanged()
                    Task { await page.read() }
                }
            }
        }
    }

    private func part(_ page: UsagePageModel, _ section: UsageReport.Section) -> some View {
        PagePart(title: section.title, actions: {
            if let link = section.link, let address = page.address(link) {
                Link(link.label, destination: address).textFont(12)
            }
        }) {
            if let error = section.error {
                Label(error, systemImage: "exclamationmark.triangle").textFont(12).foregroundStyle(Color.warn)
            } else if section.entries.isEmpty {
                PageNote(L("Nothing to show."))
            } else {
                Box {
                    ForEach(Array(section.entries.enumerated()), id: \.offset) { _, entry in
                        QuotaRow(entry: entry).textFont(13)
                    }
                }
            }
        }
    }
}
