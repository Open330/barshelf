import Foundation
import ServiceManagement

/// Open at login keeps the path of the copy that turned it on. After a move to
/// Applications it still names the one in Downloads, and with both there the
/// next login starts two BarShelfs. Registering again names this copy.
enum LoginItemMove {
    /// Call with the receipt of the launch before this one.
    static func followIfMoved(from previous: String?) {
        guard AppLocation.movedToApplications(
            from: previous, appURL: Bundle.main.bundleURL,
            home: FileManager.default.homeDirectoryForCurrentUser
        ) else { return }
        // Each call waits on a system service.
        DispatchQueue.global(qos: .utility).async {
            let item = SMAppService.mainApp
            follow(isOn: item.status == .enabled, unregister: item.unregister, register: item.register)
        }
    }

    /// Off, or waiting for approval in System Settings, stays as it is.
    static func follow(isOn: Bool, unregister: () throws -> Void, register: () throws -> Void) {
        guard isOn else { return }
        do {
            try unregister()
        } catch {
            NSLog("barshelf: Open at login still names the old copy: %@", "\(error)")
            return
        }
        do {
            try register()
            NSLog("barshelf: Open at login now opens the copy in Applications")
        } catch {
            NSLog("barshelf: Open at login is off after the move: %@", "\(error)")
        }
    }
}
