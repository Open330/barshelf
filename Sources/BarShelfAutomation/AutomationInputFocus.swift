import AppKit
import Carbon.HIToolbox

/// Makes the focused app notice an input method that was selected directly.
///
/// `TISSelectInputSource` changes the menu bar, but the app being typed in can
/// go on using the old layout until it becomes active again. Measured on macOS
/// 27.3 with TextEdit: ⌘Space to Korean typed Latin letters 10 times out of 10,
/// and Hangul every time once another app had been active for a moment. Making
/// only an invisible window key was not enough, and going back to a plain
/// layout needs nothing.
///
/// So this process comes to the front for a few hundredths of a second and
/// hands the focus straight back.
@MainActor
package final class AutomationInputFocus {
    package static let shared = AutomationInputFocus()

    /// Give up when macOS has not made this process active by then.
    private static let limit: TimeInterval = 0.4

    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private var panel: NSPanel?
    private var observer: NSObjectProtocol?
    private var limitWork: DispatchWorkItem?
    private var previousPolicy: NSApplication.ActivationPolicy?

    /// An input method (Korean, Japanese, Chinese…), as opposed to a plain
    /// keyboard layout.
    private static var currentSourceIsInputMethod: Bool {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceType) else { return false }
        let type = Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
        return type != kTISTypeKeyboardLayout as String
    }

    package func renew() {
        guard panel == nil, Self.currentSourceIsInputMethod,
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid() else { return }

        // The helper is not allowed to come to the front otherwise.
        let policy = NSApp.activationPolicy()
        if policy == .prohibited {
            previousPolicy = policy
            NSApp.setActivationPolicy(.accessory)
        }
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 3, height: 3),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0.01
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.setAccessibilityElement(false)
        self.panel = panel

        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(returningTo: front) }
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.finish(returningTo: front) }
        }
        limitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.limit, execute: work)

        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finish(returningTo front: NSRunningApplication) {
        guard let panel else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        limitWork?.cancel()
        limitWork = nil
        panel.orderOut(nil)
        self.panel = nil
        // Only while this process holds the focus: someone may have moved on
        // to a third app in the meantime.
        if NSApp.isActive { front.activate(options: []) }
        // Not at once: giving up the right to be in front while the focus is
        // still on its way back could send it somewhere else.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.limit) { [weak self] in
            MainActor.assumeIsolated { self?.restorePolicy() }
        }
    }

    private func restorePolicy() {
        guard panel == nil, let policy = previousPolicy else { return }
        previousPolicy = nil
        NSApp.setActivationPolicy(policy)
    }
}
