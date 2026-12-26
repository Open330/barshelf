import AppKit
import MenubucketCore
import SwiftUI
import UniformTypeIdentifiers

/// A widget card: header (name, refresh state, last update), rendered
/// content, and whichever state the widget is in when it has nothing to show
/// (`CardStateViews`). The cached tree stays on screen while reloading.
///
/// Performance (R05): the card observes only its own `WidgetCardModel` — the
/// runtime is held unobserved, so another widget's refresh publishes nothing
/// this card subscribes to and this card's body is not re-evaluated.
struct WidgetCardView: View {
    @Environment(\.undoManager) private var undoManager
    let widget: LoadedWidget
    let runtime: WidgetRuntime
    /// The pinned strip deliberately uses a compact, fixed footprint. This is
    /// separate from a widget's chosen card height, which remains unchanged in
    /// its regular panel.
    let compactHeight: CGFloat?
    /// When true the card border flashes accent (driven by `pendingReveal`).
    let isHighlighted: Bool
    let placement: CardPlacement
    @ObservedObject private var model: WidgetCardModel
    @State private var showRemoveConfirm = false
    @State private var showNewBucket = false
    @State private var newBucketName = ""
    @State private var removeError: String?
    /// Hovering reveals the card's quick controls (hidden at rest to reduce
    /// visual noise); keyboard focus reveals them too.
    @State private var isHovering = false
    @FocusState private var controlsFocused: Bool
    @State private var isDropTarget = false
    /// Set by a refresh someone asked for here: what the card showed before
    /// it, so the finished load can be announced as worked or failed, and a
    /// load that changed nothing (stopped, cancelled) announces nothing.
    @State private var pendingRefreshOutcome: RefreshBaseline?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.cardTextSize) private var textSize
    @Environment(\.shelfIsEditing) private var shelfIsEditing
    /// Where this card is drawn, so its confirmations and failures show there.
    @Environment(\.toastSurface) private var toastSurface

    /// Effective theming (user override → author default → neutral). Injected
    /// into the rendered tree and used for the card's own chrome.
    private var appearance: WidgetAppearance {
        runtime.prefs.effectiveAppearance(for: widget.manifest, widgetID: widget.id)
    }

    /// The card's own header is on by default — it is how a reading, or an
    /// error, is traced to its widget — unless the widget's appearance turns
    /// it off.
    private var showsHeader: Bool { appearance.showsHeader && placement != .menuBar }

    /// The quick controls sit in the header's trailing slot, swapping places
    /// with the freshness caption, when there is a header wide enough for
    /// them. A headerless card, or a half-width one on a page, gets a single
    /// corner `⋯` menu instead, so nothing large floats over its content.
    private var usesHeaderControls: Bool {
        guard showsHeader else { return false }
        let isHalfOnPage = placement == .shelf && compactHeight == nil
            && runtime.effectiveSize(for: widget.id) == "S"
            && Typography.allowsHalfWidthCards(textSize ?? .standard)
        return !isHalfOnPage
    }

    /// Hover or keyboard focus reveals the quick controls.
    private var controlsVisible: Bool { isHovering || controlsFocused }

    /// Edit controls only make sense on a shelf page.
    private var isEditing: Bool { shelfIsEditing && placement == .shelf && compactHeight == nil }

    private var contentInset: CGFloat { Self.contentInset(for: appearance) }

    /// Every card keeps the same 12 pt inset, whatever its density: Compact
    /// tightens the widget's own rows and text, never the card's edge, so a
    /// page of cards lines up.
    static func contentInset(for appearance: WidgetAppearance) -> CGFloat { Spacing.cardInset }

    /// Accent used for the icon tile and the reveal highlight.
    private var cardAccent: Color { appearance.accentColor ?? .accentColor }

    /// Opt-in fixed card height (points). `nil` → the card fits its content
    /// (grows to fit) instead of a fixed footprint. Managed per widget via the
    /// manifest/appearance and the widget's Height setting — not a global size.
    private var effectiveFixedHeight: CGFloat? {
        appearance.fixedHeight.map { CGFloat($0) }
    }

    /// The share of a pinned card's height its waiting outline fills; the
    /// rest is its header and the waiting line.
    static let waitingFillShare: CGFloat = 0.45

    /// A card's title is one line at every text size.
    static let titleLineLimit = 1

    /// The least a card that fits its content is tall, so a short widget
    /// does not read as broken.
    static let fitFloor: CGFloat = 56

    /// How far a title may shrink before it truncates: not at Default, a
    /// little at larger sizes, where a half-width card is narrow for them,
    /// and never down to the size below (Large × 0.9 stays above Default).
    static func titleMinimumScale(_ size: AppPreferences.CardTextSize?) -> CGFloat {
        Typography.cardScale(size) > 1 ? 0.9 : 1
    }

    /// The title's tooltip: the whole name, which a narrow card may cut,
    /// and on the shelf what dragging it does.
    static func titleHelp(_ name: String, draggable: Bool) -> String {
        draggable ? String(localized: "\(name)\nDrag to Move") : name
    }

    private var displayedFixedHeight: CGFloat? {
        compactHeight ?? effectiveFixedHeight
    }

    init(
        widget: LoadedWidget,
        runtime: WidgetRuntime,
        isHighlighted: Bool = false,
        compactHeight: CGFloat? = nil,
        placement: CardPlacement = .shelf,
        menuBarSnapshot: WidgetSnapshot? = nil
    ) {
        self.widget = widget
        self.runtime = runtime
        self.isHighlighted = isHighlighted
        self.compactHeight = compactHeight
        self.placement = placement
        self.menuBarSnapshot = menuBarSnapshot
        _model = ObservedObject(wrappedValue: runtime.cardModel(for: widget.id))
    }

    /// The standalone card frames its hero and body from the same render.
    private let menuBarSnapshot: WidgetSnapshot?

    var body: some View {
        let snapshot = menuBarSnapshot ?? model.snapshot
        cardStack(snapshot: snapshot)
            .padding(contentInset)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .modifier(OptionalHeight(height: displayedFixedHeight))
            .environment(\.widgetAppearance, appearance)
            .environment(\.remoteImageHosts, widget.manifest.permissions?.network ?? [])
            .environment(\.localFileReadPaths, runtime.effectiveReadPaths(for: widget))
        .background(sectionBackground)
        .overlay(alignment: .topTrailing) {
            if !isEditing, placement != .menuBar, !usesHeaderControls { moreMenu }
        }
        // Insertion indicator while a dragged card hovers over this one.
        .overlay(alignment: .leading) {
            if isDropTarget {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: Spacing.xxs)
                    .padding(.vertical, Spacing.stack)
                    .transition(.opacity)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        // Drop target: another card dropped here reorders it before this one.
        .onDrop(of: CardDrag.types, isTargeted: $isDropTarget.animation(Motion.quick)) { providers in
            guard placement == .shelf else { return false }
            return CardDrag.receive(providers) { draggedID in
                runtime.changeLayout(String(localized: "Move Widget"), undoManager: undoManager) {
                    runtime.reorderWidget(id: draggedID, before: widget.id)
                }
            }
        }
        .animation(Motion.arrange, value: isHighlighted)
        .onHover { hovering in
            withAnimation(Motion.quick) { isHovering = hovering }
        }
        // One element per card, its rows inside: VoiceOver hears the card's
        // summary and moves on to the next card, or interacts to read the
        // rows. Without it every text node of a long card came first.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(accessibilitySummary(snapshot: snapshot)))
        .modifier(CardAccessibilityActions(card: self))
        .onChange(of: model.snapshot.isLoading) { _, loading in
            guard !loading, let before = pendingRefreshOutcome else { return }
            pendingRefreshOutcome = nil
            if let message = Self.refreshOutcomeAnnouncement(
                widgetName: widget.displayName, before: before, after: model.snapshot
            ) {
                AccessibilityAnnouncer.shared.announce(message)
            }
        }
        .contextMenu { cardContextMenu }
        .alert("Move to a new page", isPresented: $showNewBucket) {
            TextField("Page name", text: $newBucketName)
            Button("Cancel", role: .cancel) { newBucketName = "" }
            Button("Move") {
                let name = newBucketName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty {
                    runtime.changeLayout(String(localized: "Move Widget"), undoManager: undoManager) {
                        runtime.moveWidget(id: widget.id, toGroup: name)
                    }
                    ToastCenter.shared.show(String(localized: "Moved to \(PageName.label(name))"), on: toastSurface)
                }
                newBucketName = ""
            }
        } message: {
            Text("Enter a name for the page to move \(widget.displayName) to.")
        }
        .widgetRemovalConfirmation(isPresented: $showRemoveConfirm, name: widget.displayName) {
            Task { @MainActor in
                do { try await runtime.removeWidget(id: widget.id) }
                catch { removeError = error.localizedDescription }
            }
        }
        .alert(
            "Couldn't remove widget",
            isPresented: Binding(
                get: { removeError != nil },
                set: { if !$0 { removeError = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(removeError ?? "")
        }
    }

    @ViewBuilder
    private func cardStack(snapshot: WidgetSnapshot) -> some View {
        if compactHeight != nil {
            // Pinned cards cannot grow the popup. Scroll the whole card body so
            // the update caption and long widget content remain reachable.
            ScrollView(.vertical, showsIndicators: true) {
                cardContents(snapshot: snapshot, scrollFixedContent: false)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.widgetCardScrolls, true)
        } else {
            cardContents(
                snapshot: snapshot,
                scrollFixedContent: effectiveFixedHeight != nil
            )
        }
    }

    @ViewBuilder
    private func cardContents(snapshot: WidgetSnapshot, scrollFixedContent: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.stack) {
            if isEditing {
                editBar
                    .environment(\.cardTextSize, nil)
            }
            if showsHeader {
                cardHeader(snapshot: snapshot)
            }
            if placement == .shelf, !isEditing {
                CityPromptSlot(prefs: runtime.prefs, widgetID: widget.id) {
                CityPromptView(
                    widgetName: widget.displayName,
                    defaultPlace: runtime.defaultPlaceName(for: widget),
                    defaultIsLocal: runtime.defaultPlaceHasLocalName(for: widget),
                    choose: { place in
                        runtime.choosePlace(place, for: widget.id)
                        let detail = place.detail.isEmpty ? place.name : "\(place.name), \(place.detail)"
                        ToastCenter.shared.show(String(localized: "City set to \(detail)"), on: toastSurface)
                    },
                    keepDefault: { runtime.keepDefaultPlace(for: widget.id) },
                    continueAnyway: { runtime.keepDefaultPlace(for: widget.id) },
                    openSettings: openSettings
                )
                }
            }
            Group {
                if scrollFixedContent {
                    // Fixed footprint: content taller than the card scrolls inside.
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: Spacing.xs) { cardContent(snapshot: snapshot) }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .environment(\.widgetCardScrolls, true)
                } else {
                    // Fit to content: the card grows to fit.
                    VStack(alignment: .leading, spacing: Spacing.xs) { cardContent(snapshot: snapshot) }
                }
            }
            // While editing, a drag must never press one of the widget's buttons.
            .allowsHitTesting(!isEditing)
            if (!showsHeader || Typography.cardScale(textSize) > 1),
               placement != .menuBar, model.overlay == nil, let updatedAt = snapshot.updatedAt {
                FreshnessText(updatedAt: updatedAt, staleAfter: staleAfter)
            }
        }
    }

    @ViewBuilder
    private func cardContent(snapshot: WidgetSnapshot) -> some View {
        if let overlay = model.overlay {
            // Host-owned state (permission decision / crash stop) replaces the
            // widget content until resolved. A new place widget asks its city
            // first, then this.
            if case .approvalNeeded = overlay, placement == .shelf {
                PlaceFirstGate(prefs: runtime.prefs, widgetID: widget.id) { overlayView(overlay) }
            } else {
                overlayView(overlay)
            }
        } else if let tree = placement == .menuBar ? snapshot.treeForMenuBarCard : snapshot.viewTree {
            if let error = snapshot.error, !showsHeader {
                // No header to carry the badge: keep it above the content.
                CachedBadge(error: error, onRetry: retry, onSettings: openSettings)
            }
            ViewTreeRenderer(node: tree)
                .environment(\.actionContext, actionContext)
        } else if let error = snapshot.error {
            CardErrorView(error: error, onRetry: retry, onSettings: openSettings)
        } else if snapshot.isLoading {
            CardSkeleton()
        } else if let compactHeight, snapshot.updatedAt == nil,
                  widget.manifest.localizedEmptyHint() == nil {
            // A pinned card keeps its height for the reading to come; until
            // then the room is the reading's outline, not an empty block.
            CardEmptyView(message: CardEmptyView.message(hint: nil, hasRefreshed: false))
            CardSkeleton(lines: CardSkeleton.lines(filling: compactHeight * Self.waitingFillShare), announces: false)
        } else {
            let hint = widget.manifest.localizedEmptyHint()
            CardEmptyView(
                message: CardEmptyView.message(hint: hint, hasRefreshed: snapshot.updatedAt != nil),
                nextRefresh: hint == nil && snapshot.updatedAt == nil
                    ? runtime.scheduler.nextIntervalFire(widgetID: widget.id) : nil,
                // The header's controls already offer Refresh (and the menu
                // bar card's header always does). A closure, not `retry`
                // itself: `-strict-concurrency=complete` cannot type-check
                // `nil` against the main-actor method reference here and
                // stops with "failed to produce diagnostic".
                onRefresh: usesHeaderControls || placement == .menuBar ? nil : { retry() }
            )
            if hint == nil, snapshot.updatedAt == nil {
                // Like a pinned card (above): the reading's outline while it
                // waits, so every card waiting for its first refresh looks
                // the same and none jumps from one line to a full card.
                CardSkeleton(announces: false)
            }
        }
    }

    @ViewBuilder
    private func overlayView(_ overlay: CardOverlay) -> some View {
        switch overlay {
        case let .approvalNeeded(requests):
            PermissionApprovalView(
                widgetName: widget.displayName,
                summary: WidgetRuntime.permissionPurpose(for: widget),
                requests: requests,
                // A page of new widgets must still show the running ones;
                // alone in a menu bar card or the Dock it has the room.
                startsCollapsed: placement == .shelf,
                onAllow: { runtime.approvePermissions(widgetID: widget.id) },
                onDeny: { runtime.denyPermissions(widgetID: widget.id) }
            )
        case let .denied(requests):
            PermissionDeniedView(
                widgetName: widget.displayName,
                summary: WidgetRuntime.permissionPurpose(for: widget),
                requests: requests,
                onAllow: { runtime.approvePermissions(widgetID: widget.id) },
                onRemove: { showRemoveConfirm = true }
            )
        case let .disabled(reason):
            CrashDisabledView(
                reason: reason,
                onRestart: { runtime.restartScriptWidget(widgetID: widget.id) },
                onOpenLogs: { CrashDisabledView.openLogs(widgetID: widget.id) }
            )
        }
    }

    // MARK: - Accessibility

    /// The card as VoiceOver names it: the widget, then the reading its
    /// menu bar entry speaks (whether or not it is in the menu bar) and that
    /// reading's tone, or the state standing in for the content.
    private func accessibilitySummary(snapshot: WidgetSnapshot) -> String {
        let entry = MenuBarPolicy.buildEntry(MenuBarEntryInputs(
            widgetID: widget.id,
            name: widget.displayName,
            manifestIcon: widget.manifest.icon,
            statusItem: widget.manifest.statusItem,
            placement: runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widget.id),
            globalPresentation: runtime.globalMenuBarPresentation,
            snapshot: snapshot,
            // As the menu bar asks, so the entry is laid out as it is there.
            isSymbolName: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
        )).entry
        return Self.accessibilitySummary(
            name: widget.displayName, entry: entry, snapshot: snapshot, overlay: model.overlay
        )
    }

    static func accessibilitySummary(
        name: String, entry: MenuBarEntry, snapshot: WidgetSnapshot, overlay: CardOverlay?
    ) -> String {
        let reading = WidgetSpeech.cardReading(entry, fullLabel: snapshot.statusLabel)
        return WidgetSpeech.cardSummary(
            name: name, reading: reading?.text, tone: reading?.tone,
            state: spokenState(overlay: overlay, snapshot: snapshot)
        )
    }

    /// What the card shows in place of a reading, if anything: the same
    /// words its state views use.
    static func spokenState(overlay: CardOverlay?, snapshot: WidgetSnapshot) -> String? {
        switch overlay {
        case .approvalNeeded: return PermissionWaiting.title
        case .denied: return String(localized: "Permission denied")
        case .disabled: return String(localized: "Stopped after it kept failing")
        case nil: break
        }
        // A cached tree with a failed refresh still shows its reading.
        guard snapshot.viewTree == nil else { return nil }
        if let error = snapshot.error, !error.isEmpty { return String(localized: "Couldn’t refresh") }
        return snapshot.isLoading ? String(localized: "Loading") : nil
    }

    /// The card's own tap action when it opens something: the card-level
    /// "Open" VoiceOver offers.
    fileprivate var openAction: NodeAction? {
        Self.openAction(of: model.snapshot.viewTree, overlay: model.overlay)
    }

    static func openAction(of tree: UINode?, overlay: CardOverlay?) -> NodeAction? {
        guard overlay == nil, let action = tree?.action,
              ["openURL", "openApp", "openFile"].contains(action.type) else { return nil }
        return action
    }

    fileprivate func open(_ action: NodeAction) {
        actionContext.perform(action, nil)
    }

    /// Whether a card in the popup can offer to put its widget in the
    /// menu bar: allowed to run (the bar leaves out a widget waiting for
    /// permission), not already there, and the bar has room. Not in the
    /// Dock or a menu bar item's own card.
    fileprivate var canShowInMenuBar: Bool {
        placement == .shelf
            && runtime.permissionStatus(for: widget.manifest) == .approved
            && !runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widget.id).enabled
            && runtime.menuBarWidgetIDs.count < MenuBarPolicy.maxEntries
    }

    fileprivate func showInMenuBar() {
        AccessibilityAnnouncer.shared.announce(runtime.showInMenuBar(widget.id).announcement)
    }

    /// Whether the widget is switched on for the menu bar.
    private var isInMenuBar: Bool {
        runtime.prefs.menuBarPlacement(for: widget.manifest, widgetID: widget.id).enabled
    }

    /// "Show in Menu Bar" with a checkmark, in the ⋯ and context menus of a
    /// card in the popup: the same switch as Settings ▸ Menu Bar, and the
    /// same policy as the VoiceOver action. What came of it is said in a
    /// toast, which VoiceOver also reads.
    @ViewBuilder
    private var menuBarToggle: some View {
        if placement == .shelf {
            Toggle("Show in Menu Bar", isOn: Binding(
                get: { isInMenuBar },
                set: { setInMenuBar($0) }
            ))
        }
    }

    private func setInMenuBar(_ on: Bool) {
        guard on else {
            runtime.updateMenuBarPlacement(for: widget.id) { $0.enabled = false }
            ToastCenter.shared.show(String(localized: "Removed from the menu bar"))
            return
        }
        let outcome = runtime.showInMenuBar(widget.id)
        ToastCenter.shared.show(
            outcome.message(for: widget.displayName),
            detail: outcome.detail,
            tone: outcome == .shown || outcome == .waitingForCondition ? .neutral : .failure
        )
    }

    // MARK: - Actions

    fileprivate func retry() {
        pendingRefreshOutcome = RefreshBaseline(model.snapshot)
        runtime.requestRefresh(widgetID: widget.id, feedbackOn: toastSurface)
        // Loading starts synchronously. A refresh turned away (disabled,
        // waiting for approval, too new for this BarShelf) never loads, so
        // nothing is pending — the next automatic load is not announced.
        if !model.snapshot.isLoading { pendingRefreshOutcome = nil }
    }

    /// What a card showed when a refresh was asked for.
    struct RefreshBaseline: Equatable {
        let updatedAt: Date?
        let error: String?

        init(updatedAt: Date?, error: String?) {
            self.updatedAt = updatedAt
            self.error = error
        }

        init(_ snapshot: WidgetSnapshot) {
            self.init(updatedAt: snapshot.updatedAt, error: snapshot.error)
        }
    }

    /// What VoiceOver hears when a refresh asked for here finishes: failed
    /// (with why), worked (a new reading), or nothing when the load ended
    /// without either — stopped by Disable or a permission change.
    static func refreshOutcomeAnnouncement(
        widgetName: String, before: RefreshBaseline, after: WidgetSnapshot
    ) -> String? {
        if let error = after.error, !error.isEmpty {
            return AccessibilityMessages.refreshOutcome(widgetName: widgetName, error: error)
        }
        guard after.updatedAt != before.updatedAt else { return nil }
        return AccessibilityMessages.refreshOutcome(widgetName: widgetName, error: nil)
    }

    /// The one route to a widget's settings: the hub, on this widget.
    fileprivate func openSettings() {
        let id = widget.id
        Task { @MainActor in HubWindowController.shared.showWidgetSettings(widgetID: id) }
    }

    fileprivate func togglePin() {
        runtime.prefs.togglePin(widget.id)
        runtime.objectWillChange.send() // pinned row lives in RootView
    }

    /// "Pin", "Unpin", or — at the cap — why it cannot be pinned.
    fileprivate var pinTitle: String {
        if runtime.prefs.isPinned(widget.id) { return String(localized: "Unpin") }
        return runtime.canPin(widget.id)
            ? String(localized: "Pin")
            : String(localized: "Pin (\(PinnedShelf.capacity) max — unpin one first)")
    }

    // MARK: - Context menu

    /// Card right-click actions — the same menu, in the same order, as the
    /// widget's chip on the Shelf. Shortcuts only: every one is also
    /// reachable from visible UI (hover controls, edit mode, the hub).
    private var cardContextMenu: some View {
        let onShelf = placement == .shelf
        return WidgetContextMenu(
            widgetID: widget.id,
            runtime: runtime,
            pin: onShelf ? .init(title: pinTitle, enabled: runtime.canPin(widget.id), action: togglePin) : nil,
            openSettings: openSettings,
            refresh: retry,
            setDisabled: onShelf ? { runtime.setWidgetDisabled(widget.id, $0) } : nil,
            remove: onShelf ? { showRemoveConfirm = true } : nil
        ) {
            if onShelf {
                menuBarToggle
                moveWithinPanelButtons
                moveToPageMenu
            }
        }
    }

    /// Shared by the context menu and the edit bar's Move menu.
    @ViewBuilder
    private var moveWithinPanelButtons: some View {
        Button("Move Up") { moveWithinPanel(by: -1) }
            .disabled(adjacentWidget(by: -1) == nil)
        Button("Move Down") { moveWithinPanel(by: 1) }
            .disabled(adjacentWidget(by: 1) == nil)
    }

    private var moveToPageMenu: some View {
        let current = runtime.effectiveGroup(for: widget.id)
        return Menu("Move to Page") {
            ForEach(runtime.allGroups, id: \.self) { group in
                Button(PageName.label(group)) {
                    runtime.changeLayout(String(localized: "Move Widget"), undoManager: undoManager) {
                        runtime.moveWidget(id: widget.id, toGroup: group)
                    }
                    // Same confirmation as dropping a card on a page dot;
                    // it is also what VoiceOver hears.
                    ToastCenter.shared.show(String(localized: "Moved to \(PageName.label(group))"), on: toastSurface)
                }
                .disabled(group == current)
            }
            Divider()
            Button("New Page…") { showNewBucket = true }
        }
    }

    private func adjacentWidget(by offset: Int) -> LoadedWidget? {
        guard let page = runtime.pages.first(where: { $0.widgets.contains { $0.id == widget.id } }),
              let index = page.widgets.firstIndex(where: { $0.id == widget.id }),
              page.widgets.indices.contains(index + offset) else { return nil }
        return page.widgets[index + offset]
    }

    fileprivate func moveWithinPanel(by offset: Int) {
        guard let adjacent = adjacentWidget(by: offset) else { return }
        runtime.changeLayout(String(localized: "Move Widget"), undoManager: undoManager) {
            if offset < 0 {
                runtime.reorderWidget(id: widget.id, before: adjacent.id)
            } else {
                runtime.reorderWidget(id: adjacent.id, before: widget.id)
            }
        }
        runtime.reveal(widgetID: widget.id)
        // The flash shows where the card went; VoiceOver needs it said.
        AccessibilityAnnouncer.shared.announce(offset < 0
            ? String(localized: "Moved \(widget.displayName) up")
            : String(localized: "Moved \(widget.displayName) down"))
    }

    private var actionContext: ActionContext {
        ActionContext(widgetID: widget.id) { [weak runtime, toastSurface] action, title in
            ActionRouter.perform(action, widgetID: widget.id, runtime: runtime, title: title, surface: toastSurface)
        }
    }

    // MARK: - Header

    /// The widget's mark — its symbol on a small tile of its colour — and
    /// name on the left; the cached badge, a refreshing indicator and the
    /// last-update time on the right. The tile is the one place a widget's
    /// colour shows at rest, so the cards on a page are told apart at a
    /// glance and the content below stays neutral.
    private func cardHeader(snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: Spacing.stack) {
            headerTitle
            if model.overlay == nil, snapshot.viewTree != nil, let error = snapshot.error {
                CachedBadge(error: error, onRetry: retry, onSettings: openSettings)
            }
            Spacer(minLength: Spacing.xxs)
            if snapshot.isLoading, snapshot.viewTree != nil {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("Refreshing")
            }
            headerTrailingSlot(snapshot: snapshot)
        }
    }

    /// Icon and name. On a page this is also the card's grab handle: drag it
    /// to reorder, like a window by its title bar.
    @ViewBuilder
    private var headerTitle: some View {
        let title = HStack(spacing: Spacing.stack) {
            if let icon = widget.manifest.icon {
                CardIconTile(symbol: icon, color: cardAccent)
            }
            // One line: a second line split "Weath/er" mid-word in a half-
            // width card. Larger text shrinks a little first, then truncates.
            Text(widget.displayName)
                .cardFont(.subheadline, weight: .semibold)
                .foregroundStyle(.primary)
                .lineLimit(Self.titleLineLimit)
                .minimumScaleFactor(Self.titleMinimumScale(textSize))
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
        }
        if placement == .shelf {
            title
                .contentShape(Rectangle())
                .onDrag { CardDrag.provider(for: widget.id) } preview: { dragPreview }
                .help(Self.titleHelp(widget.displayName, draggable: true))
        } else {
            title
                .help(Self.titleHelp(widget.displayName, draggable: false))
        }
    }

    /// When this widget's reading counts as behind its cadence.
    private var staleAfter: Double? {
        MenuBarPolicy.stalenessThreshold(interval: runtime.effectiveReadingInterval(for: widget))
    }

    /// The freshness caption at rest; the quick controls in the same place
    /// on hover. Both are laid out at once so the slot keeps its width and
    /// the title never shifts.
    @ViewBuilder
    private func headerTrailingSlot(snapshot: WidgetSnapshot) -> some View {
        let freshness = model.overlay == nil && Typography.cardScale(textSize) == 1 ? snapshot.updatedAt : nil
        if usesHeaderControls {
            ZStack(alignment: .trailing) {
                if let freshness {
                    FreshnessText(updatedAt: freshness, staleAfter: staleAfter)
                        .opacity(controlsVisible ? 0 : 1)
                }
                headerControls
            }
        } else if let freshness {
            FreshnessText(updatedAt: freshness, staleAfter: staleAfter)
                .layoutPriority(-1)
        }
    }

    // MARK: - Edit mode

    /// Always visible while editing: drag handle, width, remove.
    private var editBar: some View {
        let isHalf = runtime.effectiveSize(for: widget.id) == "S"
        return HStack(spacing: Spacing.xs) {
            Image(systemName: "line.3.horizontal")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
                .onDrag { CardDrag.provider(for: widget.id) } preview: { dragPreview }
                .help("Drag to reorder, or onto a page dot to move it to that page")
                // Pointer-only. VoiceOver and the keyboard get the Move menu
                // beside it, which does the same moves.
                .accessibilityHidden(true)
            if !showsHeader {
                Text(widget.displayName)
                    .cardFont(.caption)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            // Dragging is pointer-only. This menu is the keyboard route to the
            // same reorder and page moves (Tab to it, Space to open).
            Menu {
                moveWithinPanelButtons
                Divider()
                moveToPageMenu
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .cardFont(.callout)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Move Up, Move Down, or Move to Page")
            .accessibilityLabel("Move \(widget.displayName)")
            Button(LayoutSizeName.name(isHalf ? "S" : "M")) {
                // Back to the widget's own size when that is a full-width
                // one (Strip, Full Width, Tall), so the switch does not lose it.
                let own = widget.size.uppercased()
                let target: String? = isHalf ? (own == "S" ? "M" : nil) : "S"
                runtime.changeLayout(String(localized: "Change Size"), undoManager: undoManager) {
                    runtime.resizeWidget(id: widget.id, toSize: target)
                }
            }
            .controlSize(.small)
            .help(isHalf ? "Make this card full width" : "Make this card half width")
            .accessibilityLabel("Width: \(LayoutSizeName.name(isHalf ? "S" : "M"))")
            .accessibilityHint(isHalf ? "Switches to Full Width" : "Switches to Half Width")
            Button { showRemoveConfirm = true } label: {
                Image(systemName: "minus.circle.fill")
                    .cardFont(.callout)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, StatusTone.critical.color)
            }
            .buttonStyle(.plain)
            .help("Remove Widget…")
            .accessibilityLabel("Remove \(widget.displayName)")
        }
    }

    // MARK: - Hover controls

    /// Refresh and settings, inline in the header. No capsule behind them:
    /// at rest they are invisible and the freshness caption holds the slot,
    /// so they read as part of the header rather than something on top of
    /// it. Out of the accessibility tree while invisible; the card's
    /// accessibility actions offer the same things.
    private var headerControls: some View {
        HStack(spacing: 0) {
            HeaderControlButton(symbol: "arrow.clockwise", action: retry)
                .focused($controlsFocused)
                .hoverHint("Refresh")
                .accessibilityLabel("Refresh \(widget.displayName)")
            HeaderControlButton(symbol: "slider.horizontal.3", action: openSettings)
                .focused($controlsFocused)
                .hoverHint("Settings…", alignment: .trailing)
                .accessibilityLabel("Settings for \(widget.displayName)")
            // The rest of the card's actions (Show in Menu Bar, moves), as
            // the corner ⋯ offers them on cards without this header row, so
            // a full-width card is never down to a right-click.
            Menu { moreMenuItems } label: {
                HeaderControlLabel(symbol: "ellipsis")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .focused($controlsFocused)
            .hoverHint("More Actions", alignment: .trailing)
            .accessibilityLabel("More actions for \(widget.displayName)")
        }
        // Keep the controls in the focus order even while visually quiet; a
        // keyboard focus immediately reveals them.
        .opacity(controlsVisible ? 1 : 0)
        .accessibilityHidden(!controlsVisible)
    }

    /// One small `⋯` in the corner for cards with no room in a header: it
    /// covers far less of the content than a row of buttons would.
    private var moreMenu: some View {
        Menu { moreMenuItems } label: {
            Image(systemName: "ellipsis")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .modifier(ControlCapsule())
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .focused($controlsFocused)
        .hoverHint("More Actions", alignment: .trailing)
        .accessibilityLabel("More actions for \(widget.displayName)")
        .padding(Spacing.xxs + Spacing.hair)
        .opacity(controlsVisible ? 1 : 0)
        .accessibilityHidden(!controlsVisible)
    }

    /// What both ⋯ menus hold.
    @ViewBuilder
    private var moreMenuItems: some View {
        Button("Refresh", action: retry)
        Button("Settings…", action: openSettings)
        if placement == .shelf {
            Divider()
            menuBarToggle
            moveWithinPanelButtons
            moveToPageMenu
        }
    }

    /// The card's drag proxy — a labeled chip so you can see what you're moving.
    private var dragPreview: some View {
        HStack(spacing: Spacing.stack) {
            Image(systemName: widget.manifest.icon ?? "square.grid.2x2")
                .foregroundStyle(cardAccent)
            Text(widget.displayName)
                .cardFont(.callout)
                .fontWeight(.semibold)
                .lineLimit(1)
        }
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xs)
        .background(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(cardAccent.opacity(Fill.Wash.strong * 2), lineWidth: 1)
        )
    }

    /// Applies a fixed height only when one is set; otherwise leaves the view to
    /// size itself (fit-to-content).
    private struct OptionalHeight: ViewModifier {
        let height: CGFloat?
        @ViewBuilder
        func body(content: Content) -> some View {
            if let height {
                content.frame(height: height)
            } else {
                // Fit-to-content, but never collapse below a row-like floor so
                // short widgets don't read as broken.
                content.frame(minHeight: WidgetCardView.fitFloor, alignment: .topLeading)
            }
        }
    }

    /// Each widget sits on its own soft card, as widgets do in Notification
    /// Center: a faint fill at rest, a little more on hover, and an accent
    /// wash only for the reveal flash. A widget's colour belongs on its tile
    /// and its numbers, never across the whole card, so the deprecated
    /// `cardStyle: "tinted"` draws the same neutral card.
    /// (It used to be an edge-to-edge band split by hairlines, which read as
    /// a text list rather than a shelf of widgets.)
    private var sectionBackground: some View {
        RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
            .fill(
                isHighlighted
                    ? AnyShapeStyle(cardAccent.opacity(Fill.Wash.strong))
                    : AnyShapeStyle(isHovering || isEditing ? Fill.hover : Fill.card)
            )
            .overlay {
                // Increase Contrast: a card is told apart by its edge, not
                // only by a faint fill.
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                }
            }
    }
}

/// A widget's symbol, white on a small rounded tile of its colour — the
/// mark Control Center and the Settings sidebar use.
/// A borderless icon button sized to the card header's 18 pt row; a faint
/// fill under the pointer is its only chrome.
private struct HeaderControlButton: View {
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HeaderControlLabel(symbol: symbol)
        }
        .buttonStyle(.plain)
    }
}

/// A header control's face: the symbol, with a faint fill under the
/// pointer. Shared by the buttons and the ⋯ menu beside them.
private struct HeaderControlLabel: View {
    let symbol: String
    @State private var hovering = false

    var body: some View {
        Image(systemName: symbol)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(hovering ? .primary : .secondary)
            .frame(width: 20, height: 18)
            .background(
                RoundedRectangle(cornerRadius: Radius.key, style: .continuous)
                    .fill(hovering ? Fill.hover : .clear)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct CardIconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 18

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.56, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(color.gradient)
                    // Lit from above, with a fine edge, like an app icon.
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                            .fill(LinearGradient(
                                colors: [.white.opacity(Fill.Tile.sheen), .clear],
                                startPoint: .top, endPoint: .center
                            ))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                            .strokeBorder(.white.opacity(Fill.Tile.rim), lineWidth: 0.5)
                    )
            )
            .accessibilityHidden(true)
    }
}

/// The card's VoiceOver actions — the same things the hover controls and the
/// context menu offer, for when neither is visible.
private struct CardAccessibilityActions: ViewModifier {
    let card: WidgetCardView

    func body(content: Content) -> some View {
        content.accessibilityActions {
            Button("Refresh") { card.retry() }
            Button("Open settings") { card.openSettings() }
            if let action = card.openAction {
                Button("Open") { card.open(action) }
            }
            if card.canShowInMenuBar {
                Button("Show in the menu bar") { card.showInMenuBar() }
            }
            if card.placement == .shelf {
                Button("Move up") { card.moveWithinPanel(by: -1) }
                Button("Move down") { card.moveWithinPanel(by: 1) }
                Button(card.pinTitle) {
                    guard card.runtime.canPin(card.widget.id) else { return }
                    card.togglePin()
                }
            }
        }
    }
}
