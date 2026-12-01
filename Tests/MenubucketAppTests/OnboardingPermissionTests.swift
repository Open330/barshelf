import XCTest
import AppKit
import SwiftUI
@testable import MenubucketApp
import MenubucketCore

final class OnboardingPermissionTests: XCTestCase {
    @MainActor
    func testTodayOnlyMenuBarOffersAndAddsBundledSystem() async throws {
        let fm = FileManager.default
        let support = WidgetRuntime.applicationSupportDirectory
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              URL(fileURLWithPath: home).lastPathComponent.hasPrefix("barshelf-quality-home-"),
              support.resolvingSymlinksInPath().path.hasPrefix(
                URL(fileURLWithPath: home).resolvingSymlinksInPath().path + "/"
              )
        else {
            throw XCTSkip("run with CFFIXED_USER_HOME set to a disposable barshelf-quality-home-* directory")
        }
        let todayID = "dev.barshelf.today"
        let systemID = "dev.barshelf.system"
        let installDir = WidgetInstallFlow.widgetsInstallDirectory
        guard !WidgetInstallFlow.isInstalled(id: systemID) else {
            throw XCTSkip("run in a fresh disposable home without System installed")
        }
        let systemDestination = try HeadlessInstaller.installDestination(for: systemID, in: installDir)
        let directory = fm.temporaryDirectory.appendingPathComponent("barshelf-onboarding-\(UUID().uuidString)")
        let cwd = fm.currentDirectoryPath
        defer {
            _ = fm.changeCurrentDirectoryPath(cwd)
            try? fm.removeItem(at: directory)
            try? fm.removeItem(at: systemDestination)
        }
        let widgets = directory.appendingPathComponent("widgets")
        try fm.createDirectory(at: widgets, withIntermediateDirectories: true)
        let todaySource = try XCTUnwrap(WidgetInstallFlow.bundledWidgetDirectory(named: "today"))
        try fm.copyItem(at: todaySource, to: widgets.appendingPathComponent("today"))
        guard fm.changeCurrentDirectoryPath(directory.path) else {
            return XCTFail("Could not switch to the Today-only fixture")
        }
        _ = NSApplication.shared

        let appPrefs = AppPrefs(fileURL: directory.appendingPathComponent("app-prefs.json"))
        let permissions = PermissionStore(fileURL: directory.appendingPathComponent("permissions.json"))
        let runtime = WidgetRuntime(appPrefs: appPrefs, permissionStore: permissions,
                                    sharedShelf: SharedShelfPublisher(container: nil))
        defer {
            runtime.prefs.setMenuBarPlacements([todayID: nil, systemID: nil])
            runtime.prefs.setOverride(group: nil, order: nil, for: systemID)
        }
        XCTAssertEqual(runtime.menuBarCandidates.map(\.id), [todayID])
        runtime.updateMenuBarPlacement(for: todayID) {
            $0.enabled = true
            $0.order = 12
        }
        let todayPlacement = runtime.prefs.menuBarPlacements[todayID]
        XCTAssertNil(OnboardingView.systemMenuBarOffer(in: runtime, hostVersion: "0.7.45"))
        let offer = try XCTUnwrap(OnboardingView.systemMenuBarOffer(in: runtime))
        let enhancedUI = Selector(("accessibilitySetValue:forAttribute:"))
        _ = NSApp.perform(enhancedUI, with: NSNumber(value: true), with: "AXEnhancedUserInterface")
        defer { _ = NSApp.perform(enhancedUI, with: NSNumber(value: false), with: "AXEnhancedUserInterface") }
        var openPopup: Bool?
        let host = NSHostingView(rootView: OnboardingView(runtime: runtime, appPrefs: appPrefs, startAt: .menuBar) {
            openPopup = $0
        })
        let window = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 560, height: 560),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }

        XCTAssertTrue(pressButton("Skip Setup", in: host))
        XCTAssertEqual(openPopup, true)
        XCTAssertFalse(WidgetInstallFlow.isInstalled(id: systemID))
        XCTAssertEqual(runtime.menuBarWidgetIDs, [todayID])
        XCTAssertEqual(runtime.prefs.menuBarPlacements[todayID], todayPlacement)

        try fm.createDirectory(at: installDir, withIntermediateDirectories: true)
        try Data().write(to: systemDestination)
        XCTAssertNotNil(OnboardingView.addSystemToMenuBar(offer, in: runtime))
        XCTAssertEqual(runtime.menuBarWidgetIDs, [todayID])
        XCTAssertNotNil(OnboardingView.systemMenuBarOffer(in: runtime))
        try fm.removeItem(at: systemDestination)

        XCTAssertTrue(pressButton("Add System", in: host))
        XCTAssertTrue(WidgetInstallFlow.isInstalled(id: systemID))
        XCTAssertEqual(Set(runtime.menuBarCandidates.map(\.id)), [todayID, systemID])
        XCTAssertEqual(runtime.menuBarWidgetIDs, [todayID, systemID])
        XCTAssertEqual(runtime.prefs.menuBarPlacements[todayID], todayPlacement)
        XCTAssertEqual(runtime.prefs.override(for: systemID)?.group, WidgetRuntime.starterPage)
        XCTAssertFalse(fm.fileExists(atPath: directory.appendingPathComponent("permissions.json").path))

        let model = runtime.cardModel(for: systemID)
        let deadline = Date().addingTimeInterval(5)
        while !runtime.menuBar.drawableEntries.contains(where: { $0.widgetID == systemID }), Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(runtime.menuBar.drawableEntries.contains { $0.widgetID == systemID })
        XCTAssertTrue(OnboardingView.menuBarReading(model.snapshot)?.hasPrefix("CPU ") == true,
                      model.snapshot.error ?? "Expected a live CPU reading")

        runtime.updateMenuBarPlacement(for: systemID) { $0.enabled = false }
        XCTAssertNil(OnboardingView.systemMenuBarOffer(in: runtime))
        XCTAssertEqual(runtime.menuBarWidgetIDs, [todayID])
    }

    /// SwiftUI exposes these nodes to AX by selector.
    @MainActor
    private func pressButton(_ title: String, in host: NSView) -> Bool {
        let children = #selector(NSAccessibilityProtocol.accessibilityChildren)
        let press = #selector(NSAccessibilityButton.accessibilityPerformPress)
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        func find(_ element: Any, depth: Int) -> NSObject? {
            guard depth < 40, let object = element as? NSObject else { return nil }
            for attribute in ["accessibilityLabel", "accessibilityTitle"] {
                let selector = Selector(attribute)
                if object.responds(to: press), object.responds(to: selector),
                   object.perform(selector)?.takeUnretainedValue() as? String == title { return object }
            }
            let descendants = object.responds(to: children)
                ? object.perform(children)?.takeUnretainedValue() as? [Any] ?? []
                : []
            return NSAccessibility.unignoredChildren(from: descendants).lazy
                .compactMap { find($0, depth: depth + 1) }.first
        }
        for _ in 0..<4 {
            _ = host.accessibilityChildren()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if let button = find(host, depth: 0), let action = button.method(for: press) {
                return unsafeBitCast(action, to: Press.self)(button, press)
            }
        }
        return false
    }

    func testClockPermissionDescriptionOnlySummarizesReadOnlyDateArguments() {
        let reading = ExecPermissionText.describe(command: "/bin/date", args: ["+{\"weekday\":\"%A\"}"])
        XCTAssertFalse(reading.contains("weekday"))
        XCTAssertNotEqual(ExecPermissionText.describe(command: "/bin/date", args: ["102402002026"]), reading)
        XCTAssertNotEqual(ExecPermissionText.describe(command: "/tmp/date", args: ["+%A"]), reading)
    }

    func testFoldersMacOSGuardsAreNamedBeforeTheirPrompt() throws {
        XCTAssertNotNil(OnboardingView.protectedFolder(in: try manifest(readPaths: ["~/Downloads"])))
        XCTAssertNotNil(OnboardingView.protectedFolder(in: try manifest(readPaths: ["~/Documents/Notes"])))
        XCTAssertNil(OnboardingView.protectedFolder(in: try manifest(readPaths: ["~/DownloadsArchive"])))
        XCTAssertNil(OnboardingView.protectedFolder(in: try manifest(readPaths: ["/tmp"])))
        XCTAssertNil(OnboardingView.protectedFolder(in: try manifest(readPaths: [])))
    }

    /// The welcome lists every starter's permissions; none comes pre-approved
    /// just by being seeded, and the store stays the only gate.
    func testStartersStillNeedTheirOwnApproval() throws {
        // Today reads BarShelf's own clock and declares nothing to approve.
        let starters = ["recent-files-grid"]
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("barshelf-onboarding-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PermissionStore(fileURL: directory.appendingPathComponent("permissions.json"))
        for name in starters {
            let manifest = try Manifest.decode(from: Data(contentsOf: root
                .appendingPathComponent("widgets/\(name)/widget.json")))
            XCTAssertTrue(PermissionStore.requiresApproval(for: manifest), name)
            XCTAssertEqual(store.status(for: manifest), .pending, name)
        }
    }

    /// The welcome's menu bar step offers to add the bundled System widget
    /// in one click, without a permission prompt: it must stay
    /// permission-free and able to show in the menu bar.
    func testSystemCanBeOfferedForTheMenuBarWithoutAPrompt() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/system/widget.json")))
        XCTAssertFalse(PermissionStore.requiresApproval(for: manifest))
        XCTAssertEqual(manifest.statusItem?.isPromotable, true)
    }

    private func manifest(readPaths: [String]) throws -> Manifest {
        let paths = readPaths.map { "\"\($0)\"" }.joined(separator: ", ")
        return try Manifest.decode(from: Data("""
        { "schemaVersion": 1, "id": "dev.test.folder", "name": "Folder",
          "entry": { "kind": "workflow" },
          "permissions": { "readPaths": [\(paths)] } }
        """.utf8))
    }
}
