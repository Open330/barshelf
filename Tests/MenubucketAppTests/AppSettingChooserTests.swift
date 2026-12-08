import AppKit
import SwiftUI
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

    func testLabelKeyMustNameAnotherTextSetting() {
        let app = Manifest.Setting(key: "id", type: "string", lookup: "app", labelKey: "name")
        let text = Manifest.Setting(key: "name", type: "string")
        XCTAssertEqual(WidgetSettingsView.followedLabelKey(of: app, in: [app, text]), "name")
        XCTAssertNil(WidgetSettingsView.followedLabelKey(of: app, in: [app]), "no such setting")
        XCTAssertNil(WidgetSettingsView.followedLabelKey(of: app, in: [app, Manifest.Setting(key: "name", type: "integer")]))
        let selfLabel = Manifest.Setting(key: "id", type: "string", lookup: "app", labelKey: "id")
        XCTAssertNil(WidgetSettingsView.followedLabelKey(of: selfLabel, in: [selfLabel]))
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
        // A typed name is found by its bundle's file name, as openApp finds it.
        XCTAssertEqual(ChoosableApp.resolve("Calendar")?.bundleID, "com.apple.iCal")
        XCTAssertEqual(ChoosableApp.resolve("Calendar.app")?.bundleID, "com.apple.iCal")
        // `~` is expanded, as a path typed by hand would have it.
        let name = "BarShelfTest-\(UUID().uuidString).app"
        let bundle = URL(fileURLWithPath: ("~/\(name)" as NSString).expandingTildeInPath)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundle) }
        XCTAssertEqual(ActionRouter.applicationURL(for: "~/\(name)")?.path, bundle.path)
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

    /// "since 0.3", "since version 0.3", "as of v0.3", "0.3 버전부터",
    /// "0.3부터", "0.3 이후"; not a time ("since 9:30") or a number in a
    /// sentence ("1.5 MB").
    /// A version here is how BarShelf and its widgets number theirs (0.3,
    /// 0.7.46, 1.2.0); "9.30" is a time.
    static let versionPhrase = #"(?i)\b(since|as of)\s+(version\s+|v)?(0\.\d+(\.\d+)?|\d+\.\d+\.\d+)\b|\b(0\.\d+(\.\d+)?|\d+\.\d+\.\d+)\s*(버전\s*)?(부터|이후)"#

    func testVersionPhrasePattern() throws {
        let pattern = try NSRegularExpression(pattern: Self.versionPhrase)
        func matches(_ text: String) -> Bool {
            pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        for text in ["since 0.3 that means", "Since version 0.3", "as of v1.2.0", "0.3 버전부터", "0.3부터는", "0.7.4 이후"] {
            XCTAssertTrue(matches(text), text)
        }
        for text in ["since 9:30", "since 9.30", "9.30부터", "1.5 MB/s", "Open since the morning"] {
            XCTAssertFalse(matches(text), text)
        }
    }

    /// Widget copy states what a widget does, not since which version.
    func testWidgetCopyHasNoVersionNumbers() throws {
        let widgets = root.appendingPathComponent("widgets")
        let pattern = try NSRegularExpression(pattern: Self.versionPhrase)
        for name in try FileManager.default.contentsOfDirectory(atPath: widgets.path) {
            let url = widgets.appendingPathComponent(name).appendingPathComponent("widget.json")
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            XCTAssertNil(pattern.firstMatch(in: text, range: range), "\(name) names a version in its copy")
        }
    }

    /// Quick Shelf's app label follows the chosen app, named as this Mac
    /// names it, until the person types a name of their own.
    func testUnsetAppLabelFollowsTheChosenApp() throws {
        let manifest = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/quick-shelf/widget.json")))
        let merged: [String: JSONValue] = ["appIdentifier": .string("com.apple.Notes"), "appName": .string("Notes")]
        let names = { (entry: Manifest.Setting, value: String) -> String? in
            entry.looksUpApp && value == "com.apple.Notes" ? "메모" : nil
        }
        XCTAssertEqual(WidgetPrefs.followedLabelDefaults(for: manifest, merged: merged, stored: [:], name: names),
                       ["appName": .string("메모")])
        XCTAssertEqual(WidgetPrefs.followedLabelDefaults(for: manifest, merged: merged, stored: ["appName": .string("")], name: names),
                       ["appName": .string("메모")])
        XCTAssertEqual(WidgetPrefs.followedLabelDefaults(for: manifest, merged: merged, stored: ["appName": .string("Notes")], name: names),
                       ["appName": .string("메모")], "the manifest's default, stored, still follows")
        XCTAssertTrue(WidgetPrefs.followedLabelDefaults(
            for: manifest, merged: merged, stored: ["appName": .string("Jots")], name: names
        ).isEmpty, "a name the person typed stays")
        XCTAssertTrue(WidgetPrefs.followedLabelDefaults(
            for: manifest, merged: ["appIdentifier": .string("dev.example.gone")], stored: [:], name: names
        ).isEmpty, "no app on this Mac: the manifest's default stays")
    }

    /// The folder and website rows follow what they open as the app row
    /// does: the folder as Finder names it, the site's host; a Custom name
    /// replaces it, and settings show no plain "label" field beside them.
    func testQuickShelfFolderAndSiteLabelsFollowWhatTheyOpen() throws {
        let manifest = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/quick-shelf/widget.json")))
        let entries = manifest.settings ?? []
        let folder = try XCTUnwrap(entries.first { $0.key == "folderPath" })
        let site = try XCTUnwrap(entries.first { $0.key == "siteURL" })
        XCTAssertEqual(WidgetSettingsView.followedLabelKey(of: folder, in: entries), "folderName")
        XCTAssertEqual(WidgetSettingsView.followedLabelKey(of: site, in: entries), "siteName")

        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path
        let merged: [String: JSONValue] = [
            "folderPath": .string("~/Downloads"), "siteURL": .string("https://www.example.org/start"),
        ]
        let labels = WidgetPrefs.followedLabelDefaults(for: manifest, merged: merged, stored: [:])
        XCTAssertEqual(labels["siteName"], .string("example.org"))
        // The manifest's own website keeps the manifest's name for it.
        let github = WidgetPrefs.followedLabelDefaults(
            for: manifest, merged: ["siteURL": .string("https://github.com")], stored: [:]
        )
        XCTAssertNil(github["siteName"], "the manifest's “GitHub” stays")
        // Nothing to name a site by: its address, not another site's name.
        let odd = WidgetPrefs.followedLabelDefaults(
            for: manifest, merged: ["siteURL": .string("not a site")], stored: [:]
        )
        XCTAssertEqual(odd["siteName"], .string(""))
        XCTAssertEqual(labels["folderName"], WidgetPrefs.folderName(downloads).map(JSONValue.string),
                       "Finder's name, in the app's language (다운로드)")
        XCTAssertNotNil(labels["folderName"])
        let typed = WidgetPrefs.followedLabelDefaults(
            for: manifest, merged: merged, stored: ["folderName": .string("Inbox"), "siteName": .string("Work")]
        )
        XCTAssertNil(typed["folderName"])
        XCTAssertNil(typed["siteName"])
    }

    func testFollowedNamesForFoldersAndSites() {
        XCTAssertEqual(WidgetPrefs.siteName("https://github.com"), "github.com")
        XCTAssertEqual(WidgetPrefs.siteName("www.apple.com/kr"), "apple.com")
        XCTAssertEqual(WidgetPrefs.siteName("http://intranet"), "intranet")
        XCTAssertEqual(WidgetPrefs.siteName("http://localhost:3000/app"), "localhost:3000")
        XCTAssertNil(WidgetPrefs.siteName(""))
        XCTAssertNil(WidgetPrefs.siteName("not a site"))
        XCTAssertEqual(WidgetPrefs.folderName("/nonexistent-\(UUID().uuidString)/Projects"), "Projects")
        XCTAssertNil(WidgetPrefs.folderName("  "))
        // A system folder in the app's language, whatever the Mac's is.
        XCTAssertEqual(WidgetPrefs.folderName("~/Downloads", language: "ko"), "다운로드")
        XCTAssertEqual(WidgetPrefs.folderName("~/Downloads/", language: "en"), "Downloads")
        XCTAssertEqual(WidgetPrefs.folderName("/Applications", language: "ko"), "응용 프로그램")
        // Only macOS's own folders, at their own places.
        XCTAssertEqual(WidgetPrefs.folderName("/nonexistent-\(UUID().uuidString)/Downloads", language: "ko"), "Downloads")
        XCTAssertEqual(WidgetPrefs.folderName("~/Projects/Downloads", language: "ko"), "Downloads")
        // Script and region variants find the closest table macOS has.
        let simplified = WidgetPrefs.systemFolderNames("zh-Hans")["Downloads"]
        XCTAssertNotNil(simplified)
        XCTAssertEqual(simplified, WidgetPrefs.systemFolderNames("zh_CN")["Downloads"])
        XCTAssertEqual(WidgetPrefs.systemFolderNames("en-KR")["Downloads"], "Downloads")
        // Choosing the folder already set (another spelling of it) is not a new choice.
        XCTAssertEqual(WidgetSettingsView.resolvedFolder("~/Downloads/"),
                       WidgetSettingsView.resolvedFolder(NSHomeDirectory() + "/Downloads"))
        // Only an app chooser, a folder or a plain text setting follows; a
        // place search keeps its own default.
        let place = Manifest.Setting(key: "place", type: "string", lookup: "place", labelKey: "name")
        XCTAssertNil(WidgetSettingsView.followedLabelKey(of: place, in: [place, Manifest.Setting(key: "name", type: "string")]))
        let count = Manifest.Setting(key: "n", type: "integer", labelKey: "name")
        XCTAssertNil(WidgetSettingsView.followedLabelKey(of: count, in: [count, Manifest.Setting(key: "name", type: "string")]))
    }

    /// "Custom name" is empty while the label only follows the app,
    /// including the app name choosing an app used to store.
    func testCustomNameIsEmptyWhileTheLabelFollowsTheApp() {
        XCTAssertEqual(ChoosableApp.customName(stored: nil, defaultLabel: "Notes", appName: "메모"), "")
        XCTAssertEqual(ChoosableApp.customName(stored: "Notes", defaultLabel: "Notes", appName: "메모"), "")
        XCTAssertEqual(ChoosableApp.customName(stored: "Safari", defaultLabel: "Notes", appName: "Safari"), "")
        XCTAssertEqual(ChoosableApp.customName(stored: "Jots", defaultLabel: "Notes", appName: "메모"), "Jots")
    }

    /// The city prompt says "Open Settings…" wherever it fits (a card or
    /// onboarding alike) and "Settings…" only when the width runs out.
    func testCityPromptSettingsButtonLabelFollowsWidthNotPlace() {
        XCTAssertEqual(CityPromptView.settingsTitle(short: true), String(localized: "Settings…"))
        XCTAssertEqual(CityPromptView.settingsTitle(short: false), String(localized: "Open Settings…"))
    }

    /// A half-width card at Large text (the prompt is 166 pt wide there):
    /// "Keep Seoul" and the way to Settings share one row, as the shorter
    /// "Keep 서울" does, instead of Settings dropping to its own line and
    /// the card growing (285 pt before, 247 pt now). Only the button row
    /// differs between the two.
    @MainActor
    func testCityPromptKeepsBothChoicesOnOneRowAtHalfWidthLargeText() {
        func height(_ place: String, width: CGFloat) -> CGFloat {
            let prompt = CityPromptView(widgetName: "Weather", defaultPlace: place, defaultIsLocal: true,
                                        choose: { _ in }, keepDefault: {}, openSettings: {})
                .environment(\.cardTextSize, .large)
                .frame(width: width)
            let host = NSHostingView(rootView: prompt)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }
        XCTAssertEqual(height("Seoul", width: 166), height("서울", width: 166))
    }

    /// The symbol-only Settings button is still a 24 pt target or more,
    /// at the default text size and at Large.
    @MainActor
    func testTheSettingsSymbolIsAtLeastA24PointTarget() {
        for size in [AppPreferences.CardTextSize?.none, .large] {
            let host = NSHostingView(rootView: CityPromptView.settingsSymbolButton(action: {})
                .controlSize(.small)
                .environment(\.cardTextSize, size))
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThanOrEqual(host.fittingSize.width, 24, "\(String(describing: size))")
            XCTAssertGreaterThanOrEqual(host.fittingSize.height, 24, "\(String(describing: size))")
        }
    }

    /// A typed custom name is judged only when it commits: kept as typed
    /// (trimmed) unless it is nothing, the default or the app's own name.
    func testCustomNameCommitKeepsWhatWasTyped() {
        func commit(_ text: String) -> String? {
            ChoosableApp.committedCustomName(text, defaultLabel: "Notes", appName: "Safari")
        }
        XCTAssertEqual(commit("Safari Work"), "Safari Work")
        XCTAssertEqual(commit("Notes (work)"), "Notes (work)")
        XCTAssertEqual(commit(" 메모장 "), "메모장")
        XCTAssertNil(commit("Safari"))
        XCTAssertNil(commit("Notes"))
        XCTAssertNil(commit("   "))
    }
}
