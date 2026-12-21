@preconcurrency import EventKit
import Foundation
import MenubucketCore

/// The `reminders` and `calendar` workflow sources: the person's unfinished
/// reminders and upcoming events, read through EventKit in milliseconds. The
/// bundled widgets used to ask the Reminders and Calendar apps over Apple
/// Events, which took 9–31 seconds and launched those apps in the background.
enum EventKitSources {
    /// One store for the app's life: creating one is costly, and one store
    /// keeps the access macOS granted it. EKEventStore is documented as safe
    /// to use from any thread.
    nonisolated(unsafe) private static let store = EKEventStore()
    /// The status each kind was last read with, so a grant made in System
    /// Settings after a refusal resets the store (one made before the grant
    /// can keep answering with nothing).
    nonisolated(unsafe) private static var lastStatus: [EKEntityType: EKAuthorizationStatus] = [:]
    private static let statusLock = NSLock()

    // MARK: Reminders

    /// Unfinished reminders, ordered and labelled (`RemindersDigest`).
    ///
    /// `mayAsk`: whether macOS may show its prompt now. Only when the person
    /// is looking at the card or pressed its button, so a background refresh
    /// never pops a system dialog.
    static func reminders(params: JSONValue, locale: String, mayAsk: Bool) async throws -> JSONValue {
        try await authorize(.reminder, as: .reminders, mayAsk: mayAsk)
        let limit = clampedInt(params.objectValue?["limit"], fallback: RemindersDigest.defaultLimit,
                               range: 0...RemindersDigest.maxLimit)
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let found: [RemindersDigest.Reminder]? = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { found in
                guard let found else { return continuation.resume(returning: nil) }
                // Copied out here: EKReminder belongs to the store's queue.
                continuation.resume(returning: found.map(reminder))
            }
        }
        // Nil is EventKit failing, not an empty list: never show it as "0".
        guard let found else { throw PersonalDataAccessError(.reminders, .unavailable) }
        return RemindersDigest.value(of: found, limit: limit, now: Date(), calendar: gregorian,
                                     locale: Self.locale(locale))
    }

    private static func reminder(_ reminder: EKReminder) -> RemindersDigest.Reminder {
        let components = reminder.dueDateComponents
        var day: DateComponents?
        // EventKit's due components are Gregorian; the digest reads them that
        // way whatever the Mac's calendar is.
        if let components, let year = components.year, let month = components.month, let date = components.day {
            day = DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: date)
        }
        return RemindersDigest.Reminder(
            title: reminder.title ?? "",
            dueDay: day,
            dueTime: components?.hour != nil ? components.flatMap(dueMoment) : nil
        )
    }

    /// The moment a timed due date names, in its own time zone when it has one.
    private static func dueMoment(_ components: DateComponents) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = components.timeZone ?? .current
        return calendar.date(from: components)
    }

    // MARK: Calendar

    /// The next event that has not ended (`CalendarDigest`). `with`:
    /// `days` (1–30, default 7) and `includeAllDay` (default false).
    static func calendar(params: JSONValue, locale: String, mayAsk: Bool) async throws -> JSONValue {
        try await authorize(.event, as: .calendar, mayAsk: mayAsk)
        let options = params.objectValue
        let days = clampedInt(options?["days"], fallback: CalendarDigest.defaultDays, range: 1...CalendarDigest.maxDays)
        let includeAllDay = options?["includeAllDay"]?.boolValue
            ?? (options?["includeAllDay"]?.stringValue?.lowercased() == "true")
        let now = Date()
        // Events overlapping the window, so one under way is included.
        let predicate = store.predicateForEvents(
            withStart: now, end: now.addingTimeInterval(Double(days) * 86_400), calendars: nil
        )
        let events = store.events(matching: predicate).map { event in
            CalendarDigest.Event(
                title: event.title ?? "",
                start: event.startDate,
                end: event.endDate,
                allDay: event.isAllDay,
                calendar: event.calendar?.title ?? "",
                location: event.location ?? "",
                url: event.url?.absoluteString ?? "",
                notes: event.notes ?? ""
            )
        }
        // events(matching:) cannot report a failure: a store that has broken
        // reads as an empty calendar ("No upcoming events").
        return CalendarDigest.value(of: events, days: days, includeAllDay: includeAllDay, now: now,
                                    calendar: gregorian, locale: Self.clockLocale(locale))
    }

    // MARK: Access

    private static func authorize(
        _ type: EKEntityType, as kind: PersonalDataAccessError.Store, mayAsk: Bool
    ) async throws {
        let status = EKEventStore.authorizationStatus(for: type)
        let previous = statusLock.withLock { () -> EKAuthorizationStatus? in
            defer { lastStatus[type] = status }
            return lastStatus[type]
        }
        switch status {
        case .fullAccess:
            // The first read of a kind resets too: the shared store may have
            // been made by the other kind while this one was still refused.
            if previous != .fullAccess { store.reset() }
            return
        case .notDetermined:
            guard mayAsk else { throw PersonalDataAccessError(kind, .notAsked) }
            let granted: Bool
            do {
                granted = type == .reminder
                    ? try await store.requestFullAccessToReminders()
                    : try await store.requestFullAccessToEvents()
            } catch {
                // EventKit's own refusal: the card's privacy view, not a
                // failed refresh.
                throw PersonalDataAccessError(kind, .denied)
            }
            guard granted else { throw PersonalDataAccessError(kind, .denied) }
            statusLock.withLock { lastStatus[type] = .fullAccess }
        case .restricted:
            throw PersonalDataAccessError(kind, .restricted)
        case .denied, .writeOnly:
            throw PersonalDataAccessError(kind, .denied)
        @unknown default:
            throw PersonalDataAccessError(kind, .denied)
        }
    }

    /// Labels use Gregorian months and days, in this Mac's time zone, as the
    /// scripts they replace did, whatever calendar the Mac is set to.
    private static var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private static func locale(_ identifier: String) -> Locale {
        Locale(identifier: identifier.isEmpty ? "en" : identifier)
    }

    /// The app's language with this Mac's clock: its 24-hour setting (or its
    /// region's custom), so a meeting reads "16:11 – 17:11" where the menu
    /// bar clock does, whichever language the app is in.
    static func clockLocale(_ identifier: String, hourCycle: Locale.HourCycle = Locale.autoupdatingCurrent.hourCycle) -> Locale {
        var components = Locale.Components(locale: locale(identifier))
        components.hourCycle = hourCycle
        return Locale(components: components)
    }

    /// A whole number from `value`, clamped before converting: Int(_:) traps
    /// on NaN or ±∞.
    private static func clampedInt(_ value: JSONValue?, fallback: Int, range: ClosedRange<Int>) -> Int {
        let number = value?.numberValue ?? value?.stringValue.flatMap(Double.init)
        guard let number, number.isFinite else { return fallback }
        return Int(min(max(number.rounded(.down), Double(range.lowerBound)), Double(range.upperBound)))
    }
}
