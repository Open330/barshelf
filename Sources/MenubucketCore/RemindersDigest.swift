import Foundation

/// What a `reminders` workflow source hands a widget: how many reminders are
/// open, and the soonest few with labels for their due day and time.
///
/// The host reads the reminders through EventKit (`EventKitSources` in the
/// app); this part only orders and labels them, so it can be tested without
/// the person's data.
public enum RemindersDigest {
    /// One unfinished reminder, as read from the store.
    public struct Reminder: Sendable, Equatable {
        public var title: String
        /// The due day (Gregorian year, month, day). Nil when the reminder has no due date.
        public var dueDay: DateComponents?
        /// The due moment, for a reminder due at a time. Nil for one due on a
        /// day ("all day") or not at all.
        public var dueTime: Date?

        public init(title: String, dueDay: DateComponents?, dueTime: Date?) {
            self.title = title
            self.dueDay = dueDay
            self.dueTime = dueTime
        }
    }

    public static let defaultLimit = 3
    public static let maxLimit = 20
    static let maxTitleLength = 80

    /// `{ count, items: [{ title, kind, date, time }] }`, the soonest
    /// `limit` first: a day-only reminder counts as the end of its day, and
    /// undated ones come last. `kind` is "overdue", "today", "tomorrow",
    /// "date" or "none" (no due date). `date` and `time` are labels in
    /// `locale` ("Dec 7", "3:05 PM"); `time` is empty for a day-only reminder.
    public static func value(
        of reminders: [Reminder],
        limit: Int = defaultLimit,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale
    ) -> JSONValue {
        let limit = min(max(limit, 0), maxLimit)
        let ordered = reminders.enumerated().sorted { lhs, rhs in
            let a = sortKey(lhs.element, calendar: calendar)
            let b = sortKey(rhs.element, calendar: calendar)
            return a != b ? a < b : lhs.offset < rhs.offset
        }.map(\.element)
        let today = calendar.startOfDay(for: now)
        var dateStyle = Date.FormatStyle(date: .omitted, time: .omitted).month(.abbreviated).day()
        dateStyle.calendar = calendar
        dateStyle.timeZone = calendar.timeZone
        var timeStyle = Date.FormatStyle(date: .omitted, time: .omitted)
            .hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits)
        timeStyle.calendar = calendar
        timeStyle.timeZone = calendar.timeZone
        let items: [JSONValue] = ordered.prefix(limit).map { reminder in
            let title = JSONValue.string(clean(reminder.title))
            guard let day = dueDate(of: reminder, calendar: calendar) else {
                return .object(["title": title, "kind": .string("none"), "date": .string(""), "time": .string("")])
            }
            let diff = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: day)).day ?? 0
            let kind: String
            if diff < 0 || (diff == 0 && (reminder.dueTime.map { $0 < now } ?? false)) {
                kind = "overdue"
            } else if diff == 0 {
                kind = "today"
            } else if diff == 1 {
                kind = "tomorrow"
            } else {
                kind = "date"
            }
            return .object([
                "title": title,
                "kind": .string(kind),
                "date": .string(day.formatted(dateStyle.locale(locale))),
                "time": .string(reminder.dueTime.map { $0.formatted(timeStyle.locale(locale)) } ?? ""),
            ])
        }
        return .object(["count": .number(Double(reminders.count)), "items": .array(items)])
    }

    /// The moment a reminder sorts by: its time, the last minute of its due
    /// day, or the far future.
    static func sortKey(_ reminder: Reminder, calendar: Calendar) -> Date {
        if let time = reminder.dueTime { return time }
        guard let day = dueDate(of: reminder, calendar: calendar) else { return .distantFuture }
        return calendar.date(bySettingHour: 23, minute: 59, second: 0, of: day) ?? day
    }

    /// The due moment, or the start of the due day for a day-only reminder.
    static func dueDate(of reminder: Reminder, calendar: Calendar) -> Date? {
        if let time = reminder.dueTime { return time }
        guard let components = reminder.dueDay,
              let year = components.year, let month = components.month, let day = components.day
        else { return nil }
        // A due day is a Gregorian date (EventKit's), read in the display
        // calendar's time zone: a Buddhist or Japanese calendar would
        // otherwise read 2026 as another year.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian.date(from: DateComponents(year: year, month: month, day: day))
    }

    /// One line, at most 80 characters.
    static func clean(_ title: String) -> String {
        let flat = title.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard flat.count > maxTitleLength else { return flat }
        return String(flat.prefix(maxTitleLength - 1)) + "\u{2026}"
    }
}

/// Why a `reminders` or `calendar` source could not read: macOS has not
/// been asked yet, or the person (or a profile) said no. An `optional` source
/// reports it as `errors.<id>` with kind `auth` and `message` as the message
/// ("reminders-access-denied", "calendar-access-not-asked"), so the widget can
/// show the right way forward.
public struct PersonalDataAccessError: Error, LocalizedError, Equatable, Sendable {
    public enum Store: String, Sendable { case reminders, calendar }
    public enum Reason: String, Sendable {
        /// macOS has not asked yet; it asks when the person opens the card or
        /// presses the card's button.
        case notAsked = "access-not-asked"
        /// The person turned BarShelf off for this store.
        case denied = "access-denied"
        /// A configuration profile or parental control blocks it.
        case restricted = "access-restricted"
        /// Access is granted but EventKit answered with nothing at all.
        case unavailable
    }

    public var store: Store
    public var reason: Reason

    public init(_ store: Store, _ reason: Reason) {
        self.store = store
        self.reason = reason
    }

    public var message: String { "\(store.rawValue)-\(reason.rawValue)" }
    public var errorDescription: String? { message }
}
