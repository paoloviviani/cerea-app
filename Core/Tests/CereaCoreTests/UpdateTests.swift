import Foundation
import XCTest
@testable import CereaCore

final class ReleaseTests: XCTestCase {
    func testVersionsCompareAsNumbers() throws {
        let nine = try XCTUnwrap(ReleaseVersion("0.9.0")), ten = try XCTUnwrap(ReleaseVersion("0.10.0"))
        XCTAssertGreaterThan(ten, nine)
        XCTAssertGreaterThan(try XCTUnwrap(ReleaseVersion("1.0.0")), ten)
        XCTAssertEqual(ten.description, "0.10.0")
        for odd in ["", "1", "1.2", "1.2.3.4", "v1.2.3", "1.2.3-beta", "1..3", "1.2.x", "-1.2.3", " 1.2.3", "１.2.3"] {
            XCTAssertNil(ReleaseVersion(odd), odd)
        }
    }

    func testOnlyOurReleaseAddressSaysAVersion() {
        func version(_ text: String) -> String? {
            UpdateSource.version(fromRedirect: URL(string: text)!)?.description
        }
        let base = "https://github.com/paoloviviani/cerea-app/releases"
        XCTAssertEqual(version(base + "/tag/v0.11.0"), "0.11.0")
        for other in [base, base + "/tag/0.11.0", base + "/tag/v0.11", base + "/tag/v0.11.0/x",
                      base + "/tag/v0.11.0?x=1", base + "/tag/v0.11.0#x",
                      "http://github.com/paoloviviani/cerea-app/releases/tag/v0.11.0",
                      "https://github.com.example.org/paoloviviani/cerea-app/releases/tag/v0.11.0",
                      "https://user@github.com/paoloviviani/cerea-app/releases/tag/v0.11.0",
                      "https://github.com/someone/cerea-app/releases/tag/v0.11.0",
                      "https://github.com/login?return_to=x"] {
            XCTAssertNil(version(other), other)
        }
    }

    func testTheAddressOfTheZip() throws {
        let version = try XCTUnwrap(ReleaseVersion("0.11.0"))
        XCTAssertEqual(UpdateSource.zip(version, UpdateChip(arm64Flag: 1)).absoluteString,
                       "https://github.com/paoloviviani/cerea-app/releases/download/v0.11.0/Cerea-0.11.0-apple-silicon.zip")
        XCTAssertEqual(UpdateChip(arm64Flag: nil), .intel)
        XCTAssertEqual(UpdateChip(arm64Flag: 0), .intel)
    }

    func testWhatCannotUpdateItself() {
        let signed = "identifier \"org.cerea.app.native\" and certificate leaf = H\"dd73\""
        func find(_ path: String = "/Applications/Cerea.app", writable: Bool = true,
                  requirement: String?) -> UpdateBlocker? {
            UpdateBlocker.find(appPath: path, writable: writable, requirement: requirement)
        }
        XCTAssertNil(find(requirement: signed))
        XCTAssertNil(find(requirement: "identifier x and anchor apple generic"))
        XCTAssertEqual(find("/private/var/folders/a/AppTranslocation/B/d/Cerea.app", requirement: signed), .translocated)
        XCTAssertEqual(find(writable: false, requirement: signed), .folderNotWritable)
        XCTAssertEqual(find(requirement: "cdhash H\"ab12\" or cdhash H\"cd34\""), .noCertificate)
        XCTAssertEqual(find(requirement: "identifier \"org.certificate.anchor\""), .noCertificate)
        XCTAssertEqual(find(requirement: nil), .noCertificate)
    }

    func testAnUnpackedAppIsRefused() throws {
        let running = try XCTUnwrap(ReleaseVersion("0.10.0")), offered = try XCTUnwrap(ReleaseVersion("0.11.0"))
        func check(_ id: String? = "org.cerea.app.native", _ version: String? = "0.11.0", _ minimum: String? = "14.0",
                   running: ReleaseVersion, system: [Int] = [14, 0, 0]) -> UpdateRefusal? {
            UpdateRefusal.check(bundleID: id, version: version, minimumSystem: minimum, expectedID: "org.cerea.app.native",
                                offered: offered, running: running, system: system)
        }
        XCTAssertNil(check(running: running))
        XCTAssertNil(check("org.cerea.app.native", "0.11.0", nil, running: running))
        XCTAssertEqual(check("org.cerea.desktop", running: running), .otherApp)
        XCTAssertEqual(check("org.cerea.app.native", "0.12.0", running: running), .wrongVersion)
        XCTAssertEqual(check(running: offered), .notNewer)
        XCTAssertEqual(check("org.cerea.app.native", "0.11.0", "15.0", running: running), .system("15.0"))
        XCTAssertNil(check("org.cerea.app.native", "0.11.0", "14.4", running: running, system: [15, 0, 0]))
        XCTAssertEqual(check("org.cerea.app.native", "0.11.0", "14.4", running: running, system: [14, 3, 1]), .system("14.4"))
    }
}

final class UpdateStagingTests: XCTestCase {
    private var root = ""
    private var app: String { root + "/Cerea.app" }
    private let files = FileManager.default

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path + "/update-" + UUID().uuidString
        try files.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? files.removeItem(atPath: root) }

    private func makeApp(_ path: String, _ mark: String) throws {
        try files.createDirectory(atPath: path, withIntermediateDirectories: true)
        try mark.write(toFile: path + "/mark", atomically: true, encoding: .utf8)
    }

    private func mark(_ path: String) -> String? { try? String(contentsOfFile: path + "/mark", encoding: .utf8) }

    func testTheNewAppTakesThePlaceOfTheOld() throws {
        try makeApp(app, "old")
        let staging = try UpdateStaging.make(beside: app)
        XCTAssertTrue(staging.hasPrefix(root + "/.cerea-update."))
        try makeApp(staging + "/Cerea.app", "new")
        XCTAssertEqual(UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging), .swapped)
        XCTAssertEqual(mark(app), "new")
        XCTAssertEqual(mark(staging + "/old.app"), "old")
        UpdateStaging.sweep(running: app)
        XCTAssertFalse(files.fileExists(atPath: staging))
        XCTAssertEqual(mark(app), "new")
    }

    func testTheOldAppIsPutBack() throws {
        try makeApp(app, "old")
        let staging = try UpdateStaging.make(beside: app)
        // The new app isn't there: the second rename fails.
        XCTAssertEqual(UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging), .unchanged)
        XCTAssertEqual(mark(app), "old")
        XCTAssertFalse(files.fileExists(atPath: staging + "/old.app"))
    }

    func testNothingMovesWithoutAnApp() throws {
        let staging = try UpdateStaging.make(beside: app)
        try makeApp(staging + "/Cerea.app", "new")
        XCTAssertEqual(UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging), .unchanged)
        XCTAssertFalse(files.fileExists(atPath: app))
    }

    func testAnOldAppThatCannotGoBackIsKept() throws {
        try makeApp(app, "old")
        let staging = try UpdateStaging.make(beside: app)
        var moves = 0
        let result = UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging) { from, to in
            moves += 1
            return moves == 1 && UpdateStaging.rename(from, to)
        }
        XCTAssertEqual(result, .stranded(staging + "/old.app"))
        // The place is empty, or the running app is another: the only copy stays.
        UpdateStaging.sweep(running: root + "/Other.app")
        XCTAssertEqual(mark(staging + "/old.app"), "old")
        UpdateStaging.sweep(running: app)
        XCTAssertEqual(mark(staging + "/old.app"), "old")
        try makeApp(app, "installed again")
        UpdateStaging.sweep(running: root + "/Other.app")
        XCTAssertEqual(mark(staging + "/old.app"), "old")
        UpdateStaging.sweep(running: app)
        XCTAssertFalse(files.fileExists(atPath: staging))
    }

    func testLeftoversGoAndOthersStay() throws {
        try makeApp(app, "old")
        let left = try UpdateStaging.make(beside: app)
        let busy = try UpdateStaging.make(beside: app)
        // A process that runs: the first one of the system.
        try "1".write(toFile: busy + "/pid", atomically: true, encoding: .utf8)
        try makeApp(root + "/elsewhere", "kept")
        try files.createSymbolicLink(atPath: root + "/.cerea-update.link", withDestinationPath: root + "/elsewhere")
        UpdateStaging.sweep(running: app)
        XCTAssertFalse(files.fileExists(atPath: left))
        XCTAssertTrue(files.fileExists(atPath: busy))
        XCTAssertEqual(mark(root + "/elsewhere"), "kept")
    }
}
