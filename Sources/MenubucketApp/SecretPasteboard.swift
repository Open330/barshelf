import AppKit
import MenubucketCore

/// Secrets on the clipboard (one-time codes, passwords), marked the way
/// clipboard managers agree on (nspasteboard.org): concealed, so it is not
/// shown or kept, and transient, so it is not recorded.
enum SecretPasteboard {
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// Replaces the clipboard with `value`; returns its change count, to
    /// clear it later only if it is still there.
    @discardableResult
    static func write(_ value: String, to pasteboard: NSPasteboard) -> Int {
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, concealedType, transientType], owner: nil)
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
