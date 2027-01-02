import BarShelfDock
import BarShelfAutomation
import AppKit
import Carbon.HIToolbox
import Combine
import MenubucketCore
import SwiftUI

/// Owns the NSStatusItem, the popup surface, and popup-scoped keyboard handling.
///
/// Follows the file-stack pattern: variable-length status item, single action
/// wired for `[.leftMouseUp, .rightMouseUp]` — left click toggles the popup,
/// right click (or ctrl-click) opens the app menu (`AppMenu`), the same one
/// the popup's ⋯ button shows.
@MainActor
final class StatusItemController: NSObject {
    private static let statusItemLength: CGFloat = 28

    private var statusItem: NSStatusItem!
    private let runtime = WidgetRuntime()
    private let appPrefs = AppPrefs.shared
    let pager = PagerState()
    private(set) var popup: PopupSurface!
    /// Draws the live strip into the main item and owns the extra status items
    /// of widgets the user split out.
    private var menuBar: MenuBarController!
    /// Hover, peek and cards for the cluster layout.
    private var cluster: MenuBarClusterController!
    /// The BarShelf Dock on the screen edge, and its profile hotkeys (R15).
    /// Only while the Dock is on. Off, its panel, SwiftUI graph and app
    /// observers would redraw a hidden view on every app switch.
    private var dockPanel: DockPanelController?
    private var dockHotkeys: DockHotkeys!
    private var keyboardMonitor: EventMonitor?
    private var scrollMonitor: EventMonitor?
    private var choosingMenuBarReading = false
    private var cancellables: Set<AnyCancellable> = []

    /// Carbon global hotkey (toggles the popup; no accessibility permission).
    private var hotKeyRef: HotKeyRegistration?
    private var hotKeyEventHandler: HotKeyHandlerInstallation?
    private var registeredHotkey: HotkeyGrammar.Combination?

    /// Two-finger swipe tracking (scroll-wheel phases).
    private enum SwipeAxis {
        case undecided, horizontal, vertical
    }
    private var swipeAxis: SwipeAxis = .undecided
    private var swipeAccumulatedX: CGFloat = 0
    private var consumeMomentum = false

    override init() {
        super.init()

        let surface = PopoverSurface(
            rootView: RootView(runtime: runtime, pager: pager) { [weak self] command in
                self?.perform(command, fromPopup: true)
            },
            fitsContent: true
        )
        surface.onShow = { [weak self] in
            self?.runtime.popupOpened()
            self?.installKeyboardMonitor()
            self?.installScrollMonitor()
        }
        surface.onHide = { [weak self] in
            self?.runtime.popupClosed()
            self?.removeKeyboardMonitor()
            self?.removeScrollMonitor()
            self?.pager.cancelSwipe()
            self?.pager.isEditing = false
        }
        popup = surface

        // Hot reload covers installs while the watcher is active; the rescan
        // callback covers the first install ever (watch dir absent at launch).
        WidgetInstaller.shared.onInstalled = { [weak self] in
            self?.runtime.loadWidgets()
        }
        WidgetInstaller.shared.onAllowed = { [weak self] manifest in
            self?.runtime.allowInstalled(manifest)
        }
        WidgetInstaller.shared.onAdded = { [weak self] id in
            self?.runtime.noteNewWidget(id)
        }
        // Install results and desktop widgets share the reveal path.
        WidgetInstaller.shared.onOpenPopup = { [weak self] in
            guard let self, !self.popup.isShown, !self.openPopupOnNewWidget() else { return }
            self.showPopup()
        }
        WidgetInstaller.shared.onReveal = { [weak self] id in
            self?.revealWidget(id)
        }
        // barshelf://refresh?widget=<id> — nil id means "refresh all".
        WidgetInstaller.shared.onRefreshRequest = { [weak self] widgetID in
            self?.runtime.handleURLRefreshTrigger(widgetID: widgetID)
        }

        // barshelf://dock?profile=Work — Shortcuts' Focus automations use it.
        WidgetInstaller.shared.onDockRequest = { [weak self] query in
            self?.handleDockRequest(query)
        }
        // barshelf://accessibility — `barshelf accessibility`, e.g. over ssh.
        WidgetInstaller.shared.onAccessibilityRequest = {
            AutomationController.shared.requestAccessibility()
        }
        // Menu bar readings stop while nobody can see the menu bar (screen
        // locked, display asleep) and catch up the moment it is back.
        runtime.scheduler.observeScreenState { MenuBarController.barIsHidden }
        AutomationController.shared.$inputSourceStatus
            .receive(on: RunLoop.main)
            .sink { [weak runtime] status in runtime?.attention.set(.automationNeedsAttention, status.needsAttention) }
            .store(in: &cancellables)
        AutomationController.shared.$stoppedByItself
            .receive(on: RunLoop.main)
            .sink { [weak runtime] stopped in runtime?.attention.set(.automationStopped, stopped) }
            .store(in: &cancellables)
        let dockStore = DockStore.shared
        dockStore.$lastError
            .receive(on: RunLoop.main)
            .sink { [weak runtime] error in runtime?.attention.set(.dockNeedsAttention, error != nil) }
            .store(in: &cancellables)
        // A Shortcut tile that did nothing says so in the Dock it was clicked in.
        DockActions.onShortcutFailure = { failure in
            ToastCenter.shared.show(
                String(localized: "Couldn't run the Shortcut “\(failure.name)”"),
                detail: failure.detail.map { String($0.prefix(200)) }
                    ?? String(localized: "Check that it still exists in the Shortcuts app."),
                tone: .failure,
                on: .dock
            )
        }
        dockStore.onProfileActivated = { [weak self] profile in
            self?.showPopupPage(named: profile.popupPage)
        }
        dockStore.$configuration
            .map(\.mode.showsDock)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self, weak runtime] shows in
                guard let self, let runtime else { return }
                self.setDockPanel(shown: shows, store: dockStore, runtime: runtime)
            }
            .store(in: &cancellables)
        dockHotkeys = DockHotkeys(store: dockStore)

        // Register the app's single runtime so runtime-less hub shims work.
        // Construction is guaranteed on the main thread (applicationDidFinishLaunching).
        MainActor.assumeIsolated {
            HubWindowController.shared.register(runtime: runtime)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: Self.statusItemLength)
        if let button = statusItem.button {
            button.action = #selector(statusItemClicked(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imageScaling = .scaleProportionallyDown
        }
        menuBar = MenuBarController(mainItem: statusItem)
        menuBar.onSelect = { [weak self] widgetID, button in
            self?.itemClicked(widgetID, button: button)
        }
        menuBar.onContextMenu = { [weak self] event, widgetID, button in
            self?.showWidgetMenu(for: widgetID, with: event, in: button)
        }
        configureCluster()
        // Before the first entries arrive: they are delivered ahead of the
        // preferences, and a cluster would first make the separate items
        // of the default layout, only to remove them again.
        menuBar.setLayout(appPrefs.preferences.menuBarLayout)
        // Only a page the popup was actually on is worth remembering: the
        // pager's index also moves while it is closed (pages removed).
        pager.$index
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] index in
                guard let self, self.popup.isShown else { return }
                self.savePopupPage(index: index)
            }
            .store(in: &cancellables)
        runtime.menuBar.$entries
            .receive(on: RunLoop.main)
            .sink { [weak self] entries in
                guard let self else { return }
                if let id = self.widgetPopover?.widgetID, Self.cardLosesItsItem(
                    id, hasOwnItem: self.menuBar.separateStatusItems[id] != nil, entries: entries
                ) {
                    self.widgetPopover?.surface.hide()
                }
                self.menuBar.apply(entries)
                // Every widget put in the bar, whether it shows now or not: a
                // reading that comes and goes must not start this over.
                let chosen = self.runtime.ownedMenuBarEntries.map { [$0.widgetID, $0.separate ? "own" : "strip"] }
                if chosen != self.chosenForBar {
                    self.chosenForBar = chosen
                    self.startSqueezeOver()
                } else {
                    self.checkVisibilitySoon()
                }
            }
            .store(in: &cancellables)
        // A chip is drawn in its widget's accent, which is not part of the
        // chip itself: without this a new colour waited for the next change
        // of chips.
        runtime.prefs.$appearanceOverrides
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.menuBar.invalidateChips() }
            .store(in: &cancellables)
        startVisibilityMonitoring()
        appPrefs.$preferences
            .receive(on: RunLoop.main)
            .sink { [weak self] preferences in
                self?.applyStatusSymbol(preferences.menuBarSymbol)
                self?.applyMenuBarLayout(preferences.menuBarLayout)
                self?.menuBar.pulseEnabled = preferences.menuBarPulse
                self?.menuBar.chipLook = preferences.menuBarChips
                self?.updateHotkey(preferences)
            }
            .store(in: &cancellables)
        HotkeyRegistrationCoordinator.shared.register = { [weak self] combination in
            self?.replaceHotkey(with: combination) ?? false
        }
        // The dot on the icon, and what it is about: a widget waiting for
        // approval or failing, an update, the Dock, the keyboard extension.
        let attention = runtime.attention
        Publishers.CombineLatest3(attention.$reasons, attention.$problems, attention.$waitingWidgetIDs)
            .map { reasons, problems, waiting in
                ShelfAttention.summary(reasons: reasons, problems: problems, waitingCount: waiting.count)
                    .withEmpty(when: reasons.isEmpty)
            }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] lines in
                self?.menuBar.setAttention(lines != nil, reasons: lines ?? [])
            }
            .store(in: &cancellables)
        applyStatusSymbol(appPrefs.preferences.menuBarSymbol)
        updateHotkey(appPrefs.preferences)
    }

    /// The runtime, for the app menu built in `AppCommands`.
    var shelfRuntime: WidgetRuntime { runtime }

    // No deinit: a deinit is not on the main actor, so it cannot reach the
    // monitors or the Carbon references. Each is held by an object that
    // undoes it when released (`EventMonitor`, `HotKeyRegistration`,
    // `HotKeyHandlerInstallation`), which happens as the controller goes.
    // The coordinator's `register` hook holds the controller weakly and
    // answers false once it is gone, which is what a missing hook means.

    // MARK: - Status item events

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopup()
            return
        }

        let isRightClick = event.type == .rightMouseUp
            || event.type == .otherMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))

        if isRightClick {
            popup.hide()
            if !cluster.handleStatusItemRightClick(event) { showStatusItemMenu(with: event) }
        } else if cluster.handleStatusItemClick(event) {
            return
        } else {
            togglePopup()
        }
    }

    private func togglePopup() {
        if popup.isShown {
            popup.hide()
        } else if !openPopupOnNewWidget() {
            applyStartPage()
            showPopup()
        }
    }

    /// Opens on the widget just added, once, and points it out. False when
    /// there is none, so the caller opens the popup as usual.
    private func openPopupOnNewWidget() -> Bool {
        let pages = runtime.pages
        // Read before opening: showing the widget is what forgets it.
        guard let id = runtime.unseenNewWidgetID else { return false }
        guard let index = PopupStartPage.index(ofNewWidget: id, pages: pages) else {
            // Turned off before it was ever seen. One that is not loaded yet
            // (a pack still installing) keeps its turn.
            if runtime.widgets.contains(where: { $0.id == id }) { runtime.forgetNewWidget() }
            return false
        }
        pager.jump(to: index, pageCount: pages.count)
        showPopup()
        if popup.isShown {
            pageToRestore = nil
            savePopupPage(index: index)
            runtime.reveal(widgetID: id)
        }
        return true
    }

    /// The page saved by the previous run; consumed by the first opening.
    private var pageToRestore = UserDefaults.standard.string(forKey: PopupStartPage.defaultsKey)

    /// A plain opening (the status item, the hotkey) starts on the last page
    /// or the first, as Settings say. Revealing a widget names its own page
    /// and goes through `showPopup` directly.
    private func applyStartPage() {
        let groups = runtime.pages.map(\.group)
        let index = PopupStartPage.index(
            remembers: appPrefs.preferences.popupRemembersPage,
            restoring: pageToRestore, current: pager.index, groups: groups
        )
        pageToRestore = nil
        pager.jump(to: index, pageCount: groups.count)
    }

    /// Keeps the last page for the next run, or forgets it when the
    /// preference is off.
    private func savePopupPage(index: Int) {
        let name = PopupStartPage.nameToSave(
            remembers: appPrefs.preferences.popupRemembersPage,
            index: index, groups: runtime.pages.map(\.group)
        )
        if let name {
            UserDefaults.standard.set(name, forKey: PopupStartPage.defaultsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: PopupStartPage.defaultsKey)
        }
    }

    /// Opens the shelf, first telling it how tall it may grow on the screen
    /// the status item is on.
    private func showPopup() {
        guard let button = statusItem?.button else { return }
        if let screen = button.window?.screen ?? NSScreen.main {
            pager.maxHeight = RootView.maximumHeight(
                screenVisibleHeight: screen.visibleFrame.height,
                cap: appPrefs.preferences.popupHeight.points.map { CGFloat($0) }
            )
        }
        // The shelf and a single card should not be open at once.
        cluster.dismiss()
        widgetPopover?.surface.hide()
        popup.show(relativeTo: button)
    }

    /// A click on a widget's own item does what its settings say; anything
    /// that cannot be done (no target, an app that is gone, a link nothing
    /// opens) shows the card, so a click never does nothing. Any other action
    /// first closes a card left open, as a click on the item always did.
    private func itemClicked(_ widgetID: String, button: NSStatusBarButton) {
        performClick(on: widgetID) { [weak self] in
            self?.toggleWidgetPopover(for: widgetID, anchoredTo: button)
        }
    }

    /// A chip in the cluster was clicked: the same choices as a widget's own
    /// item, with the card hung off the chip.
    private func chipClicked(_ widgetID: String) {
        performClick(on: widgetID) { [weak self] in
            if self?.popup.isShown == true { self?.popup.hide() }
            self?.cluster.openCard(widgetID: widgetID)
        }
    }

    private func performClick(on widgetID: String, showCard: @escaping () -> Void) {
        guard let widget = runtime.widgets.first(where: { $0.id == widgetID }) else { return }
        let placement = runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widgetID)
        let action = placement.effectiveClickAction
        if action != .card {
            widgetPopover?.surface.hide()
            // Opening the card is counted where the card opens.
            runtime.countUsage(.menuBarClick, widgetID: widgetID)
        }
        switch action {
        case .card:
            showCard()
        case .refresh:
            runtime.refresh(widgetID: widgetID, manual: true)
        case .hub:
            openHub(nil)
        case .open:
            guard let url = placement.clickTarget.flatMap(Self.clickTargetURL),
                  NSWorkspace.shared.open(url)
            else {
                showCard()
                return
            }
        }
    }

    /// Where a click target points: a URL as written, a path to an app or
    /// file, or an app's bundle identifier. nil when none of these resolve.
    static func clickTargetURL(_ target: String) -> URL? {
        let target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        if target.hasPrefix("/") || target.hasPrefix("~") {
            let path = (target as NSString).expandingTildeInPath
            return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        // A bundle id has no colon; anything with a scheme is a URL,
        // including slashless ones (`x-apple.systempreferences:…`, `tel:…`).
        if target.contains(":") {
            guard let url = URL(string: target), url.scheme != nil else { return nil }
            return url
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: target)
    }

    /// The card for one promoted widget, hanging off its own status item.
    ///
    /// Clicking a menu bar reading used to open the whole shelf and scroll to
    /// the widget, which is a long way round from "what is this number?". A
    /// status item that shows one widget's value should answer for that widget
    /// when clicked, the way a system monitor's modules each do.
    ///
    /// Clicking the same item again closes it, so the item behaves like a
    /// toggle rather than reopening what is already open.

    private func toggleWidgetPopover(for widgetID: String, anchoredTo button: NSStatusBarButton) {
        if let current = widgetPopover, current.widgetID == widgetID, current.surface.isShown {
            current.surface.hide()
            return
        }
        widgetPopover?.surface.hide()
        guard let widget = runtime.widgets.first(where: { $0.id == widgetID }) else { return }

        let surface = PopoverSurface(
            rootView: MenuBarWidgetPopover(widget: widget, runtime: runtime),
            fitsContent: true,
            closesOnEscape: true
        )
        surface.onHide = { [weak self] in
            guard self?.widgetPopover?.widgetID == widgetID else { return }
            self?.widgetPopover = nil
            // A workflow that reads `widget.visible` can go back to its cheap
            // sample on the next tick.
            if self?.runtime.menuBarPopoverWidgetID == widgetID {
                self?.runtime.menuBarPopoverWidgetID = nil
            }
        }
        widgetPopover = (widgetID: widgetID, surface: surface)
        // The card is on screen from here on, so the workflow's `widget.visible`
        // is true for the refresh below — set it before showing, not after.
        runtime.menuBarPopoverWidgetID = widgetID
        // The shelf and a single card should not be open at once.
        if popup.isShown { popup.hide() }
        surface.show(relativeTo: button)
        runtime.countUsage(.menuBarCardOpen, widgetID: widgetID)
        runtime.refreshMenuBarPopoverIfNeeded(widget)
    }

    /// Whether an open card's own status item goes away with these entries:
    /// the widget is off the bar, hidden by its level, or back in the strip.
    /// The card is closed first, as AppKit does not promise to close a
    /// popover whose anchor is gone. A card on the BarShelf icon stays.
    static func cardLosesItsItem(_ widgetID: String, hasOwnItem: Bool, entries: [MenuBarEntry]) -> Bool {
        hasOwnItem && !MenuBarPolicy.partition(entries).separate.contains { $0.widgetID == widgetID }
    }

    // MARK: - Menu bar visibility

    /// Shown once ever: the person who hides BarShelf with a menu bar
    /// manager on purpose is told once, then left alone.
    private static let hiddenIconNoticeKey = "hiddenMenuBarIconNoticeShown"
    private var visibilityCheck: DispatchWorkItem?
    private var lastVisibilityCheck: TimeInterval = 0
    /// The widgets put in the bar, and where, when it last got its full width.
    private var chosenForBar: [[String]] = []

    /// macOS moves items around without notice — another app's icon arriving,
    /// a ⌘-drag, a display change — so the check runs on those events and
    /// once a minute, which costs a frame lookup per item.
    private func startVisibilityMonitoring() {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification),
                   NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scheduleVisibilityCheck() }
            .store(in: &cancellables)
        // macOS 27 says so when it hides or shows an item.
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                guard let self, let window = note.object as? NSWindow else { return }
                guard window === self.statusItem.button?.window
                        || self.menuBar.separateStatusItems.values.contains(where: { $0.button?.window === window })
                else { return }
                self.scheduleVisibilityCheck()
            }
            .store(in: &cancellables)
        Timer.publish(every: 60, tolerance: 10, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                // One that waits is for an item that is still settling.
                guard let self, self.visibilityCheck == nil else { return }
                self.checkVisibility()
            }
            .store(in: &cancellables)
        // The room left for items depends on the menus of the app in front.
        if let front = NSWorkspace.shared.menuBarOwningApplication { noteMenus(of: front) }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                self?.noteMenus(of: app)
            }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.squeeze.appQuit() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.startSqueezeOver() }
            .store(in: &cancellables)
        scheduleVisibilityCheck()
    }

    private var squeeze = MenuBarSqueeze()

    /// An app without menus (BarShelf's popup, other menu bar apps) leaves
    /// the previous app's in the bar.
    private func noteMenus(of app: NSRunningApplication) {
        guard app.activationPolicy == .regular else { return }
        squeeze.activated(app.bundleIdentifier ?? "pid \(app.processIdentifier)", now: ProcessInfo.processInfo.systemUptime)
        applySqueeze()
        scheduleVisibilityCheck()
    }

    private func startSqueezeOver() {
        squeeze.startOver()
        applySqueeze()
        scheduleVisibilityCheck()
    }

    /// Returns whether the item's width changed.
    @discardableResult
    private func applySqueeze() -> Bool {
        // Another width would move the popover hanging from it; the next
        // check applies it once that is closed.
        guard !popup.isShown, !cluster.isCardShown else { return false }
        let changed = menuBar.squeeze != squeeze.level
        menuBar.setSqueeze(squeeze.level)
        let squeezed = squeeze.level != .full
        if MenuBarVisibility.shared.squeezed != squeezed { MenuBarVisibility.shared.squeezed = squeezed }
        return changed
    }

    /// Gives up width step by step while the main item is hidden. Says so
    /// only when that did not help, once ever.
    private func makeRoomIfHidden() {
        // Just drawn at another width: what was seen is about the old one.
        if applySqueeze() { return scheduleVisibilityCheck() }
        guard MenuBarVisibility.shared.mainSeenHidden, !popup.isShown, !cluster.isCardShown else { return }
        if !squeeze.isHopeless {
            squeeze.foundHidden(steps: menuBar.squeezeSteps, now: ProcessInfo.processInfo.systemUptime)
            applySqueeze()
            if !squeeze.isHopeless { scheduleVisibilityCheck() }
        }
        guard squeeze.isHopeless else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.hiddenIconNoticeKey) else { return }
        defaults.set(true, forKey: Self.hiddenIconNoticeKey)
        Task { @MainActor in HubWindowController.shared.show(tab: .menuBar) }
    }

    /// Items settle a moment after they are added or resized.
    private func scheduleVisibilityCheck() {
        visibilityCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.checkVisibility() }
        visibilityCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    /// After new readings. A widget that reads every two seconds must neither
    /// keep putting a waiting check off nor ask for one each time.
    private func checkVisibilitySoon() {
        guard visibilityCheck == nil, ProcessInfo.processInfo.systemUptime - lastVisibilityCheck >= 10 else { return }
        scheduleVisibilityCheck()
    }

    private func checkVisibility() {
        visibilityCheck?.cancel()
        visibilityCheck = nil
        lastVisibilityCheck = ProcessInfo.processInfo.systemUptime
        if MenuBarVisibility.shared.update(main: statusItem, widgets: menuBar.separateStatusItems) {
            scheduleVisibilityCheck()
        }
        makeRoomIfHidden()
    }

    private func openPopupIfNeeded() {
        guard !popup.isShown else { return }
        showPopup()
    }

    private func revealWidget(_ id: String) {
        let pages = runtime.pages
        let anchorFrame = statusItem?.button?.window?.frame
        let anchorIsVisible = !MenuBarVisibility.shared.mainHidden && anchorFrame.map {
            MenuBarVisibility.isVisible(itemFrame: $0, screens: MenuBarVisibility.currentScreens())
        } ?? false
        let destination = WidgetRevealRouting.destination(
            widgetID: id,
            isInstalled: runtime.widgets.contains { $0.id == id },
            pages: pages,
            popupIsShown: popup.isShown,
            statusItemIsVisible: statusItem?.isVisible == true,
            menuBarIsVisible: NSMenu.menuBarVisible(),
            anchorIsVisible: anchorIsVisible
        )
        switch destination {
        case .openPopup:
            openPopupIfNeeded()
        case .revealInPopup:
            runtime.reveal(widgetID: id)
        case .revealOnShelf:
            HubWindowController.shared.showShelfWidget(widgetID: id)
        case .openPopupOnPage(let index):
            let previous = pager.index
            pager.jump(to: index, pageCount: pages.count)
            showPopup()
            switch WidgetRevealRouting.finishOpening(didOpen: popup.isShown, previousPage: previous) {
            case .revealAndConsumeStartPage:
                pageToRestore = nil
                savePopupPage(index: index)
                runtime.reveal(widgetID: id)
            case .restorePageAndRevealOnShelf(let previousPage):
                pager.jump(to: previousPage, pageCount: pages.count)
                HubWindowController.shared.showShelfWidget(widgetID: id)
            }
        }
    }

    private func showStatusItemMenu(with event: NSEvent) {
        guard let button = statusItem.button else { return }
        NSMenu.popUpContextMenu(makeAppMenu(), with: event, for: button)
    }

    /// Runs a command from the app menu — the popup's ⋯ button or the status
    /// item's right-click menu, which are the same list (`AppMenu`).
    func perform(_ command: AppMenuCommand, fromPopup: Bool) {
        switch command {
        case .editShelf:
            if fromPopup {
                pager.toggleEditing()
            } else {
                openPopupIfNeeded()
                pager.isEditing = true
            }
        case .addWidget:
            popup.hide()
            Task { @MainActor in HubWindowController.shared.show(tab: .gallery) }
        case .menuBar:
            break // a submenu, not an action
        case .menuBarReadings:
            showMenuBarReadings(nil)
        case .dock:
            // The submenu's "Dock Settings…" row.
            popup.hide()
            Task { @MainActor in HubWindowController.shared.show(runtime: runtime, tab: .dock) }
        case .focusDock:
            popup.hide()
            // After the popup has given up key, or it would take it back.
            DispatchQueue.main.async { [weak self] in _ = self?.dockPanel?.focusDock() }
        case .reviewPermissions:
            popup.hide()
            Task { @MainActor in HubWindowController.shared.show(runtime: runtime, tab: .privacy) }
        case .openBarShelf:
            openHub(nil)
        case .settings:
            openSettings(nil)
        case .checkForUpdates:
            checkForUpdates(nil)
        case .quit:
            terminateApp(nil)
        }
    }

    /// The card currently hanging off a menu bar item, if any.
    private var widgetPopover: (widgetID: String, surface: PopoverSurface)?

    @objc private func openHub(_ sender: Any?) {
        popup.hide()
        Task { @MainActor in
            HubWindowController.shared.show(runtime: runtime, tab: .widgets)
        }
    }

    @objc func refreshAll(_ sender: Any?) {
        runtime.refreshAll()
    }

    @objc func openWidgetBuilder(_ sender: Any?) {
        popup.hide()
        Task { @MainActor in
            WidgetBuilderController.shared.show(runtime: runtime)
        }
    }

    @objc func checkForUpdates(_ sender: Any?) {
        Task { @MainActor in UpdateChecker.check(explicit: true) }
    }

    @objc func openSettings(_ sender: Any?) {
        popup.hide()
        Task { @MainActor in
            AppSettingsWindowController.shared.show(
                runtime: runtime, appPrefs: appPrefs
            )
        }
    }

    @objc func terminateApp(_ sender: Any?) {
        NSApp.terminate(sender)
    }

    /// The mark is applied through `MenuBarController` because the main item's
    /// width and title depend on whether a live strip is present.
    private func applyStatusSymbol(_ symbol: String) {
        menuBar.setMainSymbol(symbol)
    }

    // MARK: - Cluster

    private func configureCluster() {
        cluster = MenuBarClusterController(
            runtime: runtime,
            statusItem: statusItem,
            menuBar: menuBar
        )
        menuBar.chipColor = { [weak self] id in self?.widgetColor(id) }
        menuBar.onChipsChanged = { [weak self] chips in self?.cluster.update(chips) }
        menuBar.mayPulse = { [weak self] in self?.cluster.isCardShown != true }
        cluster.onChipClick = { [weak self] id in self?.chipClicked(id) }
        cluster.onWillOpenCard = { [weak self] in
            if self?.popup.isShown == true { self?.popup.hide() }
        }
        cluster.onChipContextMenu = { [weak self] id, event, view in
            self?.showWidgetMenu(for: id, with: event, in: view)
        }
    }

    /// The colour a widget's card tile uses, for its chip.
    private func widgetColor(_ widgetID: String) -> NSColor? {
        runtime.chipColor(for: widgetID)
    }

    private var appliedMenuBarLayout: MenuBarLayout?

    private func applyMenuBarLayout(_ layout: MenuBarLayout) {
        // First: the new layout can remove the item the card hangs from.
        widgetPopover?.surface.hide()
        menuBar.setLayout(layout)
        cluster.setEnabled(layout == .cluster)
        if appliedMenuBarLayout != layout {
            appliedMenuBarLayout = layout
            startSqueezeOver()
        } else {
            scheduleVisibilityCheck()
        }
    }

    // MARK: - Promoted widget menu

    /// Right-click menu of a widget that has its own status item, or of its
    /// chip in the cluster.
    private func showWidgetMenu(
        for widgetID: String, with event: NSEvent, in view: NSView
    ) {
        guard let widget = runtime.widgets.first(where: { $0.id == widgetID })
        else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let title = NSMenuItem(title: widget.displayName, action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        // A click that does something else still leaves the card one step
        // away.
        let placement = runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widgetID)
        if placement.effectiveClickAction != .card {
            let card = NSMenuItem(title: String(localized: "Show Card"), action: #selector(showPromotedCard(_:)), keyEquivalent: "")
            card.target = self
            card.representedObject = widgetID
            menu.addItem(card)
        }

        let open = NSMenuItem(
            title: String(localized: "Show in BarShelf"), action: #selector(showPromotedWidget(_:)), keyEquivalent: ""
        )
        open.target = self
        open.representedObject = widgetID
        menu.addItem(open)

        let refresh = NSMenuItem(
            title: String(localized: "Refresh"), action: #selector(refreshPromotedWidget(_:)), keyEquivalent: ""
        )
        refresh.target = self
        refresh.representedObject = widgetID
        menu.addItem(refresh)

        menu.addItem(.separator())

        let merge = NSMenuItem(
            title: String(localized: "Merge into BarShelf Item"),
            action: #selector(mergePromotedWidget(_:)),
            keyEquivalent: ""
        )
        merge.target = self
        merge.representedObject = widgetID
        // Only a widget that can render a label has something to merge into
        // the shared text strip.
        merge.isEnabled = widget.manifest.statusItem?.showsLabel ?? true
        // A cluster has no separate items to merge.
        if appPrefs.preferences.menuBarLayout != .cluster { menu.addItem(merge) }

        let remove = NSMenuItem(
            title: String(localized: "Remove from Menu Bar"),
            action: #selector(demotePromotedWidget(_:)),
            keyEquivalent: ""
        )
        remove.target = self
        remove.representedObject = widgetID
        menu.addItem(remove)

        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func showPromotedWidget(_ sender: NSMenuItem) {
        guard let widgetID = sender.representedObject as? String else { return }
        openPopupIfNeeded()
        runtime.reveal(widgetID: widgetID)
    }

    @objc private func showPromotedCard(_ sender: NSMenuItem) {
        guard let widgetID = sender.representedObject as? String,
              runtime.menuBar.drawableEntries.contains(where: { $0.widgetID == widgetID }) else { return }
        if appPrefs.preferences.menuBarLayout == .cluster {
            cluster.openCard(widgetID: widgetID)
            return
        }
        guard let button = menuBar.separateStatusItems[widgetID]?.button ?? statusItem.button else { return }
        // Show, not toggle: the menu item says "Show".
        if let current = widgetPopover, current.widgetID == widgetID, current.surface.isShown { return }
        toggleWidgetPopover(for: widgetID, anchoredTo: button)
    }

    var hasMenuBarReadings: Bool {
        !runtime.menuBar.drawableEntries.isEmpty
    }

    @objc func showMenuBarReadings(_ sender: Any?) {
        // A selection from the popup's ⋯ menu must finish tracking first.
        DispatchQueue.main.async { [weak self] in self?.presentMenuBarReadings() }
    }

    static func readingMenuItems(_ entries: [MenuBarEntry]) -> [(widgetID: String, title: String)] {
        entries.map { entry in
            let reading = MenuBarPolicy.accessibilityText(entry)
            return (entry.widgetID, reading.isEmpty ? entry.name : "\(entry.name) — \(reading)")
        }
    }

    private func presentMenuBarReadings() {
        guard popup.isShown, !pager.searchIsPresented, !choosingMenuBarReading,
              let view = popup.eventWindow?.contentView else { return }
        let menu = NSMenu()
        for reading in Self.readingMenuItems(runtime.menuBar.drawableEntries) {
            let item = NSMenuItem(title: reading.title, action: #selector(showPromotedCard(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = reading.widgetID
            menu.addItem(item)
        }
        guard let first = menu.items.first else { return }
        let y = view.isFlipped ? Spacing.l : view.bounds.maxY - Spacing.l
        choosingMenuBarReading = true
        defer { choosingMenuBarReading = false }
        menu.popUp(positioning: first, at: NSPoint(x: Spacing.l, y: y), in: view)
    }

    @objc private func refreshPromotedWidget(_ sender: NSMenuItem) {
        guard let widgetID = sender.representedObject as? String else { return }
        runtime.refresh(widgetID: widgetID, manual: true)
    }

    @objc private func mergePromotedWidget(_ sender: NSMenuItem) {
        guard let widgetID = sender.representedObject as? String else { return }
        runtime.updateMenuBarPlacement(for: widgetID) { $0.separate = false }
    }

    @objc private func demotePromotedWidget(_ sender: NSMenuItem) {
        guard let widgetID = sender.representedObject as? String else { return }
        runtime.updateMenuBarPlacement(for: widgetID) { $0.enabled = false }
    }

    // MARK: - Dock (R15)

    private func handleDockRequest(_ query: [URLQueryItem]) {
        let store = DockStore.shared
        for item in query {
            switch item.name.lowercased() {
            case "profile":
                if let value = item.value, !store.activate(matching: value) {
                    NSLog("BarShelf: no dock profile matches \(value)")
                }
            case "next":
                store.activate(offset: 1)
            case "previous", "prev":
                store.activate(offset: -1)
            case "restore-apple-dock":
                store.restoreAppleDockOnRequest()
            default:
                continue
            }
            return
        }
    }

    /// A profile's popup page, selected for the next time the popup opens
    /// (or right away while it is open).
    /// Builds the Dock's panel when the Dock is turned on and lets it go
    /// when it is turned off.
    private func setDockPanel(shown: Bool, store: DockStore, runtime: WidgetRuntime) {
        if shown {
            guard dockPanel == nil else { return }
            let panel = DockPanelController(store: store, runtime: runtime)
            panel.onOpenSettings = {
                Task { @MainActor in HubWindowController.shared.show(tab: .dock) }
            }
            dockPanel = panel
        } else {
            dockPanel?.tearDown()
            dockPanel = nil
        }
    }

    private func showPopupPage(named page: String?) {
        guard let page else { return }
        let pages = runtime.pages
        guard let index = pages.firstIndex(where: { $0.group == page }) else { return }
        pager.jump(to: index, pageCount: pages.count)
        // Chosen after the widget was added, so this page is the one to open.
        runtime.forgetNewWidget()
    }

    // MARK: - Global hotkey (Carbon RegisterEventHotKey — no a11y permission)

    /// Synchronizes externally loaded preferences. Interactive edits go
    /// through `replaceHotkey(with:)`, which keeps the existing registration
    /// alive until Carbon accepts the replacement.
    private func updateHotkey(_ preferences: AppPreferences) {
        guard preferences.popupHotkeyEnabled else {
            unregisterHotkey()
            registeredHotkey = nil
            HotkeyRegistrationCoordinator.shared.registrationDidChange(isRegistered: false)
            return
        }
        switch HotkeyGrammar.parse(preferences.popupHotkey) {
        case .failure(let error):
            disableUnregisteredHotkey(message: error.localizedDescription)
        case .success(let combo):
            guard combo != registeredHotkey else {
                HotkeyRegistrationCoordinator.shared.registrationDidChange(isRegistered: true)
                return
            }
            guard replaceHotkey(with: combo) else {
                disableUnregisteredHotkey(message:
                    String(localized: "BarShelf could not register \(combo.canonicalText). It may already be used by another app.")
                )
                return
            }
            HotkeyRegistrationCoordinator.shared.registrationDidChange(isRegistered: true)
        }
    }

    /// A persisted shortcut can become unavailable while BarShelf is not
    /// running. Do not leave Settings checked when no matching Carbon event
    /// exists; persisting disabled also removes any older registration that we
    /// deliberately kept alive while trying a replacement.
    private func disableUnregisteredHotkey(message: String) {
        HotkeyRegistrationCoordinator.shared.registrationDidChange(isRegistered: false)
        HotkeyRegistrationCoordinator.shared.report(message)
        guard appPrefs.preferences.popupHotkeyEnabled else { return }
        appPrefs.update { $0.popupHotkeyEnabled = false }
    }

    /// Carbon has no safe replace operation. Register the candidate first so a
    /// failed request never removes the shortcut the user already relies on.
    private func replaceHotkey(with combo: HotkeyGrammar.Combination) -> Bool {
        if combo == registeredHotkey { return true }
        installHotkeyHandlerIfNeeded()
        let hotKeyID = EventHotKeyID(
            signature: OSType(0x4253_5246 /* 'BSRF' */), id: 1
        )
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode, combo.modifiers, hotKeyID,
            GetApplicationEventTarget(), 0, &newRef
        )
        guard status == noErr, let newRef else { return false }
        // Replacing the registration releases, and so unregisters, the old one.
        hotKeyRef = HotKeyRegistration(newRef)
        registeredHotkey = combo
        return true
    }

    private func unregisterHotkey() {
        hotKeyRef = nil
    }

    /// Installs the single application-wide `kEventHotKeyPressed` handler once;
    /// it forwards presses to `hotkeyPressed()` on the main thread.
    private func installHotkeyHandlerIfNeeded() {
        guard hotKeyEventHandler == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var installed: EventHandlerRef?
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                guard GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id
                ) == noErr, id.signature == 0x4253_5246, id.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                let controller = Unmanaged<StatusItemController>
                    .fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { controller.hotkeyPressed() }
                return noErr
            },
            1, &eventType, selfPtr, &installed
        )
        hotKeyEventHandler = installed.map(HotKeyHandlerInstallation.init)
    }

    fileprivate func hotkeyPressed() {
        togglePopup()
    }

    // MARK: - Keyboard (popup-scoped): ←/→ page switch, ⌘1..9 jump, Esc close

    private func installKeyboardMonitor() {
        removeKeyboardMonitor()
        keyboardMonitor = EventMonitor(NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.popup.isShown,
                  PopupEventRouting.belongsToPopup(
                    eventWindow: event.window, popupWindow: self.popup.eventWindow
                  ),
                  !self.pager.searchIsPresented, !self.choosingMenuBarReading else { return event }
            // Search fields and settings editors own arrows, Escape, and
            // Command-number shortcuts while they are being edited.
            if Self.isTextEditing(event.window?.firstResponder) { return event }
            let pageCount = self.runtime.pages.count
            let modifiers = event.modifierFlags.intersection(Self.navigationModifiers)

            switch event.keyCode {
            case 123 where modifiers.isEmpty: // ←
                self.pager.step(-1, pageCount: pageCount)
                return nil
            case 124 where modifiers.isEmpty: // →
                self.pager.step(1, pageCount: pageCount)
                return nil
            case 53 where modifiers.isEmpty: // Esc: leave edit mode, then close
                if self.pager.isEditing {
                    self.pager.isEditing = false
                } else {
                    self.popup.hide()
                }
                return nil
            default:
                break
            }

            if modifiers == .command,
               let characters = event.charactersIgnoringModifiers,
               let digit = Int(characters), (1...9).contains(digit) {
                self.pager.jump(to: digit - 1, pageCount: pageCount)
                return nil
            }

            return event
        })
    }

    /// Caps Lock, numeric-pad and function bits often accompany ordinary
    /// arrows. Only shortcuts that change navigation semantics matter here.
    private static let navigationModifiers: NSEvent.ModifierFlags = [
        .command, .control, .option, .shift,
    ]

    private static func isTextEditing(_ responder: NSResponder?) -> Bool {
        if let textView = responder as? NSTextView {
            return textView.isEditable || textView.isFieldEditor
        }
        if let textField = responder as? NSTextField {
            return textField.isEditable || textField.isSelectable
        }
        return false
    }

    private func removeKeyboardMonitor() {
        keyboardMonitor = nil
    }

    // MARK: - Trackpad swipe (popup-scoped): two-finger horizontal → pager

    /// Local scrollWheel monitor. Gesture-phase events are classified once per
    /// gesture by axis dominance: horizontal gestures drive the pager (and are
    /// consumed), vertical gestures pass through to the page's ScrollView.
    /// Legacy mouse-wheel events (no phases) always pass through.
    private func installScrollMonitor() {
        removeScrollMonitor()
        scrollMonitor = EventMonitor(NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
            guard let self, self.popup.isShown,
                  PopupEventRouting.belongsToPopup(
                    eventWindow: event.window, popupWindow: self.popup.eventWindow
                  ) else { return event }
            guard !self.pager.searchIsPresented else {
                self.pager.cancelSwipe()
                self.swipeAxis = .undecided
                self.swipeAccumulatedX = 0
                self.consumeMomentum = false
                return event
            }
            return self.handleScrollEvent(event)
        })
    }

    private func removeScrollMonitor() {
        scrollMonitor = nil
    }

    private func handleScrollEvent(_ event: NSEvent) -> NSEvent? {
        let pageCount = runtime.pages.count
        let phase = event.phase
        let momentumPhase = event.momentumPhase

        // Momentum tail after the fingers lifted: swallow it for horizontal
        // gestures so it does not bleed into the vertical ScrollView.
        if phase == [] && momentumPhase != [] {
            if consumeMomentum {
                if momentumPhase.contains(.ended) || momentumPhase.contains(.cancelled) {
                    consumeMomentum = false
                }
                return nil
            }
            return event
        }

        // Legacy mouse wheel (no gesture phases): vertical scrolling only.
        if phase == [] && momentumPhase == [] {
            return event
        }

        if phase.contains(.began) {
            swipeAxis = .undecided
            swipeAccumulatedX = 0
            consumeMomentum = false
            return event // deltas are usually 0 here; let ScrollView see it
        }

        if phase.contains(.changed) {
            if swipeAxis == .undecided {
                let dx = abs(event.scrollingDeltaX)
                let dy = abs(event.scrollingDeltaY)
                guard dx + dy > 0.5 else { return event } // too small to judge
                if dx > dy, pageCount > 1 {
                    swipeAxis = .horizontal
                    pager.beginSwipe()
                } else {
                    swipeAxis = .vertical
                }
            }
            switch swipeAxis {
            case .horizontal:
                swipeAccumulatedX += event.scrollingDeltaX
                pager.updateSwipe(totalDeltaX: swipeAccumulatedX, pageCount: pageCount)
                return nil
            case .vertical, .undecided:
                return event
            }
        }

        if phase.contains(.ended) || phase.contains(.cancelled) {
            defer {
                swipeAxis = .undecided
                swipeAccumulatedX = 0
            }
            if swipeAxis == .horizontal {
                if phase.contains(.cancelled) {
                    pager.cancelSwipe()
                } else {
                    pager.endSwipe(pageCount: pageCount)
                }
                consumeMomentum = true
                return nil
            }
            return event
        }

        return event
    }
}

private extension Array where Element == String {
    /// Nil when there is nothing to report, so "no dot" and "a dot with no
    /// words" stay different.
    func withEmpty(when nothing: Bool) -> [String]? { nothing ? nil : self }
}

/// A registered Carbon hot key, unregistered when released.
private final class HotKeyRegistration {
    private let ref: EventHotKeyRef

    init(_ ref: EventHotKeyRef) { self.ref = ref }

    deinit { UnregisterEventHotKey(ref) }
}

/// The installed Carbon hot-key event handler, removed when released.
private final class HotKeyHandlerInstallation {
    private let ref: EventHandlerRef

    init(_ ref: EventHandlerRef) { self.ref = ref }

    deinit { RemoveEventHandler(ref) }
}
