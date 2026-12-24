import AppKit
import SwiftUI

/// The sizes of the main window's own frame: the header row, the floating sidebar, the traffic lights.
enum Chrome {
    static let headerHeight: CGFloat = 52
    static let panelInset: CGFloat = 8
    static let panelRadius: CGFloat = 14
    static let sidebarWidth = 264.0
    static let sidebarWidths = 220.0...380.0
    /// From the window's leading edge to the first traffic light.
    static let lightsInset: CGFloat = 19
    /// What the header leaves free for the traffic lights when no sidebar is under them.
    static let lightsSpace: CGFloat = 90
}

/// A title bar with no strip of its own, and the traffic lights level with the header row.
struct WindowChrome: NSViewRepresentable {
    let store: MacStore
    func makeNSView(context: Context) -> ChromeView { ChromeView(store: store) }
    func updateNSView(_ view: ChromeView, context: Context) {}

    final class ChromeView: NSView {
        private let store: MacStore
        private var placing = false

        init(store: MacStore) {
            self.store = store
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        /// Behind everything, and never the target of a click.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let window else { return }
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            // AppKit puts the lights back when it lays the title bar out again.
            for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification,
                         NSWindow.didResignKeyNotification, NSWindow.didBecomeMainNotification,
                         NSWindow.didResignMainNotification] {
                center.addObserver(self, selector: #selector(place), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(entersFullScreen),
                               name: NSWindow.willEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(leavesFullScreen),
                               name: NSWindow.willExitFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(place), name: NSWindow.didExitFullScreenNotification, object: window)
            if let close = window.standardWindowButton(.closeButton) {
                let watched: [NSView?] = [close, close.superview?.superview]
                for view in watched.compactMap({ $0 }) {
                    view.postsFrameChangedNotifications = true
                    center.addObserver(self, selector: #selector(place), name: NSView.frameDidChangeNotification, object: view)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                self.store.fullScreen = window.styleMask.contains(.fullScreen)
                self.place()
            }
        }

        @objc private func entersFullScreen() { store.fullScreen = true }
        @objc private func leavesFullScreen() { store.fullScreen = false }

        /// The title bar is made as tall as the header, and the lights are centred in it.
        /// In full screen the system has them.
        @objc private func place() {
            guard !placing, let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let mini = window.standardWindowButton(.miniaturizeButton),
                  let zoom = window.standardWindowButton(.zoomButton),
                  let container = close.superview?.superview else { return }
            placing = true
            defer { placing = false }
            var frame = container.frame
            frame.size.height = Chrome.headerHeight
            frame.origin.y = window.frame.height - Chrome.headerHeight
            if container.frame != frame { container.frame = frame }
            let step = abs(mini.frame.minX - close.frame.minX)
            let mirrored = window.windowTitlebarLayoutDirection == .rightToLeft
            for (index, button) in [close, mini, zoom].enumerated() {
                guard let bar = button.superview else { continue }
                let from = Chrome.lightsInset + CGFloat(index) * step
                let origin = NSPoint(x: mirrored ? bar.bounds.width - from - button.frame.width : from,
                                     y: (bar.bounds.height - button.frame.height) / 2)
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
            }
        }
    }
}

/// An empty stretch of the header: dragging it moves the window, a double click does what the user
/// chose in System Settings for a title bar.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            guard event.clickCount == 2 else { return window.performDrag(with: event) }
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window.performMiniaturize(nil)
            case "None": break
            default: window.performZoom(nil)
            }
        }
    }
}
