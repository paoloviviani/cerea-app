import CereaCore
import SwiftUI

/// Tools, as in the web interface: the menu of tools and one of them.
struct ToolsPage: View {
    let store: MacStore
    let context: PageContext
    /// Nil: the list.
    let tool: ToolPage?

    private var statuses: ToolStatusModel {
        store.resourceView.model(context, "tools") { ToolStatusModel($0) }
    }

    var body: some View {
        MenuFrame(title: L("Tools"), sections: Menus.tools(context.menuServer), asked: tool, info: { info($0) },
                  choose: { store.page = .tools($0) }, list: { store.page = .menu(.tools) }) { shown in
            content(shown)
        }
    }

    private func info(_ row: ToolPage) -> MenuRowInfo {
        var info = MenuRowInfo(title: row.title, symbol: row.symbol)
        // As beside the sidebar's way to Tools.
        if row == .schedules {
            let count = store.schedules(context).schedules.filter(\.needsAttention).count
            if count > 0 { info.attention = String(count) }
        }
        return info
    }

    @ViewBuilder private func content(_ shown: ToolPage) -> some View {
        switch shown {
        case .schedules: SchedulesToolView(store: store, context: context)
        case .extraction: withStatus(shown) { ExtractionToolView(store: store, context: context, status: $0.extraction) }
        case .transcription:
            withStatus(shown) { TranscriptionToolView(store: store, context: context, status: $0.transcription) }
        case .speech: withStatus(shown) { SpeechToolView(store: store, context: context, status: $0.speech) }
        }
    }

    private func withStatus<Content: View>(_ row: ToolPage,
                                           @ViewBuilder _ content: @escaping (ToolStatus) -> Content) -> some View {
        let statuses = statuses
        return Group {
            if let status = statuses.status {
                content(status)
            } else {
                PageScaffold(title: row.title) {
                    ListStates(phase: statuses.phase, empty: false, nothing: "",
                               retry: { Task { await statuses.load() } }) { EmptyView() }
                        .padding(.top, 24)
                }
            }
        }
        // Also when coming back: what an administrator changed is seen.
        .task(id: ObjectIdentifier(statuses)) { await statuses.load() }
    }
}
