#if DEBUG
import SwiftUI

/// Measuring only: what a scroll costs without one thing at a time. Read as a view is made, so a chat
/// is opened again after a change.
enum SmoothTrial {
    nonisolated(unsafe) static var noSelection = false
    nonisolated(unsafe) static var noHover = false
    nonisolated(unsafe) static var noFooter = false
}

extension View {
    @ViewBuilder func trialSelection() -> some View {
        if SmoothTrial.noSelection { self } else { textSelection(.enabled) }
    }
    @ViewBuilder func trialHover(_ action: @escaping (Bool) -> Void) -> some View {
        if SmoothTrial.noHover { self } else { onHover(perform: action) }
    }
}
#endif
