import AppKit
import XCTest
import MenubucketCore
@testable import MenubucketApp

/// The app chooser behind a `lookup: "app"` setting (Quick Shelf's
/// Favorite app), and the copy fixes that came with it.
@MainActor
final class AppSettingChooserTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testQuickShelfFavoriteAppIsChosenNotTyped() throws {
        let manifest = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/quick-shelf/widget.json")))
        let app = try XCTUnwrap(manifest.settings?.first { $0.key == "appIdentifier" })
        XCTAssertTrue(app.looksUpApp)
        XCTAssertEqual(app.labelKey, "appName")
        XCTAssertNil(app.hint, "no “an ID like com.apple.Notes” help text")
        XCTAssertTrue(manifest.settings?.contains { $0.key == "appName" } == true)
    }

    func testLookupAppNeedsATextSetting() {
        XCTAssertTrue(Manifest.Setting(key: "a", type: "string", lookup: "app").looksUpApp)
        XCTAssertTrue(Manifest.Setting(key: "a", lookup: "app").looksUpApp)
        XCTAssertFalse(Manifest.Setting(key: "a", type: "enum", lookup: "app").looksUpApp)
        XCTAssertFalse(Manifest.Setting(key: "a", type: "string", lookup: "place").looksUpApp)
    }

    /// The stored value may be a bundle ID (what the chooser stores), an
    /// .app path, or a name typed before the chooser existed.
    func testResolvesEveryFormTheSettingHeld() throws {
        let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let finder = try XCTUnwrap(ChoosableApp(url: finderURL))
        XCTAssertEqual(finder.bundleID, "com.apple.finder")
        XCTAssertEqual(ChoosableApp.resolve("com.apple.finder")?.bundleID, "com.apple.finder")
        XCTAssertEqual(ChoosableApp.resolve(finderURL.path)?.bundleID, "com.apple.finder")
        XCTAssertEqual(ChoosableApp.resolve("finder", among: [finder])?.bundleID, "com.apple.finder")
        XCTAssertNil(ChoosableApp.resolve(""))
        XCTAssertNil(ChoosableApp.resolve("dev.barshelf.no-such-app-\(UUID().uuidString)"))
        XCTAssertNil(ChoosableApp.resolve("/nonexistent/Nothing.app"))
    }

    func testInstalledAppsAreUniqueAndSorted() {
        let apps = ChoosableApp.installed(in: [URL(fileURLWithPath: "/System/Applications")])
        XCTAssertFalse(apps.isEmpty)
        XCTAssertEqual(Set(apps.map(\.bundleID)).count, apps.count)
        XCTAssertEqual(apps.map(\.name), apps.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    /// Inside a card the place search names the service, never a host a
    /// narrow column breaks at its hyphen ("open- / meteo.com").
    func testCardDisclosureNamesTheServiceUnbreakably() {
        let card = PlaceSearchField.disclosure(inCard: true)
        XCTAssertFalse(card.contains(PlaceSearch.host))
        XCTAssertTrue(card.contains("Open\u{2011}Meteo"))
        XCTAssertTrue(PlaceSearchField.disclosure(inCard: false).contains(PlaceSearch.host))
    }

    /// Widget copy states what a widget does, not since which version.
    func testWidgetCopyHasNoVersionNumbers() throws {
        let widgets = root.appendingPathComponent("widgets")
        let pattern = try NSRegularExpression(pattern: #"(?i)\b(since|as of) v?\d+\.\d+|\d+\.\d+부터"#)
        for name in try FileManager.default.contentsOfDirectory(atPath: widgets.path) {
            let url = widgets.appendingPathComponent(name).appendingPathComponent("widget.json")
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            XCTAssertNil(pattern.firstMatch(in: text, range: range), "\(name) names a version in its copy")
        }
    }
}
