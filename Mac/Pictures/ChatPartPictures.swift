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
    ]
}
#endif
