import AppKit
@testable import MenubucketApp
import MenubucketCore
import XCTest

final class MenuBarCardTests: XCTestCase {
    private func widget(statusItem: String = #"{"mode": "text"}"#) throws -> LoadedWidget {
        let json = """
        {"schemaVersion": 1, "id": "test.card", "name": "Card", "version": "1.0.0",
         "entry": {"kind": "workflow", "main": "workflow.json"}, "statusItem": \(statusItem)}
        """
        return LoadedWidget(
            manifest: try Manifest.decode(from: Data(json.utf8)),
            directory: FileManager.default.temporaryDirectory
        )
    }

    func testHistoryKeepsTheLatestReadingsAndDropsRemovedWidgets() {
        let history = ReadingHistory()
        for value in 0..<(ReadingHistory.limit + 5) { history.record("a", Double(value)) }
        history.record("b", 1)
        XCTAssertEqual(history.values["a"]?.count, ReadingHistory.limit)
        XCTAssertEqual(history.values["a"]?.last, Double(ReadingHistory.limit + 4))
        history.retain(["a"])
        XCTAssertNil(history.values["b"])
    }

    func testTheReadingIsTheFirstMetricWithANumber() {
        var snapshot = WidgetSnapshot(widgetID: "a")
        snapshot.statusMetrics = [StatusMetric(label: "Load", value: "busy"), StatusMetric(label: "CPU", value: "23%", number: 23)]
        XCTAssertEqual(ReadingHistory.reading(of: snapshot), 23)
    }

    func testHeroLeadsWithTheMenuBarReadingUnlessTheWidgetOptsOut() throws {
        var snapshot = WidgetSnapshot(widgetID: "test.card")
        snapshot.statusMetrics = [StatusMetric(label: "CPU", value: "23%", number: 23, format: "percent", tint: "warning")]
        let hero = try XCTUnwrap(MenuBarCardHero.Content(widget: try widget(), snapshot: snapshot, history: [1, 2, 3]))
        XCTAssertEqual(hero.label, "CPU")
        XCTAssertEqual(hero.value, "23%")
        XCTAssertEqual(hero.tint, "warning")
        XCTAssertTrue(hero.isPercent)

        let optedOut = try widget(statusItem: #"{"mode": "text", "popoverHero": false}"#)
        XCTAssertNil(MenuBarCardHero.Content(widget: optedOut, snapshot: snapshot, history: []))

        XCTAssertNil(MenuBarCardHero.Content(widget: try widget(), snapshot: WidgetSnapshot(widgetID: "x"), history: []),
                     "nothing for the menu bar, nothing to lead with")

        var labelOnly = WidgetSnapshot(widgetID: "test.card")
        labelOnly.statusLabel = "1:42"
        XCTAssertEqual(MenuBarCardHero.Content(widget: try widget(), snapshot: labelOnly, history: [])?.value, "1:42")
    }

    /// The card's big reading spells a unit the menu bar packs against its
    /// number with a space ("23W" in the menu bar, "23 W" in the card,
    /// as the card's own rows write it); the chip match still holds.
    func testHeroGivesALetterUnitItsSpace() throws {
        let nbsp = "\u{00A0}"
        XCTAssertEqual(MenuBarCardHero.Content.spacingUnit(of: "23W", unit: "W"), "23\(nbsp)W")
        XCTAssertEqual(MenuBarCardHero.Content.spacingUnit(of: "1.2kW", unit: "kW"), "1.2\(nbsp)kW")
        XCTAssertEqual(MenuBarCardHero.Content.spacingUnit(of: "23%", unit: "%"), "23%")
        XCTAssertEqual(MenuBarCardHero.Content.spacingUnit(of: "48°C", unit: "°C"), "48°C")
        XCTAssertEqual(MenuBarCardHero.Content.spacingUnit(of: "1800 rpm", unit: "rpm"), "1800 rpm")
        XCTAssertEqual(MenuBarCardHero.Content.spacingUnit(of: "W", unit: "W"), "W")
        XCTAssertEqual(MenuBarCardHero.Content.spacingUnit(of: "3개", unit: "개"), "3개", "a Korean counter stays on its number")
        var snapshot = WidgetSnapshot(widgetID: "test.card")
        snapshot.statusMetrics = [StatusMetric(label: "Power", value: "23W", number: 23, unit: "W")]
        let hero = try XCTUnwrap(MenuBarCardHero.Content(widget: try widget(), snapshot: snapshot, history: [1, 2, 3]))
        XCTAssertEqual(hero.value, "23W")
        XCTAssertEqual(hero.shown, "23\(nbsp)W")
        // A profile chip's reading takes its metric's unit.
        snapshot.statusMetrics?.append(StatusMetric(id: "fan", label: "Fan", value: "1800 rpm", number: 1800, unit: "rpm"))
        let power = ClusterChip(id: "test.card#power", widgetID: "test.card", name: "Power", initial: "P", reading: "23W")
        let profile = try XCTUnwrap(MenuBarCardHero.Content(widget: try widget(), snapshot: snapshot, history: [], chip: power))
        XCTAssertEqual(profile.shown, "23\(nbsp)W")
        XCTAssertTrue(profile.matchesChip(power), "the chip still hands its reading to the card")
        // Sensors: metrics with a number and a unit but no value; the
        // status label is the reading.
        var sensors = WidgetSnapshot(widgetID: "test.card")
        sensors.statusLabel = "19W"
        sensors.statusMetrics = [StatusMetric(id: "power", label: "Power", number: 18.6, format: "decimal", unit: "W")]
        let label = try XCTUnwrap(MenuBarCardHero.Content(widget: try widget(), snapshot: sensors, history: [1, 2, 3]))
        XCTAssertEqual(label.value, "19W")
        XCTAssertEqual(label.shown, "19\(nbsp)W")
    }

    func testHeroUsesTheSelectedProfileInsteadOfTheWidgetsFirstMetric() throws {
        var snapshot = WidgetSnapshot(widgetID: "test.card")
        snapshot.statusMetrics = [StatusMetric(label: "CPU", value: "23%", number: 23)]
        let memory = ClusterChip(id: "test.card#metric:memory", widgetID: "test.card", name: "Memory",
                                 initial: "M", fraction: 0.61, tint: .warning, reading: "61%")
        let hero = try XCTUnwrap(MenuBarCardHero.Content(
            widget: try widget(), snapshot: snapshot, history: [1, 2, 3], chip: memory
        ))
        XCTAssertEqual(hero.label, "Memory")
        XCTAssertEqual(hero.value, "61%")
        XCTAssertEqual(hero.tint, "warning")
        XCTAssertTrue(hero.history.isEmpty)
        XCTAssertTrue(hero.matchesChip(memory))
    }

    func testMismatchedChipKeepsTheSnapshotHeroWithoutTheChipPose() throws {
        var snapshot = WidgetSnapshot(widgetID: "test.card")
        snapshot.statusMetrics = [StatusMetric(label: "CPU", value: "23%", number: 23)]
        let chip = ClusterChip(widgetID: "test.card", name: "Card", initial: "C", reading: "●")
        let hero = try XCTUnwrap(MenuBarCardHero.Content(
            widget: try widget(), snapshot: snapshot, history: [1, 2, 3], chip: chip
        ))
        XCTAssertEqual(hero.value, "23%")
        XCTAssertEqual(hero.history, [1, 2, 3])
        XCTAssertFalse(hero.matchesChip(chip))
    }

    private func tree(_ json: String) throws -> UINode {
        try JSONDecoder().decode(UINode.self, from: Data(json.utf8))
    }

    func testHeroStepsAsideWhenTheWidgetShowsTheSameNumberBig() throws {
        var snapshot = WidgetSnapshot(widgetID: "test.card")
        snapshot.statusLabel = "3°"
        snapshot.viewTree = try tree("""
        {"type": "vstack", "children": [
          {"type": "text", "text": "Seoul", "size": 13},
          {"type": "text", "text": "3°", "size": 44}]}
        """)
        XCTAssertNil(MenuBarCardHero.Content(widget: try widget(), snapshot: snapshot, history: []),
                     "the weather reads 3° big already; a second 3° above it is noise")
        XCTAssertNotNil(MenuBarCardHero.Content(widget: try widget(), snapshot: snapshot, history: [1, 2, 3]),
                        "with a trend the hero adds something, so it stays")

        snapshot.viewTree = try tree(#"{"type": "text", "text": "3°", "size": 12}"#)
        XCTAssertNotNil(MenuBarCardHero.Content(widget: try widget(), snapshot: snapshot, history: []),
                        "the same number in small print is a detail, not a second hero")

        snapshot.statusLabel = "₩1,335"
        snapshot.viewTree = try tree(#"{"type": "text", "text": "₩1,335.52", "size": 28}"#)
        XCTAssertNil(MenuBarCardHero.Content(widget: try widget(), snapshot: snapshot, history: []),
                     "more decimals of the same number are still the same number")

        snapshot.statusLabel = "12%"
        snapshot.viewTree = try tree(#"{"type": "text", "text": "120 MB", "size": 28}"#)
        XCTAssertNotNil(MenuBarCardHero.Content(widget: try widget(), snapshot: snapshot, history: []))

        snapshot.viewTree = try tree(#"{"type": "text", "text": "12%", "size": 28, "hidden": true}"#)
        XCTAssertNotNil(MenuBarCardHero.Content(widget: try widget(), snapshot: snapshot, history: []),
                        "a hidden node shows nothing")
    }

    func testReadingDigitsKeepTheNumberAndItsSeparatorsOnly() {
        XCTAssertEqual(UINode.readingDigits("₩1,335.52"), "1335.52")
        XCTAssertEqual(UINode.readingDigits("21:46"), "21:46")
        XCTAssertEqual(UINode.readingDigits("23 µg/m³"), "23")
        XCTAssertEqual(UINode.readingDigits("84 %"), "84")
        XCTAssertEqual(UINode.readingDigits("1,5 GB"), "1.5")
        XCTAssertNil(UINode.readingDigits("Locked"))
    }

    func testNoDashWhenTheWidgetAlreadyShowsAView() throws {
        var snapshot = WidgetSnapshot(widgetID: "test.card")
        snapshot.isLoading = true
        snapshot.viewTree = try tree(#"{"type": "empty", "title": "Choose a folder"}"#)
        XCTAssertNil(MenuBarCardHero.Content.placeholder(
            widget: try widget(statusItem: #"{"mode": "text", "label": "CPU"}"#), snapshot: snapshot
        ), "an empty state already explains the card; a dash above it adds nothing")
    }

    func testTheCardsHiddenActionGetsANamedButtonOnlyWhenItsNameIsClear() {
        let browser = PrimaryActionTitle.title(for: NodeAction(type: "openURL", url: "https://example.com"))
        let settings = PrimaryActionTitle.title(for: NodeAction(
            type: "openURL", url: "x-apple.systempreferences:com.apple.Network-Settings.extension"
        ))
        XCTAssertEqual(browser, String(localized: "Open in Browser"))
        XCTAssertEqual(settings, String(localized: "Open System Settings"))
        XCTAssertNotNil(PrimaryActionTitle.title(for: NodeAction(type: "revealFile", path: "/tmp")))
        XCTAssertNil(PrimaryActionTitle.title(for: NodeAction(type: "copyText", value: "x")))
        XCTAssertNil(PrimaryActionTitle.title(for: NodeAction(type: "run")))
        XCTAssertEqual(PrimaryActionTitle.appName("Some App"), "Some App")
    }

    /// Kubernetes while kubectl fails: the menu bar keeps "—" with a
    /// warning tint, and its error lives in its own view tree. The card
    /// must not lead with a big "⚠ —" above that error.
    func testADashForNoReadingLeavesTheCardWithoutAHero() throws {
        var failing = WidgetSnapshot(widgetID: "test.card")
        failing.statusLabel = "—"
        failing.statusTint = "warning"
        failing.updatedAt = Date()
        XCTAssertNil(MenuBarCardHero.Content(widget: try widget(), snapshot: failing, history: [1, 2, 3, 4]))
        for dash in ["—", " – ", "-", "--", "…", ""] {
            XCTAssertTrue(MenuBarCardHero.Content.isNoReading(dash), "\(dash) is not a reading")
        }
        for reading in ["0", "-3°", "—3", "1:42", "Locked", "3/4"] {
            XCTAssertFalse(MenuBarCardHero.Content.isNoReading(reading), "\(reading) is a reading")
        }

        // A dash in the first metric is no hero, not the next metric's
        // value: the chip leads with that dash, and the card agrees.
        var metrics = WidgetSnapshot(widgetID: "test.card")
        metrics.statusMetrics = [StatusMetric(label: "Ready", value: "—"), StatusMetric(label: "Pods", value: "3/4")]
        XCTAssertNil(MenuBarCardHero.Content(widget: try widget(), snapshot: metrics, history: []))
        metrics.statusMetrics?.swapAt(0, 1)
        XCTAssertEqual(MenuBarCardHero.Content(widget: try widget(), snapshot: metrics, history: [])?.value, "3/4")

        // A profile chip showing a dash has no hero either.
        let chip = ClusterChip(id: "test.card#a", widgetID: "test.card", name: "A", initial: "A", reading: "—")
        XCTAssertNil(MenuBarCardHero.Content(widget: try widget(), snapshot: metrics, history: [], chip: chip))
    }

    func testAPromotableWidgetKeepsAPlaceholderHeroUntilItHasAReading() throws {
        var empty = WidgetSnapshot(widgetID: "test.card")
        XCTAssertNil(MenuBarCardHero.Content.placeholder(
            widget: try widget(statusItem: #"{"mode": "text", "label": "CPU"}"#), snapshot: empty
        ), "not loading: the card's empty state explains itself")
        empty.isLoading = true
        XCTAssertNil(MenuBarCardHero.Content(widget: try widget(), snapshot: empty, history: []))
        let placeholder = try XCTUnwrap(MenuBarCardHero.Content.placeholder(
            widget: try widget(statusItem: #"{"mode": "text", "label": "CPU"}"#), snapshot: empty
        ))
        XCTAssertEqual(placeholder.value, "—")
        XCTAssertEqual(placeholder.label, "CPU")
        XCTAssertTrue(placeholder.isPlaceholder)
        XCTAssertTrue(placeholder.history.isEmpty, "no trend for a reading that does not exist")

        var refreshed = empty
        refreshed.updatedAt = Date()
        refreshed.isLoading = false
        XCTAssertNil(MenuBarCardHero.Content.placeholder(widget: try widget(), snapshot: refreshed),
                     "refreshed and showing nothing: no placeholder")
        refreshed.isLoading = true
        XCTAssertNotNil(MenuBarCardHero.Content.placeholder(widget: try widget(), snapshot: refreshed),
                        "a reading on its way keeps the place")

        var dash = WidgetSnapshot(widgetID: "test.card")
        dash.statusLabel = "—"
        dash.updatedAt = Date()
        XCTAssertNil(MenuBarCardHero.Content(widget: try widget(), snapshot: dash, history: []),
                     "a widget's own \"—\" holds the menu bar's place; the card leads with its view")
        XCTAssertNil(MenuBarCardHero.Content.placeholder(widget: try widget(), snapshot: dash),
                     "and no placeholder dash either once the widget has answered")

        XCTAssertNil(MenuBarCardHero.Content.placeholder(
            widget: try widget(statusItem: #"{"mode": "none"}"#), snapshot: empty
        ), "a widget with nothing for the menu bar has no hero to hold")
        XCTAssertNil(MenuBarCardHero.Content.placeholder(
            widget: try widget(statusItem: #"{"mode": "text", "popoverHero": false}"#), snapshot: empty
        ))
    }
}

@MainActor
final class CardPolishTests: XCTestCase {
    func testCompactDensityKeepsTheCardInset() {
        XCTAssertEqual(WidgetCardView.contentInset(for: WidgetAppearance(density: .compact)), Spacing.cardInset)
        XCTAssertEqual(WidgetCardView.contentInset(for: WidgetAppearance(density: .regular)), Spacing.cardInset)
        XCTAssertEqual(WidgetCardView.contentInset(for: WidgetAppearance()), Spacing.cardInset)
    }

    func testEmptyCardSaysWhatToDoOrWhatItWaitsFor() {
        XCTAssertEqual(CardEmptyView.message(hint: "Write your first note", hasRefreshed: false), "Write your first note")
        XCTAssertEqual(CardEmptyView.message(hint: nil, hasRefreshed: false),
                       String(localized: "Waiting for the first refresh"))
        XCTAssertEqual(CardEmptyView.message(hint: "", hasRefreshed: true),
                       String(localized: "Nothing to show right now"))
    }

    func testTheEmptyCardCountdownEndsWhenItsTimeHasPassed() {
        let now = Date()
        XCTAssertTrue(CardEmptyView.showsCountdown(to: now.addingTimeInterval(30), now: now))
        XCTAssertFalse(CardEmptyView.showsCountdown(to: now.addingTimeInterval(-5), now: now))
    }

    func testPageCountShowsOnlyWhenTheDotsDoNotFit() {
        XCTAssertFalse(RootView.showsPageCount(pageCount: 1))
        XCTAssertFalse(RootView.showsPageCount(pageCount: 8))
        XCTAssertTrue(RootView.showsPageCount(pageCount: 12))
    }

    func testOnlyAnOverflowingPageFades() {
        XCTAssertFalse(RootView.pageOverflows(content: nil, visible: 400))
        XCTAssertFalse(RootView.pageOverflows(content: 400, visible: 400))
        XCTAssertTrue(RootView.pageOverflows(content: 600, visible: 400))
    }

    func testOnboardingListsMenuBarWidgetsThatCanRunFirst() throws {
        func widget(_ id: String) throws -> LoadedWidget {
            let json = #"{"schemaVersion": 1, "id": "\#(id)", "name": "\#(id)", "entry": {"kind": "workflow"}}"#
            return LoadedWidget(manifest: try Manifest.decode(from: Data(json.utf8)),
                                directory: FileManager.default.temporaryDirectory)
        }
        let widgets = try ["a", "b", "c", "d"].map(widget)
        let ordered = OnboardingView.menuBarOrder(
            widgets, isOn: { _ in false }, hasReading: { _ in false },
            canRun: { $0.id == "b" || $0.id == "d" }
        )
        XCTAssertEqual(ordered.map(\.id), ["b", "d", "a", "c"])
    }

    func testOnboardingRecommendsWhatIsOnThenWhatHasAReading() throws {
        func widget(_ id: String) throws -> LoadedWidget {
            let json = #"{"schemaVersion": 1, "id": "\#(id)", "name": "\#(id)", "entry": {"kind": "workflow"}}"#
            return LoadedWidget(manifest: try Manifest.decode(from: Data(json.utf8)),
                                directory: FileManager.default.temporaryDirectory)
        }
        let widgets = try ["waiting", "quiet", "live", "on", "live2"].map(widget)
        let ordered = OnboardingView.menuBarOrder(
            widgets,
            isOn: { $0.id == "on" },
            hasReading: { $0.id.hasPrefix("live") },
            canRun: { $0.id != "waiting" }
        )
        XCTAssertEqual(ordered.map(\.id), ["on", "live", "live2", "quiet", "waiting"])

        // Every recommended row shows; the rest wait under "More…".
        let recommended = OnboardingView.menuBarRecommendedCount(ordered) { ["on", "live", "live2"].contains($0.id) }
        XCTAssertEqual(recommended, 3)
        let four = OnboardingView.menuBarRecommendedCount(ordered) { $0.id != "waiting" }
        XCTAssertEqual(four, 4)
        // Before any reading arrives, still three to choose from.
        XCTAssertEqual(OnboardingView.menuBarRecommendedCount(ordered) { _ in false }, 3)
        XCTAssertEqual(OnboardingView.menuBarRecommendedCount(Array(ordered.prefix(2))) { _ in false }, 2)

        // The frozen order holds; a newcomer goes last.
        let later = try widgets + [widget("new")]
        XCTAssertEqual(
            OnboardingView.applying(order: ordered.map(\.id), to: later.reversed()).map(\.id),
            ["on", "live", "live2", "quiet", "waiting", "new"]
        )
        XCTAssertEqual(OnboardingView.applying(order: nil, to: widgets).map(\.id), widgets.map(\.id))
    }

    /// The welcome lists the starters in the popup's order (their page and
    /// place), not by id: Today, System, Quick Shelf.
    func testOnboardingListsWidgetsInPageOrder() throws {
        func widget(_ id: String, group: String? = nil, order: Int? = nil) throws -> LoadedWidget {
            let bucket = group.map { #", "bucket": {"group": "\#($0)", "order": \#(order ?? 0)}"# } ?? ""
            let json = #"{"schemaVersion": 1, "id": "\#(id)", "name": "\#(id)", "entry": {"kind": "workflow"}\#(bucket)}"#
            return LoadedWidget(manifest: try Manifest.decode(from: Data(json.utf8)),
                                directory: FileManager.default.temporaryDirectory)
        }
        let widgets = try [widget("dev.quick-shelf"), widget("dev.system"), widget("dev.today"), widget("dev.zeta", group: "Everyday", order: 50)]
        let placed: [String: BucketOverride] = [
            "dev.system": BucketOverride(group: "Everyday", order: 0),
            "dev.today": BucketOverride(group: "Everyday", order: 1),
            "dev.quick-shelf": BucketOverride(group: "Everyday", order: 2),
        ]
        XCTAssertEqual(
            OnboardingView.pageOrder(widgets) { placed[$0.id] }.map(\.id),
            ["dev.system", "dev.today", "dev.quick-shelf", "dev.zeta"]
        )
    }

    /// The welcome scene shows what a fresh install gets: the starters in
    /// page order, and in the menu bar only the ones put there.
    func testWelcomeSceneShowsTheStartersThatShip() {
        XCTAssertEqual(OnboardingWidgetSample.examples.map(\.id), StarterWidgetSeeder.starterWidgetNames)
        XCTAssertEqual(Set(OnboardingWidgetSample.menuBar.map(\.id)), StarterWidgetSeeder.menuBarStarterNames)
        XCTAssertEqual(OnboardingWidgetSample.menuBar.first?.menuBarText, "CPU 24%")
    }

    /// The welcome scene's icons and colours are the starters' own.
    func testWelcomeSceneMatchesTheStarterManifests() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for sample in OnboardingWidgetSample.examples {
            let manifest = try Manifest.decode(from: Data(contentsOf: root
                .appendingPathComponent("widgets/\(sample.id)/widget.json")))
            XCTAssertEqual(sample.symbol, manifest.icon, sample.id)
            XCTAssertEqual(sample.accent, manifest.appearance?.accent, sample.id)
            XCTAssertEqual(sample.menuBarLabel != nil, StarterWidgetSeeder.menuBarStarterNames.contains(sample.id), sample.id)
        }
    }

    /// A resized welcome window keeps its top edge when it fits, and stays
    /// inside the screen's visible frame when it does not.
    func testWelcomeWindowStaysOnScreen() {
        let main = NSRect(x: 0, y: 0, width: 1440, height: 875)
        // Fits: unchanged, top edge kept.
        let fits = NSRect(x: 440, y: 300, width: 560, height: 400)
        XCTAssertEqual(OnboardingWindowController.placedFrame(fits, within: main), fits)
        // Grows below the Dock / a short work area: moves up, same height.
        let low = NSRect(x: 440, y: -80, width: 560, height: 560)
        XCTAssertEqual(OnboardingWindowController.placedFrame(low, within: main), NSRect(x: 440, y: 0, width: 560, height: 560))
        // A work area shorter than the window: cut to it, and the step scrolls.
        let short = NSRect(x: 0, y: 0, width: 1280, height: 420)
        XCTAssertEqual(OnboardingWindowController.placedFrame(low, within: short), NSRect(x: 440, y: 0, width: 560, height: 420))
        // A secondary screen to the right and lower: top pulled under its
        // visible top, x kept inside it.
        let secondary = NSRect(x: 1440, y: -300, width: 1024, height: 700)
        let above = NSRect(x: 2300, y: 200, width: 560, height: 500)
        XCTAssertEqual(OnboardingWindowController.placedFrame(above, within: secondary), NSRect(x: 1904, y: -100, width: 560, height: 500))
        // No screen known: as asked.
        XCTAssertEqual(OnboardingWindowController.placedFrame(low, within: nil), low)
    }

    /// The welcome window is as tall as its step, within bounds.
    func testOnboardingWindowFitsItsStep() {
        XCTAssertEqual(OnboardingView.fittedHeight(content: 200, footer: 60), OnboardingView.minimumHeight)
        XCTAssertEqual(OnboardingView.fittedHeight(content: 400, footer: 60), 461)
        XCTAssertEqual(OnboardingView.fittedHeight(content: 900, footer: 60), OnboardingView.maximumHeight)
    }

    /// A fresh install puts System's reading in the menu bar; a starter the
    /// person already placed, one not named for it, or one that would wait
    /// for approval is left alone.
    func testOnlyTheNamedPermissionFreeStarterGoesInTheMenuBar() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func manifest(_ name: String) throws -> Manifest {
            try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/\(name)/widget.json")))
        }
        let system = try manifest("system")
        let placement = WidgetRuntime.starterMenuBarPlacement(name: "system", manifest: system, stored: nil)
        XCTAssertEqual(placement?.enabled, true)
        // Calmer than System's own 2 s, and a choice Settings offers.
        XCTAssertEqual(placement?.interval, WidgetRuntime.starterMenuBarInterval)
        XCTAssertTrue(MenuBarPlacement.intervalChoices.contains(WidgetRuntime.starterMenuBarInterval))
        XCTAssertNil(WidgetRuntime.starterMenuBarPlacement(
            name: "system", manifest: system, stored: MenuBarPlacement(enabled: false)
        ))
        XCTAssertNil(WidgetRuntime.starterMenuBarPlacement(name: "today", manifest: try manifest("today"), stored: nil))
        // Battery runs a command: even if it were named, it would not be
        // switched on before its approval.
        XCTAssertNil(WidgetRuntime.starterMenuBarPlacement(name: "system", manifest: try manifest("battery-meter"), stored: nil))
    }

    func testOnboardingShowsADashWhereAReadingWillBe() {
        XCTAssertEqual(OnboardingView.placeholderReading(label: nil), "—")
        XCTAssertEqual(OnboardingView.placeholderReading(label: ""), "—")
        XCTAssertEqual(OnboardingView.placeholderReading(label: "CPU"), "CPU —")
    }
}
