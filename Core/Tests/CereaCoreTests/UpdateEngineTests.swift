import Foundation
import XCTest
@testable import CereaCore

/// A release to download, with the steps that can be made to fail or to wait.
private final class FakeRelease: @unchecked Sendable {
    private let lock = NSLock()
    private var _discarded: [String] = []
    private var _made = 0
    var latest: ReleaseVersion? = ReleaseVersion("0.11.0")
    var downloadFails = false
    var downloadWaits = false
    var refusal: UpdateRefusal?

    var discarded: [String] { lock.lock(); defer { lock.unlock() }; return _discarded }
    var made: Int { lock.lock(); defer { lock.unlock() }; return _made }

    var environment: UpdateEnvironment {
        UpdateEnvironment(
            chip: .intel,
            latest: {
                guard let latest = self.latest else { throw UpdateProblem.check }
                return latest
            },
            makeStaging: {
                self.lock.lock(); defer { self.lock.unlock() }
                self._made += 1
                return "/staging-\(self._made)"
            },
            download: { _, _, progress in
                progress(0.5)
                if self.downloadWaits { try await Task.sleep(for: .seconds(60)) }
                if self.downloadFails { throw URLError(.networkConnectionLost) }
            },
            prepare: { staging, _ in
                if let refusal = self.refusal { throw UpdateProblem.refused(refusal) }
                return staging + "/Cerea.app"
            },
            discard: { folder in self.add(folder) })
    }

    private func add(_ folder: String) { lock.lock(); _discarded.append(folder); lock.unlock() }
}

@MainActor
final class UpdateEngineTests: XCTestCase {
    private func engine(_ release: FakeRelease, running: String = "0.10.0",
                        blocker: UpdateBlocker? = nil) -> UpdateEngine {
        UpdateEngine(running: ReleaseVersion(running), blocker: blocker, environment: release.environment)
    }

    private func checked(_ engine: UpdateEngine) async {
        engine.check()
        await engine.settled()
    }

    func testFromCheckToReady() async throws {
        let release = FakeRelease(), engine = engine(release)
        XCTAssertEqual(engine.status.phase, .idle)
        engine.check()
        XCTAssertEqual(engine.status.phase, .checking)
        await engine.settled()
        let offered = try XCTUnwrap(release.latest)
        XCTAssertEqual(engine.status.phase, .available(offered))
        engine.update()
        XCTAssertEqual(engine.status.phase, .downloading(offered, 0))
        // One thing at a time.
        engine.update()
        engine.check()
        await engine.settled()
        XCTAssertEqual(release.made, 1)
        XCTAssertEqual(engine.status.phase, .ready(offered))
        XCTAssertEqual(engine.staged, StagedUpdate(version: offered, staging: "/staging-1", app: "/staging-1/Cerea.app"))
        engine.check()
        XCTAssertEqual(engine.status.phase, .ready(offered))
        XCTAssertEqual(release.discarded, [])
    }

    func testNothingNewer() async {
        let release = FakeRelease(), engine = engine(release, running: "0.11.0")
        await checked(engine)
        XCTAssertEqual(engine.status.phase, .upToDate)
        release.latest = nil
        await checked(engine)
        XCTAssertEqual(engine.status.phase, .failed(.check))
    }

    func testACopyThatCannotUpdateItselfDoesNotDownload() async {
        let release = FakeRelease(), engine = engine(release, blocker: .noCertificate)
        await checked(engine)
        engine.update()
        await engine.settled()
        XCTAssertEqual(release.made, 0)
    }

    func testAFailedDownloadOrARefusedAppLeavesNothing() async {
        let release = FakeRelease(), engine = engine(release)
        release.downloadFails = true
        await checked(engine)
        engine.update()
        await engine.settled()
        XCTAssertEqual(engine.status.phase, .failed(.download))
        XCTAssertEqual(release.discarded, ["/staging-1"])
        release.downloadFails = false
        release.refusal = .signature
        await checked(engine)
        engine.update()
        await engine.settled()
        XCTAssertEqual(engine.status.phase, .failed(.refused(.signature)))
        XCTAssertNil(engine.staged)
        XCTAssertEqual(release.discarded, ["/staging-1", "/staging-2"])
    }

    func testCancellingADownload() async throws {
        let release = FakeRelease(), engine = engine(release)
        release.downloadWaits = true
        await checked(engine)
        engine.update()
        engine.cancel()
        let offered = try XCTUnwrap(release.latest)
        XCTAssertEqual(engine.status.phase, .available(offered))
        await engine.settled()
        XCTAssertEqual(engine.status.phase, .available(offered))
        XCTAssertNil(engine.staged)
        XCTAssertEqual(release.discarded, release.made == 1 ? ["/staging-1"] : [])
    }
}
