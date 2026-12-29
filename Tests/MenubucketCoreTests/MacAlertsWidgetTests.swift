import XCTest
@testable import MenubucketCore

/// Mac Alerts: disk, CPU load and temperature notifications. A reading that is
/// missing must be neither true nor false, or the alert would re-arm.
final class MacAlertsWidgetTests: XCTestCase {
    private func evaluate(
        freeGB: Double? = 200, load: Double? = 2, cores: Double = 8, temp: Double? = 50,
        settings: [String: JSONValue] = [:]
    ) throws -> WorkflowEngine.Output {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("widgets/mac-alerts/workflow.json")
        func number(_ value: Double?) -> JSONValue { value.map(JSONValue.number) ?? .null }
        return try WorkflowEngine.evaluate(
            try WorkflowDefinition.decode(from: try Data(contentsOf: url)),
            sources: ["data": .object([
                "disk": .object(["free": number(freeGB.map { $0 * 1_000_000_000 })]),
                "cpu": .object(["coreCount": .number(cores), "loadAverage": .object(["5m": number(load)])]),
                "sensors": .object(["cpu": number(temp)]),
            ])],
            settings: .object(settings)
        )
    }

    private func active(_ id: String, _ output: WorkflowEngine.Output, line: UInt = #line) throws -> Bool? {
        try XCTUnwrap(output.alerts.first { $0.id == id }, line: line).active
    }

    private func texts(_ node: UINode) -> [String] {
        guard node.hidden != true else { return [] }
        return [node.text, node.title].compactMap { $0 } + (node.children ?? []).flatMap(texts)
    }

    func testAQuietMacRaisesNothing() throws {
        let output = try evaluate()
        for id in ["disk", "cpu", "temperature"] { XCTAssertEqual(try active(id, output), false, id) }
        XCTAssertEqual(texts(output.viewTree), ["Free disk space", "200 GB", "CPU temperature", "50 °C"],
                       "CPU load is off until someone turns it on")
    }

    func testEachThreshold() throws {
        XCTAssertEqual(try active("disk", evaluate(freeGB: 19.9)), true)
        XCTAssertEqual(try active("disk", evaluate(freeGB: 20)), false)
        XCTAssertEqual(try active("disk", evaluate(freeGB: 40, settings: ["diskGB": .number(50)])), true)
        XCTAssertEqual(try active("temperature", evaluate(temp: 95)), true)
        XCTAssertEqual(try active("temperature", evaluate(temp: 94.9)), false)
        let on: [String: JSONValue] = ["cpuAlert": .bool(true)]
        XCTAssertEqual(try active("cpu", evaluate(load: 8, settings: on)), true)
        XCTAssertEqual(try active("cpu", evaluate(load: 7.9, settings: on)), false)
        XCTAssertEqual(try active("cpu", evaluate(load: 80)), false, "off by default")
    }

    func testAMissingReadingIsNotAnAllClear() throws {
        let output = try evaluate(freeGB: nil, load: nil, temp: nil, settings: ["cpuAlert": .bool(true)])
        for id in ["disk", "cpu", "temperature"] { XCTAssertNil(try active(id, output), id) }
        XCTAssertNil(try active("cpu", evaluate(cores: 0, settings: ["cpuAlert": .bool(true)])))
        XCTAssertEqual(texts(output.viewTree).filter { $0 == "—" }.count, 3)
    }

    func testTurningEveryAlertOffSaysSo() throws {
        let output = try evaluate(freeGB: 1, load: 80, temp: 110,
                                  settings: ["diskAlert": .bool(false), "tempAlert": .bool(false)])
        for id in ["disk", "cpu", "temperature"] { XCTAssertEqual(try active(id, output), false, id) }
        XCTAssertEqual(texts(output.viewTree).first, "All alerts are off", "\(output.viewTree)")
    }
}
