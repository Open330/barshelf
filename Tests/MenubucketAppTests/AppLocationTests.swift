import XCTest
@testable import MenubucketApp

final class AppLocationTests: XCTestCase {
    private func shouldMove(_ path: String) -> Bool {
        AppLocation.shouldMove(
            appURL: URL(fileURLWithPath: path), downloads: URL(fileURLWithPath: "/Users/someone/Downloads")
        )
    }

    func testACopyOpenedFromWhereItWasDownloadedShouldMove() {
        XCTAssertTrue(shouldMove("/private/var/folders/ab/cd/T/AppTranslocation/0A1B/d/BarShelf.app"))
        XCTAssertTrue(shouldMove("/Users/someone/Downloads/BarShelf.app"))
        XCTAssertTrue(shouldMove("/Users/someone/Downloads/BarShelf-0.7.53-arm64/BarShelf.app"))
    }

    func testOtherPlacesAreLeftAlone() {
        XCTAssertFalse(shouldMove("/Applications/BarShelf.app"))
        XCTAssertFalse(shouldMove("/Users/someone/Applications/BarShelf.app"))
        XCTAssertFalse(shouldMove("/Users/someone/Downloads2/BarShelf.app"))
        XCTAssertFalse(shouldMove("/Users/someone/barshelf/dist/BarShelf.app"))
        // `swift run`: no bundle at all.
        XCTAssertFalse(shouldMove("/Users/someone/Downloads/barshelf/.build/debug"))
    }
}
