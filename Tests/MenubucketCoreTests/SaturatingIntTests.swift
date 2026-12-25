import XCTest
@testable import MenubucketCore

final class SaturatingIntTests: XCTestCase {
    func testOutOfRangeValuesStopAtTheLimits() {
        XCTAssertEqual(Int(saturating: 1e20), .max)
        XCTAssertEqual(Int(saturating: .infinity), .max)
        XCTAssertEqual(Int(saturating: Double(Int.max)), .max)
        XCTAssertEqual(Int(saturating: -1e20), .min)
        XCTAssertEqual(Int(saturating: -.infinity), .min)
        XCTAssertEqual(Int(saturating: .nan), 0)
    }

    func testOrdinaryValuesDropTheirFraction() {
        XCTAssertEqual(Int(saturating: 41.9), 41)
        XCTAssertEqual(Int(saturating: -41.9), -41)
        XCTAssertEqual(Int(saturating: 0), 0)
    }

    func testAnEnormousResetTimeStillReads() throws {
        let text = try XCTUnwrap(AasUsageAdapter.remainingTime(untilMs: 1e30))
        XCTAssertTrue(text.contains("d"), text)
    }
}
