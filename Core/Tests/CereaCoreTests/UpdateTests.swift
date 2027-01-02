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
        XCTAssertEqual(UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging,
                                          exchange: { _, _ in .unsupported }), .unchanged)
        XCTAssertEqual(mark(app), "old")
        XCTAssertFalse(files.fileExists(atPath: staging + "/old.app"))
    }

    func testTwoRenamesWhereNamesCannotBeSwapped() throws {
        try makeApp(app, "old")
        let staging = try UpdateStaging.make(beside: app)
        try makeApp(staging + "/Cerea.app", "new")
        XCTAssertEqual(UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging,
                                          exchange: { _, _ in .unsupported }), .swapped)
        XCTAssertEqual(mark(app), "new")
        XCTAssertEqual(mark(staging + "/old.app"), "old")
    }

    /// As `renamex_np` does it, which only macOS has.
    private func exchanged(_ a: String, _ b: String) -> UpdateStaging.Exchange {
        let between = root + "/between"
        XCTAssertTrue(UpdateStaging.rename(a, between) && UpdateStaging.rename(b, a) && UpdateStaging.rename(between, b))
        return .done
    }

    func testASwapInOneStep() throws {
        try makeApp(app, "old")
        let staging = try UpdateStaging.make(beside: app)
        try makeApp(staging + "/Cerea.app", "new")
        XCTAssertEqual(UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging,
                                          exchange: exchanged), .swapped)
        XCTAssertEqual(mark(app), "new")
        XCTAssertEqual(mark(staging + "/old.app"), "old")
    }

    func testAnOldAppThatKeepsTheNewNameIsStillSwept() throws {
        try makeApp(app, "old")
        let staging = try UpdateStaging.make(beside: app)
        try makeApp(staging + "/Cerea.app", "new")
        XCTAssertEqual(UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging,
                                          exchange: exchanged, move: { _, _ in false }), .swapped)
        XCTAssertEqual(mark(app), "new")
        XCTAssertEqual(mark(staging + "/Cerea.app"), "old")
        UpdateStaging.sweep(running: app)
        XCTAssertFalse(files.fileExists(atPath: staging))
    }

    func testASwapThatFailsMovesNothing() throws {
        try makeApp(app, "old")
        let staging = try UpdateStaging.make(beside: app)
        try makeApp(staging + "/Cerea.app", "new")
        var moves = 0
        XCTAssertEqual(UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging,
                                          exchange: { _, _ in .failed }, move: { _, _ in moves += 1; return true }), .unchanged)
        XCTAssertEqual(moves, 0)
        XCTAssertEqual(mark(app), "old")
    }

    func testTheSystemsOwnSwap() throws {
        try makeApp(app, "old")
        let staging = try UpdateStaging.make(beside: app)
        try makeApp(staging + "/Cerea.app", "new")
        XCTAssertEqual(UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging), .swapped)
        XCTAssertEqual(mark(app), "new")
        XCTAssertEqual(mark(staging + "/old.app"), "old")
    }

    func testWhatIsInTheAppsPlace() throws {
        let running = try XCTUnwrap(ReleaseVersion("0.10.0"))
        func holds() -> Bool { UpdateStaging.holds(app: app, bundleID: "org.cerea.app.native", version: running) }
        XCTAssertFalse(holds())
        try files.createDirectory(atPath: app + "/Contents", withIntermediateDirectories: true)
        func write(_ id: String, _ version: String) throws {
            let info = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: URL(fileURLWithPath: app + "/Contents/Info.plist"))
        }
        try write("org.cerea.app.native", "0.10.0")
        XCTAssertTrue(holds())
        try write("org.cerea.app.native", "0.11.0")
        XCTAssertFalse(holds())
        try write("org.cerea.desktop", "0.10.0")
        XCTAssertFalse(holds())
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
        let result = UpdateStaging.swap(app: app, new: staging + "/Cerea.app", staging: staging,
                                        exchange: { _, _ in .unsupported }, move: { from, to in
            moves += 1
            return moves == 1 && UpdateStaging.rename(from, to)
        })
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
        // The install command's lock, also before its process is written in it.
        try files.createDirectory(atPath: root + "/.cerea-update.lock", withIntermediateDirectories: true)
        try makeApp(root + "/elsewhere", "kept")
        try files.createSymbolicLink(atPath: root + "/.cerea-update.link", withDestinationPath: root + "/elsewhere")
        UpdateStaging.sweep(running: app)
        XCTAssertFalse(files.fileExists(atPath: left))
        XCTAssertTrue(files.fileExists(atPath: busy))
        XCTAssertTrue(files.fileExists(atPath: root + "/.cerea-update.lock"))
        XCTAssertEqual(mark(root + "/elsewhere"), "kept")
    }
}
