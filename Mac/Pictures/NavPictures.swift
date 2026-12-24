#if DEBUG
import CereaCore
import SwiftUI

/// Finding things and projects: pictures 140 to 159.
extension PictureRunner {
    static let navShots: [Shot] = [
        Shot(name: "140-sidebar-unread-and-projects") { store in
            store.select("launch-1")
            store.sidebar.chats.insert(ChatRowState(id: "new-unread", title: "Nightly report", projectID: "p-infra",
                                                    updated: Date(), unread: true), at: 0)
        },
        Shot(name: "140-sidebar-several", both: false) { store in
            store.select("markdown")
            store.picked.select(["code", "table", "rtl"])
        },
        Shot(name: "140-sidebar-more-failed", both: false) { store in
            store.select("markdown")
            store.sidebar.chats = Array(store.sidebar.chats.prefix(4))
            store.sidebar.hasMore = true
            store.sidebar.moreFailed = true
        },
    ]
}
#endif
