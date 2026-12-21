import Foundation

/// What a `calendar` workflow source hands a widget: the next event that has
/// not ended within the look-ahead window, with numbers and date labels the
/// widget turns into its own words.
///
/// The host reads events through EventKit (`EventKitSources` in the app); this
/// part only picks and labels one, so it can be tested without the person's
/// calendars.
public enum CalendarDigest {
    /// One event, as read from the store.
    public struct Event: Sendable, Equatable {
        public var title: String
        public var start: Date
        public var end: Date
        public var allDay: Bool
        public var calendar: String
        public var location: String
        /// The event's own URL field.
        public var url: String
        public var notes: String

        public init(title: String, start: Date, end: Date, allDay: Bool, calendar: String,
                    location: String = "", url: String = "", notes: String = "") {
            self.title = title
            self.start = start
            self.end = end
            self.allDay = allDay
            self.calendar = calendar
            self.location = location
            self.url = url
            self.notes = notes
        }
    }

    public static let defaultDays = 7
    public static let maxDays = 30

    /// `{ status: "empty", lookAheadDays }`, or `{ status: "ok", lookAheadDays,
    /// title, startMs, endMs, allDay, calendar, location, meetingURL, running,
    /// minutesUntil, hoursUntil, minutesPart, daysUntil, day, startTime,
    /// endTime, timeRange, spansDays }` for the event that starts first among those that have not
    /// ended and start before `now + days`. An event under way counts, so its
    /// Join link stays until it is over. All-day events count only with
    /// `includeAllDay`.
    ///
    /// `minutesUntil` rounds up and is 0 once the event has started;
    /// `hoursUntil`, `minutesPart` and `daysUntil` split it (the workflow has
    /// no division). `day` ("Mon, Dec 7"), `startTime` and `endTime`
    /// ("9:05 AM") and `timeRange` ("9:05 – 9:30 AM") are in `locale`, as
    /// macOS writes them; `timeRange` names both days when `spansDays`
    /// ("Mon, Dec 7 at 11:00 PM – Tue, Dec 8 at 1:00 AM").
    public static func value(
        of events: [Event],
        days: Int = defaultDays,
        includeAllDay: Bool,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale
    ) -> JSONValue {
        let days = min(max(days, 1), maxDays)
        let horizon = now.addingTimeInterval(Double(days) * 86_400)
        var next: Event?
        for event in events where event.end > now && event.start < horizon && (includeAllDay || !event.allDay) {
            if let current = next, event.start >= current.start { continue }
            next = event
        }
        guard let event = next else {
            return .object(["status": .string("empty"), "lookAheadDays": .number(Double(days))])
        }
        let minutes = max(0, Int((event.start.timeIntervalSince(now) / 60).rounded(.up)))
        let hours = minutes / 60
        var dayStyle = Date.FormatStyle(date: .omitted, time: .omitted).weekday(.abbreviated).month(.abbreviated).day()
        dayStyle.calendar = calendar
        dayStyle.timeZone = calendar.timeZone
        // The system's own short time and time range, so the card reads the
        // way macOS writes them: "4:11 – 5:11 AM", "오전 4:12~5:12",
        // "16:11 – 17:11" with a 24-hour clock (`locale`'s hour cycle).
        // (`.hour()` is the locale's own hour: "4:11 AM", "오전 4:11", "04:11"
        // in en_GB, as DateFormatter's short time; `time: .shortened` drops
        // en_GB's leading zero.)
        var timeStyle = Date.FormatStyle(date: .omitted, time: .omitted).hour().minute()
        timeStyle.calendar = calendar
        timeStyle.timeZone = calendar.timeZone
        // An event that ends on a later day (past midnight, or over several
        // days) names both days: "Tue, Dec 8 at 11:00 PM – Wed, Dec 9 at 1:00 AM".
        let spansDays = !calendar.isDate(event.start, inSameDayAs: event.end)
        var rangeStyle = spansDays
            ? Date.IntervalFormatStyle().weekday(.abbreviated).month(.abbreviated).day().hour().minute()
            : Date.IntervalFormatStyle().hour().minute()
        rangeStyle.calendar = calendar
        rangeStyle.timeZone = calendar.timeZone
        let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        func time(_ date: Date) -> String { keepingDayPeriod(date.formatted(timeStyle.locale(locale)), locale: locale, calendar: calendar) }
        return .object([
            "status": .string("ok"),
            "lookAheadDays": .number(Double(days)),
            "title": .string(title),
            "startMs": .number(event.start.timeIntervalSince1970 * 1000),
            "endMs": .number(event.end.timeIntervalSince1970 * 1000),
            "allDay": .bool(event.allDay),
            "calendar": .string(event.calendar),
            "location": .string(event.location),
            "meetingURL": .string(meetingURL(of: event)),
            "running": .bool(event.start <= now && event.end > now),
            "minutesUntil": .number(Double(minutes)),
            "hoursUntil": .number(Double(hours)),
            "minutesPart": .number(Double(minutes % 60)),
            "daysUntil": .number(Double(hours / 24)),
            "day": .string(event.start.formatted(dayStyle.locale(locale))),
            "startTime": .string(time(event.start)),
            "endTime": .string(time(event.end)),
            "timeRange": .string(keepingDayPeriod(
                (event.start..<max(event.start, event.end)).formatted(rangeStyle.locale(locale)),
                locale: locale, calendar: calendar
            )),
            "spansDays": .bool(spansDays),
        ])
    }

    /// The formatter's string with the space between an AM/PM word and its
    /// time made a no-break space, so a narrow card never ends a line on
    /// "오전" and starts the next with "11:30". Nothing else changes; English
    /// already joins "4:11 AM" with a narrow no-break space.
    static func keepingDayPeriod(_ text: String, locale: Locale, calendar: Calendar) -> String {
        var symbols = calendar
        symbols.locale = locale
        var text = text
        for symbol in [symbols.amSymbol, symbols.pmSymbol] where !symbol.isEmpty {
            let word = NSRegularExpression.escapedPattern(for: symbol)
            text = text
                .replacingOccurrences(of: "(\(word)) (?=\\d)", with: "$1\u{00A0}", options: .regularExpression)
                .replacingOccurrences(of: "(?<=\\d) (\(word))", with: "\u{00A0}$1", options: .regularExpression)
        }
        return text
    }

    private static let preferredHosts = [
        "zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com",
    ]

    /// A video-call link from the URL field, location or notes, preferring
    /// known meeting hosts. The URL field's own http(s) link is the fallback;
    /// other links in notes or location are not offered as "Join".
    static func meetingURL(of event: Event) -> String {
        var direct = ""
        for (index, text) in [event.url, event.location, event.notes].enumerated() {
            for link in links(in: text) {
                if index == 0, direct.isEmpty { direct = link }
                let lower = link.lowercased()
                if preferredHosts.contains(where: lower.contains) { return link }
            }
        }
        return direct
    }

    /// http(s) links in `text`, without trailing punctuation.
    static func links(in text: String) -> [String] {
        guard !text.isEmpty,
              let pattern = try? NSRegularExpression(pattern: #"https?://[^\s<>"']+"#, options: .caseInsensitive)
        else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }.map { link in
            var link = link
            while let last = link.last, "),.;".contains(last) { link.removeLast() }
            return link
        }
    }
}
