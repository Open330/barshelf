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
        XCTAssertEqual(en["startTime"], .string("9:05\u{202F}AM"))
        XCTAssertEqual(en["endTime"], .string("9:30\u{202F}AM"))
        XCTAssertEqual(en["timeRange"], .string("9:05\u{2009}\u{2013}\u{2009}9:30\u{202F}AM"))
        let ko = value([event("sync", at(8, 9, 5), minutes: 25)], locale: "ko")
        XCTAssertEqual(ko["day"], .string("12월 8일 (화)"))
        XCTAssertEqual(ko["startTime"], .string("오전\u{00A0}9:05"))
        XCTAssertEqual(ko["timeRange"], .string("오전\u{00A0}9:05~9:30"))
    }

    /// Times read the way macOS writes them, not "04:11 AM–05:11 AM" or
    /// "오전 04:12–오전 05:12": one AM/PM for a range within it, the hour
    /// without a leading zero on a 12-hour clock, and the locale's own
    /// 24-hour form. The strings are Foundation's, with the space after
    /// "오전"/"오후" made no-break so a narrow card never splits it from its
    /// time; the locales are fixed, so the machine's own settings do not
    /// matter.
    func testTimesAndRangesAreWrittenTheWayMacOSWritesThem() {
        var h23 = Locale.Components(identifier: "en")
        h23.hourCycle = .zeroToTwentyThree
        let locales: [(String, Locale)] = [
            ("en_US", Locale(identifier: "en_US")), ("ko_KR", Locale(identifier: "ko_KR")),
            ("en_GB", Locale(identifier: "en_GB")), ("en, 24-hour", Locale(components: h23)),
        ]
        // start, end, then per locale: timeRange, startTime, endTime.
        let thin = "\u{2009}\u{2013}\u{2009}", nb = "\u{202F}"
        let cases: [(Date, Date, [[String]])] = [
            (at(8, 4, 11), at(8, 5, 11), [
                ["4:11\(thin)5:11\(nb)AM", "4:11\(nb)AM", "5:11\(nb)AM"],
                ["오전\u{00A0}4:11~5:11", "오전\u{00A0}4:11", "오전\u{00A0}5:11"],
                ["04:11\(thin)05:11", "04:11", "05:11"],
                ["04:11\(thin)05:11", "04:11", "05:11"],
            ]),
            (at(8, 11, 30), at(8, 13, 0), [
                ["11:30\(nb)AM\(thin)1:00\(nb)PM", "11:30\(nb)AM", "1:00\(nb)PM"],
                ["오전\u{00A0}11:30 ~ 오후\u{00A0}1:00", "오전\u{00A0}11:30", "오후\u{00A0}1:00"],
                ["11:30\(thin)13:00", "11:30", "13:00"],
                ["11:30\(thin)13:00", "11:30", "13:00"],
            ]),
            (at(8, 16, 11), at(8, 17, 11), [
                ["4:11\(thin)5:11\(nb)PM", "4:11\(nb)PM", "5:11\(nb)PM"],
                ["오후\u{00A0}4:11~5:11", "오후\u{00A0}4:11", "오후\u{00A0}5:11"],
                ["16:11\(thin)17:11", "16:11", "17:11"],
                ["16:11\(thin)17:11", "16:11", "17:11"],
            ]),
        ]
        for (start, end, expected) in cases {
            for ((name, locale), strings) in zip(locales, expected) {
                let picked = CalendarDigest.value(
                    of: [Event(title: "sync", start: start, end: end, allDay: false, calendar: "Work")],
                    includeAllDay: false, now: now, calendar: calendar, locale: locale
                ).objectValue ?? [:]
                XCTAssertEqual(picked["timeRange"], .string(strings[0]), name)
                XCTAssertEqual(picked["startTime"], .string(strings[1]), name)
                XCTAssertEqual(picked["endTime"], .string(strings[2]), name)
                XCTAssertEqual(picked["spansDays"], .bool(false), name)
            }
        }
    }

    /// An event that ends on a later day names both days; one that ends at
    /// midnight too, since it ends on the next day's date.
    func testARangeIntoAnotherDayNamesBothDays() {
        var h23 = Locale.Components(identifier: "en")
        h23.hourCycle = .zeroToTwentyThree
        let thin = "\u{2009}\u{2013}\u{2009}", nb = "\u{202F}"
        let cases: [(Locale, Date, Date, String)] = [
            (Locale(identifier: "en_US"), at(8, 23, 0), at(9, 1, 0), "Tue, Dec 8 at 11:00\(nb)PM\(thin)Wed, Dec 9 at 1:00\(nb)AM"),
            (Locale(identifier: "ko_KR"), at(8, 23, 0), at(9, 1, 0), "12월 8일 (화) 오후\u{00A0}11:00 ~ 12월 9일 (수) 오전\u{00A0}1:00"),
            (Locale(identifier: "en_GB"), at(8, 23, 0), at(9, 1, 0), "Tue 8 Dec at 23:00\(thin)Wed 9 Dec at 01:00"),
            (Locale(components: h23), at(8, 23, 0), at(9, 1, 0), "Tue, Dec 8 at 23:00\(thin)Wed, Dec 9 at 01:00"),
            (Locale(identifier: "en_US"), at(8, 10, 0), at(10, 11, 0), "Tue, Dec 8 at 10:00\(nb)AM\(thin)Thu, Dec 10 at 11:00\(nb)AM"),
        ]
        for (locale, start, end, expected) in cases {
            let picked = CalendarDigest.value(
                of: [Event(title: "late", start: start, end: end, allDay: false, calendar: "Work")],
                includeAllDay: false, now: now, calendar: calendar, locale: locale
            ).objectValue ?? [:]
            XCTAssertEqual(picked["timeRange"], .string(expected), locale.identifier)
            XCTAssertEqual(picked["spansDays"], .bool(true), locale.identifier)
        }
        // A malformed event that ends before it starts is not a crash.
        let backwards = value([Event(title: "odd", start: at(8, 10, 0), end: at(8, 9, 0), allDay: false, calendar: "Work")])
        XCTAssertEqual(backwards["status"], .string("ok"))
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

    private func render(_ data: JSONValue, locale: String = "en", size: String = "M",
                        errors: [String: JSONValue] = [:]) throws -> (status: String?, tooltip: String?, texts: [String]) {
        try renderTree(data, locale: locale, size: size, errors: errors).summary
    }

    private func renderTree(_ data: JSONValue, locale: String = "en", size: String = "M",
                            errors: [String: JSONValue] = [:]) throws -> (tree: UINode, summary: (status: String?, tooltip: String?, texts: [String])) {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("widgets/next-meeting")
        let manifest = try Manifest.decode(from: Data(contentsOf: dir.appendingPathComponent("widget.json")))
        let workflow = try WorkflowDefinition.decode(from: Data(contentsOf: dir.appendingPathComponent("workflow.json")))
        let definition = manifest.localization(for: locale)?.workflow(workflow) ?? workflow
        let output = try WorkflowEngine.evaluate(
            definition, sources: ["data": data], settings: manifest.settingsDefaults(),
            widget: .object(["locale": .string(locale), "size": .string(size)]), errors: errors
        )
        func texts(_ node: UINode) -> [String] {
            [node.text, node.title, node.subtitle].compactMap { $0 } + (node.children ?? []).flatMap(texts)
        }
        return (output.viewTree, (output.statusLabel, output.statusTooltip, texts(output.viewTree)))
    }

    /// At half width the countdown badge goes under the title: beside it, a
    /// long one ("22시간 30분 후") squeezed the title to "디자 / 인…". At
    /// full width they share a row.
    func testTheBadgeGoesUnderTheTitleAtHalfWidth() throws {
        func all(_ node: UINode) -> [UINode] { [node] + (node.children ?? []).flatMap(all) }
        func titleRow(_ tree: UINode) -> UINode? {
            all(tree).first { $0.children?.contains { $0.type == "badge" } == true }
        }
        for locale in ["en", "ko"] {
            let data = JSONValue.object(value([event("Design review", at(8, 11, 30), minutes: 90)], locale: locale))
            let half = try XCTUnwrap(titleRow(renderTree(data, locale: locale, size: "S").tree), locale)
            XCTAssertEqual(half.type, "vstack", locale)
            XCTAssertEqual(half.children?.map(\.type), ["text", "badge"], locale)
            XCTAssertEqual(half.children?.last?.text, locale == "ko" ? "22시간 30분 후" : "In 22 hr 30 min")
            let full = try XCTUnwrap(titleRow(renderTree(data, locale: locale, size: "M").tree), locale)
            XCTAssertEqual(full.type, "hstack", locale)
            XCTAssertEqual(try render(data, locale: locale, size: "S").texts, try render(data, locale: locale).texts,
                           "same words in the same order (\(locale))")
        }
    }

    func testTheCardReadsLikeTheScriptDid() throws {
        let soon = value([event("Design review", at(7, 14, 5), location: "Room 4", url: "https://meet.google.com/abc")])
        let en = try render(.object(soon))
        XCTAssertEqual(en.status, "in 1h 5m")
        XCTAssertEqual(en.tooltip, "Design review · In 1 hr 5 min")
        XCTAssertEqual(en.texts, ["Design review", "In 1 hr 5 min", "Mon, Dec 7 · 2:05\u{2009}\u{2013}\u{2009}2:35\u{202F}PM",
                                  "Work · Room 4", "Join", "Calendar"])
        let ko = try render(.object(value([event("디자인 리뷰", at(7, 14, 5))], locale: "ko")), locale: "ko")
        XCTAssertEqual(ko.status, "1시간 5분 후")
        XCTAssertEqual(ko.texts, ["디자인 리뷰", "1시간 5분 후", "12월 7일 (월) · 오후\u{00A0}2:05~2:35", "Work", "캘린더"])
    }

    /// The card's time line: the day, then the range as macOS writes it;
    /// both days for an event into the next one; all-day events as before.
    /// A host before 0.7.49 sends no `timeRange`, and the card joins the
    /// two times itself as it did.
    func testTheTimeLine() throws {
        func line(_ data: [String: JSONValue], locale: String = "en") throws -> String {
            try render(.object(data), locale: locale).texts[2]
        }
        XCTAssertEqual(try line(value([event("late", at(7, 23, 0), minutes: 120)])),
                       "Mon, Dec 7 at 11:00\u{202F}PM\u{2009}\u{2013}\u{2009}Tue, Dec 8 at 1:00\u{202F}AM")
        XCTAssertEqual(try line(value([event("late", at(7, 23, 0), minutes: 120)], locale: "ko"), locale: "ko"),
                       "12월 7일 (월) 오후\u{00A0}11:00 ~ 12월 8일 (화) 오전\u{00A0}1:00")
        XCTAssertEqual(try line(value([event("off", at(8, 0, 0), minutes: 1440, allDay: true)], includeAllDay: true)),
                       "Tue, Dec 8 · All day")
        XCTAssertEqual(try line(value([event("off", at(8, 0, 0), minutes: 1440, allDay: true)], includeAllDay: true, locale: "ko"), locale: "ko"),
                       "12월 8일 (화) · 종일")
        var old = value([event("sync", at(8, 9, 5), minutes: 25)])
        old["timeRange"] = nil
        old["spansDays"] = nil
        XCTAssertEqual(try line(old), "Tue, Dec 8 · 9:05\u{202F}AM–9:30\u{202F}AM")
    }

    /// A location that is only the call's link reads as the calendar alone:
    /// Join opens it, and the link broke mid-path in a narrow card. A place
    /// beside the link stays as written.
    func testALocationThatIsOnlyTheCallLinkIsLeftOut() throws {
        let zoom = "https://us02web.zoom.us/j/81234567890?pwd=AbCdEf.1"
        let only = try render(.object(value([event("sync", at(7, 14, 0), location: zoom)])))
        XCTAssertEqual(only.texts, ["sync", "In 1 hr", "Mon, Dec 7 · 2:00\u{2009}\u{2013}\u{2009}2:30\u{202F}PM",
                                    "Work", "Join", "Calendar"])
        let both = try render(.object(value([event("sync", at(7, 14, 0), location: "Room 4 \(zoom)")])))
        XCTAssertTrue(both.texts.contains("Work · Room 4 \(zoom)"), "\(both.texts)")
        for wrapped in ["\(zoom),", "<\(zoom)>", " \(zoom) ", "(\(zoom));"] {
            let padded = try render(.object(value([event("sync", at(7, 14, 0), location: wrapped)])))
            XCTAssertTrue(padded.texts.contains("Work"), "\(wrapped): \(padded.texts)")
        }
        let notACall = try render(.object(value([event("sync", at(7, 14, 0), location: "https://example.com/room")])))
        XCTAssertTrue(notACall.texts.contains("Work · https://example.com/room"), "\(notACall.texts)")
    }

    func testCountdownWording() throws {
        func badge(_ start: Date, minutes: Double = 30, allDay: Bool = false, locale: String = "en") throws -> (String?, String?) {
            let data = value([event("x", start, minutes: minutes, allDay: allDay)], includeAllDay: true, locale: locale)
            let out = try render(.object(data), locale: locale)
            return (out.texts[1], out.status)
        }
        XCTAssertEqual(try badge(at(7, 12, 50)).0, "Now · ends 1:20\u{202F}PM")
        XCTAssertEqual(try badge(at(7, 12, 50)).1, "now")
        XCTAssertEqual(try badge(at(7, 13, 0)).0, "Now · ends 1:30\u{202F}PM", "starting this minute is under way")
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
        XCTAssertEqual(empty.status, "No meetings")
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
        XCTAssertTrue(denied.texts.contains("설정 열기"))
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
