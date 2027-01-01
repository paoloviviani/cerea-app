import Foundation

/// What an update failed at.
public enum UpdateProblem: Error, Equatable, Sendable {
    /// GitHub didn't say which is the latest release.
    case check
    case download
    case unpack
    case refused(UpdateRefusal)
}

public enum UpdatePhase: Equatable, Sendable {
    case idle
    case checking
    case upToDate
    case available(ReleaseVersion)
    /// With the part downloaded, from 0 to 1.
    case downloading(ReleaseVersion, Double)
    /// Unpacking and checking.
    case preparing(ReleaseVersion)
    /// Checked, and installed by a restart.
    case ready(ReleaseVersion)
    case failed(UpdateProblem)
}

/// What the About page shows of updates.
public struct UpdateStatus: Equatable, Sendable {
    public var phase: UpdatePhase
    public var blocker: UpdateBlocker?
    /// The last restart could not install the update.
    public var installFailed: Bool

    public init(phase: UpdatePhase = .idle, blocker: UpdateBlocker? = nil, installFailed: Bool = false) {
        self.phase = phase
        self.blocker = blocker
        self.installFailed = installFailed
    }
}

/// A downloaded app that passed its checks, in its staging folder.
public struct StagedUpdate: Equatable, Sendable {
    public var version: ReleaseVersion
    public var staging: String
    public var app: String

    public init(version: ReleaseVersion, staging: String, app: String) {
        self.version = version
        self.staging = staging
        self.app = app
    }
}

/// What the engine needs of the Mac.
public struct UpdateEnvironment: Sendable {
    public var chip: UpdateChip
    public var latest: @Sendable () async throws -> ReleaseVersion
    /// A new staging folder beside the app.
    public var makeStaging: @Sendable () throws -> String
    /// Downloads the zip into the staging folder, and says how much of it is there.
    public var download: @Sendable (URL, String, @escaping @Sendable (Double) -> Void) async throws -> Void
    /// Unpacks and checks it: the path of the app. Throws `UpdateProblem`.
    public var prepare: @Sendable (String, ReleaseVersion) async throws -> String
    public var discard: @Sendable (String) async -> Void

    public init(chip: UpdateChip,
                latest: @escaping @Sendable () async throws -> ReleaseVersion,
                makeStaging: @escaping @Sendable () throws -> String,
                download: @escaping @Sendable (URL, String, @escaping @Sendable (Double) -> Void) async throws -> Void,
                prepare: @escaping @Sendable (String, ReleaseVersion) async throws -> String,
                discard: @escaping @Sendable (String) async -> Void) {
        self.chip = chip
        self.latest = latest
        self.makeStaging = makeStaging
        self.download = download
        self.prepare = prepare
        self.discard = discard
    }
}

/// Looks for a newer release and gets it ready, one thing at a time. Nothing runs by itself: it is
/// asked to by the screens.
@MainActor
public final class UpdateEngine {
    public private(set) var status: UpdateStatus {
        didSet { if status != oldValue { onChange?() } }
    }
    public var onChange: (() -> Void)?
    public private(set) var staged: StagedUpdate?
    private let environment: UpdateEnvironment
    private let running: ReleaseVersion?
    private var work: Task<Void, Never>?
    /// Counts what was started: a cancelled download that still answers is not listened to.
    private var round = 0

    public init(running: ReleaseVersion?, blocker: UpdateBlocker?, installFailed: Bool = false,
                environment: UpdateEnvironment) {
        self.running = running
        self.environment = environment
        status = UpdateStatus(blocker: blocker, installFailed: installFailed)
    }

    private var busy: Bool {
        switch status.phase {
        case .checking, .downloading, .preparing: true
        default: false
        }
    }

    /// Asks which is the latest release. Not while something runs, nor once one is ready.
    public func check() {
        guard !busy, staged == nil else { return }
        status.phase = .checking
        let latest = environment.latest
        work = Task { [weak self] in
            let found = try? await latest()
            self?.checked(found)
        }
    }

    private func checked(_ found: ReleaseVersion?) {
        guard let found, let running else {
            status.phase = .failed(.check)
            return
        }
        status.phase = found > running ? .available(found) : .upToDate
    }

    /// Downloads the release on offer and checks it.
    public func update() {
        guard case .available(let version) = status.phase, status.blocker == nil else { return }
        round += 1
        let mine = round
        status.phase = .downloading(version, 0)
        work = Task { [weak self] in
            await self?.fetch(version, round: mine)
        }
    }

    public func cancel() {
        guard case .downloading(let version, _) = status.phase else { return }
        round += 1
        work?.cancel()
        status.phase = .available(version)
    }

    /// Returns when what was started has ended.
    public func settled() async { await work?.value }

    private func fetch(_ version: ReleaseVersion, round mine: Int) async {
        var staging: String?
        do {
            let folder = try environment.makeStaging()
            staging = folder
            try await environment.download(UpdateSource.zip(version, environment.chip), folder) { [weak self] part in
                Task { @MainActor [weak self] in self?.progress(part, round: mine) }
            }
            guard mine == round else { return await environment.discard(folder) }
            status.phase = .preparing(version)
            let app = try await environment.prepare(folder, version)
            staged = StagedUpdate(version: version, staging: folder, app: app)
            status.phase = .ready(version)
        } catch {
            if let staging { await environment.discard(staging) }
            guard mine == round else { return }
            let fallback: UpdateProblem = status.phase == .preparing(version) ? .unpack : .download
            status.phase = .failed(error as? UpdateProblem ?? fallback)
        }
    }

    private func progress(_ part: Double, round mine: Int) {
        guard mine == round, case .downloading(let version, let had) = status.phase else { return }
        let part = min(max(part, 0), 1)
        // A screen doesn't need every packet.
        if part - had >= 0.005 || (part == 1 && had < 1) { status.phase = .downloading(version, part) }
    }
}
