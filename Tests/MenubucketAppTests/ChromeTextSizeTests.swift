import SwiftUI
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
        // Shrunk, a title stays above the size below it.
        XCTAssertGreaterThan(Typography.cardScale(.large) * WidgetCardView.titleMinimumScale(.large), Typography.cardScale(.standard))
        XCTAssertGreaterThan(Typography.cardScale(.extraLarge) * WidgetCardView.titleMinimumScale(.extraLarge), Typography.cardScale(.large))
    }

    /// Two copies whose names differ only at the end, cut the same in a
    /// narrow card: the tooltip tells them apart.
    func testTruncatedTitlesNameThemselvesInTheTooltip() {
        let first = "Weather at the office in Gangnam-gu, Seoul (copy 1)"
        let second = "Weather at the office in Gangnam-gu, Seoul (copy 2)"
        let a = WidgetCardView.titleHelp(first, draggable: true)
        let b = WidgetCardView.titleHelp(second, draggable: true)
        XCTAssertTrue(a.contains(first))
        XCTAssertTrue(b.contains(second))
        XCTAssertNotEqual(a, b)
        XCTAssertGreaterThan(a.count, first.count, "and still says the title drags")
        XCTAssertEqual(WidgetCardView.titleHelp(first, draggable: false), first)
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

    /// The footer counts toward the popup's height exactly when it is laid
    /// out; with too many pages for dots, the dots come back over the cards
    /// while a card can be moved, so every page stays a drop target.
    func testEveryPageIsADropTargetWhileMoving() {
        for size in AppPreferences.CardTextSize.allCases {
            let scale = Typography.chromeScale(size)
            for pages in 1...14 {
                XCTAssertEqual(RootView.showsFooter(pageCount: pages, scale: scale),
                               RootView.showsPageDots(pageCount: pages, scale: scale))
                for (editing, dragging) in [(true, false), (false, true)] {
                    let footer = RootView.showsFooter(pageCount: pages, scale: scale)
                    let strip = RootView.showsDropStrip(pageCount: pages, scale: scale, isEditing: editing, isDragging: dragging)
                    XCTAssertFalse(footer && strip, "\(pages) at \(size): one row of dots")
                    if pages > 1 { XCTAssertTrue(footer || strip, "\(pages) at \(size): dots to drop on") }
                }
                XCTAssertFalse(RootView.showsDropStrip(pageCount: pages, scale: scale, isEditing: false, isDragging: false),
                               "at rest the header's count is enough")
            }
        }
    }

    /// A drag ends on a drop, or once the button is found up (dropped
    /// outside, or cancelled).
    @MainActor
    func testCardDragEndsWithTheMouseButton() {
        let session = CardDragSession()
        var down = true
        session.buttonIsDown = { down }
        session.begin()
        XCTAssertTrue(session.isActive)
        session.check()
        XCTAssertTrue(session.isActive, "still held")
        down = false
        session.check()
        XCTAssertFalse(session.isActive)
        session.begin()
        session.end()
        XCTAssertFalse(session.isActive)
    }

    /// A row of only buttons and spacers is an action row at every size,
    /// and stacks its buttons where its spacers put them.
    func testActionRowsAndWhereTheirButtonsStack() throws {
        let both = try node(#"{"type":"hstack","children":[{"type":"spacer"},{"type":"button","title":"Reminders","action":{"type":"refresh"}},{"type":"button","title":"Try Again","action":{"type":"refresh"}},{"type":"spacer"}]}"#)
        XCTAssertEqual(NodeView.actionRow(both), .center)
        let after = try node(#"{"type":"hstack","children":[{"type":"spacer"},{"type":"button","title":"Open","action":{"type":"refresh"}}]}"#)
        XCTAssertEqual(NodeView.actionRow(after), .trailing)
        let alone = try node(#"{"type":"hstack","children":[{"type":"button","title":"Open","action":{"type":"refresh"}}]}"#)
        XCTAssertEqual(NodeView.actionRow(alone), .leading)
        let labelled = try node(#"{"type":"hstack","children":[{"type":"text","text":"Connected"},{"type":"spacer"},{"type":"button","title":"Reconnect now","action":{"type":"refresh"}}]}"#)
        XCTAssertNil(NodeView.actionRow(labelled))
        let spacers = try node(#"{"type":"hstack","children":[{"type":"spacer"}]}"#)
        XCTAssertNil(NodeView.actionRow(spacers))
    }

    /// Two buttons that do not fit side by side stack, each whole; ones
    /// that fit share the line at every size.
    @MainActor
    func testActionRowStacksOnlyWhenNarrow() throws {
        let row = try node(#"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"spacer"},{"type":"button","title":"Reminders","icon":"checklist","action":{"type":"refresh"}},{"type":"button","title":"Try Again","icon":"arrow.clockwise","action":{"type":"refresh"}},{"type":"spacer"}]}]}"#)
        let single = try node(#"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"spacer"},{"type":"button","title":"Try Again","icon":"arrow.clockwise","action":{"type":"refresh"}},{"type":"spacer"}]}]}"#)
        for size in AppPreferences.CardTextSize.allCases {
            let oneLine = height(single, width: 300, size: size)
            XCTAssertEqual(height(row, width: 300, size: size), oneLine, accuracy: 1, "side by side at \(size)")
            XCTAssertGreaterThan(height(row, width: 120, size: size), oneLine * 1.7, "stacked when narrow at \(size)")
        }
    }

    /// Which rows get the word-safe treatment, and how they split.
    func testRowsBesideAnActionSplitAtTheirSpacer() throws {
        let button = try XCTUnwrap(NodeView.actionSplit(node(#"{"type":"hstack","children":[{"type":"text","text":"Connected to the office network"},{"type":"spacer"},{"type":"button","title":"Reconnect now","action":{"type":"refresh"}}]}"#)))
        XCTAssertEqual(button.leading.map(\.text), ["Connected to the office network"])
        XCTAssertEqual(button.trailing.map(\.title), ["Reconnect now"])
        XCTAssertEqual(button.wrapping.map(\.type), ["text"])
        XCTAssertEqual(button.whole.map(\.type), ["spacer", "button"])
        let tappable = try XCTUnwrap(NodeView.actionSplit(node(#"{"type":"hstack","action":{"type":"refresh"},"children":[{"type":"image","source":{"kind":"sfSymbol","name":"doc"}},{"type":"text","text":"Quarterly report.pdf"},{"type":"spacer"},{"type":"text","text":"2.4 MB"}]}"#)))
        XCTAssertEqual(tappable.mark.map(\.type), ["image"])
        XCTAssertEqual(tappable.leading.map(\.text), ["Quarterly report.pdf"])
        XCTAssertEqual(tappable.trailing.map(\.text), ["2.4 MB"])
        let noSpacer = try XCTUnwrap(NodeView.actionSplit(node(#"{"type":"hstack","children":[{"type":"text","text":"Locked"},{"type":"button","title":"Unlock","action":{"type":"refresh"}}]}"#)))
        XCTAssertEqual(noSpacer.trailing.map(\.title), ["Unlock"])
        XCTAssertEqual(noSpacer.whole.count, 0)
        // A plain row (rowSplit's), a row of only actions, and a row with
        // a nested stack keep their own handling.
        for json in [
            #"{"type":"hstack","children":[{"type":"text","text":"CPU"},{"type":"spacer"},{"type":"text","text":"42%"}]}"#,
            #"{"type":"hstack","children":[{"type":"spacer"},{"type":"button","title":"Open","action":{"type":"refresh"}}]}"#,
            #"{"type":"hstack","action":{"type":"refresh"},"children":[{"type":"image","source":{"kind":"sfSymbol","name":"doc"}},{"type":"vstack","children":[{"type":"text","text":"a"}]},{"type":"text","text":"b"}]}"#,
        ] {
            XCTAssertNil(NodeView.actionSplit(try node(json)), json)
        }
    }

    func testWordsOfAText() throws {
        XCTAssertEqual(WordSafeText.words("Quarterly  report.pdf\n"), ["Quarterly", "report.pdf"])
        XCTAssertEqual(WordSafeText.words("사무실 네트워크에 연결됨"), ["사무실", "네트워크에", "연결됨"])
        XCTAssertEqual(WordSafeText.probe(for: try node(#"{"type":"text","text":"Battery"}"#))?.text, "Battery",
                       "a single word stays whole too")
        XCTAssertNil(WordSafeText.probe(for: try node(#"{"type":"text","text":" "}"#)))
    }

    /// Offered less than its widest word, a word-safe text takes the
    /// word's width rather than cutting it.
    @MainActor
    func testWordSafeTextNeverGoesUnderItsLongestWord() throws {
        let text = try node(#"{"type":"text","text":"Connected to the office network"}"#)
        let probe = try XCTUnwrap(WordSafeText.probe(for: text))
        XCTAssertEqual(probe.text, "Connected\nto\nthe\noffice\nnetwork")
        func width(_ view: some View, proposed: CGFloat) -> CGFloat {
            NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: proposed, height: 1000)).width
        }
        let word = width(NodeView(node: probe).fixedSize(), proposed: 1000)
        let safe = WordSafeText {
            NodeView(node: probe).fixedSize().hidden()
            NodeView(node: text)
        }
        XCTAssertGreaterThan(word, 20)
        XCTAssertEqual(width(safe, proposed: 10), word, accuracy: 1)
        XCTAssertEqual(width(safe, proposed: word + 30), word + 30, accuracy: 1)
    }

    /// A label beside an action stays one line when wide; narrow, it is
    /// taller (wrapped between words or stacked), never cut mid-word.
    @MainActor
    func testRowBesideAnActionStacksOnlyWhenNarrow() throws {
        let row = try node(#"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"text","text":"Connected to the office network"},{"type":"spacer"},{"type":"button","title":"Reconnect now","action":{"type":"refresh"}}]}]}"#)
        let button = try node(#"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"spacer"},{"type":"button","title":"Reconnect now","action":{"type":"refresh"}}]}]}"#)
        for size in AppPreferences.CardTextSize.allCases {
            let oneLine = height(button, width: 600, size: size)
            XCTAssertEqual(height(row, width: 600, size: size), oneLine, accuracy: 1, "one line when wide at \(size)")
            XCTAssertGreaterThan(height(row, width: 140, size: size), oneLine * 1.5, "taller when narrow at \(size)")
        }
    }

    /// An error state's detail line is centred under its placeholder.
    func testAStackOpeningWithAPlaceholderIsCentred() throws {
        XCTAssertTrue(NodeView.centresUnderPlaceholder(try node(#"{"type":"vstack","children":[{"type":"empty","title":"Timed out"},{"type":"text","text":"Took longer than 20 seconds."}]}"#)))
        XCTAssertFalse(NodeView.centresUnderPlaceholder(try node(#"{"type":"vstack","children":[{"type":"text","text":"a"},{"type":"empty","title":"b"}]}"#)))
    }

    @MainActor
    private func height(_ node: UINode, width: CGFloat, size: AppPreferences.CardTextSize) -> CGFloat {
        NSHostingView(rootView: ViewTreeRenderer(node: node)
            .environment(\.cardTextSize, size)
            .frame(width: width)).fittingSize.height
    }

    /// An image's `height` is a symbol box; nonsense is ignored.
    func testSymbolBoxHeightIgnoresInvalidValues() {
        XCTAssertEqual(NodeView.symbolBoxHeight(18), 18)
        for bad in [0, -4, .nan, .infinity, 500] as [Double] {
            XCTAssertNil(NodeView.symbolBoxHeight(bad), "\(bad)")
        }
        XCTAssertNil(NodeView.symbolBoxHeight(nil))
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
    }

    /// Third-party rows that do something, or were laid out on purpose,
    /// keep their layout at every size.
    @MainActor
    func testInteractiveAndArrangedRowsKeepTheirLayout() throws {
        let fixtures = [
            // text … button
            #"{"type":"hstack","children":[{"type":"text","text":"VPN"},{"type":"spacer"},{"type":"text","text":"On"},{"type":"button","title":"Off","action":{"type":"refresh"}}]}"#,
            // a tappable row
            #"{"type":"hstack","action":{"type":"refresh"},"children":[{"type":"text","text":"Report.pdf"},{"type":"spacer"},{"type":"text","text":"2 MB"}]}"#,
            // a tappable part
            #"{"type":"hstack","children":[{"type":"text","text":"Report.pdf"},{"type":"spacer"},{"type":"text","text":"Open","action":{"type":"refresh"}}]}"#,
            // a draggable row
            #"{"type":"hstack","drag":{"filePath":"/tmp/a"},"children":[{"type":"text","text":"a"},{"type":"spacer"},{"type":"text","text":"b"}]}"#,
            // two spacers: centred, not label–value
            #"{"type":"hstack","children":[{"type":"text","text":"a"},{"type":"spacer"},{"type":"text","text":"b"},{"type":"spacer"},{"type":"text","text":"c"}]}"#,
            // a hidden part
            #"{"type":"hstack","children":[{"type":"text","text":"a"},{"type":"spacer"},{"type":"text","text":"b","hidden":true}]}"#,
            // the author's own alignment
            #"{"type":"hstack","alignment":"top","children":[{"type":"text","text":"a"},{"type":"spacer"},{"type":"text","text":"b"}]}"#,
            // a badge for the value
            #"{"type":"hstack","children":[{"type":"text","text":"a"},{"type":"spacer"},{"type":"badge","text":"OK"}]}"#,
            // a tappable leading image
            #"{"type":"hstack","children":[{"type":"image","source":{"kind":"sfSymbol","name":"circle"},"action":{"type":"refresh"}},{"type":"text","text":"a"},{"type":"spacer"},{"type":"text","text":"b"}]}"#,
        ]
        for json in fixtures {
            XCTAssertNil(NodeView.rowSplit(try node(json), textSize: .extraLarge), json)
        }
    }

    /// At Extra Large a label–value row that fits stays on one line, the
    /// value at the trailing edge; one that does not puts the value under.
    @MainActor
    func testRowsStackOnlyWhenNarrow() throws {
        let row = try node(#"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"text","text":"CPU"},{"type":"spacer"},{"type":"text","text":"42%"}]}]}"#)
        let long = try node(#"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"text","text":"Confirm the dentist appointment"},{"type":"spacer"},{"type":"text","text":"Tomorrow 6:00 PM"}]}]}"#)
        func height(_ node: UINode, width: CGFloat) -> CGFloat {
            let view = NSHostingView(rootView: ViewTreeRenderer(node: node)
                .environment(\.cardTextSize, .extraLarge)
                .frame(width: width))
            return view.fittingSize.height
        }
        let oneLine = height(row, width: 320)
        XCTAssertEqual(height(row, width: 140), oneLine, accuracy: 1, "a short row fits and stays one line")
        XCTAssertGreaterThan(height(long, width: 140), oneLine * 1.5, "a long one stacks when narrow")
        XCTAssertEqual(height(long, width: 900), oneLine, accuracy: 1, "and not when wide")
    }
}
