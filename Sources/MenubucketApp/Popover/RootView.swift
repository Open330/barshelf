import AppKit
import MenubucketCore
import SwiftUI
import UniformTypeIdentifiers

/// Popup root: one page per panel group, vertical scroll inside a page,
/// horizontal two-finger swipe / page menu / dots / keyboard for page
/// switching. Pages sit side by side in a sliding strip so swipes track the
/// fingers and snap with a spring.
///
/// 360 points wide; as tall as its tallest page, up to what the status item's
/// screen allows (`PagerState.maxHeight`).
struct RootView: View {
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject var runtime: WidgetRuntime
    @ObservedObject var pager: PagerState
    @ObservedObject private var appPrefs: AppPrefs
    /// Runs an app-menu command (⋯ menu, edit mode's Add Widget).
    let onCommand: (AppMenuCommand) -> Void
    @State private var searchPresented = false
    @FocusState private var searchButtonFocused: Bool
    @AccessibilityFocusState private var searchButtonAccessibilityFocused: Bool
    /// Widget id whose card border is flashing after a `reveal` request; cleared
    /// ~1.5s later so the accent highlight fades on its own.
    @State private var highlightedID: String?
    /// Changes for every reveal request, including a second request for the
    /// same widget while its highlight is still visible.
    @State private var revealToken = UUID()
    /// Measured natural heights: each page's cards, and the chrome around them.
    @State private var pageContentHeights: [String: CGFloat] = [:]
    /// Keep visited pages for scroll position and outgoing swipe animation,
    /// but do not construct every unvisited widget tree on the first click.
    @State private var materializedPageIDs: Set<String> = []
    @State private var topChromeHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    /// The page dot a dragged card is hovering over.
    @State private var dropTargetPageID: String?
    /// A card drag in flight, so the dots come back as drop targets.
    @ObservedObject private var cardDrag = CardDragSession.shared

    nonisolated static let defaultSize = CGSize(width: 360, height: 480)
    /// How much of the shelf shows behind the search sheet.
    nonisolated static let searchBackdropOpacity: Double = 0.3
    /// Short enough for a single small card; tall enough that the empty
    /// state and the search overlay still fit.
    static let minimumHeight: CGFloat = 240
    /// Room kept free below the popup on the status item's screen.
    static let screenMargin: CGFloat = 40

    /// - Parameter searchPresented: open with search showing (renders).
    init(
        runtime: WidgetRuntime,
        pager: PagerState,
        searchPresented: Bool = false,
        onCommand: @escaping (AppMenuCommand) -> Void = { _ in }
    ) {
        self.runtime = runtime
        self.pager = pager
        self.appPrefs = runtime.appPrefs
        self.onCommand = onCommand
        _searchPresented = State(initialValue: searchPresented)
    }

    var body: some View {
        let pages = runtime.pages
        VStack(spacing: 0) {
            if pages.isEmpty {
                emptyState
                    .accessibilityHidden(searchPresented)
            } else {
                let index = min(max(pager.index, 0), pages.count - 1)

                // No hairlines between header, pages and footer: the popup is
                // one sheet of the system's popover material, and the cards
                // on it are what is separated.
                VStack(spacing: 0) {
                    header(pages: pages, index: index)
                        .environment(\.chromeSizing, true)
                    if !pager.isEditing {
                        PermissionWaitingBanner(
                            attention: runtime.attention,
                            currentPageIDs: Set(pages[index].widgets.map(\.id))
                        ) { onCommand(.reviewPermissions) }
                        .environment(\.chromeSizing, true)
                        WidgetProblemBanner(
                            attention: runtime.attention,
                            currentPageIDs: Set(pages[index].widgets.map(\.id))
                        ) { widgetID in
                            guard let target = pages.firstIndex(where: { $0.widgets.contains { $0.id == widgetID } }) else { return }
                            pager.jump(to: target, pageCount: pages.count)
                        }
                        .environment(\.chromeSizing, true)
                        pinnedRow
                    }
                }
                // Let the pager take the remaining height. Compressing this
                // stack lets a fixed-height pin overlap the search capsule.
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { topChromeHeight = $0 }
                // Hover hints hang below the header, over the first card.
                .zIndex(1)
                .accessibilityHidden(searchPresented)
                pagerStrip(pages: pages, index: index)
                    // Too many pages for dots at rest: they still come back,
                    // over the cards' bottom edge, while a card can be moved,
                    // so every page stays a drop target. Laid over rather
                    // than added so the popup does not resize mid-drag.
                    .overlay(alignment: .bottom) {
                        if Self.showsDropStrip(
                            pageCount: pages.count, scale: chromeScale,
                            isEditing: pager.isEditing, isDragging: cardDrag.isActive
                        ) {
                            footer(pages: pages, index: index)
                                .padding(.top, Spacing.xxs)
                                .background(.bar)
                                .environment(\.chromeSizing, true)
                                .accessibilityHidden(searchPresented)
                        }
                    }
                if Self.showsFooter(pageCount: pages.count, scale: chromeScale) {
                    footer(pages: pages, index: index)
                    .environment(\.chromeSizing, true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { footerHeight = $0 }
                    .accessibilityHidden(searchPresented)
                }
            }
        }
        // The overlay is a real modal surface: keep the shelf behind it out of
        // both VoiceOver traversal and the keyboard focus chain. Hidden part
        // by part, not here: an `accessibilityHidden(false)` around the pager
        // overrides the `true` on its offscreen pages' scroll views, and every
        // page's cards come back into the tree (`pageIsAccessible`).
        // The chrome (page title, search, banners, dots) follows the card
        // text size too, a step gentler (`Typography.chromeScale`).
        .environment(\.cardTextSize, appPrefs.preferences.cardTextSize)
        .disabled(searchPresented)
        .allowsHitTesting(!searchPresented)
        // Under the search sheet the shelf recedes: a control the sheet's
        // edge cut in half (the permission banner's "Review…") read as one
        // still to press.
        .opacity(searchPresented ? Self.searchBackdropOpacity : 1)
        .frame(width: Self.defaultSize.width, height: popupHeight(pages: pages))
        // Chrome is the popover's own material (Liquid Glass on macOS 26,
        // the vibrant popover material before it, opaque under Reduce
        // Transparency); content cards sit on it as quiet solid fills.
        .environment(\.shelfIsEditing, pager.isEditing)
        .overlay(alignment: .top) {
            if searchPresented {
                ZStack(alignment: .top) {
                    // Modal scrim: absorbs hover + clicks on the content behind the
                    // search bar, so widget cards don't reveal their top-trailing
                    // hover controls over the close button. Tap outside to dismiss.
                    Rectangle()
                        .fill(Color.black.opacity(0.12))
                        .contentShape(Rectangle())
                        .onTapGesture { searchPresented = false }
                    SearchOverlay(runtime: runtime, pager: pager, isPresented: $searchPresented)
                        // Laid over the shelf, outside its environment: the
                        // field and rows follow the card text size too.
                        .environment(\.cardTextSize, appPrefs.preferences.cardTextSize)
                        .environment(\.chromeSizing, true)
                        .padding(Spacing.xs)
                        .transition(.opacity.combined(with: .scale(scale: Motion.pressScale, anchor: .top)))
                }
                .transition(.opacity)
            }
        }
        .overlay { ToastOverlay(surface: .popup, bottomInset: pages.count > 1 ? 46 : Spacing.s) }
        .environment(\.toastSurface, .popup)
        .animation(Motion.respecting(reduceMotion, Motion.quick), value: pager.isEditing)
        .animation(Motion.respecting(reduceMotion, Motion.press), value: searchPresented)
        // ⌘F arrives as the Edit ▸ Find menu command (`AppCommands`).
        .onChange(of: pager.searchRequests) { searchPresented = true }
        .onChange(of: pager.isEditing) { _, editing in
            if editing { searchPresented = false }
        }
        .onAppear {
            pager.setSearchPresented(searchPresented)
            pager.clamp(to: pages.count)
            publishVisibleWidgets(pages: pages)
        }
        .onDisappear { pager.setSearchPresented(false) }
        .onChange(of: searchPresented) { _, presented in
            pager.setSearchPresented(presented)
            if !presented {
                // Return keyboard users to the control that opened the modal.
                DispatchQueue.main.async {
                    // Ignore a queued restoration if the user already opened a
                    // fresh search modal (for example by pressing ⌘F twice).
                    guard !searchPresented else { return }
                    searchButtonFocused = true
                    searchButtonAccessibilityFocused = true
                }
            }
        }
        // Snapshot/loading updates do not change page membership. Observe the
        // actual layout inputs instead of queueing another full page scan for
        // every runtime publication (often several per widget refresh).
        .onChange(of: pages.map(\.id)) {
            pager.clamp(to: pages.count)
        }
        // The page VoiceOver was reading has just left the tree (only the
        // page on screen is in it); say where the swipe, arrow key or jump
        // landed instead of leaving the cursor on nothing.
        .onChange(of: pager.index) { _, newIndex in
            guard let message = Self.pageChangeAnnouncement(pages: runtime.pages, index: newIndex) else { return }
            AccessibilityAnnouncer.shared.announce(message)
        }
        .onChange(of: Self.visibleWidgetIDs(
            pages: pages, index: pager.index, pinnedIDs: runtime.prefs.pinned
        )) { _, ids in
            runtime.setVisibleWidgetIDs(ids)
        }
        .onReceive(runtime.$pendingReveal) { id in
            guard let id else { return }
            revealAndFlash(id)
        }
    }

    // MARK: - Height

    private func popupHeight(pages: [WidgetPage]) -> CGFloat {
        guard !pages.isEmpty else { return min(Self.defaultSize.height, pager.maxHeight) }
        let measured = pages.compactMap { pageContentHeights[$0.id] }
        return Self.popupHeight(
            chrome: topChromeHeight + (Self.showsFooter(pageCount: pages.count, scale: chromeScale) ? footerHeight : 0),
            content: measured.max(),
            maxHeight: pager.maxHeight
        )
    }

    /// Chrome plus the tallest measured page, bounded by the screen. Keep
    /// earlier measurements so returning to a shorter page never shrinks it.
    static func popupHeight(chrome: CGFloat, content: CGFloat?, maxHeight: CGFloat) -> CGFloat {
        let ceiling = max(maxHeight, minimumHeight)
        guard let content else { return min(defaultSize.height, ceiling) }
        return min(max(chrome + content, minimumHeight), ceiling)
    }

    /// The tallest the popup may be on a screen whose visible frame (menu bar
    /// and Dock excluded) is `screenVisibleHeight` tall, with the user's
    /// chosen cap (`nil` lets the screen decide).
    static func maximumHeight(screenVisibleHeight: CGFloat, cap: CGFloat? = nil) -> CGFloat {
        let screen = max(minimumHeight, screenVisibleHeight - screenMargin)
        guard let cap else { return screen }
        return max(minimumHeight, min(cap, screen))
    }

    // MARK: - Visibility

    /// The selected page is the actual visibility source of truth. All pages
    /// coexist in the horizontal HStack for swipe animation, so card
    /// `onAppear` callbacks cannot distinguish onscreen from offscreen pages.
    private func publishVisibleWidgets(pages: [WidgetPage]) {
        runtime.setVisibleWidgetIDs(Self.visibleWidgetIDs(
            pages: pages,
            index: pager.index,
            pinnedIDs: runtime.prefs.pinned
        ))
    }

    static func visibleWidgetIDs(
        pages: [WidgetPage],
        index: Int,
        pinnedIDs: [String]
    ) -> Set<String> {
        guard !pages.isEmpty else { return [] }
        let safeIndex = min(max(index, 0), pages.count - 1)
        // A disabled widget is absent from `pages`, so it cannot keep doing
        // visible-only work merely because it remains in the pin preference.
        let enabledIDs = Set(pages.flatMap(\.widgets).map(\.id))
        let displayedPinned = PinnedShelf.displayedIDs(pinned: pinnedIDs, enabledIDs: enabledIDs)
        return Set(pages[safeIndex].widgets.map(\.id)).union(displayedPinned)
    }

    /// Pager pages remain mounted for swipe geometry, but only the selected
    /// page may run timelines or initiate image/thumbnail work.
    static func pageContentIsActive(pageID: String, selectedPageID: String) -> Bool {
        pageID == selectedPageID
    }

    /// Whether VoiceOver may reach a page: only the one on screen, and none
    /// while the search overlay covers the shelf. The pager's ancestors must
    /// never say `accessibilityHidden(false)`; for a SwiftUI `ScrollView`
    /// (an AppKit scroll view) that outer `false` wins over the page's own
    /// `true`, which put every page's cards in the tree at once.
    static func pageIsAccessible(isCurrent: Bool, searchPresented: Bool) -> Bool {
        isCurrent && !searchPresented
    }

    /// "Page 2 of 3, Beta": what VoiceOver hears when the page changes.
    static func pageChangeAnnouncement(pages: [WidgetPage], index: Int) -> String? {
        guard pages.indices.contains(index) else { return nil }
        let position = String(localized: "Page \(index + 1) of \(pages.count)")
        return "\(position), \(PageName.label(pages[index].group))"
    }

    static func shouldMaterializePage(
        at index: Int, selectedIndex: Int, pageID: String, visited: Set<String>
    ) -> Bool {
        abs(index - selectedIndex) <= 1 || visited.contains(pageID)
    }

    /// Jumps the pager to the page holding `id`, flashes that card's border, and
    /// consumes `pendingReveal` so a repeat reveal of the same id fires again.
    private func revealAndFlash(_ id: String) {
        let pages = runtime.pages
        if let target = pages.firstIndex(where: { $0.widgets.contains { $0.id == id } }) {
            pager.jump(to: target, pageCount: pages.count)
        }
        highlightedID = id
        let token = UUID()
        revealToken = token
        // After this delivery: `@Published` sends before it stores, so a nil
        // written here would be overwritten by the id being delivered, and
        // the next opening would reveal it again.
        DispatchQueue.main.async {
            if runtime.pendingReveal == id { runtime.pendingReveal = nil }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            // A later reveal of the same card gets its own full flash.
            if highlightedID == id, revealToken == token { highlightedID = nil }
        }
    }

    // MARK: - Pinned

    /// Pinned widgets stay above the pager on every page (invariant: at most
    /// a compact strip — full cards live in their panel). Hidden while editing:
    /// they are copies, and edit mode works on the cards in their pages.
    @ViewBuilder
    private var pinnedRow: some View {
        let enabledIDs = runtime.enabledWidgetIDs
        let shown = PinnedShelf.displayedIDs(pinned: runtime.prefs.pinned, enabledIDs: enabledIDs)
        let overflow = PinnedShelf.overflowIDs(pinned: runtime.prefs.pinned, enabledIDs: enabledIDs)
        let pinnedWidgets = shown.compactMap { id in runtime.widgets.first { $0.id == id } }
        if !pinnedWidgets.isEmpty {
            let cardHeight = Self.pinnedCardHeight(
                textSize: appPrefs.preferences.cardTextSize, count: pinnedWidgets.count, popupHeight: pager.maxHeight
            )
            VStack(spacing: Self.cardGap) {
                ForEach(pinnedWidgets) { widget in
                    WidgetCardView(widget: widget, runtime: runtime, compactHeight: cardHeight)
                }
                .environment(\.cardTextSize, appPrefs.preferences.cardTextSize)
                if !overflow.isEmpty {
                    pinnedOverflow(overflowIDs: overflow)
                        .padding(.horizontal, Spacing.xxs)
                }
            }
            .padding(.horizontal, Self.cardGap)
            .padding(.top, Self.cardGap)
        }
    }

    /// Only reachable through older preferences or a duplicated pinned widget
    /// (Pin is disabled at the cap), so it says plainly what happened and
    /// jumps to the first one left out.
    private func pinnedOverflow(overflowIDs: [String]) -> some View {
        Button {
            if let target = overflowIDs.first { runtime.reveal(widgetID: target) }
        } label: {
            Text("\(overflowIDs.count) more pinned — only \(PinnedShelf.capacity) fit here. Show")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.borderless)
        .help("Jump to the next pinned widget's page")
    }

    // MARK: - Pages

    /// One row of the native-style card grid: two adjacent `S` widgets pair up
    /// (like native small widgets); every other size is a full-width row.
    private struct CardRow: Identifiable {
        let widgets: [LoadedWidget]
        var id: String { widgets.map(\.id).joined(separator: "|") }
    }

    nonisolated static func cardRows<Item>(
        _ widgets: [Item], textSize: AppPreferences.CardTextSize, isHalfWidth: (Item) -> Bool
    ) -> [[Item]] {
        guard Typography.allowsHalfWidthCards(textSize) else { return widgets.map { [$0] } }
        var rows: [[Item]] = []
        var pendingSmall: Item?
        for widget in widgets {
            if isHalfWidth(widget) {
                if let pending = pendingSmall {
                    rows.append([pending, widget])
                    pendingSmall = nil
                } else {
                    pendingSmall = widget
                }
            } else {
                if let pending = pendingSmall {
                    rows.append([pending])
                    pendingSmall = nil
                }
                rows.append([widget])
            }
        }
        if let pending = pendingSmall { rows.append([pending]) }
        return rows
    }

    /// All pages laid out horizontally; offset = current page + live drag.
    /// During a swipe the offset follows the fingers (no animation); on
    /// release the spring snaps to the committed page (rubber band at edges).
    private func pagerStrip(pages: [WidgetPage], index: Int) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let offset = -CGFloat(index) * width + pager.dragOffset

            HStack(spacing: 0) {
                ForEach(Array(pages.enumerated()), id: \.element.id) { pageIndex, page in
                    let isCurrent = Self.pageContentIsActive(pageID: page.id, selectedPageID: pages[index].id)
                    let isAccessible = Self.pageIsAccessible(isCurrent: isCurrent, searchPresented: searchPresented)
                    Group {
                        if Self.shouldMaterializePage(
                            at: pageIndex, selectedIndex: index,
                            pageID: page.id, visited: materializedPageIDs
                        ) {
                            let overflows = Self.pageOverflows(
                                content: pageContentHeights[page.id], visible: geometry.size.height
                            )
                            ScrollViewReader { proxy in
                                ScrollView {
                                    pageContent(page, pages: pages)
                                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                                            pageContentHeights[page.id] = height
                                        }
                                        // Room under the last card, so scrolled
                                        // to the end it clears the fade.
                                        .padding(.bottom, overflows ? Self.scrollFadeHeight : 0)
                                }
                                // On the scroll view itself too: hidden only
                                // around it, the page's AppKit scroll area
                                // stays behind in the tree, empty.
                                .accessibilityHidden(!isAccessible)
                                // A page taller than the popup fades out at
                                // the bottom instead of ending on a flat cut.
                                .mask { ScrollFadeMask(fades: overflows, height: Self.scrollFadeHeight) }
                                .onChange(of: revealToken, initial: true) {
                                    guard let id = highlightedID,
                                          page.widgets.contains(where: { $0.id == id }) else { return }
                                    // The pager first moves this page onscreen. Deferring one
                                    // run-loop lets ScrollViewReader resolve its card anchor.
                                    DispatchQueue.main.async {
                                        withAnimation(Motion.respecting(reduceMotion, Motion.arrange)) {
                                            proxy.scrollTo(id, anchor: .center)
                                        }
                                    }
                                }
                            }
                            .onAppear { materializedPageIDs.insert(page.id) }
                        } else {
                            Color.clear.accessibilityHidden(true)
                        }
                    }
                    .frame(width: width, height: geometry.size.height)
                    // Pages remain laid out for the horizontal swipe, but an
                    // offscreen page must not be reachable by VoiceOver, Tab,
                    // or controls embedded in a widget tree.
                    .accessibilityHidden(!isAccessible)
                    .disabled(!isCurrent)
                    .allowsHitTesting(isCurrent)
                    .environment(\.widgetContentIsActive, isCurrent)
                }
            }
            .offset(x: offset)
            // Reduce Motion: pages switch in place instead of sliding. A
            // swipe still tracks the fingers, which is the user's own motion.
            .animation(
                pager.isSwiping || reduceMotion || !pager.animatesPageTransition
                    ? nil : Motion.arrange,
                value: offset
            )
            .onAppear { pager.pageWidth = width }
            .onChange(of: width) { _, newValue in pager.pageWidth = newValue }
        }
        .clipped()
    }

    private func pageContent(_ page: WidgetPage, pages: [WidgetPage]) -> some View {
        VStack(spacing: Self.cardGap) {
            WelcomeTipSlot(
                prefs: runtime.prefs,
                isShown: !pager.isEditing && page.id == Self.welcomePageID(pages: pages),
                addWidget: { onCommand(.addWidget) }
            )
            if page.widgets.isEmpty {
                EmptyPageCard(runtime: runtime, page: page.group) { onCommand(.addWidget) }
            }
            let textSize = appPrefs.preferences.cardTextSize
            let rows = Self.cardRows(page.widgets, textSize: textSize) {
                runtime.effectiveSize(for: $0.id).uppercased() == "S"
            }.map { CardRow(widgets: $0) }
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: Self.cardGap) {
                    ForEach(row.widgets, id: \.id) { widget in
                        WidgetCardView(
                            widget: widget,
                            runtime: runtime,
                            isHighlighted: widget.id == highlightedID
                        )
                        .frame(maxWidth: .infinity)
                        .id(widget.id)
                    }
                }
                .environment(\.cardTextSize, textSize)
            }
            if pager.isEditing, !page.widgets.isEmpty {
                Button {
                    // Added from a page, a widget lands on that page.
                    runtime.addNextWidget(toPage: page.group)
                    onCommand(.addWidget)
                } label: {
                    Label("Add Widget…", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass(.secondary))
                .padding(Spacing.s)
            }
        }
        .padding(.horizontal, Self.cardGap)
        .padding(.vertical, Self.cardGap)
    }

    /// Allow taller pins at larger text sizes, while keeping part of the
    /// popup available to the header and scrollable page underneath.
    nonisolated static func pinnedCardHeight(
        textSize: AppPreferences.CardTextSize, count: Int, popupHeight: CGFloat
    ) -> CGFloat {
        let baseHeight: CGFloat = 130
        guard textSize != .standard, count > 0 else { return baseHeight }
        let budget = popupHeight * 2 / 3 - CGFloat(count) * Spacing.cardGap
        return min(baseHeight * Typography.cardScale(textSize), max(Spacing.xl, budget / CGFloat(count)))
    }

    /// Space between widget cards, and around them: cards are separated by
    /// air, not hairlines.
    static let cardGap: CGFloat = Spacing.cardGap

    // MARK: - Header and footer

    /// Page menu and position on the left; refresh and ⋯ on the right — or,
    /// while editing, Done. Below it, the search field (⌘F).
    private func header(pages: [WidgetPage], index: Int) -> some View {
        VStack(spacing: Spacing.xs) {
            HStack(spacing: Spacing.stack) {
                PageMenu(
                    pages: pages, index: index,
                    jump: { target in pager.jump(to: target, pageCount: pages.count) },
                    runtime: runtime, onCommand: onCommand
                )
                // The dots show where you are; the count only when there
                // are more pages than dots fit.
                if Self.showsPageCount(pageCount: pages.count, scale: chromeScale) {
                    Text(verbatim: "\(index + 1)/\(pages.count)")
                        .chromeFont(.caption, weight: .medium)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .accessibilityLabel("Page \(index + 1) of \(pages.count)")
                }
                Spacer()
                if pager.isEditing {
                    Button { pager.isEditing = false } label: {
                        ShortcutLabel("Done", key: "esc")
                    }
                    .buttonStyle(.glass(.primary))
                    .controlSize(.small)
                    .accessibilityLabel("Done")
                } else {
                    Button {
                        runtime.refreshAll()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.icon)
                    .hoverHint("Refresh All", key: "⌘R")
                    .accessibilityLabel("Refresh all widgets")
                    ShelfMoreMenu(runtime: runtime, onCommand: onCommand)
                        .hoverHint("More", alignment: .trailing)
                }
            }
            // The page name lines up with the cards' titles, the buttons
            // with their trailing controls.
            .padding(.leading, Spacing.cardInset)
            .padding(.trailing, Spacing.xxs)
            if !pager.isEditing {
                SearchCapsule { searchPresented = true }
                    .focused($searchButtonFocused)
                    .accessibilityFocused($searchButtonAccessibilityFocused)
            }
        }
        // The search field spans exactly the cards' width below it.
        .padding(.horizontal, Self.cardGap)
        .padding(.top, Spacing.xs)
        .padding(.bottom, pager.isEditing ? 0 : Spacing.xxs)
        .frame(minHeight: 36)
    }

    /// Page dots. Each is also a drop target: a card dragged onto a dot moves
    /// to that page.
    private func footer(pages: [WidgetPage], index: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { pageIndex, page in
                        pageDot(page: page, pageIndex: pageIndex, index: index, pageCount: pages.count)
                    }
                }
            }
            .frame(maxWidth: Self.pageDotsMaxWidth, maxHeight: Self.pageDotCell * chromeScale)
            .fixedSize(horizontal: true, vertical: false)
            .onChange(of: index) { _, newIndex in
                guard pages.indices.contains(newIndex) else { return }
                withAnimation(Motion.respecting(reduceMotion, Motion.quick)) {
                    proxy.scrollTo(pages[newIndex].id, anchor: .center)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Page \(index + 1) of \(pages.count)")
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.s)
        .padding(.bottom, Spacing.stack)
    }

    private func pageDot(page: WidgetPage, pageIndex: Int, index: Int, pageCount: Int) -> some View {
        let isCurrent = pageIndex == index
        let isDropTarget = dropTargetPageID == page.id
        let diameter = Self.pageDotDiameter(isCurrent: isCurrent, isDropTarget: isDropTarget) * chromeScale
        // Size + fill cue (not hue alone) marks the current page.
        return Button {
            pager.jump(to: pageIndex, pageCount: pageCount)
        } label: {
            Circle()
                .fill(isDropTarget ? Color.accentColor
                    : isCurrent ? Color.primary
                    : Color.secondary.opacity(Self.inactivePageDotOpacity(increasedContrast: contrast == .increased)))
                .overlay {
                    // Increase Contrast: ring the current dot so it differs by
                    // shape, not only by a 1–2 pt size step.
                    if isCurrent, !isDropTarget, contrast == .increased {
                        Circle().strokeBorder(Color.primary, lineWidth: 1.5).padding(-3)
                    }
                }
                .frame(width: diameter, height: diameter)
                .frame(width: Self.pageDotCell * chromeScale, height: Self.pageDotCell * chromeScale)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(page.id)
        .help(PageName.label(page.group))
        .accessibilityLabel(PageName.label(page.group))
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
        .onDrop(of: CardDrag.types, isTargeted: Binding(
            get: { dropTargetPageID == page.id },
            set: { targeted in
                if targeted {
                    dropTargetPageID = page.id
                } else if dropTargetPageID == page.id {
                    dropTargetPageID = nil
                }
            }
        )) { providers in
            CardDrag.receive(providers) { widgetID in
                guard runtime.effectiveGroup(for: widgetID) != page.group else { return }
                runtime.changeLayout(String(localized: "Move Widget"), undoManager: undoManager) {
                    runtime.moveWidget(id: widgetID, toGroup: page.group)
                }
                ToastCenter.shared.show(String(localized: "Moved to \(PageName.label(page.group))"), on: .popup)
            }
        }
    }

    /// Each dot's hit area, and the widest the row of dots gets before it
    /// scrolls.
    static let pageDotCell: CGFloat = 24

    /// The chrome's step for the chosen card text size.
    private var chromeScale: CGFloat { Typography.chromeScale(appPrefs.preferences.cardTextSize) }
    static let pageDotsMaxWidth: CGFloat = 220

    /// "2/12" beside the page name only once the dots no longer all fit.
    /// The dots, or the header's "2/12": one or the other, never both.
    static func showsPageDots(pageCount: Int, scale: CGFloat = 1) -> Bool {
        pageCount > 1 && !showsPageCount(pageCount: pageCount, scale: scale)
    }

    /// The dots' row below the cards, part of the layout. The popup's height
    /// counts the footer by this same test, so a footer that is gone never
    /// leaves its last measured height behind.
    static func showsFooter(pageCount: Int, scale: CGFloat = 1) -> Bool {
        showsPageDots(pageCount: pageCount, scale: scale)
    }

    /// The dots laid over the cards' bottom edge while editing or dragging
    /// a card, when there are too many for the footer: a card can still be
    /// dropped on any page (the row scrolls).
    static func showsDropStrip(pageCount: Int, scale: CGFloat = 1, isEditing: Bool, isDragging: Bool) -> Bool {
        pageCount > 1 && (isEditing || isDragging) && !showsFooter(pageCount: pageCount, scale: scale)
    }

    /// - Parameter scale: the chrome's step, which the dots' cells grow by.
    static func showsPageCount(pageCount: Int, scale: CGFloat = 1) -> Bool {
        CGFloat(pageCount) * pageDotCell * scale > pageDotsMaxWidth
    }

    /// How tall the fade at the bottom of an overflowing page is.
    static let scrollFadeHeight: CGFloat = Spacing.m

    /// A page's content is taller than the space it is shown in.
    static func pageOverflows(content: CGFloat?, visible: CGFloat) -> Bool {
        guard let content, visible > 0 else { return false }
        return content > visible + 1
    }

    /// Large enough to see at a glance; the 24 pt hit area is separate.
    static func pageDotDiameter(isCurrent: Bool, isDropTarget: Bool) -> CGFloat {
        isDropTarget ? 11 : isCurrent ? 8 : 7
    }

    /// The other pages' dots. At 0.35 they nearly vanished on a light popup;
    /// with Increase Contrast they are drawn in full secondary.
    static func inactivePageDotOpacity(increasedContrast: Bool) -> Double {
        increasedContrast ? 1 : 0.6
    }

    // MARK: - Empty state

    /// The start guide on the website, in English and Korean.
    static let gettingStartedURL = URL(
        string: "https://barshelf.jiun.dev/guides/start-here/"
    )!

    /// The welcome card sits above the seeded `hello` widget ("Everyday" panel);
    /// if that page is gone (starter deleted) it falls back to the first page.
    private static func welcomePageID(pages: [WidgetPage]) -> String? {
        let helloPage = pages.first { page in
            page.widgets.contains { $0.id == "dev.barshelf.today" }
        }
        return (helloPage ?? pages.first)?.id
    }

    /// First-run onboarding shown instead of a blank popup: a short pitch and
    /// the ways to get a first widget.
    private var emptyState: some View {
        VStack(spacing: Spacing.s) {
            HStack {
                Spacer()
                ShelfMoreMenu(runtime: runtime, onCommand: onCommand)
            }
            .padding(.horizontal, Spacing.s)
            .padding(.top, Spacing.xs)
            EmptyStateView(
                symbol: "tray.full",
                title: String(localized: "Your shelf is empty"),
                message: String(localized: "The readings you check all day,\nin one popup of widgets."),
                size: .page
            ) {
                VStack(spacing: Spacing.stack) {
                    Button { onCommand(.addWidget) } label: {
                        Label("Add Widget…", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    // The one way most people start; the rest are alternatives.
                    .buttonStyle(.glass(.primary))
                    .keyboardShortcut(.defaultAction)
                    // The other ways in, one quiet control instead of three
                    // buttons competing with the one most people want.
                    Menu {
                        Button {
                            Task { @MainActor in HubWindowController.shared.show(tab: .create) }
                        } label: {
                            Label("Create Widget…", systemImage: "wand.and.stars")
                        }
                        Button {
                            WidgetInstaller.shared.promptForURL()
                        } label: {
                            Label("Install Widget from URL…", systemImage: "link")
                        }
                        Divider()
                        Button {
                            NSWorkspace.shared.open(Self.gettingStartedURL)
                        } label: {
                            Label("Getting Started", systemImage: "book")
                        }
                    } label: {
                        Text("More Ways to Add", comment: "Empty popup: menu with Create, Install from URL, Getting Started")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Spacing.l)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
