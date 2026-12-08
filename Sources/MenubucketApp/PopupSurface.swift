import AppKit
import SwiftUI

/// Abstraction over the popup presentation surface.
///
/// M0 uses `NSPopover` (`PopoverSurface`); M1 may swap in a non-activating
/// `NSPanel` implementation behind the same protocol (spec D5).
@MainActor
protocol PopupSurface: AnyObject {
    var isShown: Bool { get }
    /// The window that owns popup-scoped input. Local event monitors receive
    /// events for every BarShelf window, so callers must use this to avoid
    /// stealing navigation keys from the hub or another panel.
    var eventWindow: NSWindow? { get }
    var onShow: (() -> Void)? { get set }
    var onHide: (() -> Void)? { get set }

    func show(relativeTo button: NSStatusBarButton)
    func hide()
}

/// Keeps input handling tied to the popup that is actually key. This stays
/// independent of AppKit event construction so routing can be tested without
/// a WindowServer session.
enum PopupEventRouting {
    static func belongsToPopup(eventWindow: AnyObject?, popupWindow: AnyObject?) -> Bool {
        guard let eventWindow, let popupWindow else { return false }
        return eventWindow === popupWindow
    }
}

/// Permission-waiting cards are still part of the popup's pages. A widget
/// without a popup card, or without a usable anchor, can be found in the Hub.
enum WidgetRevealRouting {
    enum Destination: Equatable {
        case openPopup
        case revealInPopup
        case openPopupOnPage(Int)
        case revealOnShelf
    }

    enum OpeningResult: Equatable {
        case revealAndConsumeStartPage
        case restorePageAndRevealOnShelf(Int)
    }

    static func destination(
        widgetID: String,
        isInstalled: Bool,
        pages: [WidgetPage],
        popupIsShown: Bool,
        statusItemIsVisible: Bool,
        menuBarIsVisible: Bool,
        anchorIsVisible: Bool
    ) -> Destination {
        guard isInstalled else { return .openPopup }
        guard let page = pages.firstIndex(where: { $0.widgets.contains { $0.id == widgetID } }) else {
            return .revealOnShelf
        }
        if popupIsShown { return .revealInPopup }
        guard statusItemIsVisible, menuBarIsVisible, anchorIsVisible else { return .revealOnShelf }
        return .openPopupOnPage(page)
    }

    static func finishOpening(didOpen: Bool, previousPage: Int) -> OpeningResult {
        didOpen ? .revealAndConsumeStartPage : .restorePageAndRevealOnShelf(previousPage)
    }
}

/// NSPopover-backed popup surface (behavior `.transient`).
@MainActor
final class PopoverSurface: NSObject, PopupSurface, NSPopoverDelegate {
    private let popover = NSPopover()
    private let closesOnEscape: Bool
    private let makeContent: () -> NSViewController
    private var escapeMonitor: EventMonitor?

    var onShow: (() -> Void)?
    var onHide: (() -> Void)?

    /// - Parameter fitsContent: sizes the popover to what the view asks for
    ///   instead of to `contentSize`. A single widget card has no business
    ///   being as tall as the whole shelf, and the shelf grows with its pages.
    /// - Parameter closesOnEscape: Esc closes the popover. For surfaces with
    ///   no keyboard handling of their own; the shelf has its own (Esc first
    ///   leaves edit mode).
    init<Content: View>(
        rootView: Content,
        contentSize: CGSize = RootView.defaultSize,
        fitsContent: Bool = false,
        closesOnEscape: Bool = false
    ) {
        self.closesOnEscape = closesOnEscape
        makeContent = {
            // Every popover (the shelf, a cluster's card, a menu-bar
            // widget's) sets Korean by words (`wordBreakingTypesetting`).
            let controller = NSHostingController(rootView: rootView.wordBreakingTypesetting())
            if fitsContent {
                controller.sizingOptions = [.preferredContentSize]
            }
            return controller
        }
        super.init()
        popover.behavior = .transient
        // Menu bar popups are direct click responses. AppKit's opening and
        // closing animation delays both presentation and disposal of the
        // hosting controller, and can make repeated clicks feel queued.
        popover.animates = false
        popover.contentSize = contentSize
        popover.delegate = self
        // `assumeIsolated` holds because the observer is delivered on the
        // main queue.
        dismissObserver = NotificationObservation(NotificationCenter.default.addObserver(
            forName: Self.dismissAll, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        })
    }

    /// Closes every menu bar popup, before a modal prompt that a popup
    /// would otherwise sit on top of (popups float above modal panels).
    static let dismissAll = Notification.Name("dev.barshelf.popups.dismissAll")
    /// Removed when the surface goes away.
    private var dismissObserver: NotificationObservation?

    var isShown: Bool {
        popover.isShown
    }

    var eventWindow: NSWindow? {
        popover.contentViewController?.view.window
    }

    func show(relativeTo button: NSStatusBarButton) {
        show(relativeTo: button.bounds, of: button)
    }

    /// Hangs the popover off `rect` in `view`: a status item's button, or a
    /// chip in the menu bar cluster's strip. The view must outlive the
    /// popover; the cluster passes its strip's container, which stays put
    /// while chips move inside it.
    func show(relativeTo rect: NSRect, of view: NSView) {
        NSApp.activate()
        if popover.contentViewController == nil { popover.contentViewController = makeContent() }
        popover.show(relativeTo: rect, of: view, preferredEdge: .minY)
        guard popover.isShown else {
            popover.contentViewController = nil
            return
        }
        // Make the popover window key so its text fields receive keyboard input
        // and standard editing key equivalents (⌘A/⌘C/⌘V/⌘X).
        popover.contentViewController?.view.window?.makeKey()
        if closesOnEscape { installEscapeMonitor() }
        onShow?()
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        escapeMonitor = EventMonitor(NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.keyCode == 53,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  PopupEventRouting.belongsToPopup(eventWindow: event.window, popupWindow: self.eventWindow)
            else { return event }
            self.hide()
            return nil
        })
    }

    private func removeEscapeMonitor() {
        escapeMonitor = nil
    }

    func hide() {
        popover.performClose(nil)
    }

    /// Moves an open popover's arrow to another rect in the same view, as
    /// when the pointer slides from one cluster chip to the next. The
    /// content is the caller's to swap (through its own model), so the
    /// hosting controller survives the move.
    func reposition(to rect: NSRect) {
        guard popover.isShown else { return }
        popover.positioningRect = rect
    }

    // MARK: - NSPopoverDelegate

    func popoverDidClose(_ notification: Notification) {
        removeEscapeMonitor()
        // A closed popover keeps its view graph, which goes on re-measuring
        // on every widget refresh; on macOS 26 each pass also leaves a KVO
        // dependency in AppKit's safe-area bookkeeping that is never freed
        // (~120k and 3–10% idle CPU after four days). Built again on show;
        // what should outlast a close lives in PagerState and the runtime.
        popover.contentViewController = nil
        onHide?()
    }
}
