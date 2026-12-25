import AppKit
import ApplicationServices

/// Geometry uses Quartz / Accessibility coordinates (origin at primary-screen
/// top-left), never AppKit's bottom-left coordinates.
package enum AutomationGeometry {
    package static func quartz(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    package static func movedFrame(_ frame: CGRect, from source: CGRect, to target: CGRect) -> CGRect {
        guard source.width > 0, source.height > 0 else { return frame }
        let width = min(target.width, max(1, frame.width / source.width * target.width))
        let height = min(target.height, max(1, frame.height / source.height * target.height))
        let x = target.minX + (frame.minX - source.minX) / source.width * target.width
        let y = target.minY + (frame.minY - source.minY) / source.height * target.height
        return CGRect(x: min(max(x, target.minX), target.maxX - width),
                      y: min(max(y, target.minY), target.maxY - height), width: width, height: height)
    }

    package static func screenIndex(for frame: CGRect, screens: [CGRect]) -> Int? {
        screens.indices.max { a, b in area(frame.intersection(screens[a])) < area(frame.intersection(screens[b])) }
    }
    private static func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }

    package static func nextWindow(current: Int?, count: Int, forward: Bool) -> Int? {
        guard count > 1 else { return nil }
        guard let current else { return forward ? 0 : count - 1 }
        return (current + (forward ? 1 : count - 1)) % count
    }
}

package final class AutomationWindows {
    package struct Display {
        package let name: String
        package let id: UInt32
        package let frame: CGRect
        package let usable: CGRect
    }
    private struct Window {
        package let element: AXUIElement
        package let pid: pid_t
        package let id: Int
        package let frame: CGRect
        package let title: String
    }
    /// A window of an app macOS does not let BarShelf control, in front of
    /// the readable windows from `before` on.
    private struct Refused {
        let app: NSRunningApplication
        let frame: CGRect
        let before: Int
    }
    private var identities: [(AXUIElement, Int)] = []
    private var nextID = 1
    private var gate = AppControlGate()

    package static var displays: [Display] {
        let screens = NSScreen.screens
        let height = screens.first?.frame.height ?? 0
        return screens.map {
            Display(name: $0.localizedName,
                    id: ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0,
                    frame: AutomationGeometry.quartz($0.frame, primaryHeight: height),
                    usable: AutomationGeometry.quartz($0.visibleFrame, primaryHeight: height))
        }
    }

    package func moveMouse(to number: Int) throws {
        let displays = Self.displays
        guard let display = displays[safe: number - 1] else { return }
        warp(to: display.frame)
        let (windows, refused) = visibleWindows()
        let index = windows.firstIndex { screen(of: $0.frame, displays: displays)?.id == display.id && !$0.title.isEmpty }
        // Focusing the window behind the one meant would be wrong.
        if let front = refused.first(where: { screen(of: $0.frame, displays: displays)?.id == display.id }),
           front.before <= index ?? .max {
            throw refusal(front.app, String(localized: "focus window", comment: "Fills \"Could not %@\" when a window action fails."))
        }
        if let index { try focus(windows[index]) }
    }

    package func moveWindow(to number: Int) throws {
        let displays = Self.displays
        guard let target = displays[safe: number - 1], let window = try focusedWindow(String(localized: "move window", comment: "Fills \"Could not %@\" when a window action fails.")),
              let source = screen(of: window.frame, displays: displays) else { return }
        if attribute(window.element, "AXFullScreen") as? Bool == true {
            throw AutomationFailure(String(localized: "Exit full screen before moving this window."))
        }
        let frame = AutomationGeometry.movedFrame(window.frame, from: source.usable, to: target.usable)
        var size = frame.size
        var point = frame.origin
        guard let sizeValue = AXValueCreate(.cgSize, &size), let position = AXValueCreate(.cgPoint, &point) else { return }
        // Resize before and after positioning: some apps constrain size to the
        // old display until the origin has moved onto the destination display.
        _ = AXUIElementSetAttributeValue(window.element, kAXSizeAttribute as CFString, sizeValue)
        try checked(AXUIElementSetAttributeValue(window.element, kAXPositionAttribute as CFString, position), String(localized: "move window", comment: "Fills \"Could not %@\" when a window action fails."), pid: window.pid)
        try checked(AXUIElementSetAttributeValue(window.element, kAXSizeAttribute as CFString, sizeValue), String(localized: "resize window", comment: "Fills \"Could not %@\" when a window action fails."), pid: window.pid)
    }

    package func rotate(forward: Bool) throws {
        let displays = Self.displays
        guard let current = try focusedWindow(String(localized: "focus window", comment: "Fills \"Could not %@\" when a window action fails.")), let display = screen(of: current.frame, displays: displays) else { return }
        let (visible, refused) = visibleWindows()
        let windows = visible.filter { screen(of: $0.frame, displays: displays)?.id == display.id && !$0.title.isEmpty }
            .sorted {
                if $0.frame.minY != $1.frame.minY { return $0.frame.minY < $1.frame.minY }
                if $0.frame.minX != $1.frame.minX { return $0.frame.minX < $1.frame.minX }
                return $0.id < $1.id
            }
        let index = windows.firstIndex { CFEqual($0.element, current.element) }
        guard let next = AutomationGeometry.nextWindow(current: index, count: windows.count, forward: forward) else {
            // Nothing to go to because the other windows may not be controlled.
            if let other = refused.first(where: { screen(of: $0.frame, displays: displays)?.id == display.id }) {
                throw refusal(other.app, String(localized: "focus window", comment: "Fills \"Could not %@\" when a window action fails."))
            }
            return
        }
        try focus(windows[next])
        warp(to: windows[next].frame)
    }

    private func screen(of frame: CGRect, displays: [Display]) -> Display? {
        guard let index = AutomationGeometry.screenIndex(for: frame, screens: displays.map(\.frame)) else { return nil }
        return displays[index]
    }
    private func warp(to frame: CGRect) {
        CGWarpMouseCursorPosition(CGPoint(x: frame.midX, y: frame.midY))
    }
    private func focus(_ window: Window) throws {
        guard let app = NSRunningApplication(processIdentifier: window.pid) else { return }
        _ = AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)
        app.activate()
        try checked(AXUIElementPerformAction(window.element, kAXRaiseAction as CFString), String(localized: "focus window", comment: "Fills \"Could not %@\" when a window action fails."), pid: window.pid)
    }
    private func checked(_ error: AXError, _ action: String, pid: pid_t) throws {
        guard error == .success else {
            NSLog("BarShelf automation: %@ failed with AXError %d", action, error.rawValue)
            throw AutomationFailure(Self.failureMessage(error, action: action, app: NSRunningApplication(processIdentifier: pid)?.localizedName))
        }
    }

    /// The failure for an app macOS does not let BarShelf control. The first
    /// time, one harmless read lets macOS ask about it.
    private func refusal(_ app: NSRunningApplication, _ action: String) -> AutomationFailure {
        if gate.mayAsk(app.bundleIdentifier) {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.2)
            _ = attribute(element, kAXFocusedWindowAttribute)
        }
        NSLog("BarShelf automation: %@ failed, macOS does not allow controlling %@", action, app.bundleIdentifier ?? "an app")
        if let id = app.bundleIdentifier, id == Bundle.main.bundleIdentifier { return AutomationFailure(Self.ownWindowMessage(action)) }
        return AutomationFailure(Self.failureMessage(.apiDisabled, action: action, app: app.localizedName, trusted: true, perApp: true))
    }

    /// A failed window action in words: what did not happen and what to do.
    /// The Accessibility error code goes to the log, not the sentence.
    package static func failureMessage(_ error: AXError, action: String, app: String? = nil, trusted: Bool = AXIsProcessTrusted(),
                                       perApp: Bool = AppControl.isPerApp) -> String {
        switch error {
        case .apiDisabled:
            guard perApp, trusted, let app else { return grantMessage(action, perApp: perApp) }
            return String(localized: "Could not \(action). macOS doesn’t let BarShelf control \(app). If macOS is asking, allow it there. Otherwise add \(app) to BarShelf’s apps in \(AppControl.settingsPath(perApp: true)), then try again.")
        case .cannotComplete:
            // What macOS answers both when access is missing and when the
            // app is busy; only the first has a fix on BarShelf's side.
            guard trusted else { return grantMessage(action, perApp: perApp) }
            return String(localized: "Could not \(action). The app didn’t respond; it may be busy. Try again in a moment.")
        case .invalidUIElement:
            return String(localized: "Could not \(action). The window closed or changed before BarShelf reached it.")
        default:
            return String(localized: "Could not \(action). This app doesn’t let other apps do that.")
        }
    }

    /// System Settings does not offer BarShelf as an app for BarShelf to
    /// control, so adding it is no advice.
    package static func ownWindowMessage(_ action: String) -> String {
        String(localized: "Could not \(action). macOS doesn’t let BarShelf control its own windows unless it may control the whole Mac. It still works in the other apps you allowed.")
    }

    private static func grantMessage(_ action: String, perApp: Bool) -> String {
        String(localized: "Could not \(action). Allow BarShelf in \(AppControl.settingsPath(perApp: perApp)), then try again.")
    }
    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func attributes(_ element: AXUIElement, _ names: [String]) -> [CFTypeRef?] {
        var values: CFArray?
        let result = AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &values)
        if result == .success, let values = values as? [AnyObject], values.count == names.count {
            return values.map { value in
                if CFGetTypeID(value) == CFNullGetTypeID() { return nil }
                if CFGetTypeID(value) == AXValueGetTypeID(),
                   AXValueGetType(unsafeBitCast(value, to: AXValue.self)) == .axError { return nil }
                return value
            }
        }
        // Some apps implement individual reads but not the batch API.
        return names.map { attribute(element, $0) }
    }
    private func focusedWindow(_ action: String) throws -> Window? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        // An app without an identifier cannot be checked first; the read tells.
        guard app.bundleIdentifier == nil || gate.mayRead(app.bundleIdentifier) else { throw refusal(app, action) }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.2)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &value)
        if error == .apiDisabled, AppControl.isPerApp { try checked(error, action, pid: app.processIdentifier) }
        guard error == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return describe(unsafeBitCast(value, to: AXUIElement.self), pid: app.processIdentifier)
    }
    private func describe(_ element: AXUIElement, pid: pid_t, visibleOnly: Bool = false) -> Window? {
        // One cross-process request rather than 3–5 per window. This is on
        // the main event loop, so the saved round trips also shorten input stalls.
        let names = [kAXPositionAttribute, kAXSizeAttribute, kAXTitleAttribute]
            + (visibleOnly ? [kAXMinimizedAttribute, kAXRoleAttribute] : [])
        let values = attributes(element, names)
        if visibleOnly, values[3] as? Bool == true || values[4] as? String != kAXWindowRole { return nil }
        guard let p = values[0], CFGetTypeID(p) == AXValueGetTypeID(),
              let s = values[1], CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(p, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &size) else { return nil }
        let id: Int
        if let item = identities.first(where: { CFEqual($0.0, element) }) { id = item.1 }
        else {
            id = nextID
            nextID += 1
            identities.append((element, id))
        }
        return Window(element: element, pid: pid, id: id, frame: CGRect(origin: point, size: size),
                      title: values[2] as? String ?? "")
    }

    private func visibleWindows() -> (windows: [Window], refused: [Refused]) {
        // Quartz supplies front-to-back order without needing screen capture.
        // Read titles via AX, since Quartz redacts titles without screen recording permission.
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var byPID: [pid_t: [Window]] = [:]
        var ordered: [Window] = []
        var refused: [Refused] = []
        var refusedApps: [pid_t: NSRunningApplication] = [:]
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"] else { continue }
            if byPID[pid] == nil, refusedApps[pid] == nil {
                let owner = NSRunningApplication(processIdentifier: pid)
                if !gate.mayRead(owner?.bundleIdentifier) {
                    guard let owner else { continue }
                    refusedApps[pid] = owner
                }
            }
            if let owner = refusedApps[pid] {
                // Its windows cannot be told from its helper panels without
                // reading them: count the sizes only a window has.
                if owner.activationPolicy == .regular, w >= 100, h >= 100 {
                    refused.append(Refused(app: owner, frame: CGRect(x: x, y: y, width: w, height: h), before: ordered.count))
                }
                continue
            }
            if byPID[pid] == nil {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.2)
                let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
                byPID[pid] = windows.compactMap { describe($0, pid: pid, visibleOnly: true) }
            }
            // Public AX doesn't expose a CGWindowID. Match bounds within one
            // point and remove each match so equal-frame windows stay distinct.
            if let index = byPID[pid]?.firstIndex(where: {
                abs($0.frame.minX - x) < 1 && abs($0.frame.minY - y) < 1 &&
                abs($0.frame.width - w) < 1 && abs($0.frame.height - h) < 1
            }), let window = byPID[pid]?.remove(at: index) { ordered.append(window) }
        }
        identities.removeAll { entry in !ordered.contains { CFEqual($0.element, entry.0) } }
        return (ordered, refused)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
