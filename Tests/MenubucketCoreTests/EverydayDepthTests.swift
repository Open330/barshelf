import Foundation
import JavaScriptCore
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
    func testRemindersDeclaresWhatItReads() throws {
        let dir = Self.root.appendingPathComponent("widgets/reminders")
        let manifest = try Manifest.decode(from: Data(contentsOf: dir.appendingPathComponent("widget.json")))
        let exec = try XCTUnwrap(manifest.permissions?.exec?.first)
        XCTAssertEqual(exec.command, "/usr/bin/osascript")
        XCTAssertEqual(exec.sensitiveOutput, true)
        XCTAssertTrue(exec.purpose?.contains("titles") == true)
        let workflow = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("workflow.json"))) as? [String: Any]
        let command = ((workflow?["sources"] as? [String: Any])?["data"] as? [String: Any])
            .flatMap { ($0["with"] as? [String: Any])?["command"] as? [String] }
        let args = try XCTUnwrap(command).dropFirst()
        XCTAssertEqual(Array(args.dropLast()), Array(try XCTUnwrap(exec.allowedArgs?.first).dropLast()))
        XCTAssertEqual(exec.allowedArgs?.first?.last, "*")
    }

    // MARK: Reminders script (the real one, with Reminders stubbed)

    /// Runs the shipped osascript (JavaScript for Automation) source in
    /// JavaScriptCore with `Application('Reminders')` stubbed by `reminders`
    /// (dates as [y, m, d, h, min] local components; `allday` marks an all-day
    /// date), at `now` ([y, m, d, h, min]).
    private func runScript(_ reminders: String, now: [Int], lang: String = "en", breakAllday: Bool = false) throws -> [String: Any] {
        let dir = Self.root.appendingPathComponent("widgets/reminders")
        let workflow = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("workflow.json"))) as? [String: Any]
        let command = try XCTUnwrap((((workflow?["sources"] as? [String: Any])?["data"] as? [String: Any])?["with"] as? [String: Any])?["command"] as? [String])
        let script = command[4]
        let context = try XCTUnwrap(JSContext())
        var exception: String?
        context.exceptionHandler = { _, value in exception = value?.toString() }
        context.evaluateScript("""
        var DATA = \(reminders);
        function date(c) { return c ? new Date(c[0], c[1] - 1, c[2], c[3] || 0, c[4] || 0) : null; }
        function Application(name) {
          var open = DATA.filter(function (r) { return !r.completed; });
          return { reminders: {
            whose: function () { return {
              id: function () { return open.map(function (r) { return r.id; }); },
              dueDate: function () { return open.map(function (r) { return r.allday ? null : date(r.due); }); },
              alldayDueDate: function () { if (\(breakAllday)) { throw new Error('no such property'); }
                return open.map(function (r) { return r.allday ? date(r.due) : null; }); }
            }; },
            byId: function (id) { var r = DATA.filter(function (x) { return x.id === id; })[0]; return {
              completed: function () { return !!r.completedLater; },
              name: function () { return r.title; },
              dueDate: function () { return r.allday ? null : date(r.due); },
              alldayDueDate: function () { return r.allday ? date(r.due) : null; }
            }; }
          } };
        }
        """)
        context.evaluateScript(script)
        let nowMs = context.evaluateScript("date(\(now)).getTime()")!.toDouble()
        let result = context.evaluateScript("run(['\(lang)', '\(Int(nowMs))'])")
        XCTAssertNil(exception)
        let json = try XCTUnwrap(result?.toString())
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func kinds(_ output: [String: Any]) -> [String] {
        (output["items"] as? [[String: Any]] ?? []).compactMap { $0["kind"] as? String }
    }

    private func titles(_ output: [String: Any]) -> [String] {
        (output["items"] as? [[String: Any]] ?? []).compactMap { $0["title"] as? String }
    }

    func testScriptClassifiesAllDayMidnightAndUndated() throws {
        let output = try runScript("""
        [{"id":"a","title":"All-day today","due":[2026,11,30],"allday":true},
         {"id":"b","title":"Midnight tomorrow","due":[2026,12,1,0,0]},
         {"id":"c","title":"Someday"},
         {"id":"d","title":"This morning","due":[2026,11,30,8,0]}]
        """, now: [2026, 11, 30, 10, 0])
        XCTAssertEqual(output["count"] as? Int, 4)
        XCTAssertEqual(titles(output), ["This morning", "All-day today", "Midnight tomorrow"])
        // A timed reminder already past today is overdue; an all-day one is
        // today all day; an explicit midnight is a time, not "all day".
        XCTAssertEqual(kinds(output), ["overdue", "today", "tomorrow"])
        let items = output["items"] as? [[String: Any]] ?? []
        XCTAssertEqual(items[1]["time"] as? String, "")
        XCTAssertNotEqual(items[2]["time"] as? String, "")
    }

    func testScriptCountsCalendarDaysAcrossDaylightSaving() throws {
        // The night the clocks change (8 March 2026 in the US): calendar
        // days, not 24-hour spans, decide Tomorrow.
        let output = try runScript("""
        [{"id":"a","title":"Next day","due":[2026,3,8,23,0]},
         {"id":"b","title":"Two days","due":[2026,3,9,0,30]}]
        """, now: [2026, 3, 7, 23, 30])
        XCTAssertEqual(kinds(output), ["tomorrow", "date"])
    }

    /// A reminder finished between the listing and the read is skipped, and
    /// its slot goes to the next one: titles and dates are read by id.
    func testScriptSkipsOneCompletedMidReadAndKeepsPairs() throws {
        let output = try runScript("""
        [{"id":"a","title":"Done just now","due":[2026,11,30,9,0],"completedLater":true},
         {"id":"b","title":"Second","due":[2026,11,30,11,0]},
         {"id":"c","title":"Third","due":[2026,12,2,9,0]},
         {"id":"d","title":"Fourth","due":[2026,12,3,9,0]}]
        """, now: [2026, 11, 30, 10, 0])
        XCTAssertEqual(titles(output), ["Second", "Third", "Fourth"])
        XCTAssertEqual(kinds(output), ["today", "date", "date"])
    }

    func testScriptFlattensAndCapsTitles() throws {
        let long = String(repeating: "가", count: 200)
        let output = try runScript("""
        [{"id":"a","title":"Say \\"hi\\" 👋\\nto Mom\\r\\n\\tsoon","due":[2026,11,30,11,0]},
         {"id":"b","title":"\(long)","due":[2026,11,30,12,0]}]
        """, now: [2026, 11, 30, 10, 0])
        let names = titles(output)
        XCTAssertEqual(names.first, "Say \"hi\" 👋 to Mom soon")
        XCTAssertEqual(names.last?.count, 80)
        XCTAssertTrue(names.last?.hasSuffix("…") == true)
        let json = try JSONSerialization.data(withJSONObject: output)
        XCTAssertLessThan(json.count, 4096, "well under maxOutputBytes")
    }

    /// When the dates cannot be read, the count still is.
    func testScriptFallsBackToTheCount() throws {
        let output = try runScript("""
        [{"id":"a","title":"One","due":[2026,11,30,11,0]},{"id":"b","title":"Two"}]
        """, now: [2026, 11, 30, 10, 0], breakAllday: true)
        XCTAssertEqual(output["count"] as? Int, 2)
        XCTAssertEqual(titles(output), [])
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
