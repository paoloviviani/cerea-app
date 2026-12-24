import CereaCore
import SwiftUI

/// The whole transcript, behind this one view: it takes the window's state and closures only, so
/// another renderer (one NSTextView, say) can stand in for it.
struct TranscriptView: View {
    @Bindable var store: MacStore
    /// Nil: the chat. Else the session shown there.
    var place: AgentPlace? = nil

    @State private var offersJump = false
    @State private var jumps = 0
    /// The first message when earlier ones were asked for: the view stays with it.
    @State private var anchor: String?
    @State private var holds = 0
    @Environment(\.textScale) private var scale

    private static let end = "end"

    private var session: SessionState? { place.flatMap { store.session(in: $0) } }
    private var state: TranscriptState {
        place == nil ? store.transcript : session?.transcript ?? TranscriptState(phase: .loading)
    }
    /// A reply is being written.
    private var live: Bool { place == nil ? store.composer.streaming : session?.turn == .running }
    /// The message a search found, once it is listed.
    private var target: String? {
        guard place == nil, let wanted = store.scrollTarget, state.messages.contains(where: { $0.id == wanted }) else { return nil }
        return wanted
    }
    private var sent: Int {
        switch place {
        case nil: store.toBottom
        case .window?: store.sessionToBottom
        case .beside?: store.besideToBottom
        }
    }
    private var gutter: CGFloat { place == .beside ? 14 : Metrics.gutter }

    /// What has arrived; a fold the user opens is not in it.
    private var stamp: String {
        var blocks = 0, pictures = 0
        for message in state.messages {
            blocks += message.blocks.count
            for case .images(let images) in message.blocks { pictures += images.filter { $0.data != nil }.count }
        }
        return "\(state.messages.last?.id ?? "") \(blocks) \(pictures) \(scale)"
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // Rows laid out lazily only estimate their height, and a view at the end of an
                // estimate can be blank: a chat of a usual length is laid out whole.
                VStack(spacing: 0) {
                    if state.messages.count > 40 {
                        LazyVStack(alignment: .leading, spacing: 0) { rows }
                    } else {
                        VStack(alignment: .leading, spacing: 0) { rows }
                    }
                }
                .frame(maxWidth: Metrics.column)
                .padding(.horizontal, gutter).padding(.top, 20).padding(.bottom, 12)
                .frame(maxWidth: .infinity)
                .background(ScrollFollower(jump: jumps + sent, live: live, stamp: stamp,
                                           hold: holds, onResized: { proxy.scrollTo(Self.end, anchor: .bottom) }) { offersJump = $0 })
            }
            .onChange(of: target, initial: true) { _, found in
                guard let found else { return }
                holds += 1
                // After the list, which starts at its end, has settled; and once more when rows above are measured.
                for delay in [0.1, 0.5] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { proxy.scrollTo(found, anchor: .top) }
                }
                store.scrollTarget = nil
            }
            .onChange(of: state.messages.first?.id) { _, first in
                guard let kept = anchor, first != kept else { return }
                anchor = nil
                proxy.scrollTo(kept, anchor: .top)
                // Rows above are measured as they come into view: once more after that.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { proxy.scrollTo(kept, anchor: .top) }
            }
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

    @ViewBuilder private var rows: some View {
        if state.hasEarlier { earlier }
        ForEach(state.messages) { message in
            MessageView(message: message, isLast: message.id == state.messages.last?.id, store: store)
                .id(message.id)
        }
        // A turn that has not answered yet has no reply to carry the ridge.
        if session?.turn == .running, state.messages.last?.role == .user {
            WorkingRidgeView(frozen: store.sampleRidge, still: store.sampleStill)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        Color.clear.frame(height: 1).id(Self.end)
    }

    private var earlier: some View {
        VStack(spacing: 4) {
            if state.earlierFailed {
                Text(L("Earlier messages couldn't be loaded.")).textFont(12).foregroundStyle(Color.danger)
            }
            if state.loadingEarlier {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading earlier messages…"))
            } else {
                Button(state.earlierFailed ? L("Try Again") : L("Show Earlier Messages")) {
                    anchor = state.messages.first?.id
                    holds += 1
                    if place == nil { store.actions.loadEarlier() }
                    else if let ref = session?.ref { store.agentsActions?.loadEarlier(ref) }
                }
                .buttonStyle(AppButtonStyle())
            }
        }
        .frame(maxWidth: .infinity)
    }
}
