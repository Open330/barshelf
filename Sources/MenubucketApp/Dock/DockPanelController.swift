import BarShelfDock
import AppKit
import Combine
import MenubucketCore
import SwiftUI

/// A borderless panel at the Dock's window level. Never activates BarShelf,
/// so clicking an icon leaves the frontmost app frontmost until the click
/// itself switches apps.
final class DockPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        // Every Space, never in Mission Control's window list or ⌘` cycling;
        // full-screen apps hide it, as they hide the Apple Dock.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Sees scroll events before any scroll view inside the dock; returns
    /// the event to deliver, or nil when it was handled.
    var scrollRouter: ((NSEvent) -> NSEvent?)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let scrollRouter {
            guard let routed = scrollRouter(event) else { return }
            super.sendEvent(routed)
            return
        }
        super.sendEvent(event)
    }
}

/// First clicks act right away (the panel is never key when they arrive), and
/// a two-finger swipe or ⌘-scroll over the dock switches profiles.
final class DockHostingView<Content: View>: NSHostingView<Content> {
    var onSwipe: ((Int) -> Void)?
    /// The content's ideal size changed (items, sizes, running apps).
    var onIdealSizeChange: (() -> Void)?
    /// The tiles scroll along this axis (they are longer than the display).
    var scrollingAxis: Axis?
    private var accumulated: CGFloat = 0
    private var firedThisGesture = false
    private var commandScrollFired = false
    private var lastCommandScroll: TimeInterval = 0

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func rightMouseDown(with event: NSEvent) {
        showMenu(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        // Control-click is a right-click, as everywhere on the Mac.
        if event.modifierFlags.contains(.control) {
            showMenu(for: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    private func showMenu(for event: NSEvent) {
        guard let entries = DockMenuRouter.shared.current, !entries.isEmpty else { return }
        NSMenu.popUpContextMenu(DockMenuPresenter.makeMenu(entries), with: event, for: self)
    }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onIdealSizeChange?()
    }

    override func scrollWheel(with event: NSEvent) {
        // Momentum after the fingers lift would switch a second time.
        guard event.momentumPhase.isEmpty else { return }
        if event.modifierFlags.contains(.command) {
            // One profile per gesture or wheel notch: a trackpad flick sends
            // a run of events, and each switch may restart the Apple Dock.
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 20 : event.scrollingDeltaY
            let now = ProcessInfo.processInfo.systemUptime
            if event.phase == .began { commandScrollFired = false }
            if abs(delta) >= 1, !commandScrollFired, now - lastCommandScroll > 0.35 {
                commandScrollFired = event.hasPreciseScrollingDeltas
                lastCommandScroll = now
                onSwipe?(delta > 0 ? -1 : 1)
            }
            if event.phase == .ended || event.phase == .cancelled { commandScrollFired = false }
            return
        }
        guard event.hasPreciseScrollingDeltas, scrollingAxis != .horizontal,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else {
            super.scrollWheel(with: event)
            return
        }
        if event.phase == .began {
            accumulated = 0
            firedThisGesture = false
        }
        accumulated += event.scrollingDeltaX
        if !firedThisGesture, abs(accumulated) > 60 {
            firedThisGesture = true
            // Content follows the fingers: swiping left brings the next one.
            onSwipe?(accumulated < 0 ? 1 : -1)
        }
        if event.phase == .ended || event.phase == .cancelled {
            accumulated = 0
            firedThisGesture = false
        }
    }

    enum ScrollRoute: Equatable {
        /// Profile switching, handled here and not delivered further.
        case host
        /// Ordinary delivery to the view under the pointer: a widget's own
        /// list, the scroll view of tiles that do not fit, or this view.
        case dispatch
        /// A mouse wheel turned over a dock that scrolls sideways: its
        /// vertical notches scroll it, as a wheel has no other way to.
        case tilesSideways
    }

    /// Where a scroll goes. ⌘-scroll always switches profiles; a sideways
    /// trackpad swipe does unless the tiles scroll sideways themselves.
    /// Everything else is delivered as usual. A mouse wheel
    /// scrolls a sideways dock, except over a widget that scrolls up and
    /// down (`overVerticalScroller`), which keeps its wheel; Shift-wheel,
    /// which macOS sends sideways, scrolls the dock there too.
    static func route(
        command: Bool, momentum: Bool, precise: Bool,
        deltaX: CGFloat, deltaY: CGFloat, scrollingAxis: Axis?,
        overVerticalScroller: Bool = false
    ) -> ScrollRoute {
        if command { return .host }
        if momentum { return .dispatch }
        if abs(deltaX) > abs(deltaY) {
            return precise && scrollingAxis != .horizontal ? .host : .dispatch
        }
        return scrollingAxis == .horizontal && !precise && !overVerticalScroller ? .tilesSideways : .dispatch
    }

    /// Whether a scroll view between `view` and `root` can scroll vertically:
    /// a widget's list, not the sideways dock around it.
    static func scrollsVertically(from view: NSView, within root: NSView) -> Bool {
        var current: NSView? = view
        while let candidate = current, candidate !== root {
            if let scrollView = candidate as? NSScrollView, let document = scrollView.documentView,
               document.frame.height > scrollView.contentView.bounds.height + 1 {
                return true
            }
            current = candidate.superview
        }
        return false
    }

    private func isOverVerticalScroller(_ event: NSEvent) -> Bool {
        guard scrollingAxis == .horizontal else { return false }
        return isOverVerticalScroller(atWindowPoint: event.locationInWindow)
    }

    func isOverVerticalScroller(atWindowPoint point: NSPoint) -> Bool {
        guard let superview, let hit = hitTest(superview.convert(point, from: nil)) else { return false }
        return Self.scrollsVertically(from: hit, within: self)
    }

    func routeScroll(_ event: NSEvent) -> NSEvent? {
        let precise = event.hasPreciseScrollingDeltas
        switch Self.route(
            command: event.modifierFlags.contains(.command), momentum: !event.momentumPhase.isEmpty,
            precise: precise,
            deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY, scrollingAxis: scrollingAxis,
            overVerticalScroller: !precise && isOverVerticalScroller(event)
        ) {
        case .host:
            scrollWheel(with: event)
            return nil
        case .dispatch:
            return event
        case .tilesSideways:
            return Self.sideways(event) ?? event
        }
    }

    /// The same wheel event with its vertical movement moved to the
    /// horizontal axis (down scrolls toward the end, as on a list).
    static func sideways(_ event: NSEvent) -> NSEvent? {
        guard let copy = event.cgEvent?.copy() else { return nil }
        let pairs: [(CGEventField, CGEventField)] = [
            (.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2),
            (.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2),
            (.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2),
        ]
        for (vertical, horizontal) in pairs {
            let value = copy.getDoubleValueField(vertical)
            copy.setDoubleValueField(horizontal, value: value)
            copy.setDoubleValueField(vertical, value: 0)
        }
        return NSEvent(cgEvent: copy)
    }
}

/// Shows the BarShelf Dock on its screen edge, hides it when auto-hide says
/// so, and tells the runtime which dock widgets are on screen (R15).
@MainActor
final class DockPanelController {
    private let store: DockStore
    private let runtime: WidgetRuntime
    private let running = RunningApps.shared
    private let panel = DockPanel()
    private let limits = DockLayoutLimits()
    private var hostingView: DockHostingView<DockView>!
    private var cancellables: Set<AnyCancellable> = []
    /// A Dock toast with a button is showing (see `holdsDockRevealed`).
    private var toastHoldsReveal = false

    /// Whether `toast` must keep an auto-hiding dock revealed: it is on the
    /// Dock and has a button to reach.
    static func holdsDockRevealed(_ toast: Toast?) -> Bool {
        guard let toast else { return false }
        return toast.surface == .dock && toast.action != nil
    }
    private var mouseMonitors: [EventMonitor] = []
    private var restingSize: CGSize = .zero
    private var isHovering = false
    private var measurePending = false
    /// Whether the dock is out (not slid away by auto-hide).
    private var isRevealed = true
    private var hideWorkItem: DispatchWorkItem?
    private var revealWorkItem: DispatchWorkItem?
    private var moveWorkItem: DispatchWorkItem?
    /// The app that had the keyboard before Focus Dock; Esc gives it back.
    private var appBeforeKeyboardFocus: NSRunningApplication?

    /// The edge band, in points, that brings an auto-hidden dock back.
    nonisolated static let revealBand: CGFloat = 2
    /// Gap between the dock and the screen edge.
    static let edgeGap: CGFloat = 4

    var onOpenSettings: (() -> Void)?


    init(store: DockStore, runtime: WidgetRuntime) {
        self.store = store
        self.runtime = runtime
        let view = DockView(
            store: store, runtime: runtime, running: running, limits: limits,
            onHoverChange: { [weak self] hovering in self?.hoverChanged(hovering) },
            onOpenSettings: { [weak self] in self?.onOpenSettings?() }
        )
        hostingView = DockHostingView(rootView: view)
        // The ideal size is read, not obeyed: the hosting view sits in a
        // plain container that the panel's frame drives, so the bar's size
        // can be measured without the window snapping to it.
        hostingView.sizingOptions = [.intrinsicContentSize]
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = [.width, .height]
        hostingView.onSwipe = { [weak store] offset in store?.activate(offset: offset) }
        hostingView.onIdealSizeChange = { [weak self] in self?.setNeedsMeasure() }
        panel.scrollRouter = Self.scrollRouter(for: hostingView)
        limits.$scrollingAxis
            .receive(on: RunLoop.main)
            .sink { [weak hostingView] axis in hostingView?.scrollingAxis = axis }
            .store(in: &cancellables)
        let container = NSView(frame: panel.contentLayoutRect)
        hostingView.frame = container.bounds
        container.addSubview(hostingView)
        panel.contentView = container

        store.$configuration
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.configurationChanged() }
            .store(in: &cancellables)
        limits.onFolderPopoversOpened = { [weak self] in self?.closeFoldersOnOutsideClick() }
        limits.onFolderPopoversClosed = { [weak self] in
            self?.outsideClickMonitor = nil
            self?.mouseMoved()
        }
        // A Dock toast with a button (Remove's Undo) floats above the bar,
        // outside the hover zone: the dock stays out until it is gone, then
        // auto-hide picks up from wherever the pointer is.
        ToastCenter.shared.$current
            .map { Self.holdsDockRevealed($0) }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] holds in
                guard let self else { return }
                self.toastHoldsReveal = holds
                if holds {
                    self.hideWorkItem?.cancel()
                    self.hideWorkItem = nil
                } else {
                    self.mouseMoved()
                }
            }
            .store(in: &cancellables)
        runtime.$widgets
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.reportVisibleWidgets()
                self?.setNeedsMeasure()
            }
            .store(in: &cancellables)
        running.$apps
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.setNeedsMeasure() }
            .store(in: &cancellables)
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.scheduleFullScreenCheck() }
                .store(in: &cancellables)
        }
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            // Displays coming and going change whether the pointer matters.
            .sink { [weak self] _ in self?.configurationChanged() }
            .store(in: &cancellables)
        limits.onLeaveKeyboardFocus = { [weak self] in self?.endKeyboardFocus(returnFocus: true) }
        NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification, object: panel)
            .receive(on: RunLoop.main)
            // A click elsewhere, or a tile that opened something.
            .sink { [weak self] _ in self?.endKeyboardFocus(returnFocus: false) }
            .store(in: &cancellables)
        configurationChanged()
        store.syncSizeWithAppleDock()
    }

    // MARK: Keyboard

    /// BarShelf menu ▸ Dock ▸ Focus Dock. Brings the dock out and gives it
    /// the keyboard without activating BarShelf or any app: Tab and ⇧Tab
    /// move between tiles, Return or Space opens one, Esc gives the
    /// keyboard back. False (and nothing changes) when there is no dock or
    /// nothing in it to focus.
    @discardableResult
    func focusDock() -> Bool {
        let tiles = DockView.tiles(for: config, running: running.apps, recent: running.recent)
        guard config.mode.showsDock, !DockView.focusOrder(tiles).isEmpty else { return false }
        if !limits.keyboardActive {
            let frontmost = NSWorkspace.shared.frontmostApplication
            appBeforeKeyboardFocus = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier
                ? nil : frontmost
        }
        limits.keyboardActive = true
        hideWorkItem?.cancel()
        hideWorkItem = nil
        if isRevealed {
            panel.orderFrontRegardless()
        } else {
            setRevealed(true)
        }
        panel.makeKey()
        // Not key means no keystrokes will arrive; staying "active" would
        // also keep auto-hide off until something else ends it.
        guard panel.isKeyWindow else {
            limits.keyboardActive = false
            appBeforeKeyboardFocus = nil
            if hidesAutomatically { mouseMoved() }
            return false
        }
        limits.focusRequest &+= 1
        return true
    }

    private func endKeyboardFocus(returnFocus: Bool) {
        guard limits.keyboardActive else { return }
        limits.keyboardActive = false
        let previous = appBeforeKeyboardFocus
        appBeforeKeyboardFocus = nil
        if returnFocus {
            previous?.activate()
            // A non-activating panel keeps the keyboard for as long as it is
            // key, and the app behind it never stopped being active, so the
            // line above changes nothing on its own. Ordering the panel out
            // and straight back in gives up key status without hiding it.
            if panel.isKeyWindow {
                panel.orderOut(nil)
                if isRevealed { panel.orderFrontRegardless() }
            }
        }
        // Auto-hide picks up where it was: away unless the pointer is on it.
        if hidesAutomatically { mouseMoved() }
    }

    /// The Dock was turned off: take the panel down and stop everything
    /// that would keep it, or its SwiftUI graph, alive.
    func tearDown() {
        cancellables.removeAll()
        hideWorkItem?.cancel()
        revealWorkItem?.cancel()
        moveWorkItem?.cancel()
        removeMouseMonitors()
        limits.onLeaveKeyboardFocus = nil
        hostingView.onSwipe = nil
        hostingView.onIdealSizeChange = nil
        panel.scrollRouter = nil
        panel.orderOut(nil)
        panel.contentView = nil
        runtime.setDockWidgetIDs([])
    }

    // No deinit: a deinit is not on the main actor. The mouse monitors
    // remove themselves when released (`EventMonitor`).

    /// The panel's scroll hook. Nil from the hosting view means it handled
    /// the event (a profile switch), which must not be delivered again.
    static func scrollRouter<Content: View>(for hostingView: DockHostingView<Content>) -> (NSEvent) -> NSEvent? {
        { [weak hostingView] event in
            guard let hostingView else { return event }
            return hostingView.routeScroll(event)
        }
    }

    private var config: DockConfiguration { store.configuration }

    // MARK: Showing

    private func configurationChanged() {
        guard config.mode.showsDock else {
            panel.orderOut(nil)
            removeMouseMonitors()
            runtime.setDockWidgetIDs([])
            return
        }
        if needsPointerTracking {
            installMouseMonitorsIfNeeded()
        } else {
            removeMouseMonitors()
        }
        panel.collectionBehavior = config.showInFullScreen
            ? [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            : [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if !hidesAutomatically { isRevealed = true }
        setNeedsMeasure()
        placePanel(animated: false)
        if isRevealed { panel.orderFrontRegardless() }
        reportVisibleWidgets()
    }

    // MARK: Full-screen Spaces

    /// The dock's display is showing a full-screen app.
    private var inFullScreenSpace = false

    /// Auto-hide by choice, or because a full-screen app has the display.
    private var hidesAutomatically: Bool {
        config.autoHide || (inFullScreenSpace && config.showInFullScreen)
    }

    /// Looks again after a Space switch or app change settles.
    private func scheduleFullScreenCheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.checkFullScreen()
            self?.store.syncSizeWithAppleDock()
        }
    }

    private func checkFullScreen() {
        guard config.mode.showsDock, updateFullScreenState() else { return }
        if inFullScreenSpace, config.showInFullScreen {
            setRevealed(false)
        }
        configurationChanged()
    }

    /// Reads whether the dock's display shows a full-screen app; true when
    /// that changed.
    private func updateFullScreenState() -> Bool {
        guard let screen else { return false }
        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let full = Self.isFullScreen(
            windows: windows,
            screenFrame: Self.windowServerFrame(of: screen.frame, primaryHeight: primaryHeight),
            topInset: screen.safeAreaInsets.top,
            ownPID: ProcessInfo.processInfo.processIdentifier
        )
        guard full != inFullScreenSpace else { return false }
        inFullScreenSpace = full
        return true
    }

    /// A screen frame in window-server coordinates (origin at the top left
    /// of the main display, y down), the space window bounds come in.
    nonisolated static func windowServerFrame(of frame: NSRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Whether another app has an ordinary window covering the whole screen,
    /// menu bar area included, which only a full-screen window does: zoomed
    /// and tiled windows stop below the menu bar. On a display with a camera
    /// housing a full-screen window starts below it instead (`topInset`, the
    /// screen's top safe-area inset), which a zoomed window still does not
    /// reach, since the menu bar there is taller than the housing area it
    /// shares. Reads window bounds only, which needs no permission.
    nonisolated static func isFullScreen(
        windows: [[String: Any]], screenFrame: CGRect, topInset: CGFloat = 0, ownPID: pid_t
    ) -> Bool {
        var targets = [screenFrame]
        if topInset > 0 {
            targets.append(CGRect(
                x: screenFrame.minX, y: screenFrame.minY + topInset,
                width: screenFrame.width, height: screenFrame.height - topInset
            ))
        }
        return windows.contains { window in
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowOwnerPID as String] as? pid_t) != ownPID,
                  let dict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict)
            else { return false }
            return targets.contains { target in
                abs(bounds.minX - target.minX) < 1 && abs(bounds.minY - target.minY) < 1
                    && abs(bounds.width - target.width) < 1 && abs(bounds.height - target.height) < 1
            }
        }
    }

    private func hoverChanged(_ hovering: Bool) {
        isHovering = hovering
        if !hovering { setNeedsMeasure() }
    }

    /// Measures the bar once SwiftUI has caught up with the change that asked
    /// for it (`@Published` fires before the new value is stored).
    private func setNeedsMeasure() {
        guard !measurePending else { return }
        measurePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.measurePending = false
            self.measure()
        }
    }

    private func measure() {
        guard config.mode.showsDock, !isHovering else { return }
        let fitting = hostingView.intrinsicContentSize
        // The edge gap is part of the SwiftUI padding; the bar is the rest.
        let size = config.edge.isVertical
            ? CGSize(width: fitting.width - Self.edgeGap, height: fitting.height)
            : CGSize(width: fitting.width, height: fitting.height - Self.edgeGap)
        guard size.width > 0, size.height > 0, size != restingSize else { return }
        restingSize = size
        placePanel(animated: false)
    }

    /// The headroom around the bar that magnified icons and their labels
    /// draw into. Transparent, so clicks there reach the windows below.
    private var headroom: (along: CGFloat, across: CGFloat) {
        let tile = CGFloat(config.tileSize)
        let magnifies = config.style == .classic && config.magnification
        let grow = tile * DockView.magnification(for: config)
        // Labels sit past the grown icon; the profile banner past the bar.
        return (along: magnifies ? tile * 2.5 : tile, across: grow + 48)
    }

    /// The display the dock is on: the main one, or (following the pointer)
    /// the one it last moved to.
    private var screen: NSScreen? {
        let main = NSScreen.screens.first ?? NSScreen.main
        guard config.display == .pointer, let pointerDisplayID else { return main }
        return NSScreen.screens.first { Self.displayID(of: $0) == pointerDisplayID } ?? main
    }

    private var pointerDisplayID: CGDirectDisplayID?

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Whether the pointer rests in the reveal band of the dock's edge of
    /// `screen`.
    private func isAtEdge(_ point: NSPoint, of screen: NSScreen) -> Bool {
        Self.isAtEdge(point, edge: config.edge, of: screen.frame)
    }

    /// The band ends at the display (a point past it for rounding): another
    /// display can lie beyond the edge, and the pointer there is not at it.
    nonisolated static func isAtEdge(_ point: NSPoint, edge: DockConfiguration.Edge, of full: NSRect) -> Bool {
        guard full.insetBy(dx: -1, dy: -1).contains(point) else { return false }
        return switch edge {
        case .bottom: point.y <= full.minY + revealBand && point.x >= full.minX && point.x <= full.maxX
        case .left: point.x <= full.minX + revealBand && point.y >= full.minY && point.y <= full.maxY
        case .right: point.x >= full.maxX - revealBand - 1 && point.y >= full.minY && point.y <= full.maxY
        }
    }

    /// The panel frame for the current size and edge, out on screen or slid
    /// past the edge (the current state unless `revealed` says otherwise).
    private func targetFrame(revealed: Bool? = nil) -> NSRect? {
        guard let screen, restingSize != .zero else { return nil }
        let room = headroom
        return Self.panelFrame(
            edge: config.edge, barSize: restingSize, headroom: (room.along, room.across),
            visible: screen.visibleFrame, full: screen.frame, revealed: revealed ?? isRevealed
        )
    }

    /// Room left along the edge past the bar's ends, so it never meets the
    /// display's corners.
    static let endMargin: CGFloat = 8

    /// The longest the bar may be on a display; longer, its tiles scroll.
    static func maxBarLength(edge: DockConfiguration.Edge, visible: NSRect) -> CGFloat {
        (edge.isVertical ? visible.height : visible.width) - endMargin * 2
    }

    /// The panel around a bar of `barSize`: centred on the visible frame
    /// along its edge and never longer than it, so the bar stays on its
    /// display however many tiles it holds.
    static func panelFrame(
        edge: DockConfiguration.Edge, barSize: CGSize, headroom: (along: CGFloat, across: CGFloat),
        visible: NSRect, full: NSRect, revealed: Bool
    ) -> NSRect {
        switch edge {
        case .bottom:
            let width = min(barSize.width + headroom.along, visible.width)
            let height = barSize.height + headroom.across + edgeGap
            // Above the Apple Dock when it shares the edge and stays up.
            let y = revealed ? visible.minY : full.minY - height
            return NSRect(x: visible.midX - width / 2, y: y, width: width, height: height)
        case .left, .right:
            let width = barSize.width + headroom.across + edgeGap
            let height = min(barSize.height + headroom.along, visible.height)
            let y = visible.midY - height / 2
            if edge == .left {
                let x = revealed ? visible.minX : full.minX - width
                return NSRect(x: x, y: y, width: width, height: height)
            }
            let x = revealed ? visible.maxX - width : full.maxX
            return NSRect(x: x, y: y, width: width, height: height)
        }
    }

    /// Tells the dock how long it may be on the display it is on now.
    private func updateMaxBarLength() {
        guard let screen else { return }
        let length = Self.maxBarLength(edge: config.edge, visible: screen.visibleFrame)
        if limits.maxBarLength != length { limits.maxBarLength = length }
    }

    private func placePanel(animated: Bool, completion: (@MainActor @Sendable () -> Void)? = nil) {
        updateMaxBarLength()
        guard let frame = targetFrame() else { return }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
            } completionHandler: {
                // `assumeIsolated` holds because AppKit runs an animation
                // group's completion handler on the main thread.
                MainActor.assumeIsolated { completion?() }
            }
        } else {
            panel.setFrame(frame, display: true)
            completion?()
        }
    }

    // MARK: Auto-hide

    /// Watching every mouse move system-wide is only worth it for what
    /// needs the pointer: auto-hide, following it between displays, and
    /// stepping aside when the Apple Dock moves onto this display (which
    /// only happens with more than one display).
    private var needsPointerTracking: Bool {
        hidesAutomatically || config.display == .pointer
            || (config.mode == .alongside && NSScreen.screens.count > 1)
    }

    private func installMouseMonitorsIfNeeded() {
        guard mouseMonitors.isEmpty else { return }
        let handler: (NSEvent) -> Void = { [weak self] _ in self?.mouseMoved() }
        if let global = EventMonitor(NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: handler)) {
            mouseMonitors.append(global)
        }
        if let local = EventMonitor(NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { event in
            handler(event)
            return event
        })) {
            mouseMonitors.append(local)
        }
    }

    /// An open folder grid holds the dock out, so it must not outlive its
    /// use: a popover on a non-activating panel can miss a click in another
    /// app. A global monitor never sees clicks in the grid itself.
    private func closeFoldersOnOutsideClick() {
        guard outsideClickMonitor == nil else { return }
        let handler: (NSEvent) -> Void = { [weak self] _ in self?.limits.closeFoldersRequest += 1 }
        outsideClickMonitor = EventMonitor(
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: handler))
    }

    private var outsideClickMonitor: EventMonitor?

    private func removeMouseMonitors() {
        mouseMonitors.removeAll()
    }

    private func mouseMoved() {
        guard config.mode.showsDock else { return }
        let point = NSEvent.mouseLocation
        followPointerIfNeeded(point)
        replaceIfAppleDockMoved()
        guard hidesAutomatically, let screen else { return }
        let atEdge = isAtEdge(point, of: screen)
        if !isRevealed {
            // Out only after the pointer has rested at the edge a moment, so
            // passing over the edge (or onto a display below) does not pull
            // the dock out.
            if atEdge {
                if revealWorkItem == nil {
                    let work = DispatchWorkItem { [weak self] in
                        guard let self else { return }
                        self.revealWorkItem = nil
                        if let screen = self.screen, self.isAtEdge(NSEvent.mouseLocation, of: screen) {
                            self.setRevealed(true)
                        }
                    }
                    revealWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + config.autoHideDelay, execute: work)
                }
            } else {
                revealWorkItem?.cancel()
                revealWorkItem = nil
            }
            return
        }
        // Kept out while it has the keyboard.
        let inside = barFrame().insetBy(dx: -12, dy: -12).contains(point) || atEdge || limits.keyboardActive
            || toastHoldsReveal || limits.openFolderPopovers > 0
        if inside {
            hideWorkItem?.cancel()
            hideWorkItem = nil
        } else if hideWorkItem == nil {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.hideWorkItem = nil
                // A folder grid opened since; closing it looks again.
                guard self.limits.openFolderPopovers == 0 else { return }
                self.setRevealed(false)
            }
            hideWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }

    /// The Apple Dock moves between displays with the pointer, which changes
    /// a display's visible frame without any notification. Sitting on a
    /// stale frame put the BarShelf Dock under it, so the frame is
    /// re-checked as the pointer moves (it is the pointer that moves it).
    private func replaceIfAppleDockMoved() {
        guard let visible = screen?.visibleFrame, visible != lastVisibleFrame else { return }
        lastVisibleFrame = visible
        placePanel(animated: true)
    }

    private var lastVisibleFrame: NSRect?

    /// Following the pointer: resting at the dock's edge of another display
    /// moves the dock there, as the Apple Dock does.
    private func followPointerIfNeeded(_ point: NSPoint) {
        guard config.display == .pointer,
              let target = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }),
              let targetID = Self.displayID(of: target),
              targetID != screen.flatMap(Self.displayID(of:)),
              isAtEdge(point, of: target)
        else { return }
        // One pending move at a time; it re-checks the pointer when it fires.
        guard moveWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.moveWorkItem = nil
            guard NSMouseInRect(NSEvent.mouseLocation, target.frame, false),
                  self.isAtEdge(NSEvent.mouseLocation, of: target) else { return }
            self.pointerDisplayID = targetID
            // A hide still pending was for the display it left.
            self.hideWorkItem?.cancel()
            self.hideWorkItem = nil
            // The new display may show a full-screen app when the old one
            // did not, or the other way round; no Space switch reports that.
            if self.updateFullScreenState() {
                self.configurationChanged()
            } else {
                self.placePanel(animated: false)
            }
            if self.hidesAutomatically { self.setRevealed(true) }
        }
        moveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.3, config.autoHideDelay), execute: work)
    }

    /// The bar's own frame on screen, without the headroom.
    private func barFrame() -> NSRect {
        let frame = panel.frame
        switch config.edge {
        case .bottom:
            return NSRect(
                x: frame.midX - restingSize.width / 2, y: frame.minY,
                width: restingSize.width, height: restingSize.height + Self.edgeGap
            )
        case .left:
            return NSRect(
                x: frame.minX, y: frame.midY - restingSize.height / 2,
                width: restingSize.width + Self.edgeGap, height: restingSize.height
            )
        case .right:
            return NSRect(
                x: frame.maxX - restingSize.width - Self.edgeGap, y: frame.midY - restingSize.height / 2,
                width: restingSize.width + Self.edgeGap, height: restingSize.height
            )
        }
    }

    private func setRevealed(_ revealed: Bool) {
        guard revealed != isRevealed else { return }
        // A menu or a drag in flight keeps the dock out.
        if !revealed, NSEvent.pressedMouseButtons != 0 { return }
        isRevealed = revealed
        if revealed {
            // Start just past the edge, then slide in.
            if let hidden = targetFrame(revealed: false) { panel.setFrame(hidden, display: false) }
            panel.orderFrontRegardless()
            placePanel(animated: true)
        } else {
            // Slide out, then leave the screen for real: past the edge could
            // be another display.
            placePanel(animated: true) { [weak self] in
                guard let self, !self.isRevealed else { return }
                self.panel.orderOut(nil)
            }
        }
        reportVisibleWidgets()
    }

    // MARK: Widgets on screen

    private func reportVisibleWidgets() {
        guard config.mode.showsDock, isRevealed else {
            runtime.setDockWidgetIDs([])
            return
        }
        runtime.setDockWidgetIDs(Set(config.activeWidgetIDs))
    }
}
