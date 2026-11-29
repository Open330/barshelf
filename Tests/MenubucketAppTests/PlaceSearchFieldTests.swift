import Foundation
import XCTest

@testable import MenubucketApp
import MenubucketCore

/// The City row: search states with a stubbed fetch (no network), and what
/// a picked place writes into Weather's and Air Quality's settings.
@MainActor
final class PlaceSearchFieldTests: XCTestCase {
    private func model(_ fetch: @escaping (URL) async throws -> Data) -> PlaceSearchModel {
        let model = PlaceSearchModel()
        model.language = "en"
        model.debounce = .zero
        model.fetch = fetch
        return model
    }

    private let berlin = Data(#"{"results":[{"id":2950159,"name":"Berlin","latitude":52.52437,"longitude":13.41053,"admin1":"Land Berlin","country":"Germany","country_code":"DE"}]}"#.utf8)

    func testFindsPlaces() async {
        var asked: [URL] = []
        let model = model { url in asked.append(url); return self.berlin }
        model.query = "Berlin"
        await model.run()
        guard case .results(let places) = model.state else { return XCTFail("\(model.state)") }
        XCTAssertEqual(places.map(\.name), ["Berlin"])
        XCTAssertEqual(asked.last?.host, PlaceSearch.host)
    }

    func testNothingFoundSaysSo() async {
        let model = model { _ in Data(#"{"generationtime_ms":0.2}"#.utf8) }
        model.query = "Qwxz"
        await model.run()
        XCTAssertEqual(model.state, .empty("Qwxz"))
    }

    func testOfflineFailsThenRecoversOnTryAgain() async {
        var offline = true
        let model = model { _ in
            if offline { throw URLError(.notConnectedToInternet) }
            return self.berlin
        }
        model.query = "Berlin"
        await model.run()
        XCTAssertEqual(model.state, .failed)
        offline = false
        await model.run()
        guard case .results = model.state else { return XCTFail("\(model.state)") }
    }

    func testTooShortAQueryDoesNotSearch() async {
        var calls = 0
        let model = model { _ in calls += 1; return self.berlin }
        model.query = "B"
        await model.run()
        XCTAssertEqual(model.state, .idle)
        XCTAssertEqual(calls, 0)
    }

    /// Weather and Air Quality get the City row, and a picked place writes
    /// the name and both coordinates in the form each setting takes.
    func testPickedPlaceFillsNameAndCoordinates() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let place = GeocodedPlace(id: 1, name: "Berlin", latitude: 52.52437, longitude: 13.41053, country: "Germany")
        for name in ["weather", "air-quality"] {
            let manifest = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/\(name)/widget.json")))
            let settings = manifest.settings ?? []
            XCTAssertTrue(WidgetSettingsView.searchesPlace(settings), name)
            let coordinates = settings.filter(WidgetSettingsView.isCoordinate)
            let values = WidgetSettingsView.applying(place, to: ["unit": .string("celsius")], coordinates: coordinates)
            XCTAssertEqual(values["place"], .string("Berlin"), name)
            XCTAssertEqual(values["lat"], .string("52.5244"), name)
            XCTAssertEqual(values["lon"], .string("13.4105"), name)
            XCTAssertEqual(values["unit"], .string("celsius"), "other settings are kept: \(name)")
        }
        // A widget with a place but no coordinates keeps a plain text row.
        let plain = try Manifest.decode(from: Data(#"{"schemaVersion":1,"id":"t","name":"t","entry":{"kind":"workflow"},"settings":[{"key":"place","type":"string"}]}"#.utf8))
        XCTAssertFalse(WidgetSettingsView.searchesPlace(plain.settings ?? []))
    }

    /// The card's Show in Menu Bar says what happened and what to do next.
    func testMenuBarOutcomesExplainThemselves() {
        XCTAssertNil(MenuBarShowOutcome.shown.detail)
        XCTAssertNotNil(MenuBarShowOutcome.waitingForPermission.detail)
        XCTAssertNotNil(MenuBarShowOutcome.noRoom.detail)
        XCTAssertTrue(MenuBarShowOutcome.shown.message(for: "Weather").contains("Weather"))
    }
}
