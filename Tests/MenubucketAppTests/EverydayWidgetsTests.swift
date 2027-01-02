import XCTest
@testable import MenubucketApp
import MenubucketCore

/// What setup offers for the top of the popup, and what its button does.
final class EverydayWidgetsTests: XCTestCase {
    @MainActor
    func testAddingPutsThemAboveTheStartersAndAllowsOnlyWhatWasListed() throws {
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              URL(fileURLWithPath: home).lastPathComponent.hasPrefix("barshelf-quality-home-")
        else { throw XCTSkip("run with CFFIXED_USER_HOME set to a disposable barshelf-quality-home-* directory") }
        let ids = ["dev.barshelf.next-meeting", "dev.barshelf.downloads-new", "dev.barshelf.weather"]
        let installed = WidgetInstallFlow.widgetsInstallDirectory
        guard !ids.contains(where: { WidgetInstallFlow.isInstalled(id: $0) }) else { throw XCTSkip("already installed") }
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: installed.path)) ?? [])
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("barshelf-everyday-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: installed.path)) ?? [] where !before.contains(name) {
                try? FileManager.default.removeItem(at: installed.appendingPathComponent(name))
            }
            try? FileManager.default.removeItem(at: scratch)
        }
        _ = NSApplication.shared
        let store = PermissionStore(fileURL: scratch.appendingPathComponent("permissions.json"))
        let runtime = WidgetRuntime(
            appPrefs: AppPrefs(fileURL: scratch.appendingPathComponent("app-prefs.json")),
            permissionStore: store, sharedShelf: SharedShelfPublisher(container: nil)
        )
        let today = EverydayWidgets.todayID
        defer { (ids + [today]).forEach { runtime.prefs.setOverride(group: nil, order: nil, for: $0) } }

        let offered = EverydayWidgets.missing()
        XCTAssertEqual(offered.map(\.id), ids)
        // A test run is not the signed app: nothing may be allowed by its button.
        XCTAssertTrue(offered.allSatisfy { $0.allows == nil })
        for item in offered {
            XCTAssertNotNil(InstallConsent.lines(
                for: item.candidate.manifest, workflow: nil, isBundled: true, isInstalled: false
            ), item.id)
        }

        let listed = InstallConsent.Shown(permissions: offered[0].candidate.manifest.permissions, phrases: ["x"])
        let meeting = EverydayWidgets.Item(
            widget: offered[0].widget, candidate: offered[0].candidate, allows: listed, order: offered[0].order
        )
        XCTAssertEqual(EverydayWidgets.add([meeting, offered[1]], to: runtime), [])

        XCTAssertEqual(EverydayWidgets.missing().map(\.id), [ids[2]], "one left out is still offered")
        XCTAssertEqual(store.status(for: offered[0].candidate.manifest), .approved)
        XCTAssertEqual(store.status(for: offered[1].candidate.manifest), .pending)
        for item in [offered[0], offered[1]] {
            let place = runtime.prefs.override(for: item.id)
            XCTAssertEqual(place?.group, WidgetRuntime.starterPage)
            XCTAssertLessThan(try XCTUnwrap(place?.order), 0, "above the starters, which start at 0")
        }

        runtime.prefs.setOverride(group: WidgetRuntime.starterPage, order: 0, for: today)
        XCTAssertEqual(EverydayWidgets.add([offered[2]], to: runtime), [])
        XCTAssertEqual(runtime.prefs.override(for: ids[2])?.size, "S")
        XCTAssertEqual(runtime.prefs.override(for: today)?.size, "S", "the two share a row")
    }
}
