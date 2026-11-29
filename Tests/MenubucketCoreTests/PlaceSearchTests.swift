import Foundation
import XCTest

@testable import MenubucketCore

/// City search for Weather and Air Quality: Open-Meteo geocoding responses,
/// as fixtures; no test reaches the network.
final class PlaceSearchTests: XCTestCase {
    /// Two places called Portland, names in Korean, as the service answers
    /// `?name=Portland&language=ko`.
    private let portland = Data(#"""
    {"results":[
      {"id":5746545,"name":"포틀랜드","latitude":45.52345,"longitude":-122.67621,"elevation":15.0,
       "feature_code":"PPLA2","country_code":"US","admin1":"오리건 주","country":"미국","timezone":"America/Los_Angeles","population":652503},
      {"id":4975802,"name":"포틀랜드","latitude":43.66147,"longitude":-70.25533,
       "country_code":"US","admin1":"메인 주","country":"미국"},
      {"id":1,"name":"","latitude":10,"longitude":10},
      {"id":2,"name":"Nowhere","latitude":200,"longitude":10}
    ],"generationtime_ms":0.6}
    """#.utf8)

    func testParsesPlacesAndTellsSameNamesApart() throws {
        let places = try PlaceSearch.parse(portland)
        XCTAssertEqual(places.count, 2, "a nameless entry and an impossible latitude are skipped")
        XCTAssertEqual(places.map(\.name), ["포틀랜드", "포틀랜드"])
        XCTAssertEqual(places.map(\.detail), ["오리건 주, 미국", "메인 주, 미국"])
        XCTAssertNotEqual(places[0].id, places[1].id)
        XCTAssertEqual(places[0].latitudeText, "45.5234", "45.52345 is just under the half in binary")
        XCTAssertEqual(places[0].longitudeText, "-122.6762")
        XCTAssertEqual(places[0].countryCode, "US")
    }

    /// Ids come from the network: anything but a whole number that fits is
    /// skipped (never trapped on, never made up), and a repeated id keeps its
    /// first place.
    func testOnlyExactUniqueIdsAreKept() throws {
        let data = Data(#"""
        {"results":[
          {"id":1e30,"name":"Huge","latitude":1,"longitude":1},
          {"id":-1e300,"name":"Tiny","latitude":1,"longitude":1},
          {"name":"No id","latitude":1,"longitude":1},
          {"id":2.5,"name":"Half","latitude":1,"longitude":1},
          {"id":"7","name":"Text","latitude":1,"longitude":1},
          {"id":true,"name":"Yes","latitude":1,"longitude":1},
          {"id":42,"name":"First","latitude":1,"longitude":1},
          {"id":42,"name":"Again","latitude":2,"longitude":2},
          {"id":43.0,"name":"Whole","latitude":3,"longitude":3}
        ]}
        """#.utf8)
        let places = try PlaceSearch.parse(data)
        XCTAssertEqual(places.map(\.name), ["First", "Whole"])
        XCTAssertEqual(places.map(\.id), [42, 43])
    }

    func testNoResultsIsAnEmptyListNotAnError() throws {
        XCTAssertEqual(try PlaceSearch.parse(Data(#"{"generationtime_ms":0.3}"#.utf8)), [])
    }

    func testServiceErrorsAndOtherPagesThrow() {
        XCTAssertThrowsError(try PlaceSearch.parse(Data(#"{"error":true,"reason":"Parameter count must be between 1 and 100."}"#.utf8))) {
            XCTAssertEqual($0 as? PlaceSearch.ParseError, .unexpectedResponse("Parameter count must be between 1 and 100."))
        }
        XCTAssertThrowsError(try PlaceSearch.parse(Data("<html>captive portal</html>".utf8)))
    }

    func testRegionRepeatingTheNameIsLeftOut() {
        let seoul = GeocodedPlace(id: 1, name: "서울", latitude: 37.566, longitude: 126.9784, region: "서울", country: "대한민국")
        XCTAssertEqual(seoul.detail, "대한민국")
        XCTAssertEqual(GeocodedPlace(id: 2, name: "Atlantis", latitude: 0, longitude: 0).detail, "")
    }

    func testRequestCarriesOnlyTheNameAndLanguage() throws {
        let url = try XCTUnwrap(PlaceSearch.url(query: "  부산 ", language: "ko-KR"))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, PlaceSearch.host)
        XCTAssertEqual(components.path, "/v1/search")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items, ["name": "부산", "count": "\(PlaceSearch.resultLimit)", "language": "ko", "format": "json"])
        XCTAssertNil(PlaceSearch.url(query: " a ", language: "en"), "one letter is not worth a request")
    }

    func testLanguageCodes() {
        XCTAssertEqual(PlaceSearch.languageCode("ko"), "ko")
        XCTAssertEqual(PlaceSearch.languageCode("en_US"), "en")
        XCTAssertEqual(PlaceSearch.languageCode("zh-Hans-CN"), "zh")
        XCTAssertEqual(PlaceSearch.languageCode(""), "en")
    }

    func testCoordinateText() {
        XCTAssertEqual(PlaceSearch.coordinateText(37.566), "37.566")
        XCTAssertEqual(PlaceSearch.coordinateText(-122.4194155), "-122.4194")
        XCTAssertEqual(PlaceSearch.coordinateText(10), "10")
        XCTAssertEqual(PlaceSearch.coordinateText(-0.00001), "0")
    }

    /// Only the place setting's default has a display form ("서울" for
    /// "Seoul"); every other default (coordinates, options, numbers) is
    /// data and is never translated.
    func testOnlyThePlaceDefaultHasADisplayForm() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["weather", "air-quality"] {
            let manifest = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/\(name)/widget.json")))
            XCTAssertEqual(manifest.settings?.filter(\.looksUpPlace).map(\.key), ["place"], name)
            let korean = try XCTUnwrap(manifest.localization(for: "ko"))
            XCTAssertEqual(korean.placeDisplayDefaults(of: manifest), ["place": .string("서울")], name)
            XCTAssertEqual(manifest.settingsDefaults().objectValue?["place"], .string("Seoul"), "the canonical default stays: \(name)")
        }
        // Without the opt-in, a matching default is left alone.
        let plain = try Manifest.decode(from: Data(#"""
        {"schemaVersion":1,"id":"t","name":"t","entry":{"kind":"workflow"},
         "settings":[{"key":"place","type":"string","default":"Seoul"},{"key":"unit","type":"enum","options":["Seoul"],"default":"Seoul"}],
         "localizations":{"ko":{"Seoul":"서울"}}}
        """#.utf8))
        XCTAssertEqual(try XCTUnwrap(plain.localization(for: "ko")).placeDisplayDefaults(of: plain), [:])
    }
}
