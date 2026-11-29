import AppKit
import XCTest
import MenubucketCore
@testable import MenubucketApp

/// When a place widget asks for its city, against a real runtime. Requires
/// a disposable Foundation home (CFFIXED_USER_HOME=…/barshelf-quality-home-*).
@MainActor
final class PlacePromptRuntimeTests: XCTestCase {
    private func disposableHome() throws {
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              home.contains("barshelf-quality-home-"),
              WidgetRuntime.applicationSupportDirectory.resolvingSymlinksInPath().path.hasPrefix(
                URL(fileURLWithPath: home).resolvingSymlinksInPath().path + "/") else {
            throw XCTSkip("run with CFFIXED_USER_HOME set to a disposable barshelf-quality-home-* directory")
        }
        _ = NSApplication.shared
    }

    /// A workflow widget that opts in to the place search.
    private func install(_ id: String) throws -> URL {
        let directory = WidgetRuntime.userWidgetsRoot.appendingPathComponent(id)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(#"""
        {"schemaVersion":1,"id":"\#(id)","name":"Place fixture","entry":{"kind":"workflow"},
         "permissions":{"network":["api.open-meteo.com"]},
         "settings":[{"key":"place","type":"string","lookup":"place","default":"Seoul"},
                     {"key":"lat","type":"string","default":"37.57"},{"key":"lon","type":"string","default":"126.98"}]}
        """#.utf8).write(to: directory.appendingPathComponent("widget.json"))
        try Data(#"{"schemaVersion":1,"kind":"workflow","sources":{},"view":{"type":"text","text":"${settings.place}"}}"#.utf8)
            .write(to: directory.appendingPathComponent("workflow.json"))
        return directory
    }

    private func makeRuntime(_ name: String) -> WidgetRuntime {
        WidgetRuntime(appPrefs: AppPrefs(fileURL: WidgetRuntime.applicationSupportDirectory
            .appendingPathComponent("\(name)-app-prefs.json")))
    }

    /// Installed while the app runs: asked. Already there at launch: not.
    /// Removed: the question goes with it.
    func testANewInstallAsksAndOneFoundAtLaunchDoesNot() throws {
        try disposableHome()
        let id = "dev.test.place-new-\(UUID().uuidString.prefix(8).lowercased())"
        let runtime = makeRuntime("place-new")
        runtime.loadWidgets()
        let directory = try install(id)
        defer { try? FileManager.default.removeItem(at: directory) }
        runtime.loadWidgets()
        XCTAssertTrue(runtime.prefs.needsPlace(id), "a later load finds it as a new install")
        XCTAssertEqual(runtime.defaultPlaceName(for: try XCTUnwrap(runtime.widgets.first { $0.id == id })), "Seoul")

        runtime.prefs.removeAllState(for: id)
        XCTAssertFalse(runtime.prefs.needsPlace(id), "removing the widget drops its question")

        // A second app instance discovering it at launch does not ask.
        let relaunched = makeRuntime("place-relaunch")
        relaunched.loadWidgets()
        XCTAssertFalse(relaunched.prefs.needsPlace(id))
    }

    /// Coordinates carried over without a name: no question, and the
    /// default's name is not offered to keep.
    func testCarriedOverCoordinatesAreNotQuestionedOrRenamed() throws {
        try disposableHome()
        let id = "dev.test.place-coords-\(UUID().uuidString.prefix(8).lowercased())"
        let runtime = makeRuntime("place-coords")
        runtime.loadWidgets()
        runtime.prefs.setSettings(widgetID: id, ["lat": .string("52.52"), "lon": .string("13.41")])
        let directory = try install(id)
        defer {
            try? FileManager.default.removeItem(at: directory)
            runtime.prefs.removeAllState(for: id)
        }
        runtime.loadWidgets()
        XCTAssertFalse(runtime.prefs.needsPlace(id))
        XCTAssertNil(runtime.defaultPlaceName(for: try XCTUnwrap(runtime.widgets.first { $0.id == id })))
    }

    /// The city question holds back an undecided permission, never a
    /// decision: answered (kept), the request is there to deny, and the
    /// denial stands.
    func testPendingThenSettledThenDenied() throws {
        try disposableHome()
        let id = "dev.test.place-deny-\(UUID().uuidString.prefix(8).lowercased())"
        let runtime = makeRuntime("place-deny")
        runtime.loadWidgets()
        let directory = try install(id)
        defer {
            try? FileManager.default.removeItem(at: directory)
            runtime.prefs.removeAllState(for: id)
        }
        runtime.loadWidgets()
        let widget = try XCTUnwrap(runtime.widgets.first { $0.id == id })
        XCTAssertTrue(runtime.prefs.needsPlace(id))
        XCTAssertEqual(runtime.permissionStore.status(for: widget.manifest), .pending)

        runtime.keepDefaultPlace(for: id)
        XCTAssertFalse(runtime.prefs.needsPlace(id))
        runtime.denyPermissions(widgetID: id)
        XCTAssertEqual(runtime.permissionStore.status(for: widget.manifest), .denied)
        XCTAssertTrue(runtime.prefs.settings(for: id).isEmpty, "keeping the default stores nothing")
    }
}
