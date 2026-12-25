import ApplicationServices

/// Which apps macOS lets BarShelf control. From macOS 27.3 the person picks
/// them one by one: `AXIsProcessTrusted()` is true as soon as one app is
/// allowed, every request to another app fails with `.apiDisabled`, and each
/// such request can show macOS's question again.
package enum AppControl {
    package static var isPerApp: Bool {
        if #available(macOS 27.3, *) { return true }
        return false
    }

    /// Where the person allows BarShelf; macOS 27.3 renamed the page.
    package static var settingsPath: String {
        settingsPath(perApp: isPerApp)
    }

    package static func settingsPath(perApp: Bool) -> String {
        perApp
            ? String(localized: "System Settings ▸ Privacy & Security ▸ System & App Protection Override")
            : String(localized: "System Settings ▸ Privacy & Security ▸ Accessibility")
    }

    /// Whether BarShelf may control the app, without asking the person.
    /// Nil asks about every app. Only meaningful when `isPerApp`.
    static func isAllowed(_ bundleID: String?) -> Bool {
        guard let option = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let target = bundleID.map({ $0 as CFString }) ?? constant("kAXTrustedCheckTargetAllApplications")
        else { return AXIsProcessTrusted() }
        return AXIsProcessTrustedWithOptions([option: target] as CFDictionary)
    }

    /// Whether key remapping can work. Being allowed for chosen apps is not
    /// enough: macOS still creates the key tap and reports it enabled, but
    /// sends it no keys, not even those typed in an allowed app. Input
    /// Monitoring does not change that (measured on 27.3).
    package static var allowsRemapping: Bool {
        allowsRemapping(perApp: isPerApp, isAllowed: isAllowed)
    }

    package static func allowsRemapping(perApp: Bool, isAllowed: (String?) -> Bool) -> Bool {
        !perApp || isAllowed(nil)
    }

    /// Looked up by name: the SDK releases are built with predates them.
    private static func constant(_ name: String) -> CFString? {
        let anyImage = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        return dlsym(anyImage, name)?.load(as: CFString?.self)
    }
}

/// Decides when a request to an app may be sent, so that one press never
/// brings up a row of macOS questions, nor the same one on every press.
package struct AppControlGate {
    private let perApp: Bool
    private let isAllowed: (String?) -> Bool
    private var asked: Set<String> = []

    package init(perApp: Bool = AppControl.isPerApp,
                 isAllowed: @escaping (String?) -> Bool = AppControl.isAllowed) {
        self.perApp = perApp
        self.isAllowed = isAllowed
    }

    /// For apps that only happen to be on screen: never asks.
    package func mayRead(_ bundleID: String?) -> Bool {
        !perApp || isAllowed(bundleID)
    }

    /// For the app the shortcut is about. The first request may make macOS
    /// ask; after that, wait until the person has allowed it.
    package mutating func mayAsk(_ bundleID: String?) -> Bool {
        let key = bundleID ?? ""
        if mayRead(bundleID) {
            asked.remove(key)
            return true
        }
        return asked.insert(key).inserted
    }
}
