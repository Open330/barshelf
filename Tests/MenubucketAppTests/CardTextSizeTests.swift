import MenubucketCore
import XCTest
@testable import MenubucketApp

final class CardTextSizeTests: XCTestCase {
    func testCardScaleAndHalfWidthPolicy() {
        XCTAssertEqual(Typography.cardScale(nil), 1)
        XCTAssertEqual(Typography.cardScale(.standard), 1)
        XCTAssertEqual(Typography.cardScale(.large), 1.25)
        XCTAssertEqual(Typography.cardScale(.extraLarge), 1.5)
        XCTAssertTrue(Typography.allowsHalfWidthCards(.standard))
        XCTAssertTrue(Typography.allowsHalfWidthCards(.large))
        XCTAssertFalse(Typography.allowsHalfWidthCards(.extraLarge))
    }

    func testLargerTextComposesWithCompactDensity() {
        XCTAssertEqual(Typography.widgetScale(.standard, compact: true), 0.85, accuracy: 0.001)
        XCTAssertEqual(Typography.widgetScale(.large, compact: true), 1.0625, accuracy: 0.001)
        XCTAssertEqual(Typography.widgetScale(.extraLarge, compact: true), 1.275, accuracy: 0.001)
        XCTAssertEqual(Typography.widgetScale(.extraLarge, compact: false), 1.5, accuracy: 0.001)
    }

    func testPreferenceRoundTripsAndDefaultsForOlderFiles() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let preferences = AppPreferences(cardTextSize: .extraLarge)
        XCTAssertEqual(try decoder.decode(AppPreferences.self, from: encoder.encode(preferences)), preferences)
        for json in ["{}", #"{"cardTextSize":"unknown","popupHeight":"tall"}"#] {
            let decoded = try decoder.decode(AppPreferences.self, from: Data(json.utf8))
            XCTAssertEqual(decoded.cardTextSize, .standard)
        }
    }
}
