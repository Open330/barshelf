import AppKit
import Carbon.HIToolbox

/// Makes the focused app notice an input method that was selected directly.
///
/// `TISSelectInputSource` changes the menu bar, but the app being typed in can
/// go on using the old layout until it becomes active again. Measured on macOS
/// 27.3 with TextEdit: ⌘Space to Korean typed Latin letters 10 times out of 10.
/// With a separate test app that came to the front for a moment it typed
/// Hangul. Making only an invisible window key was not enough, and going back
/// to a plain layout needs nothing.
///
/// So this process comes to the front for a few hundredths of a second and
/// hands the focus straight back. A key pressed in exactly that time is lost,
/// and a panel that floats over the front app may close.
@MainActor
package final class AutomationInputFocus {
    package static let shared = AutomationInputFocus()

    /// Who gets the focus back, and what to do when presses overlap or macOS
    /// is slow. Holds no windows, so the order of events can be tested.
    package struct Cycle: Equatable {
        package enum Phase { case idle, taking, returning }
        package private(set) var phase = Phase.idle
        /// The app the user is in while this process is in front.
        package private(set) var target: pid_t?
        private var again = false

        package init() {}

        /// A new source was selected while `front` was in front. True when
        /// this process should come to the front.
        package mutating func start(front: pid_t, own: pid_t) -> Bool {
            switch phase {
            case .idle:
                guard front != own else { return false }
                (phase, target, again) = (.taking, front, false)
                return true
            case .taking:
                // The app has not been given the focus back yet, so it will
                // pick up this selection too.
                return false
            case .returning:
                again = true
                return false
            }
        }

        /// This process became active. Returns who gets the focus; nil when
        /// the cycle is already over.
        package mutating func becameActive() -> pid_t? {
            guard phase != .idle else { return nil }
            phase = .returning
            return target
        }

        /// Another app became active. True when a press during the hand-back
        /// still has to be passed on to it.
        package mutating func activated(_ pid: pid_t) -> Bool {
            switch phase {
            case .idle: return false
            case .taking:
                // The user moved on before this process got the focus.
                target = pid
                return false
            case .returning:
                let repeats = again
                self = Cycle()
                return repeats
            }
        }

        package mutating func end() { self = Cycle() }
    }

    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    /// How long macOS may take to make this process active, or to give the
    /// focus back, before the cycle is over.
    private static let limit: TimeInterval = 0.8

    private var cycle = Cycle()
    private var panel: NSPanel?
    private var observing = false
    private var settle: DispatchWorkItem?
    private var previousPolicy: NSApplication.ActivationPolicy?

    /// The app the user is in, also while this process is briefly in front.
    package var applicationPID: pid_t? {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return front == getpid() ? cycle.target ?? front : front
    }

    /// An input method (Korean, Japanese, Chinese…), as opposed to a plain
    /// keyboard layout.
    private static var currentSourceIsInputMethod: Bool {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceType) else { return false }
        let type = Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
        return type != kTISTypeKeyboardLayout as String
    }

    package func renew() {
        guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        renew(front: front)
    }

    private func renew(front: pid_t) {
        guard Self.currentSourceIsInputMethod,
              cycle.start(front: front, own: getpid()) else { return }
        observe()
        settle?.cancel()
        // The helper is not allowed to come to the front otherwise.
        if NSApp.activationPolicy() == .prohibited {
            previousPolicy = .prohibited
            NSApp.setActivationPolicy(.accessory)
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        settleLater()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makePanel() -> NSPanel {
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 3, height: 3),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0.01
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.setAccessibilityElement(false)
        return panel
    }

    private func observe() {
        guard !observing else { return }
        observing = true
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handBack() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let pid = app?.processIdentifier, pid != getpid() else { return }
            MainActor.assumeIsolated {
                guard let self, self.cycle.activated(pid) else { return }
                self.renew(front: pid)
            }
        }
    }

    private func handBack() {
        // Too late, or for no reason of ours: the helper has nothing to show,
        // so macOS picks the app that was in front before.
        guard let pid = cycle.becameActive() else { return NSApp.hide(nil) }
        panel?.orderOut(nil)
        settleLater()
        NSRunningApplication(processIdentifier: pid)?.activate(options: [])
    }

    /// Ends a cycle macOS never finished. The policy goes back only here, well
    /// after the hand-back: giving up the right to be in front while the focus
    /// is on its way could send it somewhere else.
    private func settleLater() {
        settle?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.panel?.orderOut(nil)
                self.cycle.end()
                // The app to return to has quit or did not take the focus.
                if NSApp.isActive { NSApp.hide(nil) }
                if let policy = self.previousPolicy { NSApp.setActivationPolicy(policy) }
                self.previousPolicy = nil
            }
        }
        settle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.limit, execute: work)
    }
}
