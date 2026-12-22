import AppKit
import SwiftUI

/// `Cerea --pictures <folder>`: shows every screen and state in the real window, writes each to a
/// PNG, and quits. Each is drawn by the app into its own bitmap, so nothing asks for a permission.
@MainActor
enum PictureRunner {
    static var store: MacStore?
    static var driver: SampleDriver?
    static var openSettings: (() -> Void)?

    nonisolated static var folder: URL? {
        let arguments = CommandLine.arguments
        guard let i = arguments.firstIndex(of: "--pictures"), i + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[i + 1], isDirectory: true)
    }

    private struct Shot {
        let name: String
        var both = true          // also at the minimum size
        var settle = 0.9
        let prepare: (MacStore) -> Void
        var after: ((NSWindow) -> Void)? = nil
    }

    private static func open(_ id: String) -> (MacStore) -> Void {
        { store in store.select(id) }
    }

    private static let shots: [Shot] = [
        Shot(name: "01-new-chat") { $0.select(nil) },
        Shot(name: "02-markdown", prepare: open("markdown")),
        Shot(name: "03-markdown-top", prepare: open("markdown"), after: { scroll($0, to: 0) }),
        Shot(name: "04-code", settle: 1.2, prepare: open("code")),
        Shot(name: "05-wide-table", prepare: open("table")),
        Shot(name: "06-right-to-left", prepare: open("rtl")),
        Shot(name: "07-streaming", prepare: open("streaming")),
        Shot(name: "08-failed", prepare: open("failed")),
        Shot(name: "09-approval", prepare: open("approval")),
        Shot(name: "10-approval-browser", prepare: open("browser")),
        Shot(name: "11-approval-answered", prepare: open("schedule")),
        Shot(name: "12-question", prepare: open("question")),
        Shot(name: "13-agents-tasks", prepare: open("agents")),
        Shot(name: "14-images-files", prepare: open("launch-1")),
        Shot(name: "15-long-chat", settle: 2.5, prepare: open("long")),
        Shot(name: "16-long-chat-scrolled-up", settle: 2.5, prepare: open("long"), after: { scroll($0, to: 0.5) }),
        Shot(name: "17-composer-full", prepare: { store in
            store.select("long-title")
            store.composer.attachments = Samples.attachments
            store.composer.dictation = .ready
            store.drafts["long-title"] = "Here are the files.\nPlease compare the retry policy in the contract with what we do today, and list every difference.\nThen suggest wording."
        }),
        Shot(name: "18-hover-actions", prepare: { store in store.select("markdown"); store.hovered = "m-u2" }),
        Shot(name: "19-editing", prepare: { store in store.select("markdown"); store.editing = "m-u2" }),
        Shot(name: "20-search") { store in store.select("markdown"); store.search = "re" },
        Shot(name: "21-search-nothing") { store in store.select("markdown"); store.search = "zzz" },
        Shot(name: "22-rename", both: false) { store in store.select("code"); store.renaming = "code" },
        Shot(name: "23-project-open", both: false) { $0.select("launch-1") },
        Shot(name: "24-no-chats") { store in store.sidebar = SidebarState(); store.select(nil) },
        Shot(name: "25-loading") { store in
            store.sidebar = SidebarState(phase: .loading)
            store.selection = "markdown"
            store.transcript = TranscriptState(phase: .loading)
        },
        Shot(name: "26-error") { store in
            store.sidebar = SidebarState(phase: .failed)
            store.selection = "markdown"
            store.transcript = TranscriptState(phase: .failed)
        },
        Shot(name: "27-offline") { store in store.select("markdown"); store.connection = .offline },
        Shot(name: "28-connecting", both: false) { store in store.select("markdown"); store.connection = .connecting },
        Shot(name: "30-setup") { $0.phase = .setup(SetupState()) },
        Shot(name: "31-setup-error") { $0.phase = .setup(SetupState(address: "chat.exmaple.org", problem: .unreachable)) },
        Shot(name: "32-setup-checking", both: false) { $0.phase = .setup(SetupState(address: "chat.example.org", checking: true)) },
        Shot(name: "33-certificate") {
            $0.phase = .setup(SetupState(certificate: CertificateState(host: "chat.example.org",
                fingerprint: "9F:86:D0:81:88:4C:7D:65:9A:2F:EA:A0:C5:5A:D0:15:\nA3:BF:4F:1B:2B:0B:82:2C:D1:5D:6C:15:B0:F0:0A:08", changed: false)))
        },
        Shot(name: "34-signing-in") { $0.phase = .signingIn(server: "chat.example.org") },
    ]

    static func start() {
        guard let folder, let store, let driver else { exit(2) }
        // A run that hangs must not hold the runner.
        DispatchQueue.global().asyncAfter(deadline: .now() + 600) { print("pictures: timed out"); exit(3) }
        Task { @MainActor in
            do {
                try await run(folder: folder, store: store, driver: driver)
                exit(0)
            } catch {
                print("pictures: \(error)")
                exit(1)
            }
        }
    }

    private struct Failure: Error { let what: String }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private static func run(folder: URL, store: MacStore, driver: SampleDriver) async throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder.appendingPathComponent("screen"), withIntermediateDirectories: true)
        let defaults = UserDefaults.standard
        for key in ["textSize", "appearance"] { defaults.removeObject(forKey: key) }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        await pause(2)
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(MacDelegate.mainWindow) == true }) else {
            throw Failure(what: "no main window among \(NSApp.windows.map { $0.identifier?.rawValue ?? $0.title })")
        }
        window.makeKeyAndOrderFront(nil)
        print("screen \(NSScreen.main?.frame.size ?? .zero) scale \(NSScreen.main?.backingScaleFactor ?? 0), min \(window.minSize) content min \(window.contentMinSize)")

        let large = NSSize(width: 1280, height: 800)
        var small = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).size
        small = NSSize(width: max(small.width, 760), height: max(small.height, 520))

        let looks: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]
        for (look, appearance) in looks {
            NSApp.appearance = NSAppearance(named: appearance)
            for (label, size) in [("", large), ("-min", small)] {
                for shot in shots where label.isEmpty || shot.both {
                    driver.reset()
                    await pause(0.15)
                    resize(window, to: size)
                    shot.prepare(store)
                    await pause(shot.settle)
                    if let after = shot.after { after(window); await pause(0.8) }
                    try capture(window, to: folder, name: "\(shot.name)-\(look)\(label)")
                }
            }
            // The delete question is a sheet, a window of its own.
            driver.reset()
            resize(window, to: large)
            store.select("markdown")
            await pause(0.5)
            store.confirmingDelete = "markdown"
            await pause(1.2)
            if let sheet = window.attachedSheet { try capture(sheet, to: folder, name: "29-delete-\(look)") }
            else { print("no sheet for the delete question") }
            store.confirmingDelete = nil
            await pause(0.8)
        }

        // Variations: more contrast, larger text.
        let variants: [(String, NSAppearance.Name, Int)] = [
            ("contrast-light", .accessibilityHighContrastAqua, TextSize.normal.rawValue),
            ("contrast-dark", .accessibilityHighContrastDarkAqua, TextSize.normal.rawValue),
            ("large-text-light", .aqua, TextSize.larger.rawValue),
        ]
        for (label, appearance, textSize) in variants {
            NSApp.appearance = NSAppearance(named: appearance)
            defaults.set(textSize, forKey: "textSize")
            for shot in shots where ["02-markdown", "09-approval", "17-composer-full"].contains(shot.name) {
                driver.reset()
                resize(window, to: large)
                shot.prepare(store)
                await pause(shot.settle + 0.3)
                try capture(window, to: folder, name: "\(shot.name)-\(label)")
                if textSize != TextSize.normal.rawValue {
                    resize(window, to: small)
                    await pause(0.8)
                    try capture(window, to: folder, name: "\(shot.name)-\(label)-min")
                }
            }
        }
        defaults.removeObject(forKey: "textSize")

        // Settings, in the real Settings window.
        driver.reset()
        NSApp.appearance = NSAppearance(named: .aqua)
        openSettings?()
        await pause(1.5)
        if let settings = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("Settings") == true }) {
            let tabs: [(String, SettingsTab, Bool)] = [("general", .general, false), ("appearance", .appearance, false),
                                                       ("notifications", .notifications, false), ("notifications-blocked", .notifications, true),
                                                       ("about", .about, false)]
            for (look, appearance) in looks {
                NSApp.appearance = NSAppearance(named: appearance)
                for (name, tab, blocked) in tabs {
                    store.settingsTab = tab
                    store.notifications.blocked = blocked
                    await pause(1.0)
                    try capture(settings, to: folder, name: "40-settings-\(name)-\(look)")
                }
            }
        } else {
            print("no settings window among \(NSApp.windows.map { $0.identifier?.rawValue ?? $0.title })")
        }
        NSApp.appearance = nil
    }

    private static func resize(_ window: NSWindow, to size: NSSize) {
        let screen = NSScreen.main?.frame ?? .zero
        window.setFrame(NSRect(x: 0, y: max(0, screen.height - size.height - 40), width: size.width, height: size.height), display: true)
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews(in:))
    }

    /// Scrolls the transcript (the widest scroll view that can move) to a fraction of its height.
    private static func scroll(_ window: NSWindow, to fraction: CGFloat) {
        guard let content = window.contentView else { return }
        let candidates = scrollViews(in: content).filter { ($0.documentView?.frame.height ?? 0) > $0.frame.height + 1 }
        guard let target = candidates.max(by: { $0.frame.width < $1.frame.width }), let document = target.documentView else { return }
        let top = -target.contentInsets.top
        let y = max(top, (document.frame.height - target.contentView.bounds.height) * fraction)
        target.contentView.scroll(to: NSPoint(x: 0, y: fraction == 0 ? top : y))
        target.reflectScrolledClipView(target.contentView)
    }

    private static func capture(_ window: NSWindow, to folder: URL, name: String) throws {
        guard let content = window.contentView else { throw Failure(what: "no content for \(name)") }
        // The frame view: title bar and toolbar with the content.
        let view = content.superview ?? content
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let size = view.bounds.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw Failure(what: "no bitmap for \(name)")
        }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Failure(what: "no PNG for \(name)") }
        try png.write(to: folder.appendingPathComponent("\(name).png"))
        // What the window server shows of this window, at the screen's own scale.
        if let shot = windowImage(window.windowNumber),
           let png = NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:]) {
            try png.write(to: folder.appendingPathComponent("screen/\(name).png"))
        }
        print("\(name) \(Int(size.width))x\(Int(size.height))")
    }

    /// A process may picture its own windows without the screen recording permission. The call is
    /// gone from the SDK but still in the system, so it is looked up by name.
    private static func windowImage(_ number: Int) -> CGImage? {
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: Create.self)
        // .optionIncludingWindow, .boundsIgnoreFraming
        return create(.null, 1 << 3, UInt32(number), 1 << 0)?.takeRetainedValue()
    }
}

/// Picks up what only a view can reach.
struct PictureHooks: View {
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Color.clear.onAppear { PictureRunner.openSettings = { openSettings() } }
    }
}
