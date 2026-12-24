import AppKit
import SwiftUI

/// The sidebar as a rounded panel over the window's background, the same on every macOS.
struct SidebarPanel: View {
    @Bindable var store: MacStore
    @Binding var width: Double

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Chrome.panelRadius, style: .continuous)
        VStack(spacing: 0) {
            // The traffic lights are in this row.
            HStack {
                Spacer()
                SidebarToggle(store: store).buttonStyle(QuietButtonStyle(round: true))
            }
            .padding(.horizontal, 10)
            .frame(height: Chrome.headerHeight - 2 * Chrome.panelInset)
            .background(WindowDragArea())
            SidebarView(store: store)
        }
        .frame(width: width)
        .clipShape(shape)
        .background(PanelSurface())
        .overlay(alignment: .trailing) {
            ResizeHandle(width: $width)
                .padding(.top, Chrome.headerHeight)
                .padding(.trailing, -4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Sidebar"))
        .padding(.leading, Chrome.panelInset).padding(.vertical, Chrome.panelInset)
    }
}

struct SidebarToggle: View {
    let store: MacStore

    private var label: String { store.sidebarShown ? L("Hide Sidebar") : L("Show Sidebar") }

    var body: some View {
        Button { store.toggleSidebar() } label: {
            Image(systemName: "sidebar.leading").textFont(14).frame(width: 30, height: 28)
        }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The panel's material, hairline and shadow: Liquid Glass where macOS has it, the sidebar material
/// before that, and a plain surface with a clear border with Reduce Transparency or Increase Contrast.
private struct PanelSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    private var opaque: Bool { reduceTransparency || contrast == .increased || Palette.forceHighContrast }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Chrome.panelRadius, style: .continuous)
        ZStack {
            // Only outside the panel: under it, it would darken the glass.
            shape.fill(Color.black)
                .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.12), radius: 9, y: 2)
                .mask {
                    Rectangle().padding(-30)
                        .overlay(shape.blendMode(.destinationOut))
                        .compositingGroup()
                }
            if opaque {
                shape.fill(Color.surface)
            } else {
                // Behind the window: the desktop, as under a system sidebar.
                SidebarMaterial()
                glass(shape)
            }
            shape.strokeBorder(opaque ? Color.lineStrong : Color.ink.opacity(0.1), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func glass(_ shape: RoundedRectangle) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        }
        #endif
    }
}

private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        // A layer's corner radius does not cut what is drawn behind the window: a mask does.
        view.maskImage = Self.mask(radius: Chrome.panelRadius)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}

    private static func mask(radius: CGFloat) -> NSImage {
        // A continuous corner reaches further along the edges than its radius.
        let cap = (radius * 1.6).rounded(.up)
        let side = 2 * cap + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
        image.resizingMode = .stretch
        return image
    }
}

/// The panel's trailing edge: drag it, or adjust it with VoiceOver.
private struct ResizeHandle: View {
    @Binding var width: Double
    @Environment(\.layoutDirection) private var direction
    /// Where the pointer and the width were when the drag began.
    @State private var start: (x: CGFloat, width: Double)?

    var body: some View {
        Color.clear
            .frame(width: 8)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active = phase { NSCursor.resizeLeftRight.set() }
                else if start == nil { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { _ in
                    // The screen's coordinates: they don't move with the edge or flip with the layout.
                    let x = NSEvent.mouseLocation.x
                    let from = start ?? (x: x, width: width)
                    start = from
                    set(from.width + Double(direction == .rightToLeft ? from.x - x : x - from.x))
                    NSCursor.resizeLeftRight.set()
                }
                .onEnded { _ in start = nil })
            .accessibilityElement()
            .accessibilityLabel(L("Sidebar width"))
            .accessibilityValue(Text(verbatim: "\(Int(width))"))
            .accessibilityAdjustableAction { change in
                switch change {
                case .increment: set(width + 16)
                case .decrement: set(width - 16)
                @unknown default: break
                }
            }
    }

    private func set(_ new: Double) {
        width = min(max(new, Chrome.sidebarWidths.lowerBound), Chrome.sidebarWidths.upperBound)
    }
}

/// A round button that floats in the header row.
struct HeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var over = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .foregroundStyle(enabled ? Color.ink : Color.inkFaint)
                .frame(width: 32, height: 32)
                .background(Color.surface, in: Circle())
                .overlay(Circle().fill(configuration.isPressed ? Color.selectedFill : over && enabled ? Color.hoverFill : .clear))
                .overlay(Circle().strokeBorder(Color.line))
                .contentShape(Circle())
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                .onHover { over = $0 }
        }
    }
}
