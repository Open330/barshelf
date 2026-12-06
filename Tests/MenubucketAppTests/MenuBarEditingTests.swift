import AppKit
import BarShelfBuilder
import MenubucketCore
import SwiftUI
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

    func testKeywordSearchFindsCommonEnglishAndKoreanTerms() {
        let cpu = MenuBarIconPicker.Option(symbol: "cpu", name: "프로세서", keywords: "CPU 사용량 칩 시스템")
        let memory = MenuBarIconPicker.Option(symbol: "memorychip", name: "메모리", keywords: "RAM 사용량")
        let wifi = MenuBarIconPicker.Option(symbol: "wifi", name: "Wi-Fi", keywords: "와이파이 무선 인터넷")
        let weather = MenuBarIconPicker.Option(symbol: "cloud.sun", name: "날씨", keywords: "예보 구름 맑음 비")
        XCTAssertTrue(cpu.matches("CPU 사용"))
        XCTAssertTrue(memory.matches("RAM"))
        XCTAssertTrue(wifi.matches("와이파이"))
        XCTAssertTrue(weather.matches("날씨"))
        XCTAssertTrue(MenuBarIconPicker.options.contains { $0.symbol == "memorychip" && $0.matches("RAM") })
    }

    @MainActor
    func testDefaultResetsSavedCustomIconAndAdvancedTrimsToNil() {
        var stored: String? = "🔥"
        let picker = MenuBarIconPicker(icon: Binding(get: { stored }, set: { stored = $0 }))
        XCTAssertEqual(picker.customIcon, "🔥")
        XCTAssertEqual(picker.advancedIcon.wrappedValue, "🔥")
        picker.chooseDefault()
        XCTAssertNil(stored)
        XCTAssertNil(picker.customIcon)
        picker.advancedIcon.wrappedValue = "  bolt.fill  "
        XCTAssertEqual(stored, "bolt.fill")
        XCTAssertNil(picker.customIcon)
        picker.advancedIcon.wrappedValue = "   "
        XCTAssertNil(stored)
    }

    /// Create's Details step uses the same picker: "Default" is the
    /// template's suggested icon, and a pick survives a later template.
    @MainActor
    func testCreateIconChoiceDefaultsToTheSuggestedIcon() throws {
        let model = WidgetBuilderModel(existingGroups: [])
        let template = try XCTUnwrap(WidgetBuilderModel.commandTemplates.first)
        XCTAssertNil(model.iconChoice)
        XCTAssertEqual(model.icon, "square.grid.2x2")
        model.applyCommandTemplate(template)
        XCTAssertNil(model.iconChoice)
        XCTAssertEqual(model.icon, template.suggestedIcon)

        let picker = MenuBarIconPicker(icon: Binding(get: { model.iconChoice }, set: { model.iconChoice = $0 }))
        picker.advancedIcon.wrappedValue = " gauge.badge.plus "
        XCTAssertEqual(model.iconChoice, "gauge.badge.plus")
        model.applyCommandTemplate(template)
        XCTAssertEqual(model.icon, "gauge.badge.plus", "a template must not undo a pick")
        picker.chooseDefault()
        XCTAssertNil(model.iconChoice)
        XCTAssertEqual(model.icon, template.suggestedIcon)
    }

    /// Create used to offer its own twelve symbols; the shared picker keeps them.
    func testCuratedIconsCoverCreatesFormerChoices() {
        let symbols = Set(MenuBarIconPicker.options.map(\.symbol))
        for symbol in ["square.grid.2x2", "terminal", "folder", "chart.bar", "bell", "calendar",
                       "clock", "cube.box", "network", "tag"] {
            XCTAssertTrue(symbols.contains(symbol), symbol)
        }
    }

    func testArrowKeysFollowGridRows() {
        XCTAssertNil(MenuBarIconPicker.move(from: 0, direction: .left, columns: 3, count: 8))
        XCTAssertNil(MenuBarIconPicker.move(from: 2, direction: .right, columns: 3, count: 8))
        XCTAssertEqual(MenuBarIconPicker.move(from: 3, direction: .right, columns: 3, count: 8), 4)
        XCTAssertEqual(MenuBarIconPicker.move(from: 6, direction: .up, columns: 3, count: 8), 3)
        XCTAssertEqual(MenuBarIconPicker.move(from: 4, direction: .down, columns: 3, count: 8), 7)
        XCTAssertNil(MenuBarIconPicker.move(from: 5, direction: .down, columns: 3, count: 8))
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

    func testDragFindsBothEndGapsAndSkipsProfilesAtTheEdges() {
        let layout = ClusterReorderGeometry(count: 5, spacing: .stacked, zoom: 1)
        let ids = ["system", "system", "today", "weather", "weather"]
        let source = 2
        for (x, expected) in [(layout.gap(0, spreadingAround: source) - 20, 0),
                              (layout.gap(5, spreadingAround: source) + 20, 5)] {
            XCTAssertEqual(layout.closestGap(to: x, spreadingAround: source, widgetIDs: ids), expected)
        }
        for skipped in [1, 4] {
            XCTAssertNotEqual(layout.closestGap(to: layout.gap(skipped, spreadingAround: source),
                                               spreadingAround: source, widgetIDs: ids), skipped)
        }
    }

}
