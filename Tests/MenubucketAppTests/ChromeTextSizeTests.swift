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

    /// A card's title never breaks inside a word: one line, a little
    /// smaller at larger sizes, then truncated.
    func testCardTitlesStayOnOneLine() {
        XCTAssertEqual(WidgetCardView.titleLineLimit, 1)
        XCTAssertEqual(WidgetCardView.titleMinimumScale(.standard), 1)
        XCTAssertLessThan(WidgetCardView.titleMinimumScale(.large), 1)
        XCTAssertLessThan(WidgetCardView.titleMinimumScale(.extraLarge), 1)
    }

    /// The header's "2/12" and the page dots never show together.
    func testPageCountAndDotsAreExclusive() {
        for size in AppPreferences.CardTextSize.allCases {
            let scale = Typography.chromeScale(size)
            for pages in 1...14 {
                let count = RootView.showsPageCount(pageCount: pages, scale: scale)
                let dots = RootView.showsPageDots(pageCount: pages, scale: scale)
                XCTAssertFalse(count && dots, "\(pages) pages at \(size)")
                if pages > 1 { XCTAssertTrue(count || dots, "\(pages) pages at \(size) show where you are") }
            }
        }
    }

    private func node(_ json: String) throws -> UINode {
        try JSONDecoder().decode(UINode.self, from: Data(json.utf8))
    }

    /// Rows with a label, a spacer and a value may wrap at a larger size;
    /// a leading mark stays beside them. Columns and Default never wrap.
    @MainActor
    func testWhichRowsMayWrap() throws {
        let row = try node(#"{"type":"hstack","children":[{"type":"image","source":{"kind":"sfSymbol","name":"circle"}},{"type":"text","text":"Pay rent"},{"type":"spacer"},{"type":"text","text":"Overdue · Nov 28"}]}"#)
        XCTAssertNil(NodeView.rowSplit(row, textSize: .standard))
        let split = try XCTUnwrap(NodeView.rowSplit(row, textSize: .extraLarge))
        XCTAssertEqual(split.mark.map(\.type), ["image"])
        XCTAssertEqual(split.leading.map(\.text), ["Pay rent"])
        XCTAssertEqual(split.trailing.map(\.text), ["Overdue · Nov 28"])
        let plain = try node(#"{"type":"hstack","children":[{"type":"text","text":"CPU"},{"type":"spacer"},{"type":"text","text":"42%"}]}"#)
        XCTAssertEqual(NodeView.rowSplit(plain, textSize: .large)?.mark.count, 0)
        let columns = try node(#"{"type":"hstack","children":[{"type":"vstack","children":[{"type":"text","text":"Tue"}]},{"type":"spacer"},{"type":"vstack","children":[{"type":"text","text":"Wed"}]}]}"#)
        XCTAssertNil(NodeView.rowSplit(columns, textSize: .extraLarge))
        XCTAssertTrue(NodeView.rowAlwaysStacks(.extraLarge))
        XCTAssertFalse(NodeView.rowAlwaysStacks(.large))
    }
}
