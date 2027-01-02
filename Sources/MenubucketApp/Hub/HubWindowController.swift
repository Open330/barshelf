import AppKit
import Combine
import MenubucketCore
import SwiftUI

/// Every page of the hub window's sidebar, in two groups (R13 §3.2): the
/// workspace — what you build and arrange — and the app's own settings, one
/// grouped form per page. Raw values are stable identifiers for deep links;
/// `widgets` keeps the Shelf's historical one.
enum HubTab: String, CaseIterable, Identifiable {
    case shelf = "widgets"
    case menuBar, dock, gallery, create, automation
    case general, shortcuts, updates, privacy, advanced

    /// Former names, kept so existing callers read naturally.
    static let widgets = HubTab.shelf
    static let settings = HubTab.general

    static let workspace: [HubTab] = [.shelf, .menuBar, .gallery]
    static let moreTools: [HubTab] = [.dock, .create, .automation]
    static let settingsPages: [HubTab] = [.general, .shortcuts, .updates, .privacy, .advanced]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shelf: return String(localized: "Shelf", comment: "Hub page: the widget shelf")
        case .menuBar: return String(localized: "Menu Bar")
        case .dock: return String(localized: "Dock", comment: "Hub page: the BarShelf Dock")
        case .gallery: return String(localized: "Gallery")
        case .create: return String(localized: "Create", comment: "Hub page: build a widget")
        case .automation: return String(localized: "Automation")
        case .general: return String(localized: "General", comment: "Settings page title")
        case .shortcuts: return String(localized: "Shortcuts")
        case .updates: return String(localized: "Updates")
        case .privacy: return String(localized: "Privacy")
        case .advanced: return String(localized: "Advanced")
        }
    }

    /// The tile colour behind the page's symbol in the sidebar.
    var tint: Color {
        switch self {
        case .shelf: return .blue
        case .menuBar: return .indigo
        case .dock: return .teal
        case .gallery: return .purple
        case .create: return .pink
        case .automation: return .orange
        case .general, .advanced: return .gray
        case .shortcuts: return .mint
        case .updates: return .red
        case .privacy: return .cyan
        }
    }

    var symbol: String {
        switch self {
        case .shelf: return "square.grid.2x2"
        case .menuBar: return "menubar.rectangle"
        case .dock: return "dock.rectangle"
        case .gallery: return "sparkles.rectangle.stack"
        case .create: return "wand.and.stars"
        case .automation: return "keyboard"
        case .general: return "gearshape"
        case .shortcuts: return "command"
        case .updates: return "arrow.down.circle"
        case .privacy: return "hand.raised"
        case .advanced: return "slider.horizontal.3"
        }
    }

    /// Settings-style pages draw their own header (tile, name, purpose).
    var hasPageHeader: Bool {
        switch self {
        case .gallery: return false
        case .shelf, .create, .menuBar, .dock, .automation, .general, .shortcuts, .updates, .privacy, .advanced: return true
        }
    }

    var subtitle: String {
        switch self {
        case .shelf: return String(localized: "Arrange your pages and widgets.")
        case .menuBar: return String(localized: "Choose what shows in the menu bar and how it looks.")
        case .dock: return String(localized: "A dock for apps, folders, and widgets, with profiles to switch between.")
        case .gallery: return String(localized: "Find and install widgets.")
        case .create: return String(localized: "Build a widget from a command, a URL, a folder, or text.")
        case .automation: return String(localized: "Keyboard shortcuts and window control, imported from Hammerspoon or Karabiner.")
        case .general: return String(localized: "Icon, text size, login, and sounds.")
        case .shortcuts: return String(localized: "Keyboard shortcuts for BarShelf.")
        case .updates: return String(localized: "How BarShelf keeps itself up to date.")
        case .privacy: return String(localized: "What each widget is allowed to do.")
        case .advanced: return String(localized: "Refresh speed, battery use, and diagnostics.")
        }
    }
}

/// Sidebar selection shared between `HubWindowController` and `HubView`, so a
/// repeated `show(tab:)` while the hub is already open just switches sections
/// instead of spawning a second window.
@MainActor
final class HubModel: ObservableObject {
    @Published var tab: HubTab {
        didSet {
            if HubTab.moreTools.contains(tab) { revealsMoreTools = true }
        }
    }
    /// A direct navigation request reveals its row without storing a preference.
    @Published var revealsMoreTools: Bool
    /// A widget whose settings should be shown, set by
    /// `HubWindowController.showWidgetSettings(widgetID:)`. The Widgets page
    /// opens that widget's settings and clears it.
    @Published var settingsWidgetID: String?
    /// A widget to select on the Shelf board without opening the inspector.
    @Published var shelfWidgetID: String?
    /// Which part of those settings to open on.
    var settingsPage: WidgetSettingsView.InspectorTab = .general
    /// Text to search the Gallery for, set by `showGallery(search:)`. The
    /// Gallery page takes it into its search field and clears it.
    @Published var gallerySearch: String?
    /// A widget whose permission row the Privacy page should scroll to, set
    /// by `HubWindowController.showPrivacy(widgetID:)`. The page jumps there
    /// and clears it.
    @Published var privacyWidgetID: String?
    init(tab: HubTab) {
        self.tab = tab
        self.revealsMoreTools = HubTab.moreTools.contains(tab)
    }
}

/// Owns the single standalone "BarShelf" hub window (settings / create /
/// manage / gallery). One resizable NSWindow with a sidebar; while it is open
/// the app switches to `.regular` so it earns a Dock icon and ⌘-Tab entry, and
/// restores `.accessory` on close (only when no other titled window remains).
@MainActor
final class HubWindowController: NSObject, NSWindowDelegate {
    static let shared = HubWindowController()

    private var window: NSWindow?
    private var model: HubModel?

    /// The app's single `WidgetRuntime`, registered at launch so runtime-less
    /// shims (e.g. `GalleryWindowController.show()`) can still open the hub.
    private weak var registeredRuntime: WidgetRuntime?

    var isShown: Bool { window?.isVisible == true }

    /// The app's runtime, once `StatusItemController` has registered it.
    var runtime: WidgetRuntime? { registeredRuntime }

    /// Called once at launch by `StatusItemController` so `show(tab:)` works.
    func register(runtime: WidgetRuntime) {
        registeredRuntime = runtime
    }

    /// Finder reopen reveals the hub even when a Dock panel counts as a
    /// visible app window. An existing hub retains its selected page.
    func reopen() {
        guard let window else { show(tab: .shelf); return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
    }

    /// Convenience for shims that carry no runtime — uses the registered one.
    func show(tab: HubTab) {
        guard let runtime = registeredRuntime else { return }
        show(runtime: runtime, tab: tab)
    }

    /// Opens the hub on one widget's settings. The single route every "Widget
    /// Settings…" entry point uses — popup card, card menu, menu bar item —
    /// so they all land in the same place.
    func showWidgetSettings(widgetID: String, page: WidgetSettingsView.InspectorTab = .general) {
        show(tab: .widgets)
        model?.shelfWidgetID = nil
        model?.settingsPage = page
        model?.settingsWidgetID = widgetID
    }

    /// Opens the Privacy page on one widget's permission row: where a
    /// failing widget's Allow… shows what it may do before you allow it.
    func showPrivacy(widgetID: String) {
        show(tab: .privacy)
        model?.privacyWidgetID = widgetID
    }

    /// Selects a widget on the board when the popup cannot show its card.
    func showShelfWidget(widgetID: String) {
        show(tab: .shelf)
        model?.settingsWidgetID = nil
        model?.shelfWidgetID = widgetID
    }

    /// Opens the Gallery searching for `search`: where a popup search that
    /// found nothing among installed widgets carries on.
    func showGallery(search: String) {
        show(tab: .gallery)
        model?.gallerySearch = search
    }

    /// Opens the hub at `tab`, or brings the existing window forward and
    /// switches to `tab` if it is already open.
    func show(runtime: WidgetRuntime, tab: HubTab) {
        registeredRuntime = runtime
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()

        if let window, let model {
            model.tab = tab
            bringForward(window, attempts: 4)
            return
        }

        let model = HubModel(tab: tab)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "BarShelf"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 840, height: 560)
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.delegate = self
        window.contentView = NSHostingView(
            rootView: HubView(runtime: runtime, appPrefs: .shared, model: model)
        )
        window.center()
        self.window = window
        self.model = model
        bringForward(window, attempts: 4)
    }

    /// macOS can refuse to activate the app while another one is in front,
    /// which left this window under that app's windows. It is ordered above
    /// them in any case, and activation is asked for again for about a second.
    private func bringForward(_ window: NSWindow, attempts: Int) {
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        cameForward = NSApp.isActive && window.isKeyWindow
        guard attempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak window] in
            guard let self, let window, window === self.window, window.isVisible,
                  !self.cameForward, !NSApp.isActive else { return }
            NSApp.activate()
            self.bringForward(window, attempts: attempts - 1)
        }
    }

    /// It was in front with the keyboard: from then on, an app in front of
    /// it is the person's own choice.
    private var cameForward = false

    // MARK: - NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        if NSApp.isActive { cameForward = true }
    }

    /// Drops references and restores `.accessory` once the hub is gone —
    /// guarded so a still-open titled window (should not normally exist, since
    /// gallery/create/settings all route into the hub) keeps the Dock presence.
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else {
            return
        }
        window = nil
        model = nil
        DispatchQueue.main.async {
            let othersOpen = NSApp.windows.contains { win in
                win !== closing && win.isVisible && win.styleMask.contains(.titled)
            }
            if !othersOpen {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}

/// Back-compat shim: settings live in the hub's Settings pages. Keeps the
/// historical signature so older call sites need no edits.
@MainActor
final class AppSettingsWindowController {
    static let shared = AppSettingsWindowController()

    func show(runtime: WidgetRuntime, appPrefs: AppPrefs? = nil) {
        _ = appPrefs
        HubWindowController.shared.show(runtime: runtime, tab: .settings)
    }
}
