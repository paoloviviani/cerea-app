import CereaCore
import Foundation

/// The pages of the window besides a chat and a session, as the web interface has them.
enum AppPage: Hashable {
    case chats
    case projects
    case project(String)
    case tools(ToolPage)
    case resources(ResourcePage)
}

/// The web's Tools.
enum ToolPage: String, CaseIterable, Hashable { case extraction, transcription, speech, schedules }

/// The web's Resources.
enum ResourcePage: String, CaseIterable, Hashable { case knowledge, memory, skills, models, connectors, agents }

extension AppPage {
    /// Whether the app has the page and the server what it needs. A page that is not there has no row.
    /// Each page adds itself here once it works.
    @MainActor func available(_ context: PageContext) -> Bool {
        switch self {
        case .chats, .projects, .project: true
        case .tools, .resources: false
        }
    }
}

extension MacStore {
    func pageOpened() {
        editing = nil
        hint = nil
        shownArtifact = nil
        if openHead != nil { leaveSession() }
        keyboard.wentElsewhere()
    }

    @MainActor func can(_ page: AppPage) -> Bool { pages.map { page.available($0) } ?? false }
}
