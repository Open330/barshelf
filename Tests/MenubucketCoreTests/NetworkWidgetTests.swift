import XCTest
@testable import MenubucketCore

final class NetworkWidgetTests: XCTestCase {
    private func definition() throws -> WorkflowDefinition {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try WorkflowDefinition.decode(
            from: try Data(contentsOf: root.appendingPathComponent("widgets/network/workflow.json"))
        )
    }

    private func render(
        available: Bool = true,
        interface: JSONValue = .string("en0"),
        address: JSONValue = .string("192.168.0.8"),
        download: JSONValue,
        upload: JSONValue,
        display: String
    ) throws -> WorkflowEngine.Output {
        try WorkflowEngine.evaluate(
            try definition(),
            sources: ["data": .object(["network": .object([
                "available": .bool(available),
                "interface": interface,
                "address": address,
                "download": download,
                "upload": upload,
                "received": .number(8_000_000),
                "sent": .number(2_000_000),
            ])])],
            settings: .object(["menuBarDisplay": .string(display), "interface": .string("all")])
        )
    }

    private func text(_ node: UINode) -> String {
        (node.text ?? "") + ((node.children ?? []) + (node.items ?? [])).map(text).joined(separator: "\n")
    }

    func testSavedActivityPreferenceKeepsDotsWithAccessibleRates() throws {
        let output = try render(download: .number(1_250_000), upload: .number(500), display: "activity")
        XCTAssertEqual((output.statusMetrics ?? []).map(\.label), ["", ""])
        XCTAssertEqual((output.statusMetrics ?? []).map(\.value), ["", ""])
        XCTAssertEqual((output.statusMetrics ?? []).map(\.active), [true, true])
        XCTAssertEqual((output.statusMetrics ?? []).map(\.accessibilityLabel), ["Download 1.3 MB/s", "Upload 500 B/s"])
    }

    func testSpeedShowsBothFormattedRatesIncludingGigabytes() throws {
        let output = try render(download: .number(1_250_000), upload: .number(2_500_000_000), display: "speed")
        XCTAssertEqual((output.statusMetrics ?? []).map(\.label), ["↓", "↑"])
        XCTAssertEqual((output.statusMetrics ?? []).map(\.value), ["1.3 MB/s", "2.5 GB/s"])
        XCTAssertTrue(output.statusTooltip?.contains("1.3 MB/s") == true)
        XCTAssertTrue(output.statusTooltip?.contains("2.5 GB/s") == true)
    }

    func testFirstSampleShowsMeasuringWithoutArrowsOrZeroRates() throws {
        let output = try render(download: .null, upload: .null, display: "speed")
        let metrics = MenuBarPolicy.normalizedMetrics(output.statusMetrics ?? [])
        XCTAssertEqual(metrics.map(\.value), ["Measuring…"])
        XCTAssertEqual(metrics.map(\.label), [""])
        XCTAssertEqual(output.viewTree.children?.first?.text, "Measuring…")
        XCTAssertFalse(text(output.viewTree).contains("↑"))
        XCTAssertFalse(text(output.viewTree).contains("↓"))
    }

    func testDefaultFormatLeadsWithDownloadAndUsesDecimalUnits() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let manifest = try Manifest.decode(from: Data(contentsOf: root.appendingPathComponent("widgets/network/widget.json")))
        let mode = try XCTUnwrap(manifest.settingsDefaults().objectValue?["menuBarDisplay"]?.stringValue)
        XCTAssertEqual(mode, "speed")

        for (bytes, expected) in [(0.0, "0 B/s"), (999, "999 B/s"), (1_200, "1.2 KB/s"),
                                  (999_960, "1 MB/s"), (3_200_000, "3.2 MB/s"), (999_960_000, "1 GB/s"),
                                  (2_500_000_000, "2.5 GB/s")] {
            let output = try render(download: .number(bytes), upload: .number(830_000), display: mode)
            let metrics = try XCTUnwrap(output.statusMetrics)
            XCTAssertEqual(output.viewTree.children?.first?.text, "↓ \(expected)")
            XCTAssertEqual(metrics.first?.value, expected)
            XCTAssertEqual(output.viewTree.children?[1].text, "↑ 830 KB/s")
            let snapshot = WidgetSnapshot(widgetID: manifest.id, statusMetrics: metrics,
                                          statusPresentation: output.statusPresentation)
            let entry = MenuBarPolicy.buildEntry(MenuBarEntryInputs(
                widgetID: manifest.id, name: manifest.name, manifestIcon: manifest.icon,
                statusItem: manifest.statusItem, placement: MenuBarPlacement(enabled: true),
                snapshot: snapshot, isSymbolName: { _ in true }
            )).entry
            // Digit padding stabilizes the item's width without changing its reading.
            XCTAssertEqual(entry.metrics.first.map { MenuBarPolicy.spoken($0.value) }, expected)
            XCTAssertEqual(entry.metrics.first?.label, "↓")
            let chip = try XCTUnwrap(MenuBarClusterPolicy.chips(from: [entry]).first)
            XCTAssertEqual(chip.value, expected)
        }
    }

    func testOfflineKeepsTheCardAndAccessibleStateUseful() throws {
        let output = try render(
            available: false, interface: .null, address: .null,
            download: .null, upload: .null, display: "activity"
        )
        XCTAssertTrue(text(output.viewTree).contains("Offline"))
        XCTAssertTrue(text(output.viewTree).contains("No local address"))
        XCTAssertEqual((output.statusMetrics ?? []).map(\.accessibilityLabel), ["Download unavailable", "Upload unavailable"])
    }
}
