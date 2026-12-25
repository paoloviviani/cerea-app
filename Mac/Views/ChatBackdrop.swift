import SwiftUI

/// What lies behind a chat or a session: the plain page, or the web interface's soft tints of the
/// accent. Messages, the composer and panels keep their own grounds. Off with Reduce Transparency
/// and Increase Contrast, as on the web; nothing moves.
struct ChatBackdrop: View {
    enum Choice: String, CaseIterable { case none, glow, bold }

    @AppStorage("chatBackground", store: AppDefaults.current) private var choice = Choice.none.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            Color.page
            if let choice = Choice(rawValue: choice), choice != .none, !reduced, contrast != .increased {
                let strength = choice == .bold ? 0.20 : 0.11
                GeometryReader { room in
                    let size = max(room.size.width, room.size.height)
                    ZStack {
                        tint(strength, at: UnitPoint(x: 0.85, y: 0.08), radius: size * 0.55)
                        tint(strength * 0.8, at: UnitPoint(x: 0.2, y: 1), radius: size * 0.6)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private func tint(_ strength: Double, at point: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(colors: [Color.brand.opacity(strength), Color.brand.opacity(0)],
                       center: point, startRadius: 0, endRadius: radius)
    }
}
