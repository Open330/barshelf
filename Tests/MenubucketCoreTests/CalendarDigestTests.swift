import XCTest
@testable import MenubucketCore

/// The `calendar` source picks the event the Next Meeting script did, and the
/// widget's workflow words it the way the script's TypeScript did.
final class CalendarDigestTests: XCTestCase {
    private typealias Event = CalendarDigest.Event

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    /// Monday, December 7, 2026, 13:00 in Seoul.
    private var now: Date { at(7, 13, 0) }

    private func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func event(_ title: String, _ start: Date, minutes: Double = 30, allDay: Bool = false,
                       location: String = "", url: String = "", notes: String = "") -> Event {
        Event(title: title, start: start, end: start.addingTimeInterval(minutes * 60), allDay: allDay,
              calendar: "Work", location: location, url: url, notes: notes)
    }

    private func value(_ events: [Event], days: Int = 7, includeAllDay: Bool = false, locale: String = "en") -> [String: JSONValue] {
        CalendarDigest.value(of: events, days: days, includeAllDay: includeAllDay, now: now,
                             calendar: calendar, locale: Locale(identifier: locale)).objectValue ?? [:]
    }

    // MARK: Picking

    func testTheEarliestEventThatHasNotEndedWins() {
        let picked = value([
            event("later", at(7, 16, 0)),
            event("over", at(7, 11, 0)),
            event("under way", at(7, 12, 45)),
            event("tomorrow", at(8, 9, 0)),
        ])
        XCTAssertEqual(picked["title"], .string("under way"))
        XCTAssertEqual(picked["running"], .bool(true))
        XCTAssertEqual(picked["minutesUntil"], .number(0))
    }

    func testAllDayEventsCountOnlyWhenAsked() {
        let events = [event("holiday", at(7, 0, 0), minutes: 1440, allDay: true), event("standup", at(7, 15, 0))]
        XCTAssertEqual(value(events)["title"], .string("standup"))
        XCTAssertEqual(value(events, includeAllDay: true)["title"], .string("holiday"))
    }

    func testTheWindowIsTheLookAhead() {
        let events = [event("in nine days", at(16, 9, 0))]
        XCTAssertEqual(value(events)["status"], .string("empty"))
        XCTAssertEqual(value(events)["lookAheadDays"], .number(7))
        XCTAssertEqual(value(events, days: 10)["status"], .string("ok"))
        XCTAssertEqual(value(events, days: 99)["lookAheadDays"], .number(30), "clamped")
    }

    func testTheCountdownIsSplitForTheWorkflow() {
        let picked = value([event("review", at(9, 15, 30))])
        // 2 days, 2 hours, 30 minutes away.
        XCTAssertEqual(picked["minutesUntil"], .number(3030))
        XCTAssertEqual(picked["hoursUntil"], .number(50))
        XCTAssertEqual(picked["minutesPart"], .number(30))
        XCTAssertEqual(picked["daysUntil"], .number(2))
    }

    func testLabelsAreInTheAppsLanguage() {
        let en = value([event("sync", at(8, 9, 5), minutes: 25)])
        XCTAssertEqual(en["day"], .string("Tue, Dec 8"))
        XCTAssertEqual(en["startTime"], .string("09:05\u{202F}AM"))
        XCTAssertEqual(en["endTime"], .string("09:30\u{202F}AM"))
        let ko = value([event("sync", at(8, 9, 5), minutes: 25)], locale: "ko")
        XCTAssertEqual(ko["day"], .string("12월 8일 (화)"))
        XCTAssertEqual(ko["startTime"], .string("오전 09:05"))
    }

    // MARK: Join links

    func testAKnownMeetingHostIsPreferredAnywhere() {
        let picked = value([event("call", at(7, 14, 0), location: "Room 4",
                                  url: "https://intranet.example.com/event/1",
                                  notes: "Join: https://zoom.us/j/123?pwd=x).")])
        XCTAssertEqual(picked["meetingURL"], .string("https://zoom.us/j/123?pwd=x"))
    }

    func testTheEventsOwnURLIsTheFallbackButNotesLinksAreNot() {
        XCTAssertEqual(value([event("a", at(7, 14, 0), url: "https://example.com/room")])["meetingURL"],
                       .string("https://example.com/room"))
        XCTAssertEqual(value([event("b", at(7, 14, 0), notes: "agenda https://docs.example.com/x")])["meetingURL"],
                       .string(""))
    }

    // MARK: The widget's words

    private func render(_ data: JSONValue, locale: String = "en", errors: [String: JSONValue] = [:]) throws -> (status: String?, tooltip: String?, texts: [String]) {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("widgets/next-meeting")
        let manifest = try Manifest.decode(from: Data(contentsOf: dir.appendingPathComponent("widget.json")))
        let workflow = try WorkflowDefinition.decode(from: Data(contentsOf: dir.appendingPathComponent("workflow.json")))
        let definition = manifest.localization(for: locale)?.workflow(workflow) ?? workflow
        let output = try WorkflowEngine.evaluate(
            definition, sources: ["data": data], settings: manifest.settingsDefaults(),
            widget: .object(["locale": .string(locale)]), errors: errors
        )
        func texts(_ node: UINode) -> [String] {
            [node.text, node.title, node.subtitle].compactMap { $0 } + (node.children ?? []).flatMap(texts)
        }
        return (output.statusLabel, output.statusTooltip, texts(output.viewTree))
    }

    func testTheCardReadsLikeTheScriptDid() throws {
        let soon = value([event("Design review", at(7, 14, 5), location: "Room 4", url: "https://meet.google.com/abc")])
        let en = try render(.object(soon))
        XCTAssertEqual(en.status, "in 1h 5m")
        XCTAssertEqual(en.tooltip, "Design review · In 1 hr 5 min")
        XCTAssertEqual(en.texts, ["Design review", "In 1 hr 5 min", "Mon, Dec 7 · 02:05\u{202F}PM–02:35\u{202F}PM",
                                  "Work · Room 4", "Join", "Calendar"])
        let ko = try render(.object(value([event("디자인 리뷰", at(7, 14, 5))], locale: "ko")), locale: "ko")
        XCTAssertEqual(ko.status, "1시간 5분 후")
        XCTAssertEqual(ko.texts, ["디자인 리뷰", "1시간 5분 후", "12월 7일 (월) · 오후 02:05–오후 02:35", "Work", "캘린더"])
    }

    func testCountdownWording() throws {
        func badge(_ start: Date, minutes: Double = 30, allDay: Bool = false, locale: String = "en") throws -> (String?, String?) {
            let data = value([event("x", start, minutes: minutes, allDay: allDay)], includeAllDay: true, locale: locale)
            let out = try render(.object(data), locale: locale)
            return (out.texts[1], out.status)
        }
        XCTAssertEqual(try badge(at(7, 12, 50)).0, "Now · ends 01:20\u{202F}PM")
        XCTAssertEqual(try badge(at(7, 12, 50)).1, "Now")
        XCTAssertEqual(try badge(at(7, 13, 0)).0, "Now · ends 01:30\u{202F}PM", "starting this minute is under way")
        XCTAssertEqual(try badge(at(7, 13, 20)).0, "In 20 min")
        XCTAssertEqual(try badge(at(7, 13, 20)).1, "in 20m")
        XCTAssertEqual(try badge(at(7, 15, 0)).0, "In 2 hr")
        XCTAssertEqual(try badge(at(8, 13, 0)).0, "In 1 day")
        XCTAssertEqual(try badge(at(10, 13, 0)).1, "in 3d")
        XCTAssertEqual(try badge(at(7, 0, 0), minutes: 1440, allDay: true).0, "Today")
        XCTAssertEqual(try badge(at(7, 13, 20), locale: "ko").0, "20분 후")
        XCTAssertEqual(try badge(at(9, 13, 0), locale: "ko").1, "2일 후")
    }

    func testEmptyAndAccessStates() throws {
        let empty = try render(.object(value([], days: 1)))
        XCTAssertEqual(empty.status, "Clear")
        XCTAssertEqual(empty.texts, ["No upcoming events", "Your next 1 day is clear.", "Open Calendar"])
        let koEmpty = try render(.object(value([], locale: "ko")), locale: "ko")
        XCTAssertEqual(koEmpty.texts, ["다가오는 일정 없음", "앞으로 7일 동안 일정이 없습니다.", "캘린더 열기"])

        func failure(_ reason: PersonalDataAccessError.Reason) -> [String: JSONValue] {
            ["data": WorkflowSourceFailure.classify(PersonalDataAccessError(.calendar, reason))!.value]
        }
        let ask = try render(.null, errors: failure(.notAsked))
        XCTAssertEqual(ask.texts.first, "Allow BarShelf to read your calendars")
        XCTAssertTrue(ask.texts.contains("Allow…"))
        XCTAssertEqual(ask.status, "")
        let denied = try render(.null, locale: "ko", errors: failure(.denied))
        XCTAssertTrue(denied.texts.contains("캘린더 설정 열기"))
        let failed = try render(.null, errors: failure(.unavailable))
        XCTAssertEqual(failed.texts.first, "Couldn’t read Calendar. Try again in a moment.")
        XCTAssertEqual(failed.tooltip, "Couldn’t read Calendar")
    }

    func testTheGrantIsSensitiveAndNeedsApproval() {
        let permissions = Manifest.Permissions(calendar: true)
        let manifest = Manifest(schemaVersion: 1, id: "c", name: "c", entry: .init(kind: "workflow"), permissions: permissions)
        XCTAssertTrue(PermissionStore.requiresApproval(for: manifest))
        XCTAssertFalse(PermissionNarrowing.isCovered(permissions, by: Manifest.Permissions(reminders: true)),
                       "reminders access does not cover calendars")
        XCTAssertFalse(PermissionNarrowing.isCovered(Manifest.Permissions(), by: permissions),
                       "dropping it would unmark a sensitive widget")
    }

    /// The menu bar has room for about 14 characters.
    func testTheMenuBarLabelStaysShort() throws {
        for minutes: Double in [5, 59, 61, 125, 1439, 4320] {
            for locale in ["en", "ko"] {
                let data = value([event("X", now.addingTimeInterval(minutes * 60))], locale: locale)
                let label = try XCTUnwrap(render(.object(data), locale: locale).status)
                XCTAssertTrue((1...14).contains(label.count), "\(locale) \(minutes): \(label)")
            }
        }
    }
}
