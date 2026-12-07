@preconcurrency import EventKit
import Foundation
import MenubucketCore

/// The `reminders` workflow source: the person's unfinished reminders, read
/// through EventKit in a few milliseconds. The bundled widget used to ask the
/// Reminders app over Apple Events, which took 9–17 seconds for two dozen
/// reminders and launched the app in the background.
enum RemindersSource {
    /// One store for the app's life: creating one is costly, and one store
    /// keeps the access macOS granted it. EKEventStore is documented as safe
    /// to use from any thread.
    nonisolated(unsafe) private static let store = EKEventStore()
    /// The status this process last read with, so a grant made in System
    /// Settings after a refusal resets the store (one made before the grant
    /// can keep answering with nothing).
    nonisolated(unsafe) private static var lastStatus: EKAuthorizationStatus?
    private static let statusLock = NSLock()

    /// Reads the reminders and orders them (`RemindersDigest`).
    ///
    /// `mayAsk`: whether macOS may show its Reminders prompt now. Only when
    /// the person is looking at the card or pressed its button, so a
    /// background refresh never pops a system dialog.
    static func read(params: JSONValue, locale: String, mayAsk: Bool) async throws -> JSONValue {
        try await authorize(mayAsk: mayAsk)
        let limit = params.objectValue?["limit"]?.numberValue.map { value -> Int in
            // Clamped before converting: Int(_:) traps on NaN or ±∞.
            value.isFinite ? Int(min(max(value, 0), Double(RemindersDigest.maxLimit))) : RemindersDigest.defaultLimit
        } ?? RemindersDigest.defaultLimit
        let reminders = try await fetchIncomplete()
        return RemindersDigest.value(
            of: reminders, limit: limit, now: Date(),
            locale: Locale(identifier: locale.isEmpty ? "en" : locale)
        )
    }

    private static func authorize(mayAsk: Bool) async throws {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        let previous = statusLock.withLock { () -> EKAuthorizationStatus? in
            defer { lastStatus = status }
            return lastStatus
        }
        switch status {
        case .fullAccess:
            if let previous, previous != .fullAccess { store.reset() }
            return
        case .notDetermined:
            guard mayAsk else { throw PersonalDataAccessError.notAsked }
            let granted: Bool
            do {
                granted = try await store.requestFullAccessToReminders()
            } catch {
                // EventKit's own refusal: the card's privacy view, not a
                // failed refresh.
                throw PersonalDataAccessError.denied
            }
            guard granted else { throw PersonalDataAccessError.denied }
            statusLock.withLock { lastStatus = .fullAccess }
        case .restricted:
            throw PersonalDataAccessError.restricted
        case .denied, .writeOnly:
            throw PersonalDataAccessError.denied
        @unknown default:
            throw PersonalDataAccessError.denied
        }
    }

    private static func fetchIncomplete() async throws -> [RemindersDigest.Reminder] {
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: nil, calendars: nil
        )
        let found: [RemindersDigest.Reminder]? = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { found in
                guard let found else { return continuation.resume(returning: nil) }
                // Copied out here: EKReminder belongs to the store's queue.
                let reminders = found.map { reminder -> RemindersDigest.Reminder in
                    let components = reminder.dueDateComponents
                    let timed = components?.hour != nil
                    var day: DateComponents?
                    // EventKit's due components are Gregorian; the digest
                    // reads them that way whatever the Mac's calendar is.
                    if let components, let year = components.year, let month = components.month,
                       let date = components.day {
                        day = DateComponents(calendar: Calendar(identifier: .gregorian),
                                             year: year, month: month, day: date)
                    }
                    return RemindersDigest.Reminder(
                        title: reminder.title ?? "",
                        dueDay: day,
                        dueTime: timed ? components.flatMap(dueMoment) : nil
                    )
                }
                continuation.resume(returning: reminders)
            }
        }
        // Nil is EventKit failing, not an empty list: never show it as "0".
        guard let found else { throw PersonalDataAccessError.unavailable }
        return found
    }

    /// The moment a timed due date names, in its own time zone when it has one.
    private static func dueMoment(_ components: DateComponents) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = components.timeZone ?? .current
        return calendar.date(from: components)
    }
}
