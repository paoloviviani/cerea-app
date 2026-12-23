import AppKit
import CereaCore
import SwiftUI

/// Sits inside a scroll view's content and keeps it at the end while the user is there.
struct ScrollFollower: NSViewRepresentable {
    var jump: Int
    var onJumpOffer: (Bool) -> Void

    func makeNSView(context: Context) -> FollowerView {
        let view = FollowerView()
        view.jumps = jump
        view.onJumpOffer = onJumpOffer
        return view
    }

    func updateNSView(_ view: FollowerView, context: Context) {
        view.onJumpOffer = onJumpOffer
        if view.jumps != jump {
            view.jumps = jump
            DispatchQueue.main.async { view.jumpToEnd() }
        }
    }

    final class FollowerView: NSView {
        var onJumpOffer: (Bool) -> Void = { _ in }
        var jumps = 0
        private var stick = StickToBottom()
        private var offered = false
        private var observers: [NSObjectProtocol] = []
        private var moving = false
        private var userScrolling = false
        private var size = CGSize.zero
        /// A new window size is followed by the layout moving things about for a moment.
        private var settleUntil = Date.distantPast
        private var followedBeforeResize = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            DispatchQueue.main.async { [weak self] in self?.watch() }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        private func watch() {
            guard window != nil, let scroll = enclosingScrollView, let document = scroll.documentView else { return }
            let clip = scroll.contentView
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            document.postsFrameChangedNotifications = true
            let changes: [(Notification.Name, NSView)] = [
                (NSView.boundsDidChangeNotification, clip), (NSView.frameDidChangeNotification, clip),
                (NSView.frameDidChangeNotification, document),
            ]
            observers = changes.map { name, view in
                NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.moved() }
                }
            }
            // Trackpad, wheel and scroller: while the user scrolls, their hand wins.
            for (name, on) in [(NSScrollView.willStartLiveScrollNotification, true), (NSScrollView.didEndLiveScrollNotification, false)] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: scroll, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.userScrolling = on
                        self?.moved()
                    }
                })
            }
            moved()
            // A long chat is still being laid out when it opens.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.moved() }
        }

        /// How far down, and how tall, counting the insets the toolbar adds.
        private func measure() -> (offset: Double, content: Double, viewport: Double)? {
            guard let scroll = enclosingScrollView, let document = scroll.documentView else { return nil }
            let clip = scroll.contentView
            let insets = scroll.contentInsets
            let height = document.frame.height
            let top = document.isFlipped ? clip.bounds.minY : height - clip.bounds.maxY
            return (Double(top + insets.top), Double(height + insets.top + insets.bottom), Double(clip.bounds.height))
        }

        private func scroll(to offset: Double) {
            guard let scroll = enclosingScrollView, let document = scroll.documentView else { return }
            let clip = scroll.contentView
            let insets = scroll.contentInsets
            let top = CGFloat(offset) - insets.top
            let y = document.isFlipped ? top : document.frame.height - clip.bounds.height - top
            moving = true
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scroll.reflectScrolledClipView(clip)
            moving = false
            if let now = measure() { stick.moved(to: now.offset) }
        }

        /// The layout can move the view long after a new window size: who was at the end goes back there.
        private func settled() {
            guard Date() >= settleUntil, followedBeforeResize, !userScrolling else { return }
            jumpToEnd()
        }

        /// `again` is the second look after a scroll: what changed during it sent no word.
        private func moved(again: Bool = false) {
            guard !moving, let now = measure() else { return }
            if let new = enclosingScrollView?.contentView.bounds.size, new != size {
                if size != .zero {
                    if Date() >= settleUntil { followedBeforeResize = stick.following }
                    settleUntil = Date().addingTimeInterval(0.5)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in self?.settled() }
                }
                size = new
            }
            if let target = stick.observe(offset: now.offset, content: now.content, viewport: now.viewport,
                                          byUser: userScrolling, settling: Date() < settleUntil) {
                scroll(to: target)
                if !again { DispatchQueue.main.async { [weak self] in self?.moved(again: true) } }
            }
            offer()
        }

        func jumpToEnd() {
            guard let now = measure() else { return }
            _ = stick.observe(offset: now.offset, content: now.content, viewport: now.viewport)
            _ = stick.jump()
            scroll(to: max(0, now.content - now.viewport))
            offer()
        }

        private func offer() {
            guard stick.showsJump != offered else { return }
            offered = stick.showsJump
            let value = offered
            DispatchQueue.main.async { [weak self] in self?.onJumpOffer(value) }
        }
    }
}
