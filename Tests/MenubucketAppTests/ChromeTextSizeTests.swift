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
        XCTAssertEqual(WordSafeText.probes(for: try node(#"{"type":"text","text":"Battery"}"#))?.map(\.text), ["Battery"],
                       "a single word stays whole too")
        XCTAssertNil(WordSafeText.probes(for: try node(#"{"type":"text","text":" "}"#)))
        let hero = try XCTUnwrap(WordSafeText.probes(for: try node(#"{"type":"text","text":"12 400","size":34,"lineLimit":2}"#)))
        XCTAssertEqual(hero.map(\.text), ["12", "400"], "every word measured, one line each")
        XCTAssertEqual(hero.map(\.lineLimit), [1, 1])
        XCTAssertEqual(hero.map(\.size), [34, 34], "drawn as the text is")
    }

    /// Offered less than its widest word, a word-safe text takes the
    /// word's width rather than cutting it (or a third of its line, so a
    /// sentence is never a column of single words).
    @MainActor
    func testWordSafeTextNeverGoesUnderItsLongestWord() throws {
        let text = try node(#"{"type":"text","text":"Connected to the office network"}"#)
        let probes = try XCTUnwrap(WordSafeText.probes(for: text))
        XCTAssertEqual(Set(probes.compactMap(\.text)), ["Connected", "to", "the", "office", "network"])
        let probe = try XCTUnwrap(probes.first { $0.text == "Connected" })
        func width(_ view: some View, proposed: CGFloat) -> CGFloat {
            NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: proposed, height: 1000)).width
        }
        let word = width(NodeView(node: probe).fixedSize(), proposed: 1000)
        let safe = WordSafeText {
            ZStack { ForEach(probes.indices, id: \.self) { NodeView(node: probes[$0]).fixedSize() } }.hidden()
            NodeView(node: text)
        }
        XCTAssertGreaterThan(word, 20)
        let line = width(NodeView(node: text).fixedSize(), proposed: 1000)
        // The narrowest it goes: its widest word, or a third of its line
        // (about three lines), whichever is wider.
        let floor = max(word, (line / WordSafeText.maximumLines).rounded(.up))
        XCTAssertEqual(width(safe, proposed: 10), floor, accuracy: 1)
        let wrapped = width(safe, proposed: floor + 30)
        XCTAssertGreaterThanOrEqual(wrapped, floor - 0.5, "wraps between words")
        XCTAssertLessThanOrEqual(wrapped, floor + 30.5)
        // A sentence keeps a few lines rather than a word a line.
        let sentence = try node(#"{"type":"text","text":"BarShelf asks for your master password and keeps only the session."}"#)
        let sentenceProbes = try XCTUnwrap(WordSafeText.probes(for: sentence))
        let sentenceSafe = WordSafeText {
            ZStack { ForEach(sentenceProbes.indices, id: \.self) { NodeView(node: sentenceProbes[$0]).fixedSize() } }.hidden()
            NodeView(node: sentence)
        }
        let sentenceLine = width(NodeView(node: sentence).fixedSize(), proposed: 1000)
        XCTAssertGreaterThanOrEqual(width(sentenceSafe, proposed: 10), sentenceLine / 3 - 1)
        // A filled text takes the whole offer, past its one line.
        let filled = try node(#"{"type":"text","text":"Connected to the office network","widthFill":true}"#)
        let filledSafe = WordSafeText {
            ZStack { ForEach(probes.indices, id: \.self) { NodeView(node: probes[$0]).fixedSize() } }.hidden()
            NodeView(node: filled)
        }
        XCTAssertEqual(width(filledSafe, proposed: 900), 900, accuracy: 1)
        XCTAssertEqual(width(filledSafe, proposed: 10), floor, accuracy: 1)
        // A whole text keeps its line; filled, it grows past it.
        XCTAssertEqual(width(WholeText { NodeView(node: text) }, proposed: 10), line, accuracy: 1)
        XCTAssertEqual(width(WholeText { NodeView(node: text) }, proposed: 900), line, accuracy: 1)
        XCTAssertEqual(width(WholeText { NodeView(node: filled) }, proposed: 900), 900, accuracy: 1)
    }

    /// A label beside an action stays one line when wide. Narrow, it is
    /// no taller than the label on its own line(s) with the button under
    /// it: a label squeezed beside the button and cut mid-word ("Connec /
    /// ted / to / the / office / network") is taller than that.
    @MainActor
    func testRowBesideAnActionStacksOnlyWhenNarrow() throws {
        let row = try node(#"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"text","text":"Connected to the office network"},{"type":"spacer"},{"type":"button","title":"Reconnect now","action":{"type":"refresh"}}]}]}"#)
        let label = try node(#"{"type":"vstack","children":[{"type":"text","text":"Connected to the office network"}]}"#)
        let button = try node(#"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"spacer"},{"type":"button","title":"Reconnect now","action":{"type":"refresh"}}]}]}"#)
        for size in AppPreferences.CardTextSize.allCases {
            let oneLine = height(button, width: 600, size: size)
            XCTAssertEqual(height(row, width: 600, size: size), oneLine, accuracy: 1, "one line when wide at \(size)")
            let narrow = height(row, width: 140, size: size)
            XCTAssertGreaterThan(narrow, oneLine * 1.5, "taller when narrow at \(size)")
            let stacked = height(label, width: 140, size: size) + height(button, width: 140, size: size)
                + Spacing.xxs + 1
            XCTAssertLessThanOrEqual(narrow, stacked, "label whole above the button at \(size)")
            // The button under the label keeps its label on one line.
            XCTAssertLessThanOrEqual(narrow, height(label, width: 140, size: size) + oneLine + Spacing.xxs + 1,
                                     "button on one line at \(size)")
        }
    }

    /// A word wider than the card (a URL) takes the stacked layout and
    /// stays inside the card.
    @MainActor
    func testAWordWiderThanTheCardStacksWithoutOverflow() throws {
        let row = try node(#"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"text","text":"https://status.example.com/incidents/2026-12-06-network"},{"type":"spacer"},{"type":"button","title":"Open","action":{"type":"refresh"}}]}]}"#)
        let button = try node(#"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"spacer"},{"type":"button","title":"Open","action":{"type":"refresh"}}]}]}"#)
        for size in AppPreferences.CardTextSize.allCases {
            let fitted = NSHostingController(rootView: ViewTreeRenderer(node: row).environment(\.cardTextSize, size))
                .sizeThatFits(in: CGSize(width: 140, height: 2000))
            XCTAssertLessThanOrEqual(fitted.width, 140.5, "no overflow at \(size)")
            XCTAssertGreaterThan(fitted.height, height(button, width: 140, size: size) * 2, "the button under the label at \(size)")
        }
    }

    /// A list row held to one line keeps its single truncating line.
    func testOneLineLabelsKeepTheirRow() throws {
        let process = try node(#"{"type":"hstack","children":[{"type":"image","source":{"kind":"sfSymbol","name":"cpu"}},{"type":"text","text":"WindowServer","lineLimit":1},{"type":"spacer"},{"type":"text","text":"12%"},{"type":"button","icon":"xmark","action":{"type":"refresh"}}]}"#)
        XCTAssertNil(NodeView.actionSplit(process))
        let file = try node(#"{"type":"hstack","action":{"type":"refresh"},"children":[{"type":"text","text":"Quarterly report.pdf","lineLimit":1},{"type":"spacer"},{"type":"text","text":"2.4 MB"}]}"#)
        XCTAssertNil(NodeView.actionSplit(file))
        let twoLines = try node(#"{"type":"hstack","children":[{"type":"text","text":"Connected","lineLimit":2},{"type":"spacer"},{"type":"button","title":"Reconnect","action":{"type":"refresh"}}]}"#)
        XCTAssertNotNil(NodeView.actionSplit(twoLines))
    }

    /// Stacked buttons span the row only when spacers place them; with
    /// none they follow the parent (centred under an error's title).
    func testStackedButtonsWithoutSpacersFollowTheirParent() throws {
        let bare = try node(#"{"type":"hstack","children":[{"type":"button","title":"Get the Bitwarden CLI","action":{"type":"refresh"}},{"type":"button","title":"Try Again","action":{"type":"refresh"}}]}"#)
        XCTAssertEqual(NodeView.actionRow(bare), .leading)
        XCTAssertFalse(NodeView.actionRowFillsWidth(bare))
        let spaced = try node(#"{"type":"hstack","children":[{"type":"spacer"},{"type":"button","title":"Try Again","action":{"type":"refresh"}},{"type":"spacer"}]}"#)
        XCTAssertTrue(NodeView.actionRowFillsWidth(spaced))
    }

    /// A `widthFill` label in a tapped or action row still fills it, so
    /// what follows sits at the trailing edge (GitHub Status' "OK" badge,
    /// a Downloads title's button), at every size and on rendered pixels.
    @MainActor
    func testFilledLabelsInActionRowsPushTheRestToTheEdge() throws {
        let width: CGFloat = 300
        let rows = [
            // image, filled label, badge; the row is tapped
            #"{"type":"vstack","children":[{"type":"hstack","action":{"type":"refresh"},"children":[{"type":"image","source":{"kind":"sfSymbol","name":"checkmark.seal.fill"}},{"type":"text","text":"All good","widthFill":true},{"type":"badge","text":"OK","tone":"good"}]}]}"#,
            // filled label, button
            #"{"type":"vstack","children":[{"type":"hstack","children":[{"type":"text","text":"3 new","widthFill":true},{"type":"button","title":"Open","action":{"type":"refresh"}}]}]}"#,
        ]
        for json in rows {
            for size in AppPreferences.CardTextSize.allCases {
                let renderer = ImageRenderer(content: ViewTreeRenderer(node: try node(json))
                    .environment(\.cardTextSize, size)
                    .environment(\.colorScheme, .light)
                    .frame(width: width)
                    .background(Color.white))
                renderer.scale = 1
                let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                var right = Int.min
                for y in 0..<rep.pixelsHigh {
                    for x in 0..<rep.pixelsWide {
                        guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                              colour.redComponent + colour.greenComponent + colour.blueComponent < 2.9 else { continue }
                        right = max(right, x)
                    }
                }
                XCTAssertGreaterThan(right, Int(width) - 6, "trailing part at the edge at \(size): \(json)")
            }
            // The one-line layout is the one chosen.
            XCTAssertEqual(height(try node(json), width: width, size: .standard),
                           height(try node(json), width: 900, size: .standard), accuracy: 1, "one line: \(json)")
        }
    }

    /// A hidden part takes no room, and no spacing, in a row's whole or
    /// word-safe layout.
    @MainActor
    func testHiddenPartsTakeNoSpacingInActionRows() throws {
        let a = try node(#"{"type":"text","text":"Name"}"#)
        let b = try node(#"{"type":"button","title":"Open","action":{"type":"refresh"}}"#)
        let hiddenText = try node(#"{"type":"text","text":"Secret","hidden":true}"#)
        let hiddenButton = try node(#"{"type":"button","title":"Gone","hidden":true,"action":{"type":"refresh"}}"#)
        func ideal(_ nodes: [UINode], whole: Bool, wordSafe: Bool) -> CGFloat {
            NSHostingController(rootView: HStack(spacing: 8) {
                NodeChildrenView(nodes: nodes, textsWhole: whole, textsWordSafe: wordSafe, buttonsWhole: true)
            }.fixedSize()).sizeThatFits(in: CGSize(width: 1000, height: 1000)).width
        }
        for (whole, wordSafe) in [(true, false), (false, true)] {
            let plain = ideal([a, b], whole: whole, wordSafe: wordSafe)
            XCTAssertEqual(ideal([a, hiddenText, b], whole: whole, wordSafe: wordSafe), plain, accuracy: 0.5,
                           "hidden text, whole \(whole)")
            XCTAssertEqual(ideal([a, hiddenButton, b], whole: whole, wordSafe: wordSafe), plain, accuracy: 0.5,
                           "hidden button, whole \(whole)")
        }
    }

    /// Under a placeholder, stacked buttons with no spacers sit at the
    /// centre, not the leading edge (measured on rendered pixels).
    @MainActor
    func testStackedButtonsCentreUnderAPlaceholder() throws {
        let width: CGFloat = 160
        let placeholder = #"{"type":"empty","title":"Locked"}"#
        let state = try node(#"{"type":"vstack","children":["# + placeholder + #",{"type":"hstack","children":[{"type":"button","title":"Get the Bitwarden CLI","action":{"type":"refresh"}},{"type":"button","title":"Try Again","action":{"type":"refresh"}}]}]}"#)
        func image(_ node: UINode) throws -> NSBitmapImageRep {
            let renderer = ImageRenderer(content: ViewTreeRenderer(node: node)
                .environment(\.cardTextSize, .standard)
                .environment(\.colorScheme, .light)
                .frame(width: width)
                .background(Color.white))
            renderer.scale = 1
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }
        let top = try image(node(#"{"type":"vstack","children":["# + placeholder + #"]}"#)).pixelsHigh
        let rep = try image(state)
        XCTAssertGreaterThan(rep.pixelsHigh, top + 20, "buttons stacked below")
        var low = Int.max, high = Int.min
        for y in top..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      colour.redComponent + colour.greenComponent + colour.blueComponent < 2.4 else { continue }
                low = min(low, x); high = max(high, x)
            }
        }
        XCTAssertLessThan(low, high, "the buttons drew")
        XCTAssertEqual(Double(low + high) / 2, Double(width) / 2, accuracy: 3, "centred: ink \(low)...\(high)")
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

    /// Rows with a label, a spacer and a value may wrap in a card at every
    /// size; a leading mark stays beside them. Columns, and rows outside a
    /// card (a gallery tile), never wrap.
    @MainActor
    func testWhichRowsMayWrap() throws {
        let row = try node(#"{"type":"hstack","children":[{"type":"image","source":{"kind":"sfSymbol","name":"circle"}},{"type":"text","text":"Pay rent"},{"type":"spacer"},{"type":"text","text":"Overdue · Nov 28"}]}"#)
        XCTAssertNil(NodeView.rowSplit(row, textSize: nil))
        XCTAssertEqual(NodeView.rowSplit(row, textSize: .standard)?.trailing.map(\.text), ["Overdue · Nov 28"],
                       "a half-width Reminders row read \"Pay…  Overd…\" at Default")
        // A list row held to one line keeps it at Default (a container,
        // a process) and moves its value under only at a larger size.
        let list = try node(#"{"type":"hstack","children":[{"type":"text","text":"postgres-primary","lineLimit":1},{"type":"spacer"},{"type":"text","text":"Up 3 hours","lineLimit":1}]}"#)
        XCTAssertEqual(NodeView.rowSplit(list, textSize: .standard)?.oneLine, true)
        XCTAssertEqual(NodeView.rowSplit(list, textSize: .large)?.oneLine, false)
        let titleOnly = try node(#"{"type":"hstack","children":[{"type":"text","text":"AirPods Pro","lineLimit":1},{"type":"spacer"},{"type":"text","text":"82%"}]}"#)
        XCTAssertEqual(NodeView.rowSplit(titleOnly, textSize: .standard)?.oneLine, false,
                       "only a value held to one line holds the row to it")
        // A tapped row whose label is held to one line (a shortcut in a
        // list) is a label–value row too; other tapped rows are not.
        let shortcut = try node(#"{"type":"hstack","action":{"type":"refresh"},"children":[{"type":"image","source":{"kind":"sfSymbol","name":"star"}},{"type":"text","text":"Notes","lineLimit":1},{"type":"spacer"},{"type":"text","text":"Favorite app"}]}"#)
        XCTAssertEqual(NodeView.rowSplit(shortcut, textSize: .standard)?.oneLine, false)
        XCTAssertEqual(NodeView.rowSplit(row, textSize: .standard)?.oneLine, false)
        // A `switch` that chose nothing (Homebrew's "pinned" badge) is no part.
        let switched = try node(#"{"type":"hstack","children":[{"type":"text","text":"cloudflared","lineLimit":1},{"type":"none"},{"type":"spacer"},{"type":"text","text":"2026.11.2 → 2026.11.29","lineLimit":1}]}"#)
        XCTAssertEqual(NodeView.rowSplit(switched, textSize: .standard)?.trailing.map(\.text), ["2026.11.2 → 2026.11.29"])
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

    /// A value keeps its unit when the text wraps: "82% · 3 / h 10 / min
    /// left" split a battery row, and "3시간 10 / 분 남음" its Korean
    /// value. That a Korean word stays whole is the typesetting language's
    /// (`testKoreanBreaksBetweenWordsInAKoreanApp`), not the glue's.
    func testValuesKeepTheirUnits() {
        let nbsp = "\u{00A0}"
        let wj = "\u{2060}"
        XCTAssertEqual(TextGlue.keepingValuesWhole("82% · 3 h 10 min left"),
                       "82%\(nbsp)· 3\(nbsp)h 10\(nbsp)min left")
        XCTAssertEqual(TextGlue.keepingValuesWhole("2.4 MB"), "2.4\(nbsp)MB")
        XCTAssertEqual(TextGlue.keepingValuesWhole("Took longer than 20 seconds."), "Took longer than 20\(nbsp)seconds.")
        XCTAssertEqual(TextGlue.keepingValuesWhole("-3 °C"), "-3\(nbsp)°C")
        XCTAssertEqual(TextGlue.keepingValuesWhole("3시간 10분 남음"),
                       "3\(wj)시간 10\(wj)분 남음", "a number keeps its Korean unit")
        XCTAssertEqual(TextGlue.keepingValuesWhole("초미세먼지"), "초미세먼지",
                       "no joiners inside a word: a Korean app's line breaker ignored them")
        XCTAssertEqual(WordSafeText.words(TextGlue.keepingValuesWhole("3시간 10분 남음")),
                       ["3\(wj)시간", "10\(wj)분", "남음"])
        XCTAssertEqual(TextGlue.keepingValuesWhole(TextGlue.keepingValuesWhole("3시간 10분")),
                       TextGlue.keepingValuesWhole("3시간 10분"), "drawing a glued text again changes nothing")
        XCTAssertEqual(TextGlue.keepingValuesWhole("Overdue · Nov 28"), "Overdue\(nbsp)· Nov\(nbsp)28")
        // The space after a separator stays a place to wrap: gluing it too
        // split "µg/ / m³ · Good" in a narrow column, and made a word-safe
        // label's longest word "47 · EU" (`SeparatedText` breaks there).
        XCTAssertEqual(WordSafeText.words(TextGlue.keepingValuesWhole("US AQI 47 · EU AQI 46 · 04:00")),
                       ["US", "AQI", "47\(nbsp)·", "EU", "AQI", "46\(nbsp)·", "04:00"])
        XCTAssertEqual(TextGlue.keepingValuesWhole("Took 20 tries"), "Took 20\(nbsp)tries", "only a month joins the number after it")
        XCTAssertEqual(TextGlue.keepingValuesWhole("Open Reminders once, then try again."),
                       "Open Reminders once, then try again.")
        XCTAssertEqual(TextGlue.keepingValuesWhole("Pay rent"), "Pay rent")
        XCTAssertEqual(WordSafeText.words(TextGlue.keepingValuesWhole("3 h 10 min left")),
                       ["3\(nbsp)h", "10\(nbsp)min", "left"], "a word-safe row measures \"3 h\" as one word")
    }

    /// The ways of putting a " · " text on lines: one line first, then a
    /// line break in place of a separator, the latest first.
    func testSeparatedTextVariants() {
        // Last, the text as written, wrapping as any text does.
        XCTAssertEqual(SeparatedText.variants("µg/m³ · Good"), ["µg/m³ · Good", "µg/m³\nGood", "µg/m³ · Good"])
        XCTAssertEqual(SeparatedText.variants("US AQI 47 · EU AQI 46 · 04:00"), [
            "US AQI 47 · EU AQI 46 · 04:00",
            "US AQI 47 · EU AQI 46\n04:00",
            "US AQI 47\nEU AQI 46 · 04:00",
            "US AQI 47\nEU AQI 46\n04:00",
            "US AQI 47 · EU AQI 46 · 04:00",
        ])
        // Never more lines than the text may have: the rest would be cut.
        XCTAssertEqual(SeparatedText.variants("Work · Docs · Update the onboarding guide", lineLimit: 2), [
            "Work · Docs · Update the onboarding guide",
            "Work · Docs\nUpdate the onboarding guide",
            "Work\nDocs · Update the onboarding guide",
            "Work · Docs · Update the onboarding guide",
        ])
        // Between two numbers a separator is no place to break.
        XCTAssertEqual(SeparatedText.variants("Score 3 · 4 · final"), ["Score 3 · 4 · final", "Score 3 · 4\nfinal", "Score 3 · 4 · final"])
        XCTAssertNil(SeparatedText.variants("3 · 4"))
        XCTAssertNil(SeparatedText.variants("Pay rent"))
        XCTAssertNil(SeparatedText.variants("a · b · c · d · e · f"), "too many ways to try")
        XCTAssertNil(SeparatedText.variants("Line one\nLine two · more"))
    }

    /// A " · " text held to two lines that fits no way of breaking at its
    /// separators wraps as written instead of losing its end: a reminder
    /// "Work · Docs · Update the onboarding guide" read "Work / Docs…".
    @MainActor
    func testSeparatedTextKeepsWhatFollowsWithinItsLineLimit() throws {
        let json = #"{"type":"text","text":"Work · Docs · Update the onboarding guide","role":"caption","foreground":"warning","lineLimit":2}"#
        let renderer = ImageRenderer(content: ViewTreeRenderer(node: try node(json))
            .environment(\.cardTextSize, .standard)
            .environment(\.colorScheme, .light)
            .frame(width: 120, alignment: .leading)
            .background(Color.white))
        renderer.scale = 2
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        // The widest orange run on the second line.
        var rows: [Int: (Int, Int)] = [:]
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      c.redComponent - c.blueComponent > 0.35 else { continue }
                let r = rows[y] ?? (x, x)
                rows[y] = (min(r.0, x), max(r.1, x))
            }
        }
        let inked = rows.keys.sorted()
        let middle = (inked.first! + inked.last!) / 2
        let second = rows.filter { $0.key > middle }.map { $0.value.1 - $0.value.0 }.max() ?? 0
        XCTAssertGreaterThan(second, 140, "the second line holds the task, not \"Docs…\"")
    }

    /// A " · " text that does not fit breaks where a separator was, and
    /// draws no separator at the end of a line ("µg/m³ · / Good"), nor
    /// breaks inside a unit ("µg/ / m³ · Good").
    @MainActor
    func testSeparatorsNeverEndALine() throws {
        func pixels(_ text: String, width: CGFloat) throws -> Data {
            let json = #"{"type":"text","role":"caption","text":""# + text + #""}"#
            let renderer = ImageRenderer(content: ViewTreeRenderer(node: try node(json))
                .environment(\.cardTextSize, .standard)
                .environment(\.colorScheme, .light)
                .frame(width: width, alignment: .leading)
                .background(Color.white))
            renderer.scale = 2
            return try XCTUnwrap(NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage)).tiffRepresentation)
        }
        XCTAssertEqual(try pixels("µg/m³ · Good", width: 50), try pixels(#"µg/m³\nGood"#, width: 50))
        XCTAssertNotEqual(try pixels("µg/m³ · Good", width: 200), try pixels(#"µg/m³\nGood"#, width: 200),
                          "one line when it fits")
    }

    /// Which layout a label–value row takes for its width.
    func testLabelValueRowModes() {
        // Fits: one line.
        XCTAssertEqual(LabelValueRow.mode(available: 300, label: 60, value: 80, spacing: 8, labelMayTruncate: true), .oneLine)
        // A long title beside a short due date in a full-width card at
        // Default: the title gives way, the due date stays whole.
        XCTAssertEqual(LabelValueRow.mode(available: 300, label: 320, value: 60, spacing: 8, labelMayTruncate: true), .labelTruncates)
        // Half width: "Pay rent" would keep 3 letters beside "Overdue ·
        // Nov 28", so the due date moves under it.
        XCTAssertEqual(LabelValueRow.mode(available: 120, label: 55, value: 95, spacing: 8, labelMayTruncate: true), .stacked)
        // At a larger size the label is never cut to keep one line.
        XCTAssertEqual(LabelValueRow.mode(available: 300, label: 320, value: 60, spacing: 8, labelMayTruncate: false), .stacked)
        // A row held to one line keeps it; the label gives way.
        XCTAssertEqual(LabelValueRow.mode(available: 120, label: 150, value: 60, spacing: 8, labelMayTruncate: true,
                                          mayStack: false), .labelTruncates)
        // Its value stays whole, unless the label would keep under a third.
        XCTAssertEqual(LabelValueRow.oneLineValueWidth(available: 150, label: 160, value: 60, spacing: 6), 60)
        XCTAssertEqual(LabelValueRow.oneLineValueWidth(available: 150, label: 40, value: 300, spacing: 6), 104)
        XCTAssertEqual(LabelValueRow.oneLineValueWidth(available: 150, label: 160, value: 300, spacing: 6), 94)
    }

    /// A search field gives up its trailing inset before it gets too
    /// narrow to type in ("Fin" in a half-width Quick Shelf).
    func testSearchFieldKeepsRoomToType() {
        XCTAssertEqual(TrailingInset.contentWidth(for: 320, inset: 72, minimum: 140), 248)
        XCTAssertEqual(TrailingInset.contentWidth(for: 180, inset: 72, minimum: 140), 140)
        XCTAssertEqual(TrailingInset.contentWidth(for: 100, inset: 72, minimum: 140), 100)
        let placeholder = ("Find a shortcut" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: SearchField.fontSize)]).width
        XCTAssertEqual(SearchField.minimumWidth(placeholder: "Find a shortcut"), (placeholder + SearchField.chromeWidth).rounded(.up))
    }

    /// A tapped shortcut row in a half-width card puts its kind under its
    /// name rather than "No…  Fa-vorite app".
    @MainActor
    func testTappedListRowsStackRatherThanCutBoth() throws {
        let row = try node(#"{"type":"hstack","spacing":8,"action":{"type":"refresh"},"children":[{"type":"image","source":{"kind":"sfSymbol","name":"star.square.fill"},"size":18,"width":24},{"type":"text","text":"Notes","role":"body","lineLimit":1},{"type":"spacer"},{"type":"text","text":"Favorite app","role":"caption","foreground":"warning"}]}"#)
        let alone = try XCTUnwrap(try orangeInk(try node(#"{"type":"text","text":"Favorite app","role":"caption","foreground":"warning"}"#), width: 300))
        let inRow = try XCTUnwrap(try orangeInk(row, width: 100))
        XCTAssertEqual(inRow.count, alone.count, accuracy: 2, "the kind is drawn whole, on one line")
        XCTAssertGreaterThan(height(row, width: 100, size: .standard), height(row, width: 300, size: .standard) * 1.5,
                             "under the name")
    }

    /// The leftmost and rightmost columns of a rendered row's orange ink
    /// (a `warning` text), on white.
    @MainActor
    private func orangeInk(_ node: UINode, width: CGFloat, size: AppPreferences.CardTextSize = .standard) throws -> ClosedRange<Int>? {
        let renderer = ImageRenderer(content: ViewTreeRenderer(node: node)
            .environment(\.cardTextSize, size)
            .environment(\.colorScheme, .light)
            .frame(width: width, alignment: .leading)
            .background(Color.white))
        renderer.scale = 2
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        var low = Int.max, high = Int.min
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      c.redComponent - c.blueComponent > 0.35 else { continue }
                low = min(low, x); high = max(high, x)
            }
        }
        return low <= high ? low...high : nil
    }

    /// At Default a list row held to one line keeps its value whole and
    /// cuts the label instead: "Up 3 h…" beside a container name before.
    @MainActor
    func testOneLineRowsCutTheLabelNotTheValue() throws {
        let value = #"{"type":"text","text":"Up 3 hours (healthy)","role":"caption","foreground":"warning","lineLimit":1}"#
        let row = try node(#"{"type":"hstack","children":[{"type":"text","text":"postgres-primary-replica-eu-west","role":"body","lineLimit":1},{"type":"spacer"},"# + value + #"]}"#)
        let alone = try XCTUnwrap(try orangeInk(try node(#"{"type":"hstack","children":[{"type":"spacer"},"# + value + #"]}"#), width: 200))
        let inRow = try XCTUnwrap(try orangeInk(row, width: 200))
        XCTAssertEqual(inRow.count, alone.count, accuracy: 2, "the value is drawn whole")
        XCTAssertEqual(height(row, width: 200, size: .standard), height(row, width: 900, size: .standard), accuracy: 1,
                       "and the row keeps one line")
    }

    /// A spacer takes only what the parts beside it leave, so a caption
    /// held to one line beside it is not cut with room to spare
    /// (Listening Ports' "pid 38430 · this Mac o…").
    @MainActor
    func testSpacersDoNotCutTheirNeighbours() throws {
        let caption = #"{"type":"text","text":"pid 38430 · this Mac only","role":"caption","foreground":"warning","lineLimit":1}"#
        let row = try node(#"{"type":"hstack","spacing":8,"children":[{"type":"text","text":"32222","role":"code","lineLimit":1},{"type":"vstack","spacing":1,"children":[{"type":"text","text":"OrbStack Helper","lineLimit":1},"# + caption + #"]},{"type":"spacer"},{"type":"button","title":"Open","hidden":true,"action":{"type":"refresh"}}]}"#)
        // The row has room for all of it; the spacer used to be offered
        // half of what the port number left.
        let alone = try XCTUnwrap(try orangeInk(try node(caption), width: 240))
        let inRow = try XCTUnwrap(try orangeInk(row, width: 240))
        XCTAssertEqual(inRow.count, alone.count, accuracy: 2, "the caption is drawn whole")
    }

    /// A reminder whose title would be cut beside its due date ("Confirm
    /// the / dentist an…  Tomorrow") puts the date under the title, like
    /// the rows above it, instead.
    @MainActor
    func testLabelsThatWouldBeCutBesideTheirValueStack() throws {
        let long = try node(#"{"type":"hstack","children":[{"type":"text","text":"Confirm the dentist appointment","lineLimit":2},{"type":"spacer"},{"type":"text","text":"Tomorrow","role":"caption"}]}"#)
        let short = try node(#"{"type":"hstack","children":[{"type":"text","text":"Confirm the dentist","lineLimit":2},{"type":"spacer"},{"type":"text","text":"Tomorrow","role":"caption"}]}"#)
        let line = height(try node(#"{"type":"text","text":"Confirm"}"#), width: 300, size: .standard)
        XCTAssertGreaterThan(height(long, width: 150, size: .standard), line * 2.5, "title on two lines, the date under it")
        // A title that wraps whole beside the date stays beside it.
        XCTAssertLessThan(height(short, width: 150, size: .standard), line * 2.5)
    }

    /// At Default in a half-width card a reminder's due date is drawn
    /// whole, under its title, instead of "Pay…  Overd…" (Reminders opts
    /// in: its due date has no `lineLimit`).
    @MainActor
    func testStandardHalfWidthRowKeepsItsValueWhole() throws {
        let json = #"{"type":"hstack","children":[{"type":"image","source":{"kind":"sfSymbol","name":"circle"}},{"type":"text","text":"Pay rent","lineLimit":2},{"type":"spacer"},{"type":"text","text":"Overdue · Nov 28"}]}"#
        let row = try node(json)
        func height(_ width: CGFloat) -> CGFloat {
            NSHostingView(rootView: ViewTreeRenderer(node: row)
                .environment(\.cardTextSize, .standard)
                .frame(width: width)).fittingSize.height
        }
        let wide = height(320)
        XCTAssertGreaterThan(height(130), wide * 1.5, "the due date moves under the title")
        XCTAssertEqual(height(600), wide, accuracy: 1)
    }

    /// Explanatory text in the bundled widgets wraps instead of being cut
    /// at XL or in a half-width card ("…never se…", "µg/m³ · Go…"):
    /// sentences and error details carry no `lineLimit`. List labels (a
    /// name, a file, a title in a list) may, and so may a raw detail line
    /// under a plain-language message when its tooltip holds the whole text.
    func testBundledSentencesAreNotCut() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let widgets = root.appendingPathComponent("widgets")
        var cut: [String] = []
        func walk(_ value: Any, _ widget: String) {
            if let object = value as? [String: Any] {
                // A capped raw detail whose whole text is its tooltip (a
                // plain-language message is shown above it) may be cut.
                let fullTextInHelp = (object["help"] as? String) == (object["text"] as? String)
                if object["type"] as? String == "text", object["lineLimit"] != nil, !fullTextInHelp, let text = object["text"] as? String {
                    let literal = text.replacingOccurrences(of: #"\$\{[^}]*\}"#, with: "", options: .regularExpression)
                    let sentence = literal.split(separator: " ").count >= 4
                        || literal.hasSuffix(".") || text.contains("errors.") || text.contains("errorText")
                        || text.hasPrefix("µg/m³")
                    if sentence { cut.append("\(widget): \(text)") }
                }
                object.values.forEach { walk($0, widget) }
            } else if let array = value as? [Any] {
                array.forEach { walk($0, widget) }
            }
        }
        for name in try FileManager.default.contentsOfDirectory(atPath: widgets.path).sorted() {
            let file = widgets.appendingPathComponent(name).appendingPathComponent("workflow.json")
            guard let data = try? Data(contentsOf: file) else { continue }
            walk(try JSONSerialization.jsonObject(with: data), name)
        }
        XCTAssertEqual(cut, [], "explanatory text with a lineLimit")
    }
}
