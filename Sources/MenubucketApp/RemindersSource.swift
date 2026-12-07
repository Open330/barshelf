import EventKit
import Foundation
import MenubucketCore

/// The `reminders` workflow source: the person's unfinished reminders, read
/// through EventKit in a few milliseconds. The bundled widget used to ask the
/// Reminders app over Apple Events, which took 9–17 seconds for two dozen
/// reminders and launched the app in the background.
enum RemindersSource {
    /// One store for the app's life: creating one is costly, and one store
    /// keeps the access macOS granted it.
    private static let store = EKEventStore()

    /// Reads the reminders and orders them (`RemindersDigest`).
    ///
    /// `mayAsk`: whether macOS may show its Reminders prompt now. Only when
    /// the person is looking at the card or pressed its button, so a
    /// background refresh never pops a system dialog.
    static func read(params: JSONValue, locale: String, mayAsk: Bool) async throws -> JSONValue {
        try await authorize(mayAsk: mayAsk)
        let limit = params.objectValue?["limit"]?.numberValue.map { Int($0) } ?? RemindersDigest.defaultLimit
        let reminders = try await fetchIncomplete()
        return RemindersDigest.value(
            of: reminders, limit: limit, now: Date(),
            locale: Locale(identifier: locale.isEmpty ? "en" : locale)
        )
    }

    private static func authorize(mayAsk: Bool) async throws {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            return
        case .notDetermined:
            guard mayAsk else { throw PersonalDataAccessError.notAsked }
            guard try await store.requestFullAccessToReminders() else {
                throw PersonalDataAccessError.denied
            }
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
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { found in
                // Copied out here: EKReminder belongs to the store's queue.
                let reminders = (found ?? []).map { reminder -> RemindersDigest.Reminder in
                    let components = reminder.dueDateComponents
                    let timed = components?.hour != nil
                    var day: DateComponents?
                    if let components, let year = components.year, let month = components.month,
                       let date = components.day {
                        day = DateComponents(year: year, month: month, day: date)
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
    }

    /// The moment a timed due date names, in its own time zone when it has one.
    private static func dueMoment(_ components: DateComponents) -> Date? {
        var calendar = components.calendar ?? Calendar(identifier: .gregorian)
        calendar.timeZone = components.timeZone ?? .current
        return calendar.date(from: components)
    }
}
