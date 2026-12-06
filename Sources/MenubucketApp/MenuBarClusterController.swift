import AppKit
import MenubucketCore
import SwiftUI

/// Hover, peek and click for the menu bar cluster (`MenuBarLayout.cluster`).
///
/// Everything happens inside the status item's own width. Under the pointer
/// the chip under the pointer grows into a pill with its reading, a gap
/// opening on each side of it (`ClusterGeometry.pillLayout`). The BarShelf
/// icon fades out to make room, and the item takes what else the widest
/// pill needs on its left once, when the pointer arrives, so moving between
/// chips never moves the rest of the menu bar; it gives it back when the
/// pointer leaves. Resting on a chip shows
/// a peek below the bar; clicking runs the widget's click action, and its
/// card hangs off that chip. With a card open, moving to another chip (or
/// pressing ← →) moves the card there.
///
/// What stays true from the rest of the menu bar code:
/// - A closed card lets go of its SwiftUI graph (`PopoverSurface`), and the
///   peek panel drops its hosting view when it hides.
/// - The card is anchored to the status item's button, a view that outlives
///   it; only the positioning rect moves between chips.
@MainActor
final class MenuBarClusterController: NSObject {
    /// A chip was clicked: the owner decides what the widget's click does.
    var onChipClick: ((String) -> Void)?
    /// Right-click on a chip.
    var onChipContextMenu: ((String, NSEvent, NSView) -> Void)?
    /// A chip's card is about to open without a click (VoiceOver): the
    /// owner closes what a click would have closed.
    var onWillOpenCard: (() -> Void)?

    private let runtime: WidgetRuntime
    private weak var statusItem: NSStatusItem?
    private let menuBar: MenuBarController

    private(set) var chips: [ClusterChip] = []
    private var isEnabled = false
    /// Follows the pointer while the cluster is on. Not a tracking area:
    /// since macOS 26 the menu bar host draws status items, and the app's
    /// own button is a stand-in that receives no hover events and whose
    /// click events carry no real position. The pointer is read in screen
    /// coordinates and compared with the item's frame instead.
    private var pointerWatcher: PointerWatcher?
    private var pointerInside = false
    /// The open chips fold once the pointer has been away a while.
    private var foldWork: DispatchWorkItem?
    /// Each menu bar's band on screen, with the margin below it: a pointer
    /// outside all of them is ignored before any frame is worked out. Most
    /// pointer moves are nowhere near the menu bar.
    private var menuBarBands: [NSRect]?

    private var peek: ClusterPeekPanel?
    private var peekWork: DispatchWorkItem?

    private let cardModel = ClusterCardModel()
    private var card: PopoverSurface?
    /// A chip's card is open.
    var isCardShown: Bool { card?.isShown == true }
    private var cardWidgetID: String? { cardModel.presentation?.widget.id }
    private var activeChipID: String? { cardModel.presentation?.identity.chip.id }
    private var activeIndex: Int? { chips.firstIndex { $0.id == activeChipID } }
    private var keyMonitor: EventMonitor?
    /// The chip a click landed on, so the card hangs off that chip even when
    /// a widget has more than one (profiles).
    private var pressedIndex: Int?
    /// The widget whose card a mouse-down just closed, and when. A transient
    /// popover closes on the mouse-down; the status item's action comes on the
    /// mouse-up of the same click, which must not open the card again.
    /// Escape or any other close leaves this nil.
    private var closingClick: (widgetID: String, at: Date)?
    private var observers: [NotificationObservation] = []

    static let peekDelay: TimeInterval = 0.25
    static let closingClickWindow: TimeInterval = 0.6
    /// Gap between the menu bar and the peek.
    static let peekGap: CGFloat = 4

    init(runtime: WidgetRuntime, statusItem: NSStatusItem, menuBar: MenuBarController) {
        self.runtime = runtime
        self.statusItem = statusItem
        self.menuBar = menuBar
        super.init()
        // The chips' frames for VoiceOver follow the fold and fan out.
        menuBar.onClusterSettled = { [weak self] in self?.updateAccessibility() }
        menuBar.onClusterSelectionChanged = { [weak self] selection in
            guard let self else { return }
            for element in self.chipElements.setSelection(selection) {
                NSAccessibility.post(element: element, notification: .valueChanged)
            }
        }
        // A Space switch or a display change leaves a peek or card pointing
        // at nothing.
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(NotificationObservation(workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.dismiss() } }, in: workspace))
        observers.append(NotificationObservation(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.menuBarBands = nil
                self?.dismiss()
                // A display with another pixel density needs its own bitmap.
                self?.menuBar.redrawClusterForScreens()
            }
        }))
    }

    // No deinit: a deinit is not on the main actor. The key monitor, the
    // pointer watcher and the observers each undo themselves when released.

    // MARK: - State from the menu bar

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        if enabled {
            installTracking()
        } else {
            dismiss()
            removeTracking()
        }
    }

    func update(_ chips: [ClusterChip]) {
        let previous = self.chips
        self.chips = chips
        let ids = previous.map(\.id)
        switch Self.cardFate(card: cardWidgetID, selectedChipID: activeChipID, previous: ids, chips: chips) {
        case .close:
            card?.hide()
        case .stay:
            if let index = activeIndex {
                updateCardIdentity(at: index)
                // A style change can fold the strip even when the chip ids are unchanged.
                if menuBar.clusterFocus != index, let button = statusItem?.button {
                    anchorCard(at: index, in: button)
                }
            }
        case .move(let index):
            if let button = statusItem?.button {
                updateCardIdentity(at: index)
                anchorCard(at: index, in: button)
            }
        }
        if ids != chips.map(\.id) { hidePeek() }
        updateAccessibility()
    }

    private func updateCardIdentity(at index: Int) {
        guard let presentation = cardModel.presentation else { return }
        let identity = cardIdentity(at: index)
        if identity != presentation.identity {
            cardModel.presentation = .init(widget: presentation.widget, identity: identity)
        }
    }

    private func anchorCard(at index: Int, in button: NSStatusBarButton) {
        menuBar.setClusterSelection(chips[index].id, focus: index, animated: false)
        card?.reposition(to: menuBar.clusterChipRect(index, in: button))
    }

    private func cardIdentity(at index: Int) -> ClusterCardIdentity {
        let chip = chips[index]
        return ClusterCardIdentity(chip: chip, color: menuBar.clusterColor(for: chip), look: menuBar.chipLook)
    }

    /// What becomes of the open card when the chips change.
    enum CardFate: Equatable { case close, stay, move(to: Int) }

    /// Follow the same profile through a reorder, falling back to the
    /// widget's first profile only when the selected profile is gone.
    static func cardFate(
        card widgetID: String?, selectedChipID: String? = nil, previous: [String], chips: [ClusterChip]
    ) -> CardFate {
        guard let widgetID else { return .stay }
        guard let index = chips.firstIndex(where: { $0.id == selectedChipID && $0.widgetID == widgetID })
            ?? chips.firstIndex(where: { $0.widgetID == widgetID }) else { return .close }
        return previous == chips.map(\.id) ? .stay : .move(to: index)
    }

    /// Everything closed: the shelf is opening, or the layout changed.
    func dismiss() {
        cancelHoverWork()
        card?.hide()
        hidePeek()
        menuBar.setClusterSelection(nil, focus: nil, animated: false)
    }

    // MARK: - Pointer on the status item

    private func installTracking() {
        guard pointerWatcher == nil else { return }
        pointerWatcher = PointerWatcher(
            isHot: { [weak self] point in
                guard let self else { return false }
                return self.pointerInside || self.foldWork != nil || self.isNearMenuBar(point)
            },
            onMove: { [weak self] in self?.pointerMoved() }
        )
        updateAccessibility()
    }

    private func removeTracking() {
        cancelHoverWork()
        pointerWatcher?.stop()
        pointerWatcher = nil
        pointerInside = false
        statusItem?.button?.setAccessibilityChildren(nil)
        chipElements.reset()
    }

    /// The status item's frame in the menu bar of the screen the pointer is
    /// on. The menu bar host draws the item on every display's menu bar,
    /// while the app's stand-in window knows only one of them. Items sit at
    /// the same distance from each menu bar's right end, so the stand-in's
    /// frame is carried over to the pointer's screen by that distance.
    private func itemFrame(near point: NSPoint) -> NSRect? {
        guard let button = statusItem?.button, let window = button.window,
              let home = window.screen ?? NSScreen.main,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) })
        else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return Self.itemFrame(
            standIn: frame, home: home.frame, screen: screen.frame,
            visibleMaxY: screen.visibleFrame.maxY, thickness: NSStatusBar.system.thickness
        )
    }

    /// The stand-in's frame on `home`, carried to `screen`'s menu bar.
    static func itemFrame(
        standIn frame: NSRect, home: NSRect, screen: NSRect, visibleMaxY: CGFloat, thickness: CGFloat
    ) -> NSRect {
        let fromRight = home.maxX - frame.minX
        let bar = max(screen.maxY - visibleMaxY, thickness)
        return NSRect(x: screen.maxX - fromRight, y: screen.maxY - bar, width: frame.width, height: bar)
    }

    /// Where the pointer is along the button, or nil when it is off the item.
    private func pointerButtonX() -> CGFloat? {
        let point = NSEvent.mouseLocation
        guard let frame = itemFrame(near: point),
              case .on(let x) = ClusterHoverPolicy.zone(of: point, item: frame) else { return nil }
        return x
    }

    /// The chip under a point in the button, in the layout as it stands.
    private func chipIndex(atButtonX x: CGFloat) -> Int? {
        guard let button = statusItem?.button else { return nil }
        return menuBar.clusterIndex(atButtonX: x, in: button)
    }

    /// Folds the chips: the pointer has been away for the grace period.
    private func pointerLeft() {
        pointerInside = false
        hidePeek()
        // With a card open its chip stays uncovered.
        guard card?.isShown != true else { return }
        menuBar.setClusterFocus(nil, animated: true)
    }

    private func pointerMoved() {
        guard isEnabled, !chips.isEmpty else { return }
        let point = NSEvent.mouseLocation
        let engaged = pointerInside || foldWork != nil
        guard engaged || isNearMenuBar(point) else { return }
        guard let frame = itemFrame(near: point) else {
            pointerAway(at: point, item: nil)
            return
        }
        switch ClusterHoverPolicy.zone(of: point, item: frame) {
        case .on(let x):
            pointerInside = true
            let index = chipIndex(atButtonX: x)
            // Back on a chip: stay open. Over the icon a fold already on its
            // way keeps its time, however the pointer moves there.
            if index != nil {
                foldWork?.cancel()
                foldWork = nil
            }
            if menuBar.clusterFocus == nil, card?.isShown != true, index == nil { return }
            focus(index)
        case .margin:
            // Next to the item: the chips stay as they are, open or folded.
            foldWork?.cancel()
            foldWork = nil
        case .away:
            pointerAway(at: point, item: frame)
        }
    }

    /// The pointer moved onto a chip (or the BarShelf icon, nil) with the
    /// chips open.
    private func focus(_ index: Int?) {
        guard index != menuBar.clusterFocus else { return }
        if let index {
            hidePeek()
            if card?.isShown == true {
                // Moving along the chips with a card open moves the card.
                showCard(at: index, animateFocus: true)
            } else {
                menuBar.setClusterFocus(index, animated: true)
                schedulePeek(for: index)
            }
        } else if card?.isShown != true {
            // Over the BarShelf icon: fold, so the icon reads as itself;
            // after the same grace, since the chips have just slid over it.
            if foldWork == nil { scheduleFold(after: ClusterHoverPolicy.leaveGrace) }
        }
    }

    private func pointerAway(at point: NSPoint, item frame: NSRect?) {
        // A peek already showing stays for the grace; one not shown yet is
        // not wanted any more.
        peekWork?.cancel()
        peekWork = nil
        guard pointerInside, foldWork == nil else { return }
        let grace = frame.map {
            ClusterHoverPolicy.grace(leavingAt: point, item: $0, peek: peek?.isVisible == true ? peek?.frame : nil)
        } ?? ClusterHoverPolicy.leaveGrace
        scheduleFold(after: grace)
    }

    /// Folds after `delay` unless the pointer is back on a chip by then.
    private func scheduleFold(after delay: TimeInterval) {
        foldWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.foldWork = nil
            let point = NSEvent.mouseLocation
            let zone = self.itemFrame(near: point).map { ClusterHoverPolicy.zone(of: point, item: $0) } ?? .away
            switch zone {
            case .on(let x):
                guard self.chipIndex(atButtonX: x) == nil, self.card?.isShown != true else { return }
                self.hidePeek()
                self.menuBar.setClusterFocus(nil, animated: true)
            case .margin:
                return
            case .away:
                self.pointerLeft()
            }
        }
        foldWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelHoverWork() {
        foldWork?.cancel()
        foldWork = nil
    }

    private func isNearMenuBar(_ point: NSPoint) -> Bool {
        let bands = menuBarBands ?? NSScreen.screens.map { screen in
            Self.menuBarBand(
                screen: screen.frame, visibleMaxY: screen.visibleFrame.maxY,
                thickness: NSStatusBar.system.thickness
            )
        }
        menuBarBands = bands
        return bands.contains { $0.contains(point) }
    }

    /// A screen's menu bar with the margin below it.
    static func menuBarBand(screen: NSRect, visibleMaxY: CGFloat, thickness: CGFloat) -> NSRect {
        // Generous: a menu bar that is hidden now may be a tall one
        // (a notched display) when it shows.
        let bar = max(screen.maxY - visibleMaxY, thickness, 40)
        let height = bar + ClusterHoverPolicy.slackBelow + 2
        return NSRect(x: screen.minX, y: screen.maxY - height, width: screen.width, height: height + 1)
    }

    /// A left click on the status item. False for the BarShelf icon, which
    /// the owner handles as before (the shelf).
    func handleStatusItemClick(_ event: NSEvent) -> Bool {
        cancelHoverWork()
        guard isEnabled, !chips.isEmpty, let x = pointerButtonX(),
              let index = chipIndex(atButtonX: x) else { return false }
        hidePeek()
        let id = chips[index].widgetID
        let closing = closingClick
        closingClick = nil
        switch Self.chipClick(
            on: id, closing: closing, shownCard: card?.isShown == true ? cardWidgetID : nil, now: Date()
        ) {
        case .swallow:
            break
        case .closeCard:
            card?.hide()
        case .open:
            pressedIndex = index
            onChipClick?(id)
        }
        return true
    }

    /// What a click on a chip does.
    enum ChipClick: Equatable { case swallow, closeCard, open }

    static func chipClick(
        on id: String, closing: (widgetID: String, at: Date)?, shownCard: String?, now: Date
    ) -> ChipClick {
        if let closing, closing.widgetID == id,
           now.timeIntervalSince(closing.at) < closingClickWindow {
            // This click's mouse-down just closed the card: leave it closed.
            return .swallow
        }
        return shownCard == id ? .closeCard : .open
    }

    /// A right click on the status item: the chip's menu, or false for the
    /// icon, whose menu the owner shows.
    func handleStatusItemRightClick(_ event: NSEvent) -> Bool {
        cancelHoverWork()
        guard isEnabled, !chips.isEmpty, let button = statusItem?.button, let x = pointerButtonX(),
              let index = chipIndex(atButtonX: x) else { return false }
        hidePeek()
        card?.hide()
        onChipContextMenu?(chips[index].widgetID, event, button)
        return true
    }

    // MARK: - Peek

    private func schedulePeek(for index: Int) {
        peekWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.showPeek(for: index) }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.peekDelay, execute: work)
    }

    private func showPeek(for index: Int) {
        guard card?.isShown != true, menuBar.clusterFocus == index, chips.indices.contains(index),
              let button = statusItem?.button, let window = button.window
        else { return }
        let chip = chips[index]
        let hosting = NSHostingView(rootView: ClusterPeekView(
            chip: chip, color: Color(nsColor: menuBar.clusterColor(for: chip)), look: menuBar.chipLook
        ).wordBreakingTypesetting())
        let size = hosting.fittingSize
        // Under the chip on the menu bar the pointer is on.
        let chipRect = menuBar.clusterChipRect(index, in: button)
        let item = itemFrame(near: NSEvent.mouseLocation)
            ?? window.convertToScreen(button.convert(button.bounds, to: nil))
        let rect = NSRect(x: item.minX + chipRect.minX, y: item.minY, width: chipRect.width, height: item.height)
        // The view carries its own margin for the shadow; tuck it up so the
        // card itself sits `peekGap` below the bar.
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? window.screen
        let origin = Self.peekOrigin(under: rect, size: size, screen: screen?.frame)
        let panel = peek ?? ClusterPeekPanel()
        panel.contentView = hosting
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        peek = panel
    }

    /// The peek's origin: centred under `rect` (a chip, on screen), kept on
    /// `screen`.
    static func peekOrigin(under rect: NSRect, size: NSSize, screen: NSRect?) -> NSPoint {
        var origin = NSPoint(x: rect.midX - size.width / 2, y: rect.minY - peekGap - size.height + Spacing.s)
        if let screen {
            origin.x = min(max(origin.x, screen.minX), screen.maxX - size.width)
        }
        return origin
    }

    private func hidePeek() {
        peekWork?.cancel()
        peekWork = nil
        guard let peek else { return }
        peek.orderOut(nil)
        // No hosting view left behind to re-render while hidden.
        peek.contentView = nil
        self.peek = nil
    }

    // MARK: - Card

    /// Opens (or moves) the card for a widget, hung off its chip.
    func openCard(widgetID: String) {
        let pressed = pressedIndex
        pressedIndex = nil
        guard let index = Self.cardIndex(for: widgetID, pressed: pressed, in: chips) else { return }
        showCard(at: index)
    }

    /// The chip a widget's card hangs off: the one just pressed if it is
    /// still that widget's, or the widget's first.
    static func cardIndex(for widgetID: String, pressed: Int?, in chips: [ClusterChip]) -> Int? {
        let pressed = pressed.flatMap { chips.indices.contains($0) && chips[$0].widgetID == widgetID ? $0 : nil }
        return pressed ?? chips.firstIndex(where: { $0.widgetID == widgetID })
    }

    private func showCard(at index: Int, animateFocus: Bool = false) {
        guard chips.indices.contains(index), let button = statusItem?.button,
              let widget = runtime.widgets.first(where: { $0.id == chips[index].widgetID })
        else { return }
        hidePeek()
        runtime.countUsage(.menuBarCardOpen, widgetID: widget.id)
        let identity = cardIdentity(at: index)
        cardModel.presentation = .init(widget: widget, identity: identity)
        runtime.menuBarPopoverWidgetID = widget.id
        menuBar.setClusterSelection(identity.chip.id, focus: index, animated: animateFocus)
        // Where the chip will rest once its glide ends.
        let rect = menuBar.clusterChipRect(index, in: button)
        if let card, card.isShown {
            card.reposition(to: rect)
        } else {
            let surface = card ?? makeCard()
            surface.show(relativeTo: rect, of: button)
            guard surface.isShown else {
                clearCardSelection()
                return
            }
            installKeyMonitor()
        }
        runtime.refreshMenuBarPopoverIfNeeded(widget)
    }

    private func makeCard() -> PopoverSurface {
        let surface = PopoverSurface(
            rootView: ClusterCardView(model: cardModel, runtime: runtime),
            fitsContent: true,
            closesOnEscape: true
        )
        surface.onHide = { [weak self] in
            guard let self else { return }
            self.removeKeyMonitor()
            if let id = self.cardWidgetID, let event = NSApp.currentEvent,
               event.type == .leftMouseDown {
                self.closingClick = (id, Date())
            }
            self.clearCardSelection()
        }
        card = surface
        return surface
    }

    private func clearCardSelection() {
        if runtime.menuBarPopoverWidgetID == cardWidgetID {
            runtime.menuBarPopoverWidgetID = nil
        }
        cardModel.presentation = nil
        menuBar.setClusterSelection(nil, focus: pointerIsOnItem ? menuBar.clusterFocus : nil, animated: true)
    }

    private var pointerIsOnItem: Bool {
        guard let button = statusItem?.button, let window = button.window else { return false }
        let point = button.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return button.bounds.contains(point)
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = EventMonitor(NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, let card = self.card, card.isShown,
                  PopupEventRouting.belongsToPopup(eventWindow: event.window, popupWindow: card.eventWindow),
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  !Self.responderTakesArrows(card.eventWindow?.firstResponder),
                  let active = self.activeIndex
            else { return event }
            switch Self.arrowKey(Int(event.keyCode), active: active, count: self.chips.count) {
            case .other:
                return event
            case .edge:
                NSSound.beep()
            case .move(let target):
                self.showCard(at: target, animateFocus: true)
            }
            return nil
        })
    }

    /// Whether the focused view uses ←/→ itself: text being edited (or
    /// composed with an input method), a slider, a segmented control. Those
    /// keep their arrows; switching chips is for when nothing else wants them.
    static func responderTakesArrows(_ responder: NSResponder?) -> Bool {
        guard let responder else { return false }
        if responder is NSText { return true }
        if let input = responder as? NSTextInputClient, input.hasMarkedText() { return true }
        if responder is NSSlider || responder is NSSegmentedControl || responder is NSStepper
            || responder is NSTextField || responder is NSPopUpButton { return true }
        return false
    }

    /// What a key does with a card open on chip `active` of `count`.
    enum ArrowKey: Equatable { case other, edge, move(to: Int) }

    static func arrowKey(_ keyCode: Int, active: Int, count: Int) -> ArrowKey {
        let step: Int
        switch keyCode {
        case 123: step = -1
        case 124: step = 1
        default: return .other
        }
        let target = active + step
        return (0..<count).contains(target) ? .move(to: target) : .edge
    }

    private func removeKeyMonitor() {
        keyMonitor = nil
    }

    // MARK: - Accessibility

    /// One element per chip on the status item, so VoiceOver can reach each
    /// widget and open its card without a pointer: VO-M M to the menu
    /// extras, onto BarShelf, then interact (VO-Shift-↓) and VO-←/→ walk
    /// the chips; VO-Space opens a chip's card, where ← → move between
    /// chips as they do for the pointer. A chip whose click does something
    /// else (refresh, open a link, the hub) offers that as a named action.
    /// The elements outlive updates (`ClusterChipElements`), so a refresh
    /// leaves VoiceOver on its chip; their frames follow the chips as they
    /// fold and fan out (`MenuBarController.onClusterSettled`).
    private func updateAccessibility() {
        guard isEnabled, let button = statusItem?.button else { return }
        let frames = chips.indices.map { menuBar.clusterChipRect($0, in: button) }
        var clickNames: [String: String] = [:]
        for chip in chips where clickNames[chip.widgetID] == nil {
            guard let widget = runtime.widgets.first(where: { $0.id == chip.widgetID }) else { continue }
            let action = runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widget.id).effectiveClickAction
            clickNames[chip.widgetID] = WidgetSpeech.clickActionName(action)
        }
        let result = chipElements.update(
            chips, frames: frames, clickNames: clickNames, parent: button,
            openCard: { [weak self] id in self?.openCard(chipID: id) ?? false },
            click: { [weak self] id in self?.click(chipID: id) ?? false }
        )
        if result.childrenChanged {
            button.setAccessibilityChildren(result.elements.isEmpty ? nil : result.elements)
        }
        for element in result.retitled {
            NSAccessibility.post(element: element, notification: .titleChanged)
        }
        for element in result.revalued {
            NSAccessibility.post(element: element, notification: .valueChanged)
        }
    }

    /// VoiceOver opened a chip's card: the chip as it is now, found by id.
    /// False for a chip that has left the bar.
    private func openCard(chipID: String) -> Bool {
        guard isEnabled, let index = chips.firstIndex(where: { $0.id == chipID }) else { return false }
        onWillOpenCard?()
        pressedIndex = index
        openCard(widgetID: chips[index].widgetID)
        return true
    }

    /// VoiceOver ran a chip's own click action (refresh, open, hub).
    private func click(chipID: String) -> Bool {
        guard isEnabled, let index = chips.firstIndex(where: { $0.id == chipID }) else { return false }
        pressedIndex = index
        onChipClick?(chips[index].widgetID)
        return true
    }

    private let chipElements = ClusterChipElements()
}

/// The chips' accessibility elements, kept by chip id from one update to
/// the next. VoiceOver holds on to the element it is on: one made anew at
/// each refresh (every couple of seconds for a CPU reading) threw it back
/// to the start of the menu bar. An element is updated in place instead,
/// and announced only when what it says changed.
@MainActor
final class ClusterChipElements {
    struct Update {
        /// The elements in chip order.
        var elements: [ClusterChipElement]
        /// Chips came, went or moved, or the parent is a new view: the
        /// parent needs the list again.
        var childrenChanged: Bool
        /// Kept elements whose name or value now reads differently.
        var retitled: [ClusterChipElement]
        var revalued: [ClusterChipElement]
    }

    private(set) var byID: [String: ClusterChipElement] = [:]
    private var order: [String] = []
    private var selectedChipID: String?
    private weak var parent: AnyObject?

    /// - Parameters:
    ///   - clickNames: by widget id, the name of what a click does when it
    ///     is not opening the card (`WidgetSpeech.clickActionName`).
    ///   - openCard, click: run for a chip id; false when there is no such
    ///     chip any more.
    func update(
        _ chips: [ClusterChip], frames: [NSRect], clickNames: [String: String] = [:], parent: AnyObject,
        openCard: @escaping (String) -> Bool, click: @escaping (String) -> Bool = { _ in false }
    ) -> Update {
        let newParent = parent !== self.parent
        self.parent = parent
        var kept: [String: ClusterChipElement] = [:]
        var retitled: [ClusterChipElement] = []
        var revalued: [ClusterChipElement] = []
        let elements = chips.enumerated().map { index, chip -> ClusterChipElement in
            let label = WidgetSpeech.chipLabel(chip)
            let value = WidgetSpeech.chipValue(chip)
            let frame = frames.indices.contains(index) ? frames[index] : .zero
            let element: ClusterChipElement
            if let existing = byID[chip.id] {
                element = existing
                if existing.accessibilityLabel() != label { retitled.append(existing) }
                if existing.spokenValue != value { revalued.append(existing) }
                if newParent { existing.setAccessibilityParent(parent) }
            } else {
                element = ClusterChipElement(chipID: chip.id, parent: parent)
                element.setCardOpen(chip.id == selectedChipID)
            }
            element.widgetID = chip.widgetID
            element.index = index
            element.openCard = openCard
            element.click = click
            element.apply(label: label, value: value, frame: frame, clickName: clickNames[chip.widgetID])
            kept[chip.id] = element
            return element
        }
        // Elements whose chip left: VoiceOver may still hold one, and it
        // must not press whatever chip is there now.
        for (id, element) in byID where kept[id] == nil { element.retire() }
        let ids = chips.map(\.id)
        let childrenChanged = ids != order || newParent
        byID = kept
        order = ids
        return Update(elements: elements, childrenChanged: childrenChanged, retitled: retitled, revalued: revalued)
    }

    /// Returns only the elements whose open state changed.
    func setSelection(_ selection: String?) -> [ClusterChipElement] {
        guard selection != selectedChipID else { return [] }
        let previouslySelected = selectedChipID.flatMap { byID[$0] }
        selectedChipID = selection
        let selected = selection.flatMap { byID[$0] }
        previouslySelected?.setCardOpen(false)
        selected?.setCardOpen(true)
        return [previouslySelected, selected].compactMap { $0 }
    }

    /// Forgets the elements: the parent dropped them (the cluster was
    /// turned off), so the next update hands it a list again.
    func reset() {
        for element in byID.values { element.retire() }
        byID = [:]
        order = []
        selectedChipID = nil
        parent = nil
    }
}

/// A chip as VoiceOver sees it on the status item: titled by its widget,
/// with its reading (and whether it needs a look) as its value. Pressing it
/// opens the chip's card, whatever a click on the chip does; a click that
/// does something else is a named action beside "Show Card".
final class ClusterChipElement: NSAccessibilityElement {
    let chipID: String
    var widgetID: String
    /// Where the chip is in the cluster now.
    var index = 0
    var openCard: ((String) -> Bool)?
    var click: ((String) -> Bool)?
    /// Its chip has left the bar: it does nothing any more.
    private(set) var isRetired = false
    private var clickName: String?
    private var hasActions = false

    init(chipID: String, parent: Any) {
        self.chipID = chipID
        self.widgetID = chipID
        super.init()
        setAccessibilityRole(.button)
        setAccessibilityParent(parent)
    }

    /// The value as a string; none reads as empty.
    var spokenValue: String { accessibilityValue() as? String ?? "" }

    /// Sets only what changed: each set is a round trip VoiceOver may act on.
    func apply(label: String, value: String, frame: NSRect, clickName: String? = nil) {
        if accessibilityLabel() != label { setAccessibilityLabel(label) }
        if spokenValue != value { setAccessibilityValue(value.isEmpty ? nil : value) }
        if accessibilityFrameInParentSpace() != frame { setAccessibilityFrameInParentSpace(frame) }
        if !hasActions || clickName != self.clickName {
            hasActions = true
            self.clickName = clickName
            var actions = [NSAccessibilityCustomAction(name: String(localized: "Show Card")) { [weak self] in
                self?.accessibilityPerformPress() ?? false
            }]
            if let clickName {
                actions.append(NSAccessibilityCustomAction(name: clickName) { [weak self] in
                    self?.performClick() ?? false
                })
            }
            setAccessibilityCustomActions(actions)
        }
    }

    func setCardOpen(_ open: Bool) {
        setAccessibilitySelected(open)
        setAccessibilityExpanded(open)
    }

    func retire() {
        setCardOpen(false)
        isRetired = true
        openCard = nil
        click = nil
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isRetired else { return false }
        return openCard?(chipID) ?? false
    }

    func performClick() -> Bool {
        guard !isRetired else { return false }
        return click?(chipID) ?? false
    }

    /// The names of its custom actions, in order.
    var actionNames: [String] { (accessibilityCustomActions() ?? []).map(\.name) }
}

/// The peek's window: below the menu bar, on every Space and over a
/// full-screen app. It never takes the pointer or focus.
private final class ClusterPeekPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
