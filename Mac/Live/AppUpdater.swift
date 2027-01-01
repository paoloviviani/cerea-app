import AppKit
import CereaCore
import Security

/// "Update Cerea": joins `UpdateEngine` to the screens and does what needs the Mac
/// (docs/packaging.md). GitHub is asked only when the About page asks. The download is not marked as
/// from the internet (URLSession marks nothing unless the app asks it to), so macOS opens it; the
/// check against the running app's own signature stands in for that.
@MainActor
final class AppUpdater {
    /// Set when a restart could not install the update, until the About page has said so.
    private static let failedKey = "updateFailed"
    private let engine: UpdateEngine
    private weak var store: MacStore?
    private let app = Bundle.main.bundlePath
    private let running: ReleaseVersion?
    private let bundleID = Bundle.main.bundleIdentifier ?? "org.cerea.app.native"
    /// The running app's designated requirement, as text: what an update has to satisfy.
    private let requirement: String?

    /// Not for sample or test runs: they never ask GitHub.
    static func start(store: MacStore) { _ = AppUpdater(store: store) }

    private init(store: MacStore) {
        self.store = store
        let app = self.app, bundleID = self.bundleID
        // Before anything is staged: what an earlier run left beside the app.
        UpdateStaging.sweep(running: app)
        let running = ReleaseVersion(store.about.version)
        self.running = running
        let requirement = Self.ownRequirement()
        self.requirement = requirement
        let files = FileManager.default
        // Renaming a folder into another needs the right to write in it too.
        let writable = files.isWritableFile(atPath: (app as NSString).deletingLastPathComponent)
            && files.isWritableFile(atPath: app)
        let environment = UpdateEnvironment(
            chip: Self.chip(),
            latest: { try await Self.latest() },
            makeStaging: { try UpdateStaging.make(beside: app) },
            download: { url, staging, progress in
                try await Download.run(url, to: URL(fileURLWithPath: staging + "/app.zip"), progress: progress)
            },
            prepare: { staging, version in
                try await Task.detached {
                    guard let requirement, let running else { throw UpdateProblem.refused(.signature) }
                    return try Self.unpack(staging, offered: version, running: running, requirement: requirement,
                                           bundleID: bundleID)
                }.value
            },
            discard: { folder in
                await Task.detached { try? FileManager.default.removeItem(atPath: folder) }.value
            })
        engine = UpdateEngine(running: running,
                              blocker: UpdateBlocker.find(appPath: app, writable: writable, requirement: requirement),
                              installFailed: AppDefaults.current.bool(forKey: Self.failedKey),
                              environment: environment)
        store.update = engine.status
        engine.onChange = { [weak store, weak made = engine] in
            if let made { store?.update = made.status }
        }
        // The store's actions keep this object.
        store.actions.checkForUpdates = { self.engine.check() }
        store.actions.startUpdate = { self.engine.update() }
        store.actions.cancelUpdate = { self.engine.cancel() }
        store.actions.restartToUpdate = {
            if self.engine.staged != nil { MacDelegate.restart() }
        }
        store.actions.updateFailureShown = { AppDefaults.current.removeObject(forKey: Self.failedKey) }
        MacDelegate.installUpdate = { self.install() }
        let arguments = CommandLine.arguments
        if arguments.contains("--try-update") || arguments.contains("--try-ready") {
            func line(_ text: String) { FileHandle.standardOutput.write(Data("try: \(text)\n".utf8)) }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                line("blocker \(String(describing: self.engine.status.blocker))")
                store.showSettings(.about)
                try? await Task.sleep(for: .seconds(1))
                store.actions.checkForUpdates()
                await self.engine.settled()
                line("checked \(self.engine.status.phase)")
                store.actions.startUpdate()
                await self.engine.settled()
                line("\(self.engine.status.phase)")
                guard self.engine.staged != nil, arguments.contains("--try-update") else { return }
                if arguments.contains("--try-wait") { try? await Task.sleep(for: .seconds(8)) }
                if arguments.contains("--try-slow"), let was = MacDelegate.shutdown {
                    MacDelegate.shutdown = {
                        line("shutting down")
                        try? await Task.sleep(for: .seconds(6))
                        await was()
                        line("shut down")
                    }
                }
                // Presses the alerts' buttons in turn, each 5 s after its alert came.
                var presses = (EndToEndValue.of("--try-press") ?? "").split(separator: ",").map(String.init)
                var seen: Date?
                let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        func buttons(_ view: NSView?) -> [NSButton] {
                            guard let view else { return [] }
                            return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons)
                        }
                        let found = NSApp.windows.filter(\.isVisible).flatMap { buttons($0.contentView) }
                            .filter { ["Cancel", "Quit Anyway"].contains($0.title) }
                        guard !found.isEmpty else { seen = nil; return }
                        if seen == nil { seen = Date(); line("alert with \(found.map(\.title))") }
                        guard let since = seen, Date().timeIntervalSince(since) > 5, let next = presses.first,
                              let button = found.first(where: { $0.title == next }) else { return }
                        presses.removeFirst()
                        seen = nil
                        line("press \(next)")
                        button.performClick(nil)
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                line("restart")
                store.actions.restartToUpdate()
                if arguments.contains("--try-twice") {
                    try? await Task.sleep(for: .seconds(14))
                    line("still here, \(self.engine.status.phase)")
                    line("restart again")
                    store.actions.restartToUpdate()
                }
            }
        }
    }

    // MARK: At quit

    /// The app is about to end for a restart: the swap, and something that opens the app again.
    private func install() {
        guard let staged = engine.staged, let running, let requirement else { return }
        // Something else was put there meanwhile, as by the install command: it stays.
        guard UpdateStaging.holds(app: app, bundleID: bundleID, version: running) else { return Self.openAfterExit(app) }
        var result = UpdateStaging.Swap.unchanged
        // Once more: the folder has been lying there since it was checked.
        if Self.refusal(staged.app, offered: staged.version, running: running, requirement: requirement,
                        bundleID: bundleID) == nil {
            result = UpdateStaging.swap(app: app, new: staged.app, staging: staged.staging)
        }
        if result != .swapped { AppDefaults.current.set(true, forKey: Self.failedKey) }
        if case .stranded(let kept) = result { Self.openAfterExit(kept) } else { Self.openAfterExit(app) }
    }

    /// A small shell that outlives the app: it waits, at most a minute, for this process to end.
    private static func openAfterExit(_ path: String) {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "i=0; while kill -0 \"$1\" 2>/dev/null && [ $i -lt 300 ]; do sleep 0.2; i=$((i+1)); done; "
                            + "exec /usr/bin/open \"$2\"", "sh", String(ProcessInfo.processInfo.processIdentifier), path]
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try? helper.run()
    }

    // MARK: The release

    /// The real processor, also when the app runs under Rosetta.
    private static func chip() -> UpdateChip {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let read = sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0
        return UpdateChip(arm64Flag: read ? Int(value) : nil)
    }

    /// Where `releases/latest` redirects to; the redirect itself is not followed.
    nonisolated private static func latest() async throws -> ReleaseVersion {
        var request = URLRequest(url: UpdateSource.latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "HEAD"
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (_, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode),
              let location = http.value(forHTTPHeaderField: "Location"),
              let url = URL(string: location, relativeTo: UpdateSource.latest)?.absoluteURL,
              let version = UpdateSource.version(fromRedirect: url) else { throw UpdateProblem.check }
        return version
    }

    // MARK: The download

    /// Unpacks the zip in the staging folder and checks the app in it. Blocks: not on the main thread.
    nonisolated private static func unpack(_ staging: String, offered: ReleaseVersion, running: ReleaseVersion,
                                           requirement: String, bundleID: String) throws -> String {
        let zip = staging + "/app.zip"
        let run = Command.run(executable: "/usr/bin/ditto", arguments: ["-x", "-k", zip, staging], environment: [:],
                              timeout: 600)
        guard run.code == 0 else { throw UpdateProblem.unpack }
        try? FileManager.default.removeItem(atPath: zip)
        let app = staging + "/Cerea.app"
        // A folder, not a link to something elsewhere.
        let type = (try? FileManager.default.attributesOfItem(atPath: app))?[.type] as? FileAttributeType
        guard type == .typeDirectory else { throw UpdateProblem.unpack }
        if let refusal = refusal(app, offered: offered, running: running, requirement: requirement, bundleID: bundleID) {
            throw UpdateProblem.refused(refusal)
        }
        return app
    }

    nonisolated private static func refusal(_ app: String, offered: ReleaseVersion, running: ReleaseVersion,
                                            requirement: String, bundleID: String) -> UpdateRefusal? {
        guard signatureHolds(app, requirement: requirement) else { return .signature }
        let info = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return UpdateRefusal.check(bundleID: info?["CFBundleIdentifier"] as? String,
                                   version: info?["CFBundleShortVersionString"] as? String,
                                   minimumSystem: info?["LSMinimumSystemVersion"] as? String,
                                   expectedID: bundleID, offered: offered, running: running,
                                   system: [system.majorVersion, system.minorVersion, system.patchVersion])
    }

    // MARK: Signatures

    private static func ownRequirement() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code else { return nil }
        var onDisk: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &onDisk) == errSecSuccess, let onDisk else { return nil }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(onDisk, SecCSFlags(), &requirement) == errSecSuccess,
              let requirement else { return nil }
        var text: CFString?
        guard SecRequirementCopyString(requirement, SecCSFlags(), &text) == errSecSuccess, let text else { return nil }
        return text as String
    }

    nonisolated private static func signatureHolds(_ app: String, requirement text: String) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, SecCSFlags(), &requirement) == errSecSuccess,
              let requirement else { return false }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: app) as CFURL, SecCSFlags(), &code) == errSecSuccess,
              let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

/// One file downloaded, with how much of it is there. Cancelled with the task that waits for it.
private final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let file: URL
    private let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var moved = false
    private var outcome: Result<Void, Error>?
    private var waiter: CheckedContinuation<Void, Error>?

    private init(file: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.file = file
        self.progress = progress
    }

    static func run(_ url: URL, to file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let download = Download(file: file, progress: progress)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: configuration, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
                download.wait(waiter)
                task.resume()
            }
        } onCancel: {
            task.cancel()
            download.finish(.failure(CancellationError()))
        }
    }

    private func wait(_ continuation: CheckedContinuation<Void, Error>) {
        lock.lock()
        if let outcome {
            lock.unlock()
            continuation.resume(with: outcome)
        } else {
            waiter = continuation
            lock.unlock()
        }
    }

    /// The first outcome counts.
    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        guard outcome == nil else { lock.unlock(); return }
        outcome = result
        let waiting = waiter
        waiter = nil
        lock.unlock()
        waiting?.resume(with: result)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request.url?.scheme == "https" ? request : nil
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
    }

    /// The file is gone when this returns: it is moved here.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { return }
        moved = (try? FileManager.default.moveItem(at: location, to: file)) != nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
        else { finish(moved ? .success(()) : .failure(UpdateProblem.download)) }
    }
}

private enum EndToEndValue {
    static func of(_ name: String) -> String? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
        return a[i + 1]
    }
}
