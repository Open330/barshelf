import Foundation
import XCTest

@testable import MenubucketCore

/// Reminders lists what is next and Weather the days ahead, from fixture
/// sources run through the shipped workflows (no Reminders, no network).
final class EverydayDepthTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func evaluate(
        _ name: String, sources: [String: JSONValue], settings: [String: JSONValue] = [:],
        locale: String? = nil, region: String? = nil
    ) throws -> WorkflowEngine.Output {
        let dir = Self.root.appendingPathComponent("widgets/\(name)")
        let manifest = try Manifest.decode(from: Data(contentsOf: dir.appendingPathComponent("widget.json")))
        let workflow = try WorkflowDefinition.decode(from: Data(contentsOf: dir.appendingPathComponent("workflow.json")))
        let definition = locale.flatMap { manifest.localization(for: $0) }?.workflow(workflow) ?? workflow
        var merged = manifest.settingsDefaults().objectValue ?? [:]
        for (key, value) in settings { merged[key] = value }
        var widget: [String: JSONValue] = [:]
        if let locale { widget["locale"] = .string(locale) }
        if let region { widget["region"] = .string(region) }
        return try WorkflowEngine.evaluate(
            definition, sources: sources, settings: .object(merged), widget: .object(widget), errors: [:]
        )
    }

    private func nodes(_ node: UINode) -> [UINode] {
        [node] + ((node.children ?? []) + (node.items ?? [])).flatMap(nodes)
    }

    private func texts(_ node: UINode) -> [String] {
        nodes(node).flatMap { [$0.text, $0.title, $0.subtitle].compactMap { $0 } }
    }

    // MARK: Reminders

    private func reminders(_ items: [[String: String]], count: Int) -> [String: JSONValue] {
        ["data": .object([
            "count": .number(Double(count)),
            "items": .array(items.map { .object($0.mapValues { .string($0) }) }),
        ])]
    }

    func testRemindersListsTheNextThreeWithDueLabels() throws {
        let sources = reminders([
            ["title": "Pay rent", "kind": "overdue", "date": "Nov 28", "time": ""],
            ["title": "Call Mom", "kind": "today", "date": "Nov 30", "time": "6:00 PM"],
            ["title": "Dentist", "kind": "tomorrow", "date": "Dec 1", "time": ""],
        ], count: 7)
        let output = try evaluate("reminders", sources: sources)
        let shown = texts(output.viewTree)
        for expected in ["7", "Pay rent", "Overdue · Nov 28", "Call Mom", "Today 6:00 PM", "Dentist", "Tomorrow", "Open Reminders"] {
            XCTAssertTrue(shown.contains(expected), "\(expected) in \(shown)")
        }
        let overdue = nodes(output.viewTree).first { $0.text == "Overdue · Nov 28" }
        XCTAssertEqual(overdue?.foreground, "warning")
        XCTAssertEqual(nodes(output.viewTree).first { $0.text == "Tomorrow" }?.foreground, "secondary")
        // Titles stay off the menu bar: the count only.
        XCTAssertEqual(output.statusLabel, "7")
        XCTAssertFalse((output.statusTooltip ?? "").contains("Pay rent"))

        let korean = try evaluate("reminders", sources: sources, locale: "ko")
        XCTAssertTrue(texts(korean.viewTree).contains("지남 · Nov 28"))
        XCTAssertTrue(texts(korean.viewTree).contains("오늘 6:00 PM"))
        XCTAssertTrue(texts(korean.viewTree).contains("미리 알림 열기"))
    }

    func testNoOpenRemindersSaysSoAndUndatedHasNoLabel() throws {
        let none = try evaluate("reminders", sources: reminders([], count: 0))
        XCTAssertTrue(texts(none.viewTree).contains("Nothing left to do"))
        XCTAssertEqual(none.statusLabel, "0")
        let undated = try evaluate("reminders", sources: reminders([["title": "Someday", "kind": "none", "date": "", "time": ""]], count: 1))
        XCTAssertTrue(texts(undated.viewTree).contains("Someday"))
        XCTAssertFalse(texts(undated.viewTree).contains("Overdue"))
    }

    /// The titles are personal: the command's output is declared sensitive
    /// (never logged or cached, no desktop widget), and it runs only the
    /// script it declares, with the language as its one free argument.
    /// It reads through the host's `reminders` source and declares just that:
    /// no command, so nothing else to approve. Ordering and labels are
    /// `RemindersDigestTests`.
    func testRemindersDeclaresWhatItReads() throws {
        let dir = Self.root.appendingPathComponent("widgets/reminders")
        let manifest = try Manifest.decode(from: Data(contentsOf: dir.appendingPathComponent("widget.json")))
        XCTAssertEqual(manifest.permissions, Manifest.Permissions(reminders: true))
        let workflow = try WorkflowDefinition.decode(from: Data(contentsOf: dir.appendingPathComponent("workflow.json")))
        XCTAssertEqual(workflow.sources.values.map(\.use), ["reminders"])
        XCTAssertEqual(workflow.sources["data"]?.optional, true)
    }

    /// Quotes, emoji and a long title render as text, one line each.
    func testRemindersCardRendersAwkwardTitles() throws {
        let output = try evaluate("reminders", sources: reminders([
            ["title": "Say \"hi\" 👋 to Mom", "kind": "today", "date": "", "time": "6:00 PM"],
        ], count: 1))
        XCTAssertTrue(texts(output.viewTree).contains("Say \"hi\" 👋 to Mom"))
        let countOnly = try evaluate("reminders", sources: ["data": .object(["count": .number(2), "items": .array([])])])
        XCTAssertTrue(texts(countOnly.viewTree).contains("2"))
        XCTAssertFalse(texts(countOnly.viewTree).contains("Nothing left to do"))
    }

    // MARK: Weather

    private func forecast() -> [String: JSONValue] {
        ["data": .object([
            "current": .object(["temperature_2m": .number(3.4), "weather_code": .number(3), "is_day": .number(1)]),
            "daily": .object([
                "time": .array(["2026-11-30", "2026-12-01", "2026-12-02", "2026-12-03"].map { .string($0) }),
                "temperature_2m_max": .array([6.6, 8.2, 4.0, 1.4].map { .number($0) }),
                "temperature_2m_min": .array([-1.2, 2.0, -3.6, -5.0].map { .number($0) }),
                "weather_code": .array([3, 61, 0, 71].map { .number($0) }),
            ]),
        ])]
    }

    func testWeatherShowsTodaysRangeAndTheNextThreeDays() throws {
        let output = try evaluate("weather", sources: forecast())
        let shown = texts(output.viewTree)
        for expected in ["H 7° · L -1°", "Tue", "Wed", "Thu", "8° 2°", "4° -4°", "1° -5°"] {
            XCTAssertTrue(shown.contains(expected), "\(expected) in \(shown)")
        }
        let symbols = nodes(output.viewTree).compactMap { $0.source?.name }
        XCTAssertTrue(symbols.contains("cloud.rain.fill"))
        XCTAssertTrue(symbols.contains("cloud.snow.fill"))

        let korean = try evaluate("weather", sources: forecast(), locale: "ko")
        for expected in ["최고 7° · 최저 -1°", "화", "수", "목"] {
            XCTAssertTrue(texts(korean.viewTree).contains(expected), "\(expected) in \(texts(korean.viewTree))")
        }
    }

    /// A half-width card keeps today's high and low and leaves the days out.
    func testHalfWidthWeatherSkipsTheDays() throws {
        let dir = Self.root.appendingPathComponent("widgets/weather")
        let manifest = try Manifest.decode(from: Data(contentsOf: dir.appendingPathComponent("widget.json")))
        let workflow = try WorkflowDefinition.decode(from: Data(contentsOf: dir.appendingPathComponent("workflow.json")))
        let output = try WorkflowEngine.evaluate(
            workflow, sources: forecast(), settings: manifest.settingsDefaults(),
            widget: .object(["size": .string("S")]), errors: [:]
        )
        XCTAssertTrue(texts(output.viewTree).contains("H 7° · L -1°"))
        XCTAssertFalse(texts(output.viewTree).contains("Tue"))
    }

    /// A day shows only with its own readings; the others still do.
    func testPartialForecastShowsTheDaysItHas() throws {
        let partial: [String: JSONValue] = ["data": .object([
            "current": .object(["temperature_2m": .number(3.4), "weather_code": .number(3), "is_day": .number(1)]),
            "daily": .object([
                "time": .array(["2026-11-30", "2026-12-01", "2026-12-02"].map { .string($0) }),
                "temperature_2m_max": .array([.number(6.6), .null, .number(4.0)]),
                "temperature_2m_min": .array([.number(-1.2), .number(2.0), .number(-3.6)]),
                "weather_code": .array([3, 61, 0].map { .number($0) }),
            ]),
        ])]
        let shown = texts(try evaluate("weather", sources: partial).viewTree)
        XCTAssertTrue(shown.contains("Wed"), "\(shown)")
        XCTAssertFalse(shown.contains("Tue"), "no high for Tuesday: \(shown)")
        XCTAssertFalse(shown.contains("Thu"), "no Thursday at all: \(shown)")
        XCTAssertFalse(shown.contains { $0.contains("nil") || $0.contains("null") }, "\(shown)")
    }

    /// The days are the place's own (timezone=auto): a city across the date
    /// line is labelled by its dates, not by the Mac's.
    func testDaysFollowThePlacesOwnDates() throws {
        let kiribati: [String: JSONValue] = ["data": .object([
            "current": .object(["temperature_2m": .number(28), "weather_code": .number(1), "is_day": .number(1)]),
            "daily": .object([
                "time": .array(["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04"].map { .string($0) }),
                "temperature_2m_max": .array([30, 31, 30, 29].map { .number($0) }),
                "temperature_2m_min": .array([25, 25, 24, 24].map { .number($0) }),
                "weather_code": .array([1, 2, 3, 80].map { .number($0) }),
            ]),
        ])]
        let shown = texts(try evaluate("weather", sources: kiribati).viewTree)
        for expected in ["Wed", "Thu", "Fri"] { XCTAssertTrue(shown.contains(expected), "\(expected) in \(shown)") }
    }

    func testWeatherWithoutDailyStillShowsNow() throws {
        let output = try evaluate("weather", sources: ["data": .object([
            "current": .object(["temperature_2m": .number(3.4), "weather_code": .number(0), "is_day": .number(1)]),
        ])])
        let shown = texts(output.viewTree)
        XCTAssertTrue(shown.contains("3°C"))
        XCTAssertFalse(shown.contains { $0.hasPrefix("H ") || $0 == "Tue" })
    }

    /// One forecast request, in °C, whatever the unit: no unit in the URL,
    /// so the region list lives in one place (`transforms.fahrenheit`).
    func testTheForecastURLIsTheSameForEveryUnit() throws {
        let dir = Self.root.appendingPathComponent("widgets/weather")
        let manifest = try Manifest.decode(from: Data(contentsOf: dir.appendingPathComponent("widget.json")))
        let workflow = try WorkflowDefinition.decode(from: Data(contentsOf: dir.appendingPathComponent("workflow.json")))
        var urls: Set<String> = []
        for (unit, region) in [("auto", "US"), ("auto", "KR"), ("fahrenheit", "DE"), ("celsius", "PR")] {
            var settings = manifest.settingsDefaults().objectValue ?? [:]
            settings["unit"] = .string(unit)
            let params = try WorkflowEngine.resolvedSourceParams(
                workflow, settings: .object(settings), widget: .object(["region": .string(region)])
            )
            let url = try XCTUnwrap(params["data"]?.objectValue?["url"]?.stringValue)
            XCTAssertFalse(url.contains("temperature_unit"), url)
            XCTAssertTrue(url.contains("daily=temperature_2m_max,temperature_2m_min,weather_code"), url)
            XCTAssertTrue(url.contains("latitude=37.57&longitude=126.98"), url)
            urls.insert(url)
        }
        XCTAssertEqual(urls.count, 1)
    }

    /// Automatic units follow the Mac's region; a chosen unit always wins.
    func testAutomaticUnitsFollowTheRegion() throws {
        func unit(_ settings: [String: JSONValue], region: String?) throws -> String? {
            try evaluate("weather", sources: forecast(), settings: settings, region: region).statusTooltip
        }
        XCTAssertTrue(try unit([:], region: "US")?.contains("°F") == true)
        XCTAssertTrue(try unit([:], region: "PR")?.contains("°F") == true, "CLDR includes Puerto Rico")
        XCTAssertTrue(try unit([:], region: "LR")?.contains("°C") == true, "not in CLDR's weather list")
        XCTAssertTrue(try unit([:], region: "DE")?.contains("°C") == true)
        // Converted, and the card says which unit it is: 3.4 °C is 38 °F.
        let american = try evaluate("weather", sources: forecast(), region: "US")
        XCTAssertTrue(texts(american.viewTree).contains("38°F"), "\(texts(american.viewTree))")
        XCTAssertTrue(texts(american.viewTree).contains("H 44° · L 30°"), "\(texts(american.viewTree))")
        XCTAssertTrue(try unit([:], region: "KR")?.contains("°C") == true)
        XCTAssertTrue(try unit([:], region: nil)?.contains("°C") == true)
        XCTAssertTrue(try unit(["unit": .string("celsius")], region: "US")?.contains("°C") == true)
        XCTAssertTrue(try unit(["unit": .string("fahrenheit")], region: "KR")?.contains("°F") == true)
    }
}
