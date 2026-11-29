import AppKit
import MenubucketCore
import XCTest
@testable import MenubucketApp

final class MenuBarEditingTests: XCTestCase {
    func testIconSearchMatchesLocalizedNamesAndSymbolNames() {
        let option = MenuBarIconPicker.Option(symbol: "chart.bar", name: "막대 차트")
        XCTAssertTrue(option.matches("  막대 BAR "))
        XCTAssertTrue(option.matches("chart.bar"))
        XCTAssertTrue(option.matches(""))
        XCTAssertFalse(option.matches("line"))
    }

    func testCuratedIconsAreDistinctAndAvailable() {
        let symbols = MenuBarIconPicker.options.map(\.symbol)
        XCTAssertEqual(Set(symbols).count, symbols.count)
        for symbol in symbols {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol)
        }
    }

    func testDragSpreadsDropTargetsWithoutMovingTheGrabbedChip() {
        let layout = ClusterReorderGeometry(count: MenuBarClusterPolicy.maxChips, spacing: .stacked, zoom: 1)
        for source in 0..<layout.folded.count {
            XCTAssertEqual(
                layout.spreadOrigin(around: source) + layout.spread.collapsedX(source),
                layout.foldedOrigin + layout.folded.collapsedX(source), accuracy: 0.001
            )
            XCTAssertGreaterThanOrEqual(layout.spreadOrigin(around: source), 0)
            XCTAssertLessThanOrEqual(layout.spreadOrigin(around: source) + layout.spread.itemWidth, layout.width)
            let foldedDistance = layout.gap(3) - layout.gap(2)
            let dragDistance = layout.gap(3, spreadingAround: source) - layout.gap(2, spreadingAround: source)
            XCTAssertGreaterThan(dragDistance, foldedDistance)
        }
    }

    func testDragNeverOffersToSplitProfilesOfTheSameWidget() {
        let layout = ClusterReorderGeometry(count: 4, spacing: .stacked, zoom: 1)
        let ids = ["today", "system", "system", "weather"]
        for index in [0, 1, 3, 4] {
            XCTAssertEqual(layout.closestGap(to: layout.gap(index, spreadingAround: 2),
                                            spreadingAround: 2, widgetIDs: ids), index)
        }
        XCTAssertNotEqual(layout.closestGap(to: layout.gap(2, spreadingAround: 2),
                                           spreadingAround: 2, widgetIDs: ids), 2)
    }
}
