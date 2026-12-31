import CereaCore
import SwiftUI

/// Settings, "Approval model log": what the approval model decided about the user's own computers.
struct ApprovalLogView: View {
    let store: MacStore
    let context: PageContext

    private var page: AgentSettingsPageModel {
        store.resourceView.model(context, "agents") { AgentSettingsPageModel($0) }
    }

    var body: some View {
        let page = page
        @Bindable var filters = page
        PageScaffold(title: SettingsPage.approvalLog.title,
                     subtitle: L("What the approval model decided for your requests, newest first, kept 90 days. Commands and paths are shortened.")) {
            PagePart {
                Flow(spacing: 8) {
                    Picker(L("Computer"), selection: $filters.logComputer) {
                        Text(L("All computers")).tag("")
                        ForEach(page.logComputers.sorted { $0.value < $1.value }, id: \.key) { Text(verbatim: $0.value).tag($0.key) }
                    }
                    .labelsHidden().fixedSize()
                    Picker(L("Outcome"), selection: $filters.logOutcome) {
                        Text(L("All outcomes")).tag("")
                        ForEach(ReviewLogEntry.outcomes, id: \.self) { Text(verbatim: words($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    Picker(L("Kind of action"), selection: $filters.logKind) {
                        Text(L("All kinds")).tag("")
                        ForEach(AgentPermissionKinds.all, id: \.self) { Text(verbatim: AgentKindName.of($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                if page.needsSignIn {
                    AgentSignInNotice(page: page,
                                      words: L("Your sign-in for agents has expired. Sign in again to see the approval model log."))
                }
                entries(page)
            }
        }
        .task(id: [page.logComputer, page.logOutcome, page.logKind]) { await page.readLog() }
    }

    private func entries(_ page: AgentSettingsPageModel) -> some View {
        ListStates(phase: page.logPhase, empty: page.log.isEmpty, nothing: L("No decisions yet."),
                   retry: { Task { await page.readLog() } }) {
            VStack(alignment: .leading, spacing: 8) {
                Box(lazy: true) { ForEach(page.log) { row($0) } }
                if page.logCursor != nil {
                    ResourceProblemLine(problem: page.logMoreProblem)
                    Button(L("Older Entries")) { Task { await page.readLog(more: true) } }
                        .disabled(page.logReadingMore)
                }
            }
        }
        .padding(.top, 4)
    }

    private func words(_ outcome: String) -> String {
        switch outcome {
        case "allowed": L("Allowed")
        case "escalated": L("Sent to you")
        case "error": L("Error")
        case "read-only": L("Allowed: read-only")
        default: outcome
        }
    }

    private func row(_ entry: ReviewLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                ResourceTag(text: words(entry.outcome),
                            color: entry.outcome == "error" ? .danger : entry.outcome == "escalated" ? .warn : .inkMuted)
                ResourceTag(text: AgentKindName.of(entry.class))
                Text(verbatim: facts(entry)).textFont(12).foregroundStyle(Color.inkMuted).lineLimit(1)
            }
            Text(verbatim: entry.summary).textFont(12, design: .monospaced).textSelection(.enabled).lineLimit(3)
            if let reason = entry.reason, !reason.isEmpty {
                Text(verbatim: reason).textFont(12).foregroundStyle(Color.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func facts(_ entry: ReviewLogEntry) -> String {
        let form = ISO8601DateFormatter()
        form.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = form.date(from: entry.time) ?? ISO8601DateFormatter().date(from: entry.time)
        var parts = [date?.formatted(date: .abbreviated, time: .shortened) ?? entry.time,
                     entry.computerName ?? entry.computerId]
        if let p = entry.probability { parts.append(p.formatted(.percent.precision(.fractionLength(0)))) }
        if entry.applied == false { parts.append(L("not applied")) }
        return parts.joined(separator: " · ")
    }
}
