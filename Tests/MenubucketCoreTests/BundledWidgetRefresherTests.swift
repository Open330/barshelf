import Foundation
import XCTest

@testable import MenubucketCore

/// Bundled widget refresh: a widget's behaviour is data, so an app release
/// that changes `workflow.json` has to reach machines that already have the
/// widget — without resurrecting deleted ones or clobbering local edits.
final class BundledWidgetRefresherTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("refresher-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Fixtures

    private var bundledDir: URL { root.appendingPathComponent("bundle-widgets", isDirectory: true) }
    private var appSupportDir: URL { root.appendingPathComponent("app-support", isDirectory: true) }
    private var userWidgetsDir: URL { appSupportDir.appendingPathComponent("widgets", isDirectory: true) }
    private var ledgerURL: URL {
        appSupportDir.appendingPathComponent(BundledWidgetRefresher.ledgerFileName)
    }

    @discardableResult
    private func writeWidget(
        into parent: URL,
        directoryName: String,
        id: String,
        version: String?,
        body: String = "v1"
    ) throws -> URL {
        let fm = FileManager.default
        let dir = parent.appendingPathComponent(directoryName, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var manifest = "{\"id\": \"\(id)\""
        if let version { manifest += ", \"version\": \"\(version)\"" }
        manifest += "}"
        try Data(manifest.utf8).write(to: dir.appendingPathComponent("widget.json"))
        try Data(body.utf8).write(to: dir.appendingPathComponent("workflow.json"))
        return dir
    }

    private func refresh(devDirectory: URL? = nil) -> BundledWidgetRefresher.Outcome {
        BundledWidgetRefresher.refreshIfNeeded(
            bundledWidgetsDirectory: bundledDir,
            userWidgetsDirectory: userWidgetsDir,
            developmentWidgetsDirectory: devDirectory
        )
    }

    private func body(ofInstalled directoryName: String) throws -> String {
        try String(
            contentsOf: userWidgetsDir
                .appendingPathComponent(directoryName)
                .appendingPathComponent("workflow.json"),
            encoding: .utf8
        )
    }

    private func installedVersion(_ directoryName: String) -> String? {
        ManifestSummary.read(
            fromWidgetDirectory: userWidgetsDir.appendingPathComponent(directoryName)
        )?.version
    }

    // MARK: Tests

    func testRefreshesInstalledWidgetWhenBundleIsNewer() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.1", body: "no decimals"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0", body: "decimals"
        )

        let outcome = refresh()

        XCTAssertTrue(outcome.didRefresh)
        XCTAssertEqual(outcome.refreshed.map(\.id), ["dev.barshelf.system"])
        XCTAssertEqual(outcome.refreshed.first?.from, "0.3.0")
        XCTAssertEqual(outcome.refreshed.first?.to, "0.3.1")
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "no decimals")
        XCTAssertEqual(installedVersion("dev.barshelf.system"), "0.3.1")
    }

    func testNeverInstallsAWidgetTheUserDoesNotHave() throws {
        try writeWidget(
            into: bundledDir, directoryName: "sensors",
            id: "dev.barshelf.sensors", version: "0.2.1"
        )
        // The user has a different widget installed — sensors was deleted on
        // purpose (or never installed) and must stay gone.
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0"
        )

        let outcome = refresh()

        XCTAssertFalse(outcome.didRefresh)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: userWidgetsDir.appendingPathComponent("dev.barshelf.sensors").path
        ))
    }

    func testEqualAndOlderBundledVersionsLeaveTheInstallAlone() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.0", body: "bundled"
        )
        try writeWidget(
            into: bundledDir, directoryName: "sensors",
            id: "dev.barshelf.sensors", version: "0.1.0", body: "bundled"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0", body: "installed"
        )
        // A newer install than the bundle (user updated from the gallery)
        // must never be rolled back.
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.sensors",
            id: "dev.barshelf.sensors", version: "0.2.1", body: "installed"
        )

        let outcome = refresh()

        XCTAssertFalse(outcome.didRefresh)
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "installed")
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.sensors"), "installed")
        XCTAssertEqual(installedVersion("dev.barshelf.sensors"), "0.2.1")
    }

    func testMatchesByManifestIDNotDirectoryName() throws {
        // Seeding copies starters under their folder name; installs use the
        // manifest id. The refresher has to update whichever is on disk.
        try writeWidget(
            into: bundledDir, directoryName: "today",
            id: "dev.barshelf.today", version: "1.1.0", body: "new"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "today",
            id: "dev.barshelf.today", version: "1.0.0", body: "old"
        )

        let outcome = refresh()

        XCTAssertEqual(outcome.refreshed.map(\.directoryName), ["today"])
        XCTAssertEqual(try body(ofInstalled: "today"), "new")
        // No second copy appeared under the manifest id.
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: userWidgetsDir.appendingPathComponent("dev.barshelf.today").path
        ))
    }

    func testInstanceSymlinksAreSkippedAndKeepResolving() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.1", body: "new"
        )
        let real = try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0", body: "old"
        )
        // Duplicated widget instances are symlinks next to the real directory.
        let alias = userWidgetsDir.appendingPathComponent("dev.barshelf.system--ram")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)

        let outcome = refresh()

        // Refreshed once, via the real directory.
        XCTAssertEqual(outcome.refreshed.map(\.directoryName), ["dev.barshelf.system"])
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "new")
        // The alias is still a symlink and now resolves to the fresh copy.
        let values = try alias.resourceValues(forKeys: [.isSymbolicLinkKey])
        XCTAssertEqual(values.isSymbolicLink, true)
        XCTAssertEqual(
            try String(
                contentsOf: alias.appendingPathComponent("workflow.json"), encoding: .utf8
            ),
            "new"
        )
    }

    func testLocallyModifiedWidgetIsNotOverwritten() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.0", body: "bundled"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0", body: "bundled"
        )
        // First launch records what is on disk (versions already match).
        XCTAssertFalse(refresh().didRefresh)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ledgerURL.path))

        // The user edits the workflow, then a newer version ships.
        try Data("hand edited".utf8).write(
            to: userWidgetsDir
                .appendingPathComponent("dev.barshelf.system")
                .appendingPathComponent("workflow.json")
        )
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.4.0", body: "bundled v2"
        )

        let outcome = refresh()

        XCTAssertFalse(outcome.didRefresh)
        XCTAssertEqual(outcome.skippedLocallyModified, ["dev.barshelf.system"])
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "hand edited")
    }

    func testUntouchedWidgetIsRefreshedOnTheSecondLaunch() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.0", body: "bundled"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0", body: "bundled"
        )
        XCTAssertFalse(refresh().didRefresh)

        // No local edits — the ledger digest still matches, so the next
        // release lands.
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.4.0", body: "bundled v2"
        )

        let outcome = refresh()

        XCTAssertEqual(outcome.refreshed.map(\.id), ["dev.barshelf.system"])
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "bundled v2")
        XCTAssertTrue(outcome.skippedLocallyModified.isEmpty)
    }

    /// The gallery's Update is the documented way out of a local edit. It
    /// installs a clean copy of a *different* version, and that copy has to
    /// become the baseline — otherwise the stale fingerprint marks it as
    /// edited and every later bundled update is skipped forever.
    func testAnUpdateFromElsewhereResetsTheBaseline() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.0", body: "v030"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0", body: "v030"
        )
        XCTAssertFalse(refresh().didRefresh)  // ledger: 0.3.0 as written

        // Hand edit; 0.3.1 ships and is rightly held back.
        try Data("hand edited".utf8).write(
            to: userWidgetsDir.appendingPathComponent("dev.barshelf.system/workflow.json")
        )
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.1", body: "v031"
        )
        XCTAssertEqual(refresh().skippedLocallyModified, ["dev.barshelf.system"])

        // The user clicks Update in the gallery: a clean 0.3.1 lands.
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.1", body: "v031"
        )
        XCTAssertFalse(refresh().didRefresh)  // current — and re-baselined

        // 0.3.2 must now land.
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.2", body: "v032"
        )
        let outcome = refresh()
        XCTAssertEqual(outcome.refreshed.map(\.to), ["0.3.2"])
        XCTAssertTrue(outcome.skippedLocallyModified.isEmpty)
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "v032")
    }

    /// `barshelf install` of another version over a recorded widget: the
    /// record belongs to the old version and must not veto the next update.
    func testAnInstallOfAnotherVersionIsNotMistakenForAnEdit() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.2.1", body: "v021"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.2.1", body: "v021"
        )
        XCTAssertFalse(refresh().didRefresh)  // ledger: 0.2.1

        // A checkout's 0.3.0 installed by hand, then a 0.3.1 bundle.
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0", body: "checkout"
        )
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.1", body: "v031"
        )

        let outcome = refresh()
        XCTAssertEqual(outcome.refreshed.map(\.to), ["0.3.1"])
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "v031")
    }

    // MARK: Copies of replaced edits

    private let systemID = "dev.barshelf.system"

    private func ship(_ version: String, body: String) throws {
        try writeWidget(into: bundledDir, directoryName: "system", id: systemID, version: version, body: body)
    }

    private func putOnDisk(_ version: String?, body: String) throws {
        try writeWidget(into: userWidgetsDir, directoryName: systemID, id: systemID, version: version, body: body)
    }

    /// The `workflow.json` of every folder kept beside the widgets folder.
    private func keptBodies() throws -> [String] {
        let folder = appSupportDir.appendingPathComponent("replaced-widgets", isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted().map {
            try String(contentsOf: folder.appendingPathComponent("\($0)/workflow.json"), encoding: .utf8)
        }
    }

    /// The user edits the files and `version` too: the next bundled version
    /// still lands, and the edit is kept.
    func testAnEditThatChangedTheVersionIsKeptWhenReplaced() throws {
        try ship("0.3.0", body: "v030")
        try putOnDisk("0.3.0", body: "v030")
        XCTAssertFalse(refresh().didRefresh)

        try putOnDisk("0.3.1", body: "hand edited")
        try ship("0.4.0", body: "v040")

        XCTAssertEqual(refresh().refreshed.map(\.to), ["0.4.0"])
        XCTAssertEqual(try body(ofInstalled: systemID), "v040")
        XCTAssertEqual(try keptBodies(), ["hand edited"])
        XCTAssertEqual(
            BundledWidgetRefresher.installedWidgets(in: userWidgetsDir).count, 1,
            "the copy must not load as a widget"
        )

        // The update itself is BarShelf's own: the next one keeps nothing.
        try ship("0.5.0", body: "v050")
        XCTAssertTrue(refresh().didRefresh)
        XCTAssertEqual(try keptBodies(), ["hand edited"])
    }

    /// The same edit, with a launch in between that takes it as the baseline.
    func testAnAdoptedEditIsKeptWhenReplaced() throws {
        try ship("0.3.0", body: "v030")
        try putOnDisk("0.3.0", body: "v030")
        XCTAssertFalse(refresh().didRefresh)

        try putOnDisk("0.3.1", body: "hand edited")
        XCTAssertFalse(refresh().didRefresh)
        XCTAssertFalse(refresh().didRefresh)

        try ship("0.4.0", body: "v040")
        XCTAssertEqual(refresh().refreshed.map(\.to), ["0.4.0"])
        XCTAssertEqual(try keptBodies(), ["hand edited"])
    }

    /// Losing the ledger while an edit is held back must not lose the edit.
    func testAHeldBackEditIsKeptWhenTheLedgerIsUnusable() throws {
        let ledgers: [Data?] = [nil, Data("not json".utf8), Data(#"{"version": 99, "widgets": {}}"#.utf8)]
        for (index, ledger) in ledgers.enumerated() {
            try? FileManager.default.removeItem(at: appSupportDir)
            try ship("0.3.0", body: "v030")
            try putOnDisk("0.3.0", body: "v030")
            XCTAssertFalse(refresh().didRefresh)
            try putOnDisk("0.3.0", body: "hand edited")
            try ship("0.4.0", body: "v040")
            XCTAssertEqual(refresh().skippedLocallyModified, [systemID])

            try FileManager.default.removeItem(at: ledgerURL)
            try ledger?.write(to: ledgerURL)

            XCTAssertTrue(refresh().didRefresh, "ledger \(index)")
            XCTAssertEqual(try keptBodies(), ["hand edited"], "ledger \(index)")
        }
    }

    /// No room for the copy: the edited widget stays instead.
    func testAnEditThatCannotBeKeptIsNotReplaced() throws {
        try ship("0.4.0", body: "v040")
        try putOnDisk("0.3.1", body: "hand edited")
        try Data().write(to: appSupportDir.appendingPathComponent("replaced-widgets"))

        XCTAssertFalse(refresh().didRefresh)
        XCTAssertEqual(try body(ofInstalled: systemID), "hand edited")
    }

    /// A seeded starter, then update after update: nothing is kept.
    func testUneditedUpdatesKeepNoCopies() throws {
        try ship("0.3.0", body: "v030")
        try putOnDisk("0.3.0", body: "v030")
        XCTAssertFalse(refresh().didRefresh)
        for version in ["0.4.0", "0.5.0"] {
            try ship(version, body: version)
            XCTAssertTrue(refresh().didRefresh)
        }
        XCTAssertEqual(try keptBodies(), [])
    }

    /// Ledgers from before the mark cannot tell the two apart. They count as
    /// written by BarShelf, or the first update would copy every widget.
    func testAnUnmarkedOldRecordKeepsNoCopy() throws {
        try putOnDisk("0.3.0", body: "v030")
        let digest = BundledWidgetRefresher.digest(
            of: userWidgetsDir.appendingPathComponent(systemID)
        )
        let old = #"{"version": 1, "widgets": {"\#(systemID)": {"version": "0.3.0", "digest": "\#(digest)"}}}"#
        try Data(old.utf8).write(to: ledgerURL)
        try ship("0.4.0", body: "v040")

        XCTAssertTrue(refresh().didRefresh)
        XCTAssertEqual(try keptBodies(), [])
    }

    /// Installing the same version again with other files (a Gallery
    /// reinstall, `barshelf install` of a fixed package) used to leave the
    /// old record behind: the fresh files no longer matched it, so they were
    /// taken for a hand edit and every later bundled update was skipped.
    func testAnInstallAtTheSameVersionBecomesTheBaseline() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.6.0", body: "rc build"
        )
        let installed = try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.6.0", body: "rc build"
        )
        XCTAssertFalse(refresh().didRefresh)  // ledger: 0.6.0 as the RC wrote it

        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.6.0", body: "release"
        )
        BundledWidgetRefresher.recordInstall(of: installed, in: userWidgetsDir)

        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.7.1", body: "v071"
        )
        let outcome = refresh()
        XCTAssertEqual(outcome.refreshed.map(\.to), ["0.7.1"])
        XCTAssertTrue(outcome.skippedLocallyModified.isEmpty)
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "v071")
    }

    func testRecordingAnInstallLeavesOtherRecordsAlone() throws {
        for (name, id) in [("system", "dev.barshelf.system"), ("sensors", "dev.barshelf.sensors")] {
            try writeWidget(into: bundledDir, directoryName: name, id: id, version: "0.6.0")
            try writeWidget(into: userWidgetsDir, directoryName: id, id: id, version: "0.6.0")
        }
        XCTAssertFalse(refresh().didRefresh)
        let before = try String(contentsOf: ledgerURL, encoding: .utf8)

        // Sensors is edited by hand; System is reinstalled.
        try Data("hand edited".utf8).write(
            to: userWidgetsDir.appendingPathComponent("dev.barshelf.sensors/workflow.json")
        )
        let system = try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.6.0", body: "reinstalled"
        )
        BundledWidgetRefresher.recordInstall(of: system, in: userWidgetsDir)
        XCTAssertNotEqual(try String(contentsOf: ledgerURL, encoding: .utf8), before)

        for (name, id) in [("system", "dev.barshelf.system"), ("sensors", "dev.barshelf.sensors")] {
            try writeWidget(into: bundledDir, directoryName: name, id: id, version: "0.7.0", body: "next")
        }
        let outcome = refresh()
        XCTAssertEqual(outcome.refreshed.map(\.id), ["dev.barshelf.system"])
        XCTAssertEqual(outcome.skippedLocallyModified, ["dev.barshelf.sensors"],
                       "the hand edit stays protected")
    }

    func testRecordingAnInstallNeedsAnExistingLedger() throws {
        let installed = try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.6.0"
        )
        BundledWidgetRefresher.recordInstall(of: installed, in: userWidgetsDir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path),
                       "the refresher creates the ledger; an install alone writes nothing")
    }

    func testAVersionlessInstallDropsItsRecord() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.6.0"
        )
        let installed = try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.6.0"
        )
        XCTAssertFalse(refresh().didRefresh)
        XCTAssertTrue(try String(contentsOf: ledgerURL, encoding: .utf8).contains("dev.barshelf.system"))

        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: nil, body: "hand made"
        )
        BundledWidgetRefresher.recordInstall(of: installed, in: userWidgetsDir)
        XCTAssertFalse(try String(contentsOf: ledgerURL, encoding: .utf8).contains("dev.barshelf.system"))
    }

    /// The real install path records the baseline: a shipped widget installed
    /// over a stale record is refreshed by the next bundled version.
    func testHeadlessInstallRecordsTheBaseline() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/keep-awake", isDirectory: true)
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: staging.appendingPathComponent("keep-awake"))
        let candidate = try XCTUnwrap(
            WidgetDiscovery.discover(under: staging, subdirectory: nil).candidates.first
        )
        let id = candidate.manifest.id
        let version = try XCTUnwrap(candidate.displayVersion)

        // A stale record for the same version: the ledger saw other files
        // (an earlier build's) than the ones about to be installed.
        try writeWidget(into: bundledDir, directoryName: "keep-awake", id: id, version: version, body: "old")
        let installed = userWidgetsDir.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: userWidgetsDir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: installed)
        try Data("earlier build".utf8).write(to: installed.appendingPathComponent("README.md"))
        XCTAssertFalse(refresh().didRefresh)

        try HeadlessInstaller.install(InstallCandidate(candidate), into: userWidgetsDir, hostVersion: nil)

        try writeWidget(into: bundledDir, directoryName: "keep-awake", id: id, version: "99.0.0", body: "next")
        let outcome = refresh()
        XCTAssertEqual(outcome.refreshed.map(\.to), ["99.0.0"])
        XCTAssertTrue(outcome.skippedLocallyModified.isEmpty)
    }

    /// The launch refresh and a `barshelf install` run in different
    /// processes; the ledger lock is what keeps one from dropping the other's
    /// record. Another open of the lock file must see it held inside the
    /// body and free afterwards.
    func testLedgerLockIsHeldForTheBodyOnly() throws {
        try FileManager.default.createDirectory(at: userWidgetsDir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: ledgerURL)
        XCTAssertFalse(BundledWidgetRefresher.ledgerLockIsHeld(for: userWidgetsDir))
        let heldInside = BundledWidgetRefresher.withLedgerLock(for: userWidgetsDir) {
            BundledWidgetRefresher.ledgerLockIsHeld(for: userWidgetsDir)
        }
        XCTAssertTrue(heldInside)
        XCTAssertFalse(BundledWidgetRefresher.ledgerLockIsHeld(for: userWidgetsDir))
    }

    /// The first launch after an upgrade creates the ledger; an install
    /// running at that moment must already be serialized with it.
    func testInstallsLockBeforeTheLedgerExists() throws {
        try FileManager.default.createDirectory(at: userWidgetsDir, withIntermediateDirectories: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path))
        let heldInside = BundledWidgetRefresher.withLedgerLock(for: userWidgetsDir) {
            BundledWidgetRefresher.ledgerLockIsHeld(for: userWidgetsDir)
        }
        XCTAssertTrue(heldInside)
    }

    /// A holder that never lets go (a stopped `barshelf install`) delays the
    /// next one by the timeout, then lets it run instead of hanging it.
    func testAStuckHolderDoesNotBlockForever() throws {
        try FileManager.default.createDirectory(at: userWidgetsDir, withIntermediateDirectories: true)
        let ran = BundledWidgetRefresher.withLedgerLock(for: userWidgetsDir) {
            BundledWidgetRefresher.withLedgerLock(for: userWidgetsDir, timeout: 0.05) { true }
        }
        XCTAssertTrue(ran)
    }

    /// A body that throws still releases the lock.
    func testLedgerLockIsReleasedWhenTheBodyThrows() throws {
        try FileManager.default.createDirectory(at: userWidgetsDir, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: ledgerURL)
        struct Failure: Error {}
        XCTAssertThrowsError(try BundledWidgetRefresher.withLedgerLock(for: userWidgetsDir) { throw Failure() })
        XCTAssertFalse(BundledWidgetRefresher.ledgerLockIsHeld(for: userWidgetsDir))
    }

    func testRefreshIsIdempotent() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.1", body: "new"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0", body: "old"
        )

        XCTAssertTrue(refresh().didRefresh)
        XCTAssertFalse(refresh().didRefresh)
        XCTAssertFalse(refresh().didRefresh)
    }

    func testDevelopmentDirectoryDisablesRefreshing() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.1", body: "new"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0", body: "old"
        )
        let devDir = root.appendingPathComponent("dev-widgets", isDirectory: true)
        try FileManager.default.createDirectory(at: devDir, withIntermediateDirectories: true)

        let outcome = refresh(devDirectory: devDir)

        XCTAssertFalse(outcome.didRefresh)
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "old")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path))
    }

    func testMissingBundleOrEmptyInstallIsANoOp() throws {
        // No bundled resources at all (plain `swift build` binary).
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0"
        )
        XCTAssertFalse(refresh().didRefresh)

        // Bundle present, nothing installed.
        try FileManager.default.removeItem(at: userWidgetsDir)
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.1"
        )
        XCTAssertFalse(refresh().didRefresh)

        XCTAssertFalse(
            BundledWidgetRefresher.refreshIfNeeded(
                bundledWidgetsDirectory: nil, userWidgetsDirectory: userWidgetsDir
            ).didRefresh
        )
    }

    func testVersionlessInstallIsAdoptedByAVersionedBundle() throws {
        // Hand-written widgets may omit `version`; anything the bundle
        // declares counts as newer.
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.1", body: "new"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: nil, body: "old"
        )

        let outcome = refresh()

        XCTAssertEqual(outcome.refreshed.first?.from, nil)
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "new")
    }

    func testUnreadableManifestIsSkippedWithoutBlockingOthers() throws {
        try writeWidget(
            into: bundledDir, directoryName: "system",
            id: "dev.barshelf.system", version: "0.3.1", body: "new"
        )
        try writeWidget(
            into: userWidgetsDir, directoryName: "dev.barshelf.system",
            id: "dev.barshelf.system", version: "0.3.0", body: "old"
        )
        // A broken widget directory sorted before the good one.
        let broken = userWidgetsDir.appendingPathComponent("aaa-broken", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: broken.appendingPathComponent("widget.json"))

        let outcome = refresh()

        XCTAssertEqual(outcome.refreshed.map(\.id), ["dev.barshelf.system"])
        XCTAssertEqual(try body(ofInstalled: "dev.barshelf.system"), "new")
    }

    func testDigestNoticesContentAndLayoutChanges() throws {
        let dir = try writeWidget(
            into: root, directoryName: "digest-a",
            id: "dev.barshelf.x", version: "1.0.0", body: "same"
        )
        let baseline = BundledWidgetRefresher.digest(of: dir)
        XCTAssertFalse(baseline.isEmpty)
        XCTAssertEqual(baseline, BundledWidgetRefresher.digest(of: dir))

        try Data("changed".utf8).write(to: dir.appendingPathComponent("workflow.json"))
        XCTAssertNotEqual(baseline, BundledWidgetRefresher.digest(of: dir))

        // A new file with no content change still moves the digest.
        try Data("same".utf8).write(to: dir.appendingPathComponent("workflow.json"))
        XCTAssertEqual(baseline, BundledWidgetRefresher.digest(of: dir))
        try Data("".utf8).write(to: dir.appendingPathComponent("extra.json"))
        XCTAssertNotEqual(baseline, BundledWidgetRefresher.digest(of: dir))
    }
}
