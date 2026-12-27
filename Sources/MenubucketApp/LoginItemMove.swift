import Foundation
import ServiceManagement

/// Open at login keeps the path of the copy that turned it on. After a move to
/// Applications it still names the one in Downloads, and with both there the
/// next login starts two BarShelfs. Registering again names this copy.
///
/// On the main thread, like the switch itself: a change the user makes comes
/// wholly before or after this, never in between.
@MainActor
enum LoginItemMove {
    /// Set while the item may be off only because registering again has not
    /// worked yet, so the next launch finishes it.
    static let pendingKey = "loginItemMovePending"

    /// Call with the receipt of the launch before this one.
    static func followIfMoved(from previous: String?, defaults: UserDefaults = .standard) {
        let app = Bundle.main.bundleURL
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard AppLocation.isInApplications(appURL: app, home: home),
              defaults.bool(forKey: pendingKey)
                || AppLocation.movedToApplications(from: previous, appURL: app, home: home)
        else { return }
        let item = SMAppService.mainApp
        follow(status: item.status, defaults: defaults, unregister: item.unregister, register: item.register)
    }

    /// The user has chosen; there is nothing left to finish.
    static func userDidChoose(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: pendingKey)
    }

    static func follow(
        status: SMAppService.Status, defaults: UserDefaults,
        unregister: () throws -> Void, register: () throws -> Void
    ) {
        // Turned off in System Settings: the user's choice.
        guard status != .requiresApproval else { return userDidChoose(defaults: defaults) }
        guard status == .enabled || defaults.bool(forKey: pendingKey) else { return }
        defaults.set(true, forKey: pendingKey)
        do {
            if status == .enabled { try unregister() }
            try register()
            defaults.removeObject(forKey: pendingKey)
            NSLog("barshelf: Open at login now opens the copy in Applications")
        } catch {
            NSLog("barshelf: Open at login does not follow the move yet: %@", "\(error)")
        }
    }
}
