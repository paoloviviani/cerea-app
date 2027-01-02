import CereaCore
import SwiftUI

/// What a row of a menu shows.
struct MenuRowInfo {
    var title: String
    var symbol: String
    var value: String? = nil
    /// Something needs a look.
    var attention: String? = nil
    var external = false
}

/// The one frame of Resources, Tools and Settings: the menu beside the page, or, where the pane has no
/// room for both, the list first and then the page with a way back to it.
struct MenuFrame<Row: Hashable & Sendable, Content: View>: View {
    let title: String
    let sections: [MenuSection<Row>]
    /// The row asked for. Nil: the list, which beside a page shows the first one.
    let asked: Row?
    /// Where a row that went gives way to.
    var otherwise: Row? = nil
    let info: (Row) -> MenuRowInfo
    let choose: (Row) -> Void
    let list: () -> Void
    @ViewBuilder var content: (Row) -> Content
    @Environment(\.textScale) private var scale

    var body: some View {
        GeometryReader { space in
            let wide = MenuLayout.sideBySide(pane: space.size.width, textScale: scale)
            let chosen = asked == nil ? nil : Menus.shown(asked, in: sections, otherwise: otherwise)
            let shown = chosen ?? (wide ? Menus.shown(nil, in: sections) : nil)
            HStack(alignment: .top, spacing: 0) {
                if wide || shown == nil {
                    menu(selected: shown)
                        .frame(width: wide ? MenuLayout.menuWidth(textScale: scale) : nil)
                        .frame(maxWidth: wide ? nil : .infinity, maxHeight: .infinity)
                    if wide { Rectangle().fill(Color.line).frame(width: 1) }
                }
                if let shown {
                    content(shown)
                        .id(shown)
                        .environment(\.menuBack, wide ? nil : MenuBack(title: title, back: list))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .navigationTitle(title)
    }

    private func menu(selected: Row?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).textFont(15, .semibold).accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                    if let group = section.group {
                        Text(verbatim: group.title).textFont(12, .semibold).foregroundStyle(Color.inkMuted)
                            .accessibilityAddTraits(.isHeader)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 3)
                    }
                    ForEach(section.rows, id: \.self) { row($0, selected: selected == $0) }
                }
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 16)
        }
    }

    private func row(_ row: Row, selected: Bool) -> some View {
        let info = info(row)
        return Button {
            // Beside the list, the row already shown is where one is.
            if !selected { choose(row) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: info.symbol).textFont(13).frame(width: 18)
                    .foregroundStyle(selected ? Color.ink : Color.inkMuted).accessibilityHidden(true)
                // A long name takes a second line: it is never cut.
                Text(verbatim: info.title).textFont(13, selected ? .medium : .regular)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let value = info.value {
                    Text(verbatim: value).textFont(12).foregroundStyle(Color.inkMuted).fixedSize()
                }
                if let attention = info.attention {
                    Text(verbatim: attention).textFont(12, .semibold).foregroundStyle(Color.danger).fixedSize()
                }
                if info.external {
                    Image(systemName: "arrow.up.right.square").textFont(12).foregroundStyle(Color.inkMuted)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5).frame(minHeight: 28)
        }
        .buttonStyle(RowButtonStyle(selected: selected))
        .accessibilityLabel(info.title)
        .accessibilityValue(info.value ?? info.attention ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAddTraits(info.external ? .isLink : [])
    }
}

extension MenuGroup {
    var title: String {
        switch self {
        case .forChats: L("For your chats")
        case .forAgents: L("For your agents")
        case .thisApp: L("This app")
        case .thisMac: L("This Mac")
        case .chatsAndAgents: L("Chats and agents")
        case .accountAndServer: L("Your account and this server")
        case .administrators: L("For administrators")
        }
    }
}

extension MenuValue {
    var words: String {
        switch self {
        case .onOff(let on): on ? L("On") : L("Off")
        case .step(let step):
            switch step {
            case "deny": L("Plan")
            case "auto": L("Auto")
            case "allow": L("Allow")
            default: L("Ask")
            }
        case .count(let count): count.formatted()
        case .none: L("None")
        }
    }
}

extension ResourcePage {
    var title: String {
        switch self {
        case .models: L("Models")
        case .memory: L("Memory")
        case .knowledge: L("Knowledge")
        case .skills: L("Skills")
        case .connectors: L("Remote connectors")
        case .localConnectors: L("Local connectors")
        case .sessions: L("New coding sessions")
        case .approval: L("Approval model")
        case .coordination: L("Agent coordination permissions")
        case .agentConnectors: L("Connectors for agents")
        }
    }

    var symbol: String {
        switch self {
        case .models: "cpu"
        case .memory: "brain"
        case .knowledge: "books.vertical"
        case .skills: "doc.text"
        case .connectors: "cloud"
        case .localConnectors: "laptopcomputer"
        case .sessions: "apple.terminal"
        case .approval: "scalemass"
        case .coordination: "rectangle.on.rectangle"
        case .agentConnectors: "powerplug"
        }
    }
}

extension ToolPage {
    /// The web interface's word for it.
    var title: String {
        switch self {
        case .schedules: L("Schedules")
        case .extraction: L("Extraction")
        case .transcription: L("Transcription")
        case .speech: L("Speech")
        }
    }

    var symbol: String {
        switch self {
        case .schedules: "calendar.badge.clock"
        case .extraction: "doc.text.viewfinder"
        case .transcription: "waveform"
        case .speech: "speaker.wave.2"
        }
    }
}

extension SettingsPage {
    var title: String {
        switch self {
        case .general: L("General")
        case .appearance: L("Appearance")
        case .language: L("Language and location")
        case .notifications: L("Notifications")
        case .connection: L("Connection")
        case .sharedFolders: L("Shared folders")
        case .macConnectors: L("Connectors")
        case .codingAgents: L("Coding agents")
        case .chats: L("Chats")
        case .sharedLinks: L("Shared links")
        case .approvalLog: L("Approval model log")
        case .account: L("Account")
        case .usage: L("Usage")
        case .connectedApps: L("Connected apps")
        case .about: L("About")
        case .administration: L("Administration")
        case .console: L("Console")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .language: "globe"
        case .notifications: "bell"
        case .connection: "laptopcomputer"
        case .sharedFolders: "folder"
        case .macConnectors: "powerplug"
        case .codingAgents: "apple.terminal"
        case .chats: "bubble.left.and.bubble.right"
        case .sharedLinks: "link"
        case .approvalLog: "checkmark.circle"
        case .account: "person"
        case .usage: "gauge"
        case .connectedApps: "macwindow"
        case .about: "info.circle"
        case .administration: "shield"
        case .console: "terminal"
        }
    }
}
