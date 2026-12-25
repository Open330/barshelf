import AppKit
import MenubucketCore

/// Secrets on the clipboard (one-time codes, passwords), marked the way
/// clipboard managers agree on (nspasteboard.org): concealed, so it is not
/// shown or kept, and transient, so it is not recorded. They also stay on this
/// Mac: a copy Universal Clipboard gave another device could not be cleared.
enum SecretPasteboard {
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// Replaces the clipboard with `value`; returns its change count, to
    /// clear it later only if it is still there.
    @discardableResult
    static func write(_ value: String, to pasteboard: NSPasteboard) -> Int {
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        // Not `declareTypes`, which starts new contents without that option.
        pasteboard.addTypes([.string, concealedType, transientType], owner: nil)
        pasteboard.setString(value, forType: .string)
        pasteboard.setString("", forType: concealedType)
        pasteboard.setString("", forType: transientType)
        return pasteboard.changeCount
    }

    static func state(of pasteboard: NSPasteboard) -> ClipboardState {
        ClipboardState(holdsSecret: holdsSecret(pasteboard), changeCount: pasteboard.changeCount)
    }

    /// Whether the clipboard holds something its owner marked as a secret.
    /// Reads the types only, never the contents.
    static func holdsSecret(_ pasteboard: NSPasteboard) -> Bool {
        let types = pasteboard.types ?? []
        return types.contains(concealedType) || types.contains(transientType)
    }
}

/// The one-time code or password a widget copied last, until it is cleared:
/// after its time, or at once when BarShelf quits, the screen locks or the Mac
/// sleeps. Only while the clipboard still holds it; a newer copy stays.
@MainActor
final class CopiedSecret {
    static let shared = CopiedSecret()

    private var held: (pasteboard: NSPasteboard, changeCount: Int)?
    private var observers: [NSObjectProtocol] = []
    private let moments: [(center: NotificationCenter, name: Notification.Name)]

    static let screenIsLocked = Notification.Name("com.apple.screenIsLocked")

    /// The centers are the system's own, except in tests.
    init(app: NotificationCenter = .default,
         session: NotificationCenter = DistributedNotificationCenter.default(),
         workspace: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        moments = [
            (app, NSApplication.willTerminateNotification),
            (session, Self.screenIsLocked),
            (workspace, NSWorkspace.willSleepNotification),
        ]
    }

    func copy(_ value: String, to pasteboard: NSPasteboard, clearAfter seconds: Int) {
        clearOnQuitLockAndSleep()
        let changeCount = SecretPasteboard.write(value, to: pasteboard)
        held = (pasteboard, changeCount)
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.held?.changeCount == changeCount, self.held?.pasteboard === pasteboard
                else { return }
                self.clear()
            }
        }
    }

    func clear() {
        guard let held else { return }
        self.held = nil
        guard held.pasteboard.changeCount == held.changeCount else { return }
        held.pasteboard.clearContents()
        NSLog("barshelf: cleared a copied code from the clipboard")
    }

    private func clearOnQuitLockAndSleep() {
        guard observers.isEmpty else { return }
        observers = moments.map { center, name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.clear() }
            }
        }
    }
}
