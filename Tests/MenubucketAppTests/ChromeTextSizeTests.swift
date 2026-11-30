import XCTest
import MenubucketCore
@testable import MenubucketApp

/// The popup's chrome follows the card text size, a step gentler; the
/// pinned waiting outline fills its card; Weather's default is offered as
/// the person's own only where it has a local name.
final class ChromeTextSizeTests: XCTestCase {
    func testChromeGrowsWithTheCardsButLess() {
        XCTAssertEqual(Typography.chromeScale(nil), 1)
        XCTAssertEqual(Typography.chromeScale(.standard), 1)
        var previous: CGFloat = 1
        for size in [AppPreferences.CardTextSize.large, .extraLarge] {
            let chrome = Typography.chromeScale(size)
            XCTAssertGreaterThan(chrome, previous, "\(size)")
            XCTAssertLessThan(chrome, Typography.cardScale(size), "the chrome stays a step under the cards: \(size)")
            previous = chrome
        }
        // The cap: the header still fits one line at the popup's width.
        XCTAssertLessThanOrEqual(Typography.chromeScale(.extraLarge), 1.3)
    }

    func testPinnedWaitingOutlineFillsItsRoom() {
        XCTAssertEqual(CardSkeleton.lines(filling: 0), 3)
        let xl = RootView.pinnedCardHeight(textSize: .extraLarge, count: 1, popupHeight: 640)
        let standard = RootView.pinnedCardHeight(textSize: .standard, count: 1, popupHeight: 640)
        XCTAssertGreaterThan(
            CardSkeleton.lines(filling: xl * WidgetCardView.waitingFillShare),
            CardSkeleton.lines(filling: standard * WidgetCardView.waitingFillShare)
        )
    }

    /// "Keep 서울" on a Korean Mac; elsewhere the default is named as the
    /// widget's default, not offered as the person's city.
    func testDefaultCityIsLocalOnlyWhereItHasALocalName() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let weather = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/weather/widget.json")))
        XCTAssertFalse(try XCTUnwrap(weather.localization(for: "ko")).placeDisplayDefaults(of: weather).isEmpty)
        XCTAssertTrue(weather.localization(for: "en")?.placeDisplayDefaults(of: weather).isEmpty ?? true)
    }

    /// The dots grow with the chrome, so the count takes over sooner.
    func testPageCountFollowsTheScaledDots() {
        let pages = 8
        XCTAssertFalse(RootView.showsPageCount(pageCount: pages, scale: Typography.chromeScale(.standard)))
        XCTAssertTrue(RootView.showsPageCount(pageCount: pages, scale: Typography.chromeScale(.large)))
        XCTAssertTrue(RootView.showsPageCount(pageCount: pages, scale: Typography.chromeScale(.extraLarge)))
        XCTAssertFalse(RootView.showsPageCount(pageCount: 6, scale: Typography.chromeScale(.extraLarge)))
    }

    private func manifest(_ json: String) throws -> Manifest {
        try Manifest.decode(from: Data(json.utf8))
    }

    /// Only the place setting's own default, translated to a different,
    /// non-empty name, counts as local.
    @MainActor
    func testLocalNameIsThePlaceDefaultsOwnTranslation() throws {
        let place = #"{"key":"place","type":"string","lookup":"place","default":"Seoul"},{"key":"lat","type":"string"},{"key":"lon","type":"string"}"#
        let translated = try manifest(#"{"schemaVersion":1,"id":"a","name":"a","entry":{"kind":"workflow"},"settings":[\#(place)],"localizations":{"ko":{"Seoul":"서울"}}}"#)
        XCTAssertTrue(WidgetRuntime.placeHasLocalName(translated, localization: translated.localization(for: "ko")))
        XCTAssertFalse(WidgetRuntime.placeHasLocalName(translated, localization: translated.localization(for: "en")))
        let same = try manifest(#"{"schemaVersion":1,"id":"b","name":"b","entry":{"kind":"workflow"},"settings":[\#(place)],"localizations":{"de":{"Seoul":"Seoul"}}}"#)
        XCTAssertFalse(WidgetRuntime.placeHasLocalName(same, localization: same.localization(for: "de")), "a 'translation' that is the default is not a local name")
        let other = try manifest(#"{"schemaVersion":1,"id":"c","name":"c","entry":{"kind":"workflow"},"settings":[\#(place),{"key":"label","type":"string","default":"Home"}],"localizations":{"ko":{"Home":"집"}}}"#)
        XCTAssertFalse(WidgetRuntime.placeHasLocalName(other, localization: other.localization(for: "ko")), "another setting's translation does not count")
    }

    /// Coordinates set by hand answer the card's city question once they
    /// form a valid pair.
    @MainActor
    func testCoordinatesOnlySaveAnswersTheCityQuestion() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let settings = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/weather/widget.json"))).settings ?? []
        let both: [String: JSONValue] = ["lat": .string("52.52"), "lon": .string("13.41")]
        XCTAssertTrue(WidgetSettingsView.answersPlacePrompt(patch: ["lat": .some(.string("52.52"))], values: both, settings: settings))
        XCTAssertFalse(WidgetSettingsView.answersPlacePrompt(patch: ["unit": .some(.string("fahrenheit"))], values: both, settings: settings),
                       "another setting is not an answer")
        XCTAssertFalse(WidgetSettingsView.answersPlacePrompt(patch: ["lat": .some(.string("95"))], values: ["lat": .string("95"), "lon": .string("13")], settings: settings),
                       "an impossible latitude is not a location")
        XCTAssertFalse(WidgetSettingsView.answersPlacePrompt(patch: ["lat": .some(.string("52.5"))], values: ["lat": .string("52.5")], settings: settings),
                       "half a pair is not a location")
    }
}
