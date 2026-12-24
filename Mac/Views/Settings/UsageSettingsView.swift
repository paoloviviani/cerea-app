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
        Form {
            billing(page)
            switch page.phase {
            case .loading:
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("Reading your usage…")).foregroundStyle(.secondary)
                    }
                }
            case .failed(let problem):
                Section {
                    Label(LiveMapping.words(problem), systemImage: "exclamationmark.circle")
                    Button(L("Try Again")) { Task { await page.load() } }.tint(.brand)
                }
            case .loaded:
                if page.sections.isEmpty {
                    Section { Text(L("No usage information to show.")).foregroundStyle(.secondary) }
                }
                ForEach(Array(page.sections.enumerated()), id: \.offset) { _, section in
                    part(page, section)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
        .task(id: ObjectIdentifier(page)) { await page.load() }
    }

    @ViewBuilder private func billing(_ page: UsagePageModel) -> some View {
        if !page.groups.isEmpty, let settings = page.settings.settings {
            Section {
                Picker(L("Billing group"), selection: Binding(
                    get: { settings.billingAccountId ?? "" },
                    set: { page.settings.change(.billingAccount($0.isEmpty ? nil : $0)) })) {
                    Text(L("None")).tag("")
                    ForEach(page.groups) { Text(verbatim: $0.name).tag($0.id) }
                }
                SettingFailure(store: page.settings, field: "billingAccount")
            } footer: {
                Text(L("Which group your usage is charged to. You can only choose groups you belong to."))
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
        Section {
            if let error = section.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.warn)
            } else if section.entries.isEmpty {
                Text(L("Nothing to show.")).foregroundStyle(.secondary)
            } else {
                ForEach(Array(section.entries.enumerated()), id: \.offset) { _, entry in row(entry) }
            }
        } header: {
            HStack {
                Text(verbatim: section.title)
                Spacer()
                if let link = section.link, let address = page.address(link) {
                    Link(link.label, destination: address).textFont(11)
                }
            }
        }
    }

    private func row(_ entry: UsageReport.Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: entry.label).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(verbatim: figures(entry)).foregroundStyle(.secondary).monospacedDigit()
            }
            if let fraction = entry.fraction {
                ProgressView(value: fraction)
                    .tint(fraction >= 1 ? Color.danger : fraction >= 0.8 ? Color.warn : Color.brand)
                    .accessibilityLabel(entry.label)
            }
            if let period = entry.period {
                Text(verbatim: period).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func amount(_ value: Double, _ entry: UsageReport.Entry) -> String {
        entry.money ? value.formatted(.currency(code: entry.unit))
            : value.formatted(.number.precision(.fractionLength(0...2)))
    }

    private func figures(_ entry: UsageReport.Entry) -> String {
        if entry.noFigures == true { return L("figures not shown") }
        if entry.unknown == true { return L("unknown") }
        guard let used = entry.used else {
            guard let limit = entry.limit else { return "" }
            return amount(limit, entry) + (entry.money ? "" : " " + entry.unit)
        }
        var text = amount(used, entry)
        if let limit = entry.limit { text = L("\(text) of \(amount(limit, entry))") }
        return entry.money ? text : text + " " + entry.unit
    }
}
