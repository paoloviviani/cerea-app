import AppKit
import SwiftUI

@main
enum Entry {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        // Anything starting with `--` is a command; Finder passes none.
        if let first = arguments.first, first.hasPrefix("--") {
            exit(CommandLineTool.run(arguments))
        }
        CereaTrialApp.main()
    }
}

/// Runs async work inside a real application (windows, web views, display links), then exits.
final class CommandDelegate: NSObject, NSApplicationDelegate {
    private let work: @MainActor () async -> Int32

    init(work: @escaping @MainActor () async -> Int32) { self.work = work }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        Task { @MainActor in
            let code = await work()
            exit(code)
        }
    }

    @MainActor
    static func run(_ work: @escaping @MainActor () async -> Int32) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = CommandDelegate(work: work)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
        return 1
    }
}
