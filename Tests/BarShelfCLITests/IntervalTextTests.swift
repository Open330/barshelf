import XCTest
@testable import BarShelfKit

final class IntervalTextTests: XCTestCase {
    func testIntervals() {
        XCTAssertEqual(BarShelfMain.intervalText(nil), "only when opened")
        XCTAssertEqual(BarShelfMain.intervalText(0.5), "500 ms")
        XCTAssertEqual(BarShelfMain.intervalText(90), "90 s")
        XCTAssertEqual(BarShelfMain.intervalText(300), "5 min")
        XCTAssertEqual(BarShelfMain.intervalText(7200), "2 h")
    }

    func testAnEnormousIntervalStillReads() {
        XCTAssertFalse(BarShelfMain.intervalText(1e30).isEmpty)
        XCTAssertFalse(BarShelfMain.intervalText(-1e30).isEmpty)
    }
}
