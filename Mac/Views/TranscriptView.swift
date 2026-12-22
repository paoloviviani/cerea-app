import SwiftUI

/// The whole transcript, behind this one view: it takes values and closures only, so another
/// renderer (one NSTextView, say) can stand in for it.
struct TranscriptView: View {
    let chat: String?
    let state: TranscriptState
    let toBottom: Int
    @Binding var editing: String?
    let hovered: String?
    let actions: MacActions

    @State private var offersJump = false
    @State private var jumps = 0

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if state.hasEarlier {
                    Button(L("Show Earlier Messages")) { actions.loadEarlier() }
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                }
                ForEach(state.messages) { message in
                    MessageView(message: message, isLast: message.id == state.messages.last?.id,
                                editing: $editing, forceActions: hovered == message.id, actions: actions)
                }
            }
            .frame(maxWidth: Metrics.column)
            .padding(.horizontal, Metrics.gutter).padding(.top, 20).padding(.bottom, 12)
            .frame(maxWidth: .infinity)
            .background(ScrollFollower(jump: jumps + toBottom) { offersJump = $0 })
        }
        .overlay(alignment: .bottom) {
            if offersJump {
                Button { jumps += 1 } label: {
                    Label(L("Jump to Latest"), systemImage: "arrow.down").textFont(12, .medium)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.line))
                        .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 8)
            }
        }
        .accessibilityLabel(L("Transcript"))
    }
}
