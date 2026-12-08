import XCTest
@testable import MenubucketCore

/// The `reminders` source orders and labels what EventKit returns the way
/// the bundled widget's Apple Events script did.
final class RemindersDigestTests: XCTestCase {
    private typealias Reminder = RemindersDigest.Reminder

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    /// Monday, December 7, 2026, 13:00 in Seoul.
    private var now: Date { at(2026, 12, 7, 13, 0) }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> DateComponents {
        DateComponents(year: y, month: m, day: d)
    }

    private func timed(_ title: String, _ date: Date) -> Reminder {
        Reminder(title: title, dueDay: calendar.dateComponents([.year, .month, .day], from: date), dueTime: date)
    }

    private func items(_ reminders: [Reminder], limit: Int = 3, locale: String = "en") -> [[String: String]] {
        let value = RemindersDigest.value(
            of: reminders, limit: limit, now: now, calendar: calendar, locale: Locale(identifier: locale)
        )
        return (value.objectValue?["items"]?.arrayValue ?? []).map { item in
            (item.objectValue ?? [:]).compactMapValues(\.stringValue)
        }
    }

    func testCountsEveryReminderAndListsTheSoonest() {
        let reminders = (1...5).map { timed("R\($0)", at(2026, 12, 10 + $0, 9, 0)) }.reversed()
        let value = RemindersDigest.value(
            of: Array(reminders), now: now, calendar: calendar, locale: Locale(identifier: "en")
        )
        XCTAssertEqual(value.objectValue?["count"], .number(5))
        XCTAssertEqual(items(Array(reminders)).map { $0["title"] }, ["R1", "R2", "R3"])
    }

    func testADayOnlyReminderSortsAsTheEndOfItsDayAndUndatedLast() {
        let reminders = [
            Reminder(title: "undated", dueDay: nil, dueTime: nil),
            Reminder(title: "all day today", dueDay: day(2026, 12, 7), dueTime: nil),
            timed("tonight", at(2026, 12, 7, 22, 0)),
            timed("tomorrow morning", at(2026, 12, 8, 8, 0)),
        ]
        XCTAssertEqual(items(reminders, limit: 4).map { $0["title"] },
                       ["tonight", "all day today", "tomorrow morning", "undated"])
    }

    func testKindsFollowCalendarDays() {
        let reminders = [
            timed("an hour ago", at(2026, 12, 7, 12, 0)),
            Reminder(title: "yesterday", dueDay: day(2026, 12, 6), dueTime: nil),
            Reminder(title: "today", dueDay: day(2026, 12, 7), dueTime: nil),
            timed("later today", at(2026, 12, 7, 18, 30)),
            timed("just after midnight", at(2026, 12, 8, 0, 5)),
            Reminder(title: "next week", dueDay: day(2026, 12, 14), dueTime: nil),
            Reminder(title: "someday", dueDay: nil, dueTime: nil),
        ]
        let kinds = Dictionary(uniqueKeysWithValues: items(reminders, limit: 10).map { ($0["title"]!, $0["kind"]!) })
        XCTAssertEqual(kinds, [
            "an hour ago": "overdue", "yesterday": "overdue", "today": "today", "later today": "today",
            "just after midnight": "tomorrow", "next week": "date", "someday": "none",
        ])
    }

    func testLabelsAreInTheAppsLanguage() {
        let reminders = [timed("call", at(2026, 12, 8, 15, 5)), Reminder(title: "pay", dueDay: day(2026, 11, 15), dueTime: nil)]
        let en = items(reminders, locale: "en")
        XCTAssertEqual(en.map { $0["date"] }, ["Nov 15", "Dec 8"])
        XCTAssertEqual(en.map { $0["time"] }, ["", "3:05\u{202F}PM"])
        let ko = items(reminders, locale: "ko")
        XCTAssertEqual(ko.map { $0["date"] }, ["11월 15일", "12월 8일"])
        XCTAssertEqual(ko.map { $0["time"] }, ["", "오후 3:05"])
    }

    func testTitlesAreOneLineAndCapped() {
        let long = String(repeating: "가", count: 100)
        let titles = items([
            Reminder(title: "  buy\n milk\t now ", dueDay: day(2026, 12, 9), dueTime: nil),
            Reminder(title: long, dueDay: day(2026, 12, 10), dueTime: nil),
        ]).map { $0["title"]! }
        XCTAssertEqual(titles[0], "buy milk now")
        XCTAssertEqual(titles[1].count, 80)
        XCTAssertTrue(titles[1].hasSuffix("\u{2026}"))
    }

    func testLimitIsClamped() {
        let reminders = (1...30).map { Reminder(title: "R\($0)", dueDay: nil, dueTime: nil) }
        XCTAssertEqual(items(reminders, limit: 0).count, 0)
        XCTAssertEqual(items(reminders, limit: 99).count, RemindersDigest.maxLimit)
        XCTAssertEqual(items(reminders, limit: -2).count, 0)
    }

    func testAMacOSRefusalIsDataTheWidgetCanActOn() {
        let failure = WorkflowSourceFailure.classify(PersonalDataAccessError(.reminders, .denied))
        XCTAssertEqual(failure?.kind, .auth)
        XCTAssertEqual(failure?.message, "reminders-access-denied")
        XCTAssertEqual(WorkflowSourceFailure.classify(PersonalDataAccessError(.reminders, .notAsked))?.message,
                       "reminders-access-not-asked")
        XCTAssertEqual(WorkflowSourceFailure.classify(PersonalDataAccessError(.reminders, .unavailable))?.kind, .unreachable,
                       "EventKit answering nothing is the card's \"Couldn't read\" view, not the privacy one")
    }

    func testTheGrantIsSensitiveAndNeedsApproval() {
        let permissions = Manifest.Permissions(reminders: true)
        let manifest = Manifest(schemaVersion: 1, id: "r", name: "r", entry: .init(kind: "workflow"), permissions: permissions)
        XCTAssertTrue(PermissionStore.requiresApproval(for: manifest))
        XCTAssertTrue(PermissionNarrowing.isCovered(Manifest.Permissions(), by: Manifest.Permissions()))
        XCTAssertFalse(PermissionNarrowing.isCovered(permissions, by: Manifest.Permissions()), "adding it asks")
        XCTAssertFalse(PermissionNarrowing.isCovered(Manifest.Permissions(), by: permissions),
                       "dropping it would unmark a sensitive widget")
    }

    func testADueDayIsGregorianWhateverTheMacsCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        let value = RemindersDigest.value(
            of: [Reminder(title: "pay", dueDay: day(2026, 12, 8), dueTime: nil)],
            now: now, calendar: buddhist, locale: Locale(identifier: "en")
        )
        let item = value.objectValue?["items"]?.arrayValue?.first?.objectValue
        XCTAssertEqual(item?["kind"]?.stringValue, "tomorrow")
    }
}
