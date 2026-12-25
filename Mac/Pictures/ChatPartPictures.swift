#if DEBUG
import CereaCore
import SwiftUI

/// The later parts of the chat.
extension PictureRunner {
    static let chatPartShots: [Shot] = [
        Shot(name: "260-find", settle: 1.6, prepare: { store in
            store.select("markdown")
            store.find.open()
            store.find.text = "the"
        }),
        Shot(name: "261-find-nothing", both: false, settle: 1.4, prepare: { store in
            store.select("markdown")
            store.find.open()
            store.find.text = "zebra crossing"
        }),
        Shot(name: "262-project-and-instructions", prepare: { store in
            store.select("markdown")
            if let i = store.sidebar.chats.firstIndex(where: { $0.id == "markdown" }),
               let project = store.sidebar.projects.first {
                store.sidebar.chats[i].projectID = project.id
            }
            store.transcript.instructions = "You are a careful assistant. Answer in plain words."
        }),
        Shot(name: "263-instructions", both: false, settle: 1.4, sheet: true, prepare: { store in
            store.select("markdown")
            store.transcript.instructions = "You are a careful assistant. Answer in plain words."
            store.instructionsShown = true
        }),
        Shot(name: "264-in-this-chat-closed-panel", both: false, prepare: { store in
            store.select("markdown")
            store.present(.list)
        }),
    ]
}
#endif
