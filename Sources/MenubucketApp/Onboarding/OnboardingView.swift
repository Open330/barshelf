import AppKit
import BarShelfAutomation
import Combine
import MenubucketCore
import SwiftUI

/// First run (R13 §4.5): a short window that keeps or drops the starter
/// widgets, sets a shortcut and login item, and offers a value for the menu
/// bar — then opens the popup. Shown from the launch that adds the
/// starter widgets until it is finished or closed at any step; quitting
/// BarShelf leaves it for the next launch.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindowController()

    private var window: NSWindow?
    /// The runtime that opened setup: closing the window retires its
    /// welcome, not whichever runtime the BarShelf window has.
    private weak var runtime: WidgetRuntime?
    /// The height the current step asked for, applied once per run loop
    /// turn after layout, so content and footer measurements land as one fit.
    private var requestedHeight: CGFloat?
    private var fitScheduled = false
    /// AppKit closes the open windows after `willTerminate`: that close is not
    /// someone finishing setup.
    private var isQuitting = false
    private var quitObserver: AnyCancellable?

    init(notifications: NotificationCenter = .default) {
        super.init()
        quitObserver = notifications.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.isQuitting = true } }
    }

    /// Opens the welcome window while setup is pending: from the launch that
    /// seeded the starter widgets until someone finishes or closes it.
    func showIfNeeded(runtime: WidgetRuntime) {
        guard runtime.prefs.welcomePending, window == nil else { return }
        show(runtime: runtime)
    }

    func show(runtime: WidgetRuntime) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        if let window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: OnboardingView.width, height: OnboardingView.maximumHeight),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Welcome to BarShelf")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        // Before the view is attached: its first height report must find a
        // window to fit.
        self.window = window
        self.runtime = runtime
        let hosting = NSHostingView(rootView: OnboardingView(
            runtime: runtime,
            appPrefs: .shared,
            onFittedHeight: { [weak self] height in self?.requestFit(height: height) },
            finish: { [weak self] openPopup in self?.finish(runtime: runtime, openPopup: openPopup) }
        ))
        // The window follows the step's own height (see `applyFit`), not the
        // hosting view's size constraints, so its top edge can stay put.
        hosting.sizingOptions = []
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        // At launch macOS does not activate the app yet (seen on 27.3), which
        // left this window behind the Finder window BarShelf was opened from.
        window.orderFrontRegardless()
        activateWhenAllowed(window, attempts: 4)
    }

    /// Asks again until macOS makes the app active, so the window takes the
    /// keyboard too; gives up after about a second.
    private func activateWhenAllowed(_ window: NSWindow, attempts: Int) {
        guard attempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak window] in
            guard let self, let window, window === self.window, !NSApp.isActive else { return }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            self.activateWhenAllowed(window, attempts: attempts - 1)
        }
    }

    private func requestFit(height: CGFloat) {
        requestedHeight = height
        guard !fitScheduled else { return }
        fitScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.fitScheduled = false
            self?.applyFit()
        }
    }

    /// Resizes the window to the requested step height, keeping its top edge
    /// where it is, so the title and the step dots do not move, unless that
    /// would leave the screen's visible frame; animated unless Reduce Motion
    /// is on.
    private func applyFit() {
        guard let window, let height = requestedHeight else { return }
        let content = window.contentRect(forFrameRect: window.frame)
        let ideal = window.frameRect(forContentRect: NSRect(
            x: content.minX, y: content.maxY - height, width: content.width, height: height
        ))
        let target = Self.placedFrame(ideal, within: window.screen?.visibleFrame)
        guard !Self.isSameFrame(target, window.frame) else { return }
        let animate = window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.setFrame(target, display: true, animate: animate)
    }

    func windowDidChangeScreen(_ notification: Notification) {
        applyFit()
    }

    /// `frame` moved and, if it must, shortened to sit inside `visible` (a
    /// screen's visible frame, in global coordinates): its top edge stays
    /// where it is when the whole frame fits; otherwise it moves down from
    /// above the visible top, or up from below the visible bottom (a
    /// shorter work area, the Dock), and is cut to the visible height when
    /// even that is too little — the step then scrolls. Nil: unchanged.
    nonisolated static func placedFrame(_ frame: NSRect, within visible: NSRect?) -> NSRect {
        guard let visible, !visible.isEmpty else { return frame }
        var placed = frame
        placed.size.height = min(placed.height, visible.height)
        placed.size.width = min(placed.width, visible.width)
        if placed.maxY > visible.maxY { placed.origin.y = visible.maxY - placed.height }
        if placed.minY < visible.minY { placed.origin.y = visible.minY }
        if placed.maxX > visible.maxX { placed.origin.x = visible.maxX - placed.width }
        if placed.minX < visible.minX { placed.origin.x = visible.minX }
        return placed
    }

    private static func isSameFrame(_ a: NSRect, _ b: NSRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5
            && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
    }

    private func finish(runtime: WidgetRuntime, openPopup: Bool) {
        runtime.prefs.dismissWelcome()
        window?.close()
        if openPopup { Self.openPopupAfterClosing() }
    }

    /// After the window has gone, so the popup is not dismissed by the focus
    /// change.
    private static func openPopupAfterClosing() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            WidgetInstaller.shared.onOpenPopup?()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        if !isQuitting, let prefs = (runtime ?? HubWindowController.shared.runtime)?.prefs {
            // Still pending: closed with the window's own button, not by
            // `finish`. That is skipping setup, so it ends the same way
            // instead of leaving nothing on screen. Not over the Gallery,
            // which setup itself opens.
            if prefs.welcomePending, !HubWindowController.shared.isShown { Self.openPopupAfterClosing() }
            prefs.dismissWelcome()
        }
        window = nil
        runtime = nil
        requestedHeight = nil
        DispatchQueue.main.async {
            let othersOpen = NSApp.windows.contains { win in
                win !== closing && win.isVisible && win.styleMask.contains(.titled)
            }
            if !othersOpen { NSApp.setActivationPolicy(.accessory) }
        }
    }
}

struct OnboardingView: View {
    @ObservedObject var runtime: WidgetRuntime
    @ObservedObject var appPrefs: AppPrefs
    /// Told the height the current step needs, between `minimumHeight` and
    /// `maximumHeight`, whenever it changes; the window takes it.
    var onFittedHeight: ((CGFloat) -> Void)?
    /// `true` opens the popup afterwards.
    let finish: (Bool) -> Void

    @ObservedObject private var hotkey = HotkeyRegistrationCoordinator.shared
    @ObservedObject private var mover = AppMover.shared
    @State private var step: Step
    @State private var loginError: String?
    /// Why adding System for the menu bar step failed, if it did.
    @State private var addError: String?
    /// Why adding Weather failed, if it did.
    @State private var weatherError: String?
    /// The everyday widgets still to add, the ones left out, and why adding
    /// one failed, if it did.
    @State private var everyday = EverydayWidgets.missing()
    @State private var everydaySkipped: Set<String> = []
    @State private var everydayProblems: [EverydayWidgets.Problem] = []
    /// Weather's block keeps its place under the offer once it asked there.
    @State private var weatherStaysUp: Bool
    /// Bumped on each Allow: the permission store is not observable.
    @State private var approvals = 0
    /// The step's content and the space it has, to fade the bottom edge
    /// only when there is more below.
    @State private var contentHeight: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    /// The menu bar step's rows, ordered once when it first appears, so a
    /// reading arriving later does not move a row under the pointer.
    @State private var menuBarRowOrder: [String]?
    /// How many of those rows show before "Show All".
    @State private var menuBarShownCount = 0
    @State private var showsAllMenuBarRows = false

    init(
        runtime: WidgetRuntime, appPrefs: AppPrefs, startAt step: Step = .welcome,
        onFittedHeight: ((CGFloat) -> Void)? = nil, finish: @escaping (Bool) -> Void
    ) {
        self.runtime = runtime
        self.appPrefs = appPrefs
        self.onFittedHeight = onFittedHeight
        self.finish = finish
        _step = State(initialValue: step)
        _weatherStaysUp = State(initialValue: runtime.prefs.needsPlace(Self.weatherID))
    }

    enum Step: Int, CaseIterable {
        case welcome, widgets, menuBar, access
    }

    var body: some View {
        // Korean wraps between words here too (`wordBreakingTypesetting`).
        bodyContent.wordBreakingTypesetting()
            .disabled(mover.isMoving)
    }

    @ViewBuilder private var bodyContent: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    switch step {
                    case .welcome: welcomeStep
                    case .widgets: widgetsStep
                    case .menuBar: menuBarStep
                    case .access: accessStep
                    }
                }
                .padding(.horizontal, Spacing.l + Spacing.xs)
                .padding(.top, Spacing.l + Spacing.m)
                .padding(.bottom, Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
            }
            .id(step)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { viewportHeight = $0 }
            .mask { ScrollFadeMask(fades: contentHeight > viewportHeight + 1, height: Spacing.l) }
            Divider()
            footer
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { footerHeight = $0 }
        }
        .frame(width: Self.width)
        // On every measurement, not on a change of the clamped result: a step
        // shorter than the minimum clamps to the same height as "nothing
        // measured yet", and must still be reported.
        .onChange(of: contentHeight) { reportFittedHeight() }
        .onChange(of: footerHeight) { reportFittedHeight() }
    }

    private func reportFittedHeight() {
        guard contentHeight > 0, footerHeight > 0 else { return }
        onFittedHeight?(fittedHeight)
    }

    static let width: CGFloat = 560
    /// The window is as tall as the step it shows, within these: short steps
    /// leave no empty half, long ones scroll.
    static let minimumHeight: CGFloat = 360
    static let maximumHeight: CGFloat = 560

    /// The step's content and the footer below its divider, clamped.
    static func fittedHeight(content: CGFloat, footer: CGFloat) -> CGFloat {
        min(max((content + footer + 1).rounded(.up), minimumHeight), maximumHeight)
    }

    private var fittedHeight: CGFloat {
        Self.fittedHeight(content: contentHeight, footer: footerHeight)
    }

    // MARK: - Steps

    @ViewBuilder
    private var welcomeStep: some View {
        title("Welcome to BarShelf", "Everything you check, behind one menu bar icon")
        if AppLocation.shouldMoveToApplications {
            // First, before anything is set up: the copy that opens from
            // Applications shows this window again.
            MoveToApplicationsBanner()
        }
        OnboardingHeroScene()
            .padding(.top, Spacing.xs)
    }

    @ViewBuilder
    private var widgetsStep: some View {
        // Weather has a block of its own below, in the order it is set up.
        let widgets = Self.pageOrder(runtime.widgets.filter { $0.id != Self.weatherID }) {
            runtime.prefs.override(for: $0.id)
        }
        title("Choose your widgets", "Pick what the popup starts with. You can change it any time.")
        everydayOffer
        // Just added, its city is the one question left: next to the button
        // that added it, not below every starter.
        let asksForCity = weatherStaysUp || runtime.prefs.needsPlace(Self.weatherID)
        if asksForCity { weatherOffer }
        if !widgets.contains(where: { PermissionStore.requiresApproval(for: $0.manifest) }) {
            // The starters: none asks for anything.
            Text("The starter widgets below work right away, with nothing to allow. Turn off the ones you don't need.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        VStack(spacing: 0) {
            ForEach(widgets) { widget in
                let isOn = !runtime.prefs.isDisabled(widget.id)
                switchRow(isOn: Binding(
                    get: { isOn },
                    set: { runtime.setWidgetDisabled(widget.id, !$0) }
                )) {
                    widgetLabel(widget)
                }
                if PermissionStore.requiresApproval(for: widget.manifest) {
                    permissionRow(for: widget, isOn: isOn)
                        .padding(.bottom, Spacing.xs)
                }
                if widget.id != widgets.last?.id { Divider() }
            }
        }
        .padding(.horizontal, Spacing.s)
        .cardSurface()
        if !asksForCity { weatherOffer }
        HStack(alignment: .firstTextBaseline) {
            Text("The Gallery has more, ready to add: calendars, world clocks, battery, air quality and system sensors. A pack adds a few at once.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Spacing.xs)
            Button("Open Gallery") {
                GalleryWindowController.shared.show()
            }
            .buttonStyle(.glass(.secondary))
            .controlSize(.small)
        }
    }

    /// Next event, weather and new downloads, added and allowed with one
    /// button. Each says what it is allowed to do before it is pressed.
    @ViewBuilder
    private var everydayOffer: some View {
        if !everyday.isEmpty {
            let chosen = everyday.filter { !everydaySkipped.contains($0.id) }
            VStack(alignment: .leading, spacing: 0) {
                Text("Start the popup with your day")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, Spacing.s)
                    .padding(.bottom, Spacing.xxs)
                ForEach(everyday) { item in
                    // A checkbox, not the starters' switch: it only picks
                    // what the button adds.
                    Toggle(isOn: Binding(
                        get: { !everydaySkipped.contains(item.id) },
                        set: { if $0 { everydaySkipped.remove(item.id) } else { everydaySkipped.insert(item.id) } }
                    )) {
                        widgetLabel(item.widget)
                    }
                    .toggleStyle(.checkbox)
                    .padding(.vertical, Spacing.stack)
                    if let allows = item.allows {
                        Text(allows.phrases.joined(separator: "\n"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, Spacing.l)
                            .padding(.bottom, Spacing.xs)
                    }
                    Divider()
                }
                // The button is the window's main one (`footer`): beside a
                // filled Continue, one in here was missed and the ticked
                // widgets were never added.
                if !chosen.isEmpty {
                    Text(Self.everydayNote(chosen))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, Spacing.xs)
                }
            }
            .padding(.horizontal, Spacing.s)
            .cardSurface()
        }
        // Open Gallery below can add or remove one meanwhile.
        Color.clear.frame(height: 0)
            .onChange(of: runtime.widgets.map(\.id)) { _, loaded in
                everyday = EverydayWidgets.missing()
                everydayProblems.removeAll { problem in loaded.contains(problem.id) }
                if runtime.prefs.needsPlace(Self.weatherID) { weatherStaysUp = true }
            }
        if !everydayProblems.isEmpty {
            StatusBanner(tone: .critical, message: everydayProblems.map(\.text).joined(separator: "\n"))
        }
    }

    /// The ticked everyday widgets that are still to be added.
    private var everydayChosen: [EverydayWidgets.Item] {
        everyday.filter { !everydaySkipped.contains($0.id) }
    }

    private func addEveryday() {
        let chosen = everydayChosen
        everydayProblems = EverydayWidgets.add(chosen, to: runtime)
        everyday = EverydayWidgets.missing()
        approvals += 1
        askForCalendars(chosen.filter { item in !everydayProblems.contains { $0.id == item.id } })
    }

    /// macOS's calendar question, here where the button's text announces it.
    /// Left to the card's first read, it came up over the popup that had
    /// just opened and closed it.
    private func askForCalendars(_ chosen: [EverydayWidgets.Item]) {
        let readers = chosen.filter { $0.allows != nil && $0.candidate.manifest.permissions?.calendar == true }
        guard !readers.isEmpty else { return }
        Task { @MainActor in
            _ = try? await EventKitSources.calendar(params: .null, locale: "", mayAsk: true)
            for item in readers { runtime.requestRefresh(widgetID: item.id) }
        }
    }

    /// What pressing the button means for the chosen widgets.
    static func everydayNote(_ chosen: [EverydayWidgets.Item]) -> String {
        guard chosen.contains(where: { $0.allows != nil }) else {
            return String(localized: "Nothing is added until you press the button. Each one asks on its card before it runs.")
        }
        let calendar = chosen.contains { $0.candidate.manifest.permissions?.calendar == true }
        let folder = chosen.lazy.compactMap { protectedFolder(in: $0.candidate.manifest) }.first
        let adds = String(localized: "Nothing is added until you press the button. It also allows what is listed.")
        switch (calendar, folder) {
        case (true, let folder?):
            return adds + " " + String(localized: "macOS asks once more for your calendars and your \(folder) folder.")
        case (true, nil): return adds + " " + String(localized: "macOS asks once more for your calendars.")
        case (false, let folder?): return adds + " " + String(localized: "macOS asks once more for your \(folder) folder.")
        case (false, nil): return adds
        }
    }

    static let weatherID = "dev.barshelf.weather"

    /// Weather in one block, in the order it is set up: switched on, its
    /// city (search, or keep the default), then its permission with its own
    /// Allow. Both are optional: left undecided, the card asks for the city
    /// and the permission instead. Before it is added, `everydayOffer` has it.
    @ViewBuilder
    private var weatherOffer: some View {
        if let weather = runtime.widgets.first(where: { $0.id == Self.weatherID }) {
            let isOn = !runtime.prefs.isDisabled(weather.id)
            VStack(alignment: .leading, spacing: 0) {
                switchRow(isOn: Binding(
                    get: { isOn },
                    set: { runtime.setWidgetDisabled(weather.id, !$0) }
                )) {
                    widgetLabel(weather)
                }
                CityPromptSlot(prefs: runtime.prefs, widgetID: weather.id) {
                    CityPromptView(
                        widgetName: weather.displayName,
                        defaultPlace: runtime.defaultPlaceName(for: weather),
                        defaultIsLocal: runtime.defaultPlaceHasLocalName(for: weather),
                        choose: { runtime.choosePlace($0, for: weather.id) },
                        keepDefault: { runtime.keepDefaultPlace(for: weather.id) },
                        continueAnyway: { runtime.keepDefaultPlace(for: weather.id) },
                        openSettings: { HubWindowController.shared.showWidgetSettings(widgetID: weather.id) }
                    )
                    .padding(.bottom, Spacing.xs)
                }
                if PermissionStore.requiresApproval(for: weather.manifest) {
                    // As on its card: undecided, its Allow waits for the
                    // city; a decision already made stays in view.
                    let _ = approvals
                    if runtime.permissionStore.status(for: weather.manifest) == .pending {
                        PlaceFirstGate(prefs: runtime.prefs, widgetID: weather.id) {
                            permissionRow(for: weather, isOn: isOn)
                        }
                        .padding(.bottom, Spacing.xs)
                    } else {
                        permissionRow(for: weather, isOn: isOn)
                            .padding(.bottom, Spacing.xs)
                    }
                }
            }
            .padding(.horizontal, Spacing.s)
            .cardSurface()
        } else if WidgetInstallFlow.isInstalled(id: Self.weatherID) {
            HStack(spacing: Spacing.xs) {
                // The tile the widget wears in every list, as the rows
                // above have theirs (Weather's icon and accent).
                CardIconTile(symbol: "cloud.sun.fill", color: .blue, size: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    Text("Weather")
                    Text("Weather is installed but didn't load. Reinstalling puts back the copy that comes with BarShelf.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Spacing.xs)
                Button("Reinstall Weather") { reinstallWeather() }
                    .buttonStyle(.glass(.secondary))
                    .controlSize(.small)
            }
            .padding(.vertical, Spacing.xs)
            .padding(.horizontal, Spacing.s)
            .cardSurface()
            if let weatherError {
                StatusBanner(tone: .critical, message: weatherError)
            }
        }
    }

    /// Replaces an installed Weather that would not load with the bundled
    /// one, its page and place untouched.
    private func reinstallWeather() {
        weatherError = nil
        do {
            guard let directory = WidgetInstallFlow.bundledWidgetDirectory(named: "weather"),
                  let candidate = try WidgetInstallFlow.discoverBundledWidget(at: directory).candidates.first
            else {
                weatherError = String(localized: "Weather isn't in this copy of BarShelf. Add it from the Gallery instead.")
                return
            }
            try WidgetInstallFlow.install(candidate: candidate)
            runtime.loadWidgets()
            if !runtime.widgets.contains(where: { $0.id == Self.weatherID }) {
                weatherError = String(localized: "Weather is installed but didn't load. Try Reinstall Weather, or add it from the Gallery.")
            }
        } catch {
            weatherError = WidgetInstallFlow.userFacingDescription(of: error)
        }
    }

    /// What a starter asks for, and its own Allow. Keeping the widget on is
    /// not consent: until Allow is pressed — here or on the card — it stays
    /// pending and runs nothing.
    @ViewBuilder
    private func permissionRow(for widget: LoadedWidget, isOn: Bool) -> some View {
        // Depends on `approvals` so the row re-reads the store after Allow.
        let _ = approvals
        let status = runtime.permissionStore.status(for: widget.manifest)
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            // What the widget is for, then what it asks for, as on its card.
            if let purpose = WidgetRuntime.permissionPurpose(for: widget) {
                Text(purpose)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PermissionList(requests: WidgetRuntime.permissionRequests(for: widget))
            if let folder = Self.protectedFolder(in: widget.manifest) {
                Text("macOS will also ask once before BarShelf can open your \(folder) folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Spacing.xs) {
                switch status {
                case .approved:
                    Label("Allowed", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(StatusTone.success.color)
                case .denied:
                    Text("Denied. It runs nothing until you allow it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .pending:
                    // The same words, symbol and tone as the widget's card,
                    // its Shelf chip and its Privacy row.
                    if isOn {
                        Label(PermissionWaiting.title, systemImage: PermissionWaiting.symbol)
                            .font(.caption)
                            .foregroundStyle(PermissionWaiting.tone.color)
                    } else {
                        Label("Turned off", systemImage: "pause.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if status != .approved, isOn {
                    // Allow only: turning the widget off above is the way to
                    // say no here. Never the default button.
                    PermissionDecisionButtons(widgetName: widget.displayName) {
                        runtime.approvePermissions(widgetID: widget.id)
                        approvals += 1
                    }
                }
            }
        }
        .padding(.leading, Spacing.l)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Permissions for \(widget.displayName)")
    }

    /// Widgets as the popup shows them: by page, then by their place on it
    /// (the starters share one page, in the order they were added), then by
    /// name for any without a place.
    static func pageOrder(
        _ widgets: [LoadedWidget], override: (LoadedWidget) -> BucketOverride?
    ) -> [LoadedWidget] {
        func key(_ widget: LoadedWidget) -> (String, Double, String) {
            let placed = override(widget)
            return (
                placed?.group ?? widget.manifest.bucket?.group ?? "",
                placed?.order ?? widget.manifest.bucket?.order.map(Double.init) ?? .greatestFiniteMagnitude,
                widget.displayName
            )
        }
        return widgets.sorted { key($0) < key($1) }
    }

    /// The first folder macOS guards with its own prompt (Downloads,
    /// Documents, Desktop) that the widget reads, as the user sees its name.
    static func protectedFolder(in manifest: Manifest) -> String? {
        for path in manifest.permissions?.readPaths ?? [] {
            let expanded = (path as NSString).expandingTildeInPath
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            for (name, label) in [
                ("Downloads", String(localized: "Downloads")),
                ("Documents", String(localized: "Documents")),
                ("Desktop", String(localized: "Desktop")),
            ] {
                let folder = (home as NSString).appendingPathComponent(name)
                if expanded == folder || expanded.hasPrefix(folder + "/") { return label }
            }
        }
        return nil
    }

    @ViewBuilder
    private var accessStep: some View {
        title("Open BarShelf anytime", "Look for the BarShelf icon near the top-right corner of your screen. You can also set a keyboard shortcut.")
        OnboardingShortcutScene(shortcut: shortcut.isEmpty ? "" : HotkeyGrammar.displayText(shortcut))
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    Text("Shortcut")
                    Text("e.g. ⇧⌘B — click, then press the keys").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                KeyRecorder(
                    shortcut: shortcut,
                    onRecord: { hotkey.enable(draft: $0, appPrefs: appPrefs) },
                    onClear: { hotkey.disable(appPrefs: appPrefs) }
                )
                // The same capsule as every other button in this window.
                .buttonStyle(.glass(.secondary))
            }
            .padding(.vertical, Spacing.xs)
            if let message = hotkey.message {
                StatusBanner(tone: .warning, message: message)
                    .padding(.bottom, Spacing.xs)
            }
            Divider()
            switchRow(isOn: Binding(
                get: { appPrefs.preferences.launchAtLogin },
                set: { loginError = GeneralSettingsPage.setLaunchAtLogin($0, appPrefs: appPrefs) }
            )) {
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    Text("Open at login")
                    Text("Start BarShelf when you sign in.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let loginError {
                LoginItemErrorBanner(error: loginError) {
                    if GeneralSettingsPage.syncLaunchAtLogin(appPrefs) { self.loginError = nil }
                }
                    .padding(.bottom, Spacing.xs)
            }
        }
        .padding(.horizontal, Spacing.s)
        .cardSurface()
        finishTips
    }

    private var shortcut: String {
        appPrefs.preferences.popupHotkeyEnabled ? appPrefs.preferences.popupHotkey : ""
    }

    @ViewBuilder
    private var menuBarStep: some View {
        title("Values in the menu bar", "Choose which widget readings to show in the menu bar.")
        OnboardingMenuBarScene(
            store: runtime.menuBar,
            markSymbol: appPrefs.preferences.menuBarSymbol,
            look: appPrefs.preferences.menuBarChips,
            layout: appPrefs.preferences.menuBarLayout,
            chipColor: { runtime.chipColor(for: $0) }
        )
        let candidates = runtime.menuBarCandidates
        if let system = Self.systemMenuBarOffer(in: runtime) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "cpu")
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.hair) {
                    Text("System")
                    Text("CPU, memory and disk, with the CPU reading in the menu bar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Spacing.xs)
                Button("Add System") {
                    addError = Self.addSystemToMenuBar(system, in: runtime)
                    if addError == nil, let order = menuBarRowOrder {
                        // Keep the existing visible choices and show the new switch.
                        menuBarRowOrder?.insert(Self.systemID, at: min(menuBarShownCount, order.count))
                        menuBarShownCount += 1
                    }
                }
            }
            .padding(.vertical, Spacing.xs)
            .padding(.horizontal, Spacing.s)
            .cardSurface()
        }
        if let addError {
            StatusBanner(tone: .critical, message: addError)
        }
        if !candidates.isEmpty {
            let _ = approvals
            let ordered = Self.applying(order: menuBarRowOrder, to: candidates)
            let shown = showsAllMenuBarRows ? ordered : Array(ordered.prefix(max(menuBarShownCount, 1)))
            let hidden = ordered.count - shown.count
            VStack(spacing: 0) {
                ForEach(shown) { widget in
                    switchRow(name: widget.displayName, isOn: Binding(
                        // A widget waiting for permission can already be selected.
                        get: { runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widget.id).enabled },
                        set: { value in
                            addError = nil
                            runtime.updateMenuBarPlacement(for: widget.id) { $0.enabled = value }
                        }
                    )) {
                        HStack(spacing: Spacing.xs) {
                            widgetLabel(widget)
                            Spacer(minLength: Spacing.xs)
                            MenuBarRowPreview(
                                widget: widget,
                                model: runtime.cardModel(for: widget.id),
                                canRun: canRun(widget)
                            )
                        }
                    }
                    if widget.id != shown.last?.id || hidden > 0 { Divider() }
                }
                if hidden > 0 {
                    // The words Privacy uses to open a long list.
                    Button { showsAllMenuBarRows = true } label: {
                        Text("Show All \(ordered.count)")
                            .frame(maxWidth: .infinity, minHeight: ControlMetrics.height, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .padding(.vertical, Spacing.hair)
                }
            }
            .padding(.horizontal, Spacing.s)
            .cardSurface()
            .onAppear { orderMenuBarRows(candidates) }
        }
        Text("The Gallery has more to show here, like Battery. Change this any time in BarShelf ▸ Menu Bar.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private static let systemID = "dev.barshelf.system"

    @MainActor
    static func systemMenuBarOffer(
        in runtime: WidgetRuntime, hostVersion: String? = WidgetRuntime.hostVersion
    ) -> WidgetDiscovery.Candidate? {
        guard !runtime.widgets.contains(where: { $0.id == systemID }),
              !runtime.prefs.isDisabled(systemID),
              let directory = WidgetInstallFlow.bundledWidgetDirectory(named: "system"),
              let discovery = try? WidgetInstallFlow.discoverBundledWidget(at: directory)
        else { return nil }
        return discovery.candidates.first { isEligibleSystem($0.manifest, hostVersion: hostVersion) }
    }

    private static func isEligibleSystem(_ manifest: Manifest, hostVersion: String?) -> Bool {
        manifest.id == systemID
            && manifest.entry.kind == "workflow"
            && manifest.statusItem?.isPromotable == true
            && manifest.incompatibility(hostVersion: hostVersion) == nil
            && !PermissionStore.requiresApproval(for: manifest)
    }

    /// Returns a localized error when installation or promotion fails.
    @MainActor
    static func addSystemToMenuBar(_ candidate: WidgetDiscovery.Candidate, in runtime: WidgetRuntime) -> String? {
        guard runtime.menuBarWidgetIDs.count < MenuBarPolicy.maxEntries else {
            return String(localized: "The menu bar is full. Turn an item off to make room.")
        }
        let installed = WidgetInstallFlow.isInstalled(id: systemID)
        do {
            if !installed {
                try WidgetInstallFlow.install(candidate: candidate)
            }
        } catch {
            return WidgetInstallFlow.userFacingDescription(of: error)
        }
        runtime.loadWidgets()
        guard let system = runtime.widgets.first(where: { $0.id == systemID }),
              !runtime.prefs.isDisabled(systemID),
              isEligibleSystem(system.manifest, hostVersion: WidgetRuntime.hostVersion)
        else {
            return String(localized: "System couldn't be loaded for the menu bar. Check it in BarShelf ▸ Shelf.")
        }
        if !installed, runtime.prefs.override(for: systemID) == nil {
            runtime.prefs.setOverride(group: WidgetRuntime.starterPage, order: 100, for: systemID)
        }
        let outcome = runtime.showInMenuBar(systemID)
        if outcome == .noRoom {
            return String(localized: "The menu bar is full. Turn an item off to make room.")
        }
        return nil
    }

    private var finishTips: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            tip("rectangle.on.rectangle", "Swipe with two fingers, press ← →, or click the page name to switch pages.")
            tip("ellipsis.circle", "Use ⋯ at the top of the popup to add widgets, rearrange them (Edit Shelf, ⌘E), or open Settings.")
            tip("textformat.size", "Change the text size in BarShelf ▸ General ▸ Text Size.")
            tip("hand.raised", "A widget that needs to run a command or reach the network asks first: when you install it, or on its card.")
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Pieces

    /// Runs now: needs no permission, or has it.
    private func canRun(_ widget: LoadedWidget) -> Bool {
        runtime.permissionStore.status(for: widget.manifest) == .approved
    }

    /// Freezes the menu bar step's row order the first time it shows: what
    /// is already in the menu bar, then what can show a reading right now.
    /// Those are the recommendations; the rest wait under "Show All".
    private func orderMenuBarRows(_ candidates: [LoadedWidget]) {
        guard menuBarRowOrder == nil else { return }
        let isOn = { (widget: LoadedWidget) in runtime.menuBarWidgetIDs.contains(widget.id) }
        let hasReading = { (widget: LoadedWidget) in
            Self.menuBarReading(runtime.cardModel(for: widget.id).snapshot) != nil
        }
        let ordered = Self.menuBarOrder(candidates, isOn: isOn, hasReading: hasReading, canRun: canRun)
        menuBarRowOrder = ordered.map(\.id)
        menuBarShownCount = Self.menuBarRecommendedCount(
            ordered, isRecommended: { isOn($0) || (canRun($0) && hasReading($0)) }
        )
    }

    /// Widgets already in the menu bar first, then those that can show a
    /// reading now, then those that can run but have none yet, then those
    /// waiting for permission; each group keeps its own order.
    static func menuBarOrder(
        _ widgets: [LoadedWidget],
        isOn: (LoadedWidget) -> Bool,
        hasReading: (LoadedWidget) -> Bool,
        canRun: (LoadedWidget) -> Bool
    ) -> [LoadedWidget] {
        func rank(_ widget: LoadedWidget) -> Int {
            if isOn(widget) { return 0 }
            guard canRun(widget) else { return 3 }
            return hasReading(widget) ? 1 : 2
        }
        return widgets.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// Rows shown before "Show All": every recommended one, and never fewer
    /// than three while there are that many — a list of one when readings
    /// have not arrived yet would hide the choice.
    static let menuBarMinimumRows = 3

    static func menuBarRecommendedCount(
        _ ordered: [LoadedWidget], isRecommended: (LoadedWidget) -> Bool
    ) -> Int {
        max(ordered.filter(isRecommended).count, min(menuBarMinimumRows, ordered.count))
    }

    /// `widgets` in the frozen order; any that arrived since go last, in
    /// their own order. No frozen order yet: as they are.
    static func applying(order: [String]?, to widgets: [LoadedWidget]) -> [LoadedWidget] {
        guard let order else { return widgets }
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return widgets.enumerated()
            .sorted { (position[$0.element.id] ?? Int.max, $0.offset) < (position[$1.element.id] ?? Int.max, $1.offset) }
            .map(\.element)
    }

    /// The widget's current menu bar text, e.g. "CPU 23%".
    static func menuBarReading(_ snapshot: WidgetSnapshot) -> String? {
        if let metric = snapshot.statusMetrics?.first(where: { !$0.value.isEmpty }) {
            return [metric.label, metric.value].filter { !$0.isEmpty }.joined(separator: " ")
        }
        guard let label = snapshot.statusLabel, !label.isEmpty else { return nil }
        return [snapshot.statusPrefix ?? "", label].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// "CPU —", or "—" alone.
    static func placeholderReading(label: String?) -> String {
        guard let label, !label.isEmpty else { return "—" }
        return "\(label) —"
    }

    /// A widget as every list in the app shows it: its mark, then its name.
    private func widgetLabel(_ widget: LoadedWidget) -> some View {
        HStack(spacing: Spacing.xs) {
            WidgetMark(widget: widget, runtime: runtime)
            Text(widget.displayName)
        }
    }

    /// Label on the leading edge, switch on the trailing one — what a Form
    /// row does, outside a Form.
    /// - Parameter name: what the switch is called, for a row whose label
    ///   also shows a reading: a name that changes cannot be asked for.
    private func switchRow<Label: View>(name: String? = nil, isOn: Binding<Bool>, @ViewBuilder label: () -> Label) -> some View {
        HStack {
            // Shown here, spoken by the switch.
            label().accessibilityHidden(true)
            Spacer()
            Group {
                if let name {
                    Toggle(name, isOn: isOn)
                } else {
                    Toggle(isOn: isOn) { label() }
                }
            }
            .toggleStyle(.switch)
            .labelsHidden()
        }
        .padding(.vertical, Spacing.stack)
    }

    private func title(_ heading: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(heading)
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tip(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            // One icon column, whatever each symbol's own width.
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: Self.tipIconWidth)
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    static let tipIconWidth: CGFloat = 22

    /// Starters kept on that still wait for Allow.
    private var waitingCount: Int {
        let _ = approvals
        return runtime.widgets.filter { widget in
            !runtime.prefs.isDisabled(widget.id)
                && runtime.permissionStore.status(for: widget.manifest) == .pending
        }.count
    }

    private var footer: some View {
        HStack {
            // Where the user is, for VoiceOver as well as the eye.
            HStack(spacing: Spacing.stack) {
                ForEach(Step.allCases, id: \.self) { dot in
                    Circle()
                        .fill(dot == step ? Color.accentColor : Color(nsColor: .tertiaryLabelColor))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")

            // Visible however far the list is scrolled.
            if step == .widgets, waitingCount > 0 {
                Label("\(waitingCount) waiting", systemImage: PermissionWaiting.symbol)
                    .font(.caption)
                    .foregroundStyle(PermissionWaiting.tone.color)
                    .padding(.leading, Spacing.xs)
                    .help(PermissionWaiting.title)
            }

            Spacer()
            if step != .welcome {
                Button("Back") { move(-1) }
                    .buttonStyle(.glass(.plain))
            }
            if step == .access {
                Button { finish(true) } label: { ShortcutLabel("Show BarShelf", key: "↵") }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glass(.primary))
            } else if step == .widgets, !everydayChosen.isEmpty {
                Button("Not Now") { move(1) }
                    .buttonStyle(.glass(.plain))
                // Without ↵: it grants what is listed above, and a stray
                // Return must never do that.
                Button(everydayChosen.contains { $0.allows != nil }
                       ? String(localized: "Add and Allow") : String(localized: "Add")) { addEveryday() }
                    .buttonStyle(.glass(.primary))
            } else {
                // Skipping the rest of setup still ends on the product: the
                // popup opens, as "Show BarShelf" does on the last step.
                Button { finish(true) } label: {
                    Text("Skip Setup")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Spacing.xs)
                        .frame(minHeight: ControlMetrics.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button { move(1) } label: { ShortcutLabel("Continue", key: "↵") }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glass(.primary))
            }
        }
        .padding(Spacing.m)
    }

    private func move(_ offset: Int) {
        step = Step(rawValue: step.rawValue + offset) ?? step
    }
}

/// What a row of the onboarding menu bar step would put in the menu bar:
/// its reading when it has one (kept current as it refreshes), else its icon
/// or a dash; for a widget still waiting, that it appears once allowed.
private struct MenuBarRowPreview: View {
    let widget: LoadedWidget
    @ObservedObject var model: WidgetCardModel
    let canRun: Bool

    var body: some View {
        if !canRun {
            Label("Shown after you allow", systemImage: PermissionWaiting.symbol)
                .font(.caption)
                .foregroundStyle(PermissionWaiting.tone.color)
        } else if let reading = OnboardingView.menuBarReading(model.snapshot) {
            Text(verbatim: reading)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if widget.manifest.statusItem?.mode == "icon",
                  let symbol = widget.manifest.statusItem?.icon ?? widget.manifest.icon {
            // An icon-only item: the icon is the preview.
            Image(systemName: symbol)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        } else {
            // No reading yet: its label, if the author gave one, and a dash
            // where the value will be.
            Text(verbatim: OnboardingView.placeholderReading(label: widget.manifest.statusItem?.label.map {
                widget.manifest.localization()?.text($0) ?? $0
            }))
            .font(.callout.monospacedDigit())
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
        }
    }
}
