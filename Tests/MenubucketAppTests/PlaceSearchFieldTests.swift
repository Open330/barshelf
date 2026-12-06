import Foundation
import XCTest

@testable import MenubucketApp
import MenubucketCore

/// The City row: search states with a controllable fetch (no network), what
/// a picked place writes, how it is saved, and the display/canonical split.
@MainActor
final class PlaceSearchFieldTests: XCTestCase {
    /// A fetch the test answers by hand, in any order.
    ///
    /// Main-actor bound. Unbound, `fetch` was a nonisolated async method, and
    /// those always run on the cooperative pool: two searches out at once
    /// (Portland, Porto) wrote `waiting` from two threads, which corrupted it
    /// on a loaded CI runner. Tests wait for an ask with `asked(for:)` instead
    /// of guessing how many yields a search takes to reach the gate.
    @MainActor
    private final class Gate {
        var asked: [String] = []
        private var waiting: [String: CheckedContinuation<Data, Error>] = [:]

        func fetch(_ url: URL) async throws -> Data {
            let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "name" }?.value ?? ""
            asked.append(name)
            if waiting[name] != nil { XCTFail("\(name) asked again while its first ask is out") }
            return try await withCheckedThrowingContinuation { waiting[name] = $0 }
        }

        /// Returns once `name` has been asked for and waits for its answer;
        /// fails after five seconds rather than hanging the suite.
        func asked(for name: String, file: StaticString = #filePath, line: UInt = #line) async {
            let deadline = Date().addingTimeInterval(5)
            while waiting[name] == nil {
                guard Date() < deadline else {
                    return XCTFail("\(name) was never asked for", file: file, line: line)
                }
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }

        func answer(_ name: String, with result: Result<Data, Error>) {
            waiting.removeValue(forKey: name)?.resume(with: result)
        }

        var pending: Set<String> { Set(waiting.keys) }
    }

    private func places(_ names: String...) -> Data {
        let entries = names.enumerated().map { index, name in
            #"{"id":\#(index + 1),"name":"\#(name)","latitude":52.5,"longitude":13.4,"country":"Germany"}"#
        }
        return Data(#"{"results":[\#(entries.joined(separator: ","))]}"#.utf8)
    }

    private func model(_ gate: Gate) -> PlaceSearchModel {
        let model = PlaceSearchModel()
        model.language = "en"
        model.fetch = { try await gate.fetch($0) }
        return model
    }

    /// Settles queued main-actor work. Only for showing that nothing
    /// started; a late answer is waited for with `waitForDroppedSearch`.
    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    func testTypingSendsNothingUntilSearch() async {
        let gate = Gate()
        let model = model(gate)
        for prefix in ["B", "Be", "Ber", "Berl", "Berlin"] { model.query = prefix }
        await settle()
        XCTAssertEqual(gate.asked, [], "no lookup while typing")
        XCTAssertTrue(model.canSearch)
        model.search()
        await gate.asked(for: "Berlin")
        XCTAssertEqual(gate.asked, ["Berlin"])
        XCTAssertEqual(model.state, .searching)
        gate.answer("Berlin", with: .success(places("Berlin")))
        await model.waitForSearch()
        guard case .results(let found) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(found.map(\.name), ["Berlin"])
    }

    func testEditingClearsResultsAndStopsTheSearch() async {
        let gate = Gate()
        let model = model(gate)
        model.query = "Berlin"
        model.search()
        await gate.asked(for: "Berlin")
        gate.answer("Berlin", with: .success(places("Berlin")))
        await model.waitForSearch()
        guard case .results = model.state else { return XCTFail("\(model.state)") }
        // Rows for "Berlin" no longer match what is typed: gone at once.
        model.query = "Berlin, NH"
        XCTAssertEqual(model.state, .idle)

        // Edited while a search is out: its answer is dropped.
        model.search()
        await gate.asked(for: "Berlin, NH")
        model.query = "Bern"
        gate.answer("Berlin, NH", with: .success(places("Berlin")))
        await model.waitForDroppedSearch()
        XCTAssertEqual(model.state, .idle)
    }

    /// A later search wins, whatever order the answers come back in.
    func testAnswersOutOfOrderShowTheLatestSearch() async {
        let gate = Gate()
        let model = model(gate)
        model.query = "Portland"
        model.search()
        await gate.asked(for: "Portland")
        model.query = "Porto"
        model.search()
        await gate.asked(for: "Porto")
        XCTAssertEqual(gate.pending, ["Portland", "Porto"])
        gate.answer("Porto", with: .success(places("Porto")))
        await model.waitForSearch()
        gate.answer("Portland", with: .success(places("Portland", "Portland")))
        await model.waitForDroppedSearch()
        guard case .results(let found) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(found.map(\.name), ["Porto"])
    }

    /// Search pressed twice in a row: one fetch, one answer.
    func testSearchAgainBeforeItStartsFetchesOnce() async {
        let gate = Gate()
        let model = model(gate)
        model.query = "Berlin"
        model.search()
        model.search()
        await gate.asked(for: "Berlin")
        // The first task was cancelled before it fetched.
        XCTAssertEqual(gate.asked, ["Berlin"])
        gate.answer("Berlin", with: .success(places("Berlin")))
        await model.waitForSearch()
        guard case .results = model.state else { return XCTFail("\(model.state)") }
    }

    func testOfflineFailsThenTryAgainRecovers() async {
        let gate = Gate()
        let model = model(gate)
        model.query = "Berlin"
        model.search()
        await gate.asked(for: "Berlin")
        gate.answer("Berlin", with: .failure(URLError(.notConnectedToInternet)))
        await model.waitForSearch()
        XCTAssertEqual(model.state, .failed)
        model.search()
        await gate.asked(for: "Berlin")
        gate.answer("Berlin", with: .success(places("Berlin")))
        await model.waitForSearch()
        guard case .results = model.state else { return XCTFail("\(model.state)") }
    }

    func testNothingFoundSaysSo() async {
        let gate = Gate()
        let model = model(gate)
        model.query = " Qwxz "
        model.search()
        await gate.asked(for: "Qwxz")
        gate.answer("Qwxz", with: .success(Data(#"{"generationtime_ms":0.2}"#.utf8)))
        await model.waitForSearch()
        XCTAssertEqual(model.state, .empty("Qwxz"))
    }

    func testCancelOnDisappearDropsTheAnswer() async {
        let gate = Gate()
        let model = model(gate)
        model.query = "Berlin"
        model.search()
        await gate.asked(for: "Berlin")
        model.cancel()
        gate.answer("Berlin", with: .success(places("Berlin")))
        await model.waitForDroppedSearch()
        XCTAssertEqual(model.state, .idle)
    }

    func testTooShortAQueryCannotBeSearched() async {
        let gate = Gate()
        let model = model(gate)
        model.query = "B"
        XCTAssertFalse(model.canSearch)
        model.search()
        await settle()
        XCTAssertEqual(gate.asked, [])
        XCTAssertEqual(model.state, .idle)
    }

    // MARK: - Settings

    private func manifest(_ name: String) throws -> Manifest {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/\(name)/widget.json")))
    }

    /// Weather and Air Quality opt in; a picked place writes the name and
    /// both coordinates in the form each setting takes.
    func testPickedPlaceFillsNameAndCoordinates() throws {
        let place = GeocodedPlace(id: 1, name: "Berlin", latitude: 52.52437, longitude: 13.41053, country: "Germany")
        for name in ["weather", "air-quality"] {
            let settings = try manifest(name).settings ?? []
            XCTAssertEqual(WidgetSettingsView.placeSearchEntry(settings)?.key, "place", name)
            let coordinates = settings.filter(WidgetSettingsView.isCoordinate)
            let values = WidgetSettingsView.applying(place, to: ["unit": .string("celsius")], coordinates: coordinates)
            XCTAssertEqual(values["place"], .string("Berlin"), name)
            XCTAssertEqual(values["lat"], .string("52.5244"), name)
            XCTAssertEqual(values["lon"], .string("13.4105"), name)
            XCTAssertEqual(values["unit"], .string("celsius"), "other settings are kept: \(name)")
        }
        // Keys alone are not an opt-in.
        let plain = try Manifest.decode(from: Data(#"""
        {"schemaVersion":1,"id":"t","name":"t","entry":{"kind":"workflow"},
         "settings":[{"key":"place","type":"string"},{"key":"lat","type":"string"},{"key":"lon","type":"string"}]}
        """#.utf8))
        XCTAssertNil(WidgetSettingsView.placeSearchEntry(plain.settings ?? []))
    }

    /// A pick is one write with all three keys; undoing it back to the
    /// defaults leaves no override, so a later language change shows the
    /// default in the new language, not the old one stored.
    func testPickSavesOnceAndUndoLeavesNoOverride() throws {
        let weather = try manifest("weather")
        let settings = weather.settings ?? []
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("place-prefs-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let prefs = WidgetPrefs(fileURL: url)
        let id = weather.id

        let before = prefs.effectiveSettings(for: weather, widgetID: id).objectValue ?? [:]
        XCTAssertEqual(before["place"], .string("Seoul"), "the pane edits canonical values")
        let place = GeocodedPlace(id: 1, name: "Berlin", latitude: 52.52437, longitude: 13.41053)
        let after = WidgetSettingsView.applying(place, to: before, coordinates: settings.filter(WidgetSettingsView.isCoordinate))

        let patch = WidgetSettingsView.settingsPatch(from: before, to: after, settings: settings)
        XCTAssertEqual(Set(patch.keys), ["place", "lat", "lon"])
        prefs.setSettings(widgetID: id, patch)
        XCTAssertEqual(prefs.settings(for: id), ["place": .string("Berlin"), "lat": .string("52.5244"), "lon": .string("13.4105")])
        XCTAssertEqual(WidgetPrefs(fileURL: url).settings(for: id).count, 3, "saved, all together")

        // Undo: the pane replays the earlier draft.
        prefs.setSettings(widgetID: id, WidgetSettingsView.settingsPatch(from: after, to: before, settings: settings))
        XCTAssertEqual(prefs.settings(for: id), [:], "back to the defaults is no override at all")

        // A language switch after the undo: the card shows the default in
        // the app's language; nothing stored pins the old one.
        let korean = try XCTUnwrap(weather.localization(for: "ko")).placeDisplayDefaults(of: weather)
        XCTAssertEqual(korean["place"], .string("서울"))
        XCTAssertEqual(prefs.effectiveSettings(for: weather, widgetID: id).objectValue?["place"], .string("Seoul"))
    }

    /// A new place widget asks for its city until a place is written by any
    /// route or the default is kept; one that already has a place never
    /// asks; the question survives a relaunch.
    func testCityPromptLifecycle() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prompt-prefs-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let prefs = WidgetPrefs(fileURL: url)

        prefs.armPlacePrompt("w", key: "place")
        XCTAssertTrue(prefs.needsPlace("w"))
        XCTAssertTrue(WidgetPrefs(fileURL: url).needsPlace("w"), "kept across launches")

        // Another setting does not answer it; the place does.
        prefs.setSettings(widgetID: "w", ["unit": .string("fahrenheit")])
        XCTAssertTrue(prefs.needsPlace("w"))
        prefs.setSettings(widgetID: "w", ["place": .string("Berlin"), "lat": .string("52.52"), "lon": .string("13.41")])
        XCTAssertFalse(prefs.needsPlace("w"))
        XCTAssertFalse(WidgetPrefs(fileURL: url).needsPlace("w"))

        // Picking the default city again is an answer too (nothing stored).
        prefs.armPlacePrompt("v", key: "place")
        prefs.setSettings(widgetID: "v", ["place": JSONValue?.none])
        XCTAssertFalse(prefs.needsPlace("v"))
        XCTAssertEqual(prefs.settings(for: "v"), [:])

        // Keeping the default stores nothing.
        prefs.armPlacePrompt("k", key: "place")
        prefs.settlePlacePrompt("k")
        XCTAssertFalse(prefs.needsPlace("k"))
        XCTAssertEqual(prefs.settings(for: "k"), [:])

        // A widget that already has its own place is not asked.
        prefs.armPlacePrompt("w", key: "place")
        XCTAssertFalse(prefs.needsPlace("w"))
        // Nor one with coordinates alone (carried over from another Mac).
        prefs.setSettings(widgetID: "c", ["lat": .string("52.5"), "lon": .string("13.4")])
        prefs.armPlacePrompt("c", key: "place", locationKeys: ["lat", "lon"])
        XCTAssertFalse(prefs.needsPlace("c"))
        // Removing a widget drops its question.
        prefs.armPlacePrompt("r", key: "place")
        prefs.removeAllState(for: "r")
        XCTAssertFalse(prefs.needsPlace("r"))
        XCTAssertFalse(WidgetPrefs(fileURL: url).needsPlace("r"))
    }

    /// Only widgets that opt in to a place search are asked for a city.
    func testOnlyPlaceWidgetsAreAsked() throws {
        XCTAssertNotNil(WidgetSettingsView.placeSearchEntry(try manifest("weather").settings ?? []))
        XCTAssertNotNil(WidgetSettingsView.placeSearchEntry(try manifest("air-quality").settings ?? []))
        XCTAssertNil(WidgetSettingsView.placeSearchEntry(try manifest("system").settings ?? []))
        XCTAssertNil(WidgetSettingsView.placeSearchEntry(try manifest("today").settings ?? []))
    }

    /// The card's Show in Menu Bar says what happened and what to do next.
    func testMenuBarOutcomesExplainThemselves() {
        XCTAssertNil(MenuBarShowOutcome.shown.detail)
        XCTAssertNotNil(MenuBarShowOutcome.waitingForPermission.detail)
        XCTAssertNotNil(MenuBarShowOutcome.noRoom.detail)
        XCTAssertTrue(MenuBarShowOutcome.shown.message(for: "Weather").contains("Weather"))
    }
}
