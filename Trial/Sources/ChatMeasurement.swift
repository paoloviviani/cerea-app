import AppKit
import CereaCore
import QuartzCore
import SwiftUI

enum ChatRenderer: String, CaseIterable, Identifiable {
    case swiftUI = "swiftui"
    case textKit = "textkit"
    var id: String { rawValue }
    var title: String { self == .swiftUI ? "A: SwiftUI LazyVStack" : "B: one NSTextView (TextKit)" }
}

/// One timestamp per frame callback on the main thread: a long gap is a hitch. It measures how
/// long the main thread was away, not what reached the screen.
@MainActor
final class FrameRecorder: NSObject {
    private(set) var times: [Double] = []
    private(set) var usedDisplayLink = true
    var onFrame: ((Double) -> Void)?
    private var link: CADisplayLink?
    private var timer: Timer?

    func start(in view: NSView) {
        times = []
        let link = view.displayLink(target: self, selector: #selector(linkFired(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        // With no display (or a covered window) the link may never fire.
        let fallback = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fallBackIfSilent() }
        }
        RunLoop.main.add(fallback, forMode: .common)
    }

    private func fallBackIfSilent() {
        guard link != nil, times.isEmpty else { return }
        usedDisplayLink = false
        link?.invalidate()
        link = nil
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.frame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func linkFired(_ sender: CADisplayLink) { frame() }

    private func frame() {
        let now = CACurrentMediaTime()
        times.append(now)
        onFrame?(now)
    }

    func stop() {
        link?.invalidate(); link = nil
        timer?.invalidate(); timer = nil
        onFrame = nil
    }
}

func footprintMegabytes() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}

/// Appends one token each time the timer fires.
@MainActor
private final class TokenFeeder: NSObject {
    private let tokens: [String]
    private let apply: (String) -> Void
    private var reply = ""
    private(set) var sent = 0

    init(tokens: [String], apply: @escaping (String) -> Void) {
        self.tokens = tokens
        self.apply = apply
    }

    @objc func fire(_ timer: Timer) {
        guard sent < tokens.count else { timer.invalidate(); return }
        reply += tokens[sent]
        sent += 1
        apply(reply)
    }
}

@MainActor
enum ChatMeasurement {
    private static let pointsPerSecond: CGFloat = 8000
    private static let scrollLimit: Double = 40

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func findScrollView(_ view: NSView) -> NSScrollView? {
        if let s = view as? NSScrollView, s.documentView != nil { return s }
        for child in view.subviews { if let s = findScrollView(child) { return s } }
        return nil
    }

    /// Runs frame callbacks until `step` says done, or the time limit.
    private static func animate(_ recorder: FrameRecorder, in view: NSView, limit: Double, step: @escaping (Double) -> Bool) async {
        var done = false
        var last: Double?
        recorder.start(in: view)
        recorder.onFrame = { now in
            if done { return }
            let elapsed = last.map { now - $0 } ?? 0
            last = now
            done = step(elapsed)
        }
        let end = CACurrentMediaTime() + limit
        while !done && CACurrentMediaTime() < end { await pause(0.05) }
        recorder.stop()
    }

    static func run(renderer: ChatRenderer, writer: ReportWriter) async {
        let id = "chat.\(renderer.rawValue)"
        let title = renderer.title
        let messages = ChatContent.messages()

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        window.center()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        window.contentView = container
        window.makeKeyAndOrderFront(nil)
        await pause(1)

        let memoryBefore = footprintMegabytes()
        let store = ChatStore(messages: [])
        var textKit: TextKitTranscript?

        // Time to open: from handing over the messages to the second frame after layout.
        let opened = CACurrentMediaTime()
        let view: NSView
        if renderer == .swiftUI {
            store.messages = messages
            view = NSHostingView(rootView: SwiftUIChatView(store: store))
        } else {
            let transcript = TextKitTranscript()
            transcript.load(messages)
            textKit = transcript
            view = transcript.scrollView
        }
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        view.layoutSubtreeIfNeeded()
        let recorder = FrameRecorder()
        var frames = 0
        // Taken in the frame itself: waiting for it here is by polling, which would add up to 50 ms.
        var secondFrame: Double?
        await animate(recorder, in: container, limit: 30) { _ in
            frames += 1
            if frames == 2 { secondFrame = CACurrentMediaTime() }
            return frames >= 2
        }
        let openMilliseconds = ((secondFrame ?? CACurrentMediaTime()) - opened) * 1000
        writer.record(.init("\(id).open", .chat, "\(title): 500 messages open", frames >= 2 ? .pass : .fail,
                            numbers: ["ms": openMilliseconds]))
        await pause(1)
        let memoryOpen = footprintMegabytes()

        // Scroll from top to bottom at a fixed speed.
        let scroll = textKit?.scrollView ?? findScrollView(view)
        var reachedBottom = false
        var covered: CGFloat = 0
        var settled = 0
        if let scroll, let document = scroll.documentView {
            let clip = scroll.contentView
            let flipped = document.isFlipped
            clip.scroll(to: NSPoint(x: 0, y: flipped ? 0 : max(0, document.frame.height - clip.bounds.height)))
            scroll.reflectScrolledClipView(clip)
            await pause(0.5)
            await animate(recorder, in: container, limit: scrollLimit) { elapsed in
                let maxY = max(0, document.frame.height - clip.bounds.height)
                let move = pointsPerSecond * CGFloat(min(elapsed, 0.1))
                let y = flipped ? min(maxY, clip.bounds.origin.y + move) : max(0, clip.bounds.origin.y - move)
                clip.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(clip)
                covered += move
                // A lazy stack's height is an estimate that changes, so the end must hold for a while.
                settled = (flipped ? y >= maxY - 2 : y <= 2) ? settled + 1 : 0
                reachedBottom = settled > 20
                return reachedBottom
            }
        } else {
            var index = 0
            await animate(recorder, in: container, limit: scrollLimit) { _ in
                index += 1
                store.jump = min(index, messages.count - 1)
                reachedBottom = index >= messages.count - 1
                return reachedBottom
            }
        }
        var numbers = FrameStats.numbers(timestamps: recorder.times)
        numbers["points scrolled"] = Double(covered)
        let method = scroll == nil ? "jumping message by message (no NSScrollView found)" : "\(Int(pointsPerSecond)) points a second"
        let link = recorder.usedDisplayLink ? "display link" : "a 60 Hz timer (the display link did not fire)"
        writer.record(.init("\(id).scroll", .chat, "\(title): scroll to the bottom", recorder.times.count > 10 ? .pass : .fail,
                            numbers: numbers,
                            detail: "\(method), frames from \(link)\(reachedBottom ? "" : ", time limit before the bottom")"))
        let memoryScrolled = footprintMegabytes()

        // Stream a reply at about 50 tokens a second.
        let tokens = ChatContent.streamingTokens()
        let replyID = messages.count
        if let textKit {
            textKit.scrollToBottom()
            textKit.beginReply()
        } else {
            store.jump = messages.count - 1
            store.streaming = true
            store.messages.append(.init(id: replyID, isUser: false, text: ""))
        }
        await pause(1)
        let feeder = TokenFeeder(tokens: tokens) { reply in
            if let textKit {
                textKit.updateReply(reply)
                textKit.scrollToBottom()
            } else {
                store.messages[store.messages.count - 1].text = reply
            }
        }
        let feed = Timer(timeInterval: 0.02, target: feeder, selector: #selector(TokenFeeder.fire(_:)), userInfo: nil, repeats: true)
        let began = CACurrentMediaTime()
        RunLoop.main.add(feed, forMode: .common)
        await animate(recorder, in: container, limit: 90) { _ in feeder.sent >= tokens.count }
        feed.invalidate()
        let sent = feeder.sent
        var streamNumbers = FrameStats.numbers(timestamps: recorder.times)
        streamNumbers["tokens per second"] = Double(sent) / max(0.001, CACurrentMediaTime() - began)
        writer.record(.init("\(id).stream", .chat, "\(title): a reply streams at the end", sent == tokens.count ? .pass : .fail,
                            numbers: streamNumbers, detail: "asked for 50 tokens a second"))

        writer.record(.init("\(id).memory", .chat, "\(title): memory", .pass, numbers: [
            "MB before": memoryBefore, "MB open": memoryOpen, "MB after scroll": memoryScrolled, "MB after stream": footprintMegabytes(),
        ]))
        writer.record(.init("chat.maths", .chat, "Maths is typeset", .notRun,
                            detail: "no maths library yet: the source is shown as text in both renderers"))
        window.close()
    }
}
