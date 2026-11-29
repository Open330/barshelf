import AppKit
import MenubucketCore
import SwiftUI

/// The Shelf (R13 §4.1–4.2): the popup's pages laid out side by side, each a
/// column of its widgets in popup order. Drag a widget within a column to
/// reorder it or onto another column to move it there; select one to edit it
/// in the inspector. Includes switched-off widgets, which the popup hides.
struct ShelfView: View {
    @ObservedObject var runtime: WidgetRuntime
    @ObservedObject var model: HubModel

    @State private var selection: String?
    @State private var selectionWithoutInspector: String?
    @State private var inspectorShown = false
    @State private var removalTarget: LoadedWidget?
    @State private var duplicateTarget: LoadedWidget?
    @State private var duplicateName = ""
    /// A failed board action: its own title ("Couldn't Duplicate Weather")
    /// and what went wrong.
    @State private var actionError: ActionError?

    struct ActionError: Equatable {
        let title: String
        let message: String
    }
    /// The page a dragged widget is over, and the widget it would land before.
    @State private var dropHighlight: String?
    @State private var dropBeforeChip: String?
    /// The row under the pointer, which gets a quiet fill.
    @State private var hoveredChip: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The page being renamed, and the name typed for it.
    @State private var renamingPage: String?
    @State private var pageName = ""
    /// The page whose removal is being confirmed.
    @State private var removingPage: String?
    /// The New Page name prompt.
    @State private var askingForNewPage = false
    /// The inspector part a request ("Customize…") asked for, for that widget
    /// only; any other selection opens on General.
    @State private var requestedPage: (widgetID: String, page: WidgetSettingsView.InspectorTab)?
    /// The board takes the keyboard once a chip is clicked or Tab reaches it.
    @FocusState private var boardFocused: Bool
    /// Bumped when the chosen widget moves, to scroll it back into view.
    @State private var revealMoved = 0
    @Environment(\.undoManager) private var undoManager

    private let columnWidth: CGFloat = 230

    var body: some View {
        withPageDialogs(content)
            .alert(
                actionError?.title ?? "",
                isPresented: Binding(
                    get: { actionError != nil },
                    set: { if !$0 { actionError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { actionError = nil }
            } message: {
                Text(actionError?.message ?? "")
            }
    }

    private var content: some View {
        Group {
            if runtime.widgets.isEmpty {
                emptyState
            } else {
                board
            }
        }
        .inspector(isPresented: $inspectorShown) {
            inspector
                .inspectorColumnWidth(min: 320, ideal: 360, max: 480)
        }
        .toolbar {
            ToolbarItemGroup {
                Button {
                    model.tab = .gallery
                } label: {
                    Label("Add Widget", systemImage: "plus")
                }
                .help("Find a widget in the Gallery")
                Button {
                    pageName = ""
                    askingForNewPage = true
                } label: {
                    Label("New Page", systemImage: "rectangle.stack.badge.plus")
                }
                .help("Add an empty page to the popup")
                .disabled(runtime.widgets.isEmpty)
                Button {
                    inspectorShown.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help(inspectorShown ? "Hide Inspector" : "Show Inspector")
                .disabled(selectedWidget == nil)
            }
        }
        .onAppear(perform: openRequestedSettings)
        .onChange(of: model.settingsWidgetID) { openRequestedSettings() }
        .onChange(of: selection) { _, id in
            if id != nil, id != selectionWithoutInspector { inspectorShown = true }
            selectionWithoutInspector = nil
            if id != requestedPage?.widgetID { requestedPage = nil }
        }
        .widgetRemovalConfirmation(
            isPresented: Binding(
                get: { removalTarget != nil },
                set: { if !$0 { removalTarget = nil } }
            ),
            name: removalTarget?.displayName ?? ""
        ) { [removalTarget] in
            if let removalTarget { remove(removalTarget) }
        }
        .alert(
            "Duplicate \(duplicateTarget?.displayName ?? String(localized: "Widget"))",
            isPresented: Binding(
                get: { duplicateTarget != nil },
                set: { if !$0 { duplicateTarget = nil } }
            ),
            presenting: duplicateTarget
        ) { widget in
            TextField("Name for the copy", text: $duplicateName)
            Button("Duplicate") { duplicate(widget) }
            Button("Cancel", role: .cancel) {
                duplicateName = ""
                duplicateTarget = nil
            }
        } message: { _ in
            Text("The copy has its own settings — for example one per server or account.")
        }
    }

    // MARK: - Page dialogs

    /// Rename, New Page and Remove Page prompts. Kept out of `body`: one
    /// modifier chain that long is more than the type checker will take.
    private func withPageDialogs<Content: View>(_ content: Content) -> some View {
        content
        .alert(
            "Rename Page",
            isPresented: Binding(
                get: { renamingPage != nil },
                set: { if !$0 { renamingPage = nil } }
            ),
            presenting: renamingPage
        ) { name in
            TextField("Page name", text: $pageName)
            Button("Rename") { renamePage(name, to: pageName) }
            Button("Cancel", role: .cancel) { renamingPage = nil }
        } message: { _ in
            Text("Use the name of another page to merge the two.")
        }
        .alert("New Page", isPresented: $askingForNewPage) {
            TextField("Page name", text: $pageName)
            Button("Add Page") { addPage(named: pageName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It waits empty in the popup until you add widgets to it.")
        }
        .confirmationDialog(
            "Remove the page \(removingPage.map(PageName.label) ?? "")?",
            isPresented: Binding(
                get: { removingPage != nil },
                set: { if !$0 { removingPage = nil } }
            ),
            presenting: removingPage
        ) { name in
            ForEach(shelfPages.map(\.name).filter { $0 != name }, id: \.self) { other in
                Button("Move Its Widgets to \(PageName.label(other))") {
                    renamePage(name, to: other, actionName: String(localized: "Remove Page"))
                }
            }
            Button("Cancel", role: .cancel) { removingPage = nil }
        } message: { _ in
            Text("No widget is removed: they stay installed, with their settings, on the page you choose.")
        }
    }

    // MARK: - Board

    /// Dismissed for good once closed; desktop widgets are easy to miss.
    @AppStorage("desktopWidgetTipDismissed") private var desktopTipDismissed = false

    private var board: some View {
        VStack(spacing: 0) {
            MenuBarHiddenBanner(padded: true) { id in runtime.widgets.first { $0.id == id }?.displayName }
            if !desktopTipDismissed, runtime.desktopWidgetsEnabled {
                StatusBanner(
                    tone: .info,
                    message: String(localized: "Put these widgets on your desktop too: right-click the desktop, choose Edit Widgets, and find BarShelf."),
                    symbol: "macwindow.on.rectangle"
                ) {
                    Button("Dismiss") { desktopTipDismissed = true }
                }
                .padding([.horizontal, .top], Spacing.m)
            }
            shelfColumns
        }
    }

    /// Pages fill as many columns as the window has room for instead of
    /// running off its trailing edge, each as tall as its widgets, so every
    /// page is in view at any width and the board scrolls one way only. Opening the inspector narrows the board;
    /// the chosen widget is scrolled back into view once the pages reflow.
    private var shelfColumns: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    CompactPageHeader(tab: .shelf, summary: shelfSummary)
                    // Not lazy: every chip must exist for `scrollTo` to reach
                    // it for a widget reveal, an ⌥⌘ move, or the inspector opening.
                    ShelfLanesLayout(columnWidth: columnWidth, spacing: Spacing.m) {
                        let pages = shelfPages
                        ForEach(Array(pages.enumerated()), id: \.element.name) { index, page in
                            column(page, index: index, count: pages.count)
                        }
                    }
                }
                .padding(Spacing.m)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            // A wrapping board's ideal width is every page in one row; left
            // to reach the split view, it pushes the sidebar and the
            // inspector off the window. The board takes the width it gets.
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .topLeading)
            // Clicking empty space clears the selection, as in Finder.
            .background(Color.clear.contentShape(Rectangle()).onTapGesture { selection = nil })
            .onChange(of: selection) { _, id in
                guard let id else { return }
                withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { proxy.scrollTo(id) }
            }
            .onChange(of: model.shelfWidgetID, initial: true) {
                guard let id = model.shelfWidgetID else { return }
                model.shelfWidgetID = nil
                guard runtime.widgets.contains(where: { $0.id == id }) else { return }
                if selection != id {
                    selectionWithoutInspector = id
                    selection = id
                    inspectorShown = false
                }
                boardFocused = true
                // Also scroll on a repeat reveal and after the inspector closes.
                Task { @MainActor in
                    if selection == id {
                        withAnimation(Motion.respecting(reduceMotion, Motion.quick)) { proxy.scrollTo(id) }
                    }
                }
            }
            .onChange(of: revealMoved) {
                guard let selection else { return }
                // After the move has laid out.
                Task { @MainActor in withAnimation(Motion.quick) { proxy.scrollTo(selection) } }
            }
            .onChange(of: inspectorShown) { _, shown in
                guard shown, let selection else { return }
                // After the inspector has opened and the pages have reflowed.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    withAnimation(Motion.quick) { proxy.scrollTo(selection) }
                }
            }
        }
        // The system focus ring says the board has the keyboard.
        .focusable()
        .focused($boardFocused)
        .onKeyPress(phases: .down) { press in handleKey(press) }
    }

    // MARK: - Keyboard

    /// The board's keys, as in a Finder column view: arrows choose a widget,
    /// ⌥⌘ arrows move it, Return shows or hides its settings, Delete removes
    /// it (after asking), Escape clears the choice.
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let pages = shelfPages
        let moving = press.modifiers.contains(.command) && press.modifiers.contains(.option)
        let plain = press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty
        let step: (dx: Int, dy: Int)? = switch press.key {
        case .upArrow: (0, -1)
        case .downArrow: (0, 1)
        case .leftArrow: (-1, 0)
        case .rightArrow: (1, 0)
        default: nil
        }
        if let step, moving, let widget = selectedWidget,
           let page = pages.first(where: { $0.widgets.contains { $0.id == widget.id } }) {
            if step.dy != 0 {
                self.step(widget, in: page, by: step.dy)
            } else if let index = pages.firstIndex(where: { $0.name == page.name }),
                      pages.indices.contains(index + step.dx) {
                move(widget.id, toPage: pages[index + step.dx].name, before: nil)
            }
            revealMoved &+= 1
            return .handled
        }
        if let step, plain {
            selection = ShelfNavigation.next(
                from: selection, in: pages.map { $0.widgets.map(\.id) }, dx: step.dx, dy: step.dy
            )
            return .handled
        }
        guard plain else { return .ignored }
        switch press.key {
        case .return:
            guard selection != nil else { return .ignored }
            inspectorShown.toggle()
            return .handled
        case .delete, .deleteForward:
            guard let widget = selectedWidget else { return .ignored }
            removalTarget = widget
            return .handled
        case .escape:
            guard selection != nil else { return .ignored }
            selection = nil
            return .handled
        default:
            return .ignored
        }
    }

    private func column(_ page: ShelfPage, index: Int, count: Int) -> some View {
        let targeted = dropHighlight == page.name
        return VStack(alignment: .leading, spacing: Spacing.hair) {
            HStack(spacing: Spacing.xxs) {
                Text(PageName.label(page.name))
                    .font(.headline)
                    .lineLimit(1)
                Text("\(page.widgets.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: 0)
                Menu { pageMenu(page, index: index, count: count) } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Page \(PageName.label(page.name)) options")
            }
            .padding(.horizontal, Spacing.xxs)
            .padding(.bottom, Spacing.xxs)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Page \(PageName.label(page.name)), ^[\(page.widgets.count) widget](inflect: true)"))

            if page.widgets.isEmpty {
                EmptyPageCard(runtime: runtime, page: page.name, addWidget: { model.tab = .gallery }, compact: true)
            }
            ForEach(page.widgets) { widget in
                chip(widget, in: page)
            }
        }
        .padding(Spacing.xs)
        // As tall as its widgets: a short page does not stretch to match the
        // longest one beside it.
        .frame(width: columnWidth, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(targeted ? AnyShapeStyle(Color.accentColor.opacity(Fill.Wash.soft)) : AnyShapeStyle(Fill.lane))
        )
        // The drop affordance, drawn only while a widget is over the page.
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .opacity(targeted ? 1 : 0)
                .accessibilityHidden(true)
        )
        .animation(Motion.respecting(reduceMotion, Motion.quick), value: targeted)
        // Anywhere on the page but a widget puts the dropped widget last;
        // a widget takes the drop itself, to go just before it.
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            move(id, toPage: page.name, before: nil)
            return true
        } isTargeted: { targeted in
            dropHighlight = targeted ? page.name : (dropHighlight == page.name ? nil : dropHighlight)
        }
    }

    /// Everything a page can do. Pages are named groups of widgets, so these
    /// act on the widgets they hold (`WidgetRuntime.renamePage`).
    @ViewBuilder
    private func pageMenu(_ page: ShelfPage, index: Int, count: Int) -> some View {
        Button("Add Widget to This Page…") {
            runtime.addNextWidget(toPage: page.name)
            model.tab = .gallery
        }
        Button("Rename Page…") {
            pageName = PageName.label(page.name)
            renamingPage = page.name
        }
        Divider()
        Button("Move to Start") { movePage(page.name, to: 0) }
            .disabled(index == 0)
        Button("Move Page Left") { movePage(page.name, by: -1) }
            .disabled(index == 0)
        Button("Move Page Right") { movePage(page.name, by: 1) }
            .disabled(index == count - 1)
        Button("Move to End") { movePage(page.name, to: count - 1) }
            .disabled(index == count - 1)
        Divider()
        let allOff = !page.widgets.isEmpty && page.widgets.allSatisfy { runtime.prefs.isDisabled($0.id) }
        Button(allOff ? "Turn On Page" : "Turn Off Page") {
            runtime.changeLayout(allOff ? String(localized: "Turn On Page") : String(localized: "Turn Off Page"), undoManager: undoManager) {
                runtime.setPageEnabled(page.name, allOff)
            }
        }
        .help(allOff ? "Show this page's widgets in the popup again" : "Hide this page from the popup; its widgets stop refreshing")
        Menu("Merge Into") {
            ForEach(shelfPages.map(\.name).filter { $0 != page.name }, id: \.self) { other in
                Button(PageName.label(other)) {
                    renamePage(page.name, to: other, actionName: String(localized: "Merge Pages"))
                }
            }
        }
        .disabled(count < 2)
        Divider()
        if page.widgets.isEmpty {
            Button("Remove Page", role: .destructive) {
                runtime.changeLayout(String(localized: "Remove Page"), undoManager: undoManager) {
                    runtime.removeEmptyPage(page.name)
                }
            }
        } else {
            Button("Remove Page…", role: .destructive) { removingPage = page.name }
                .disabled(count < 2)
        }
    }

    /// The chosen widget in the accent while the board has the keyboard, in
    /// grey while the inspector has it, as a Finder selection does.
    private var selectionTint: Color {
        boardFocused ? .accentColor : .secondary
    }

    /// A row's highlight sits `Spacing.xs` inside the page's corner.
    private var rowRadius: CGFloat { Radius.nested(in: Radius.card, inset: Spacing.xs) }

    private func chipFill(selected: Bool, hovered: Bool) -> AnyShapeStyle {
        if selected { return AnyShapeStyle(selectionTint.opacity(Fill.Wash.strong)) }
        return hovered ? AnyShapeStyle(Fill.hover) : AnyShapeStyle(Color.clear)
    }

    private func chip(_ widget: LoadedWidget, in page: ShelfPage) -> some View {
        let isSelected = selection == widget.id
        let disabled = runtime.prefs.isDisabled(widget.id)
        let status = chipStatus(widget, disabled: disabled)
        let size = runtime.effectiveSize(for: widget.id)
        return HStack(spacing: Spacing.xs) {
            // The same mark the widget's card carries in the popup.
            WidgetMark(widget: widget, runtime: runtime, size: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(widget.displayName)
                    .lineLimit(1)
                // What the widget shows in the menu bar right now, or that
                // it is off; nothing when it has no reading.
                ShelfChipSubtitle(model: runtime.cardModel(for: widget.id), disabled: disabled)
            }
            Spacer(minLength: 0)
            if let status, !disabled {
                Image(systemName: status.symbol)
                    .font(.caption)
                    .foregroundStyle(status.color)
                    .help(status.text)
                    .accessibilityHidden(true)
            }
            // Its width in the popup, edited in the inspector. Full width is
            // the default and goes unmarked; only the exceptions show.
            if ["XS", "S", "L"].contains(size.uppercased()) {
                Image(systemName: LayoutSizeName.symbol(size))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .help(LayoutSizeName.name(size))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Spacing.xxs)
        .frame(minHeight: ControlMetrics.row)
        .opacity(disabled ? Fill.disabledOpacity : 1)
        .background(
            RoundedRectangle(cornerRadius: rowRadius, style: .continuous)
                .fill(chipFill(selected: isSelected, hovered: hoveredChip == widget.id))
        )
        // Where a widget dropped here will land: just above this one.
        .overlay(alignment: .top) {
            Capsule()
                .fill(Color.accentColor)
                .frame(height: Spacing.hair)
                .offset(y: -Spacing.hair)
                .opacity(dropBeforeChip == widget.id ? 1 : 0)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onHover { inside in
            withAnimation(Motion.respecting(reduceMotion, Motion.quick)) {
                hoveredChip = inside ? widget.id : (hoveredChip == widget.id ? nil : hoveredChip)
            }
        }
        .onTapGesture {
            selection = widget.id
            boardFocused = true
        }
        .id(widget.id)
        .draggable(widget.id) {
            Label(widget.displayName, systemImage: widget.manifest.icon ?? "square.dashed")
                .padding(Spacing.xs)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.control))
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, id != widget.id else { return false }
            move(id, toPage: page.name, before: widget.id)
            return true
        } isTargeted: { targeted in
            dropBeforeChip = targeted ? widget.id : (dropBeforeChip == widget.id ? nil : dropBeforeChip)
        }
        .contextMenu { chipMenu(widget) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(widget.displayName)
        .accessibilityValue(
            [runtime.snapshots[widget.id]?.statusLabel, LayoutSizeName.name(size), status?.text]
                .compactMap { $0 }.joined(separator: ", ")
        )
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { selection = widget.id }
        .accessibilityAction(named: "Move up") { step(widget, in: page, by: -1) }
        .accessibilityAction(named: "Move down") { step(widget, in: page, by: 1) }
    }

    /// The same menu, in the same order, as the widget's popup card.
    private func chipMenu(_ widget: LoadedWidget) -> some View {
        WidgetContextMenu(
            widgetID: widget.id,
            runtime: runtime,
            openSettings: { selection = widget.id; inspectorShown = true },
            setDisabled: { off in
                runtime.changeLayout(off ? String(localized: "Turn Off Widget") : String(localized: "Turn On Widget"), undoManager: undoManager) {
                    runtime.setWidgetDisabled(widget.id, off)
                }
            },
            duplicate: { duplicateTarget = widget },
            remove: { removalTarget = widget }
        ) {
            Menu("Move to Page") {
                ForEach(shelfPages.map(\.name), id: \.self) { name in
                    Button(PageName.label(name)) { move(widget.id, toPage: name, before: nil) }
                        .disabled(name == runtime.effectiveGroup(for: widget.id))
                }
            }
        }
    }

    /// What the row's trailing glyph says, with the same words as its tooltip.
    private func chipStatus(_ widget: LoadedWidget, disabled: Bool) -> (text: String, symbol: String, color: Color)? {
        if disabled { return (String(localized: "Turned off"), "pause.circle", .secondary) }
        switch runtime.permissionState(for: widget) {
        // In the warning colour here: on a board of chips a quiet lock read
        // as decoration. The tooltip says what it waits for.
        case .notAsked: return (PermissionWaiting.title, PermissionWaiting.symbol, StatusTone.warning.color)
        case .denied: return (String(localized: "Permission denied"), "hand.raised.fill", StatusTone.warning.color)
        default: break
        }
        if runtime.snapshots[widget.id]?.error != nil {
            return (String(localized: "Last refresh failed"), StatusTone.critical.symbol, StatusTone.critical.color)
        }
        return nil
    }

    // MARK: - Inspector

    @ViewBuilder
    private var inspector: some View {
        if let widget = selectedWidget {
            WidgetSettingsView(
                widget: widget,
                runtime: runtime,
                page: requestedPage?.widgetID == widget.id ? requestedPage!.page : .general,
                onDuplicate: { duplicateTarget = widget },
                onRemove: { removalTarget = widget }
            )
            // A new widget gets fresh drafts rather than the last one's.
            .id(widget.id)
        } else {
            VStack(spacing: Spacing.xs) {
                Image(systemName: "cursorarrow.click.2")
                    .font(.largeTitle)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text("Select a widget to change its settings.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// "48 widgets on 4 pages", and what needs a look, for the header.
    private var shelfSummary: String {
        let pages = shelfPages
        let count = pages.reduce(0) { $0 + $1.widgets.count }
        var parts = [String(AttributedString(localized: "^[\(count) widget](inflect: true) on ^[\(pages.count) page](inflect: true)", comment: "Shelf header: widgets installed and the popup pages they are on").characters)]
        let off = runtime.widgets.filter { runtime.prefs.isDisabled($0.id) }.count
        if off > 0 { parts.append(String(localized: "\(off) turned off", comment: "Shelf header: widgets switched off")) }
        let waiting = runtime.widgets.filter { runtime.permissionState(for: $0) == .notAsked }.count
        if waiting > 0 { parts.append(String(localized: "\(waiting) waiting for permission", comment: "Shelf header: widgets waiting for the user to allow them")) }
        return parts.joined(separator: " · ")
    }

    private var selectedWidget: LoadedWidget? {
        selection.flatMap { id in runtime.widgets.first { $0.id == id } }
    }

    private var emptyState: some View {
        EmptyStateView(
            symbol: "square.grid.2x2",
            title: String(localized: "Your shelf is empty"),
            message: String(localized: "Add a widget from the Gallery, or build your own."),
            size: .page
        ) {
            HStack(spacing: Spacing.xs) {
                Button("Open Gallery") { model.tab = .gallery }
                    .buttonStyle(.glass(.primary))
                Button("Create Widget…") { model.tab = .create }
                    .buttonStyle(.glass(.secondary))
            }
        }
    }

    // MARK: - Layout

    struct ShelfPage {
        let name: String
        let widgets: [LoadedWidget]
    }

    /// The popup's pages in the popup's order, switched-off widgets included
    /// where they would sit.
    private var shelfPages: [ShelfPage] {
        runtime.shelfPages.map { ShelfPage(name: $0.group, widgets: $0.widgets) }
    }

    /// Puts `id` on `page` just before `target` (or last), and rewrites that
    /// page's order as a dense sequence so the popup shows the same thing.
    private func move(_ id: String, toPage page: String, before target: String?) {
        guard runtime.widgets.contains(where: { $0.id == id }) else { return }
        let changesPage = runtime.effectiveGroup(for: id) != page
        runtime.changeLayout(String(localized: "Move Widget"), undoManager: undoManager) {
            place(id, onPage: page, before: target)
        }
        // Reordering within a page shows itself; a move to another page
        // (often one scrolled out of view) says where it went, as the popup does.
        if changesPage {
            ToastCenter.shared.show(String(localized: "Moved to \(PageName.label(page))"), on: .hub)
        }
    }

    private func place(_ id: String, onPage page: String, before target: String?) {
        // Pin the page order first: renumbering a page's widgets must not
        // move the page itself when no order has been saved yet.
        if runtime.prefs.groupOrder.isEmpty {
            runtime.prefs.setGroupsOrder(shelfPages.map(\.name))
        }
        if runtime.effectiveGroup(for: id) != page {
            runtime.moveWidget(id: id, toGroup: page)
        }
        var ids = (shelfPages.first { $0.name == page }?.widgets.map(\.id) ?? []).filter { $0 != id }
        let index = target.flatMap { ids.firstIndex(of: $0) } ?? ids.count
        ids.insert(id, at: index)
        for (position, wid) in ids.enumerated() {
            let existing = runtime.prefs.override(for: wid)
            runtime.prefs.setOverride(
                group: existing?.group, order: Double(position), size: existing?.size, for: wid
            )
        }
        runtime.objectWillChange.send()
    }

    private func step(_ widget: LoadedWidget, in page: ShelfPage, by offset: Int) {
        guard let index = page.widgets.firstIndex(where: { $0.id == widget.id }) else { return }
        let target = index + offset
        guard page.widgets.indices.contains(target) else { return }
        let before = offset < 0 ? page.widgets[target].id
            : (page.widgets.indices.contains(target + 1) ? page.widgets[target + 1].id : nil)
        move(widget.id, toPage: page.name, before: before)
    }

    private func movePage(_ name: String, by offset: Int) {
        var order = shelfPages.map(\.name)
        guard let index = order.firstIndex(of: name) else { return }
        let target = index + offset
        guard order.indices.contains(target) else { return }
        order.swapAt(index, target)
        runtime.changeLayout(String(localized: "Move Page"), undoManager: undoManager) {
            runtime.prefs.setGroupsOrder(order)
        }
        runtime.objectWillChange.send()
    }

    private func addPage(named name: String) {
        runtime.changeLayout(String(localized: "New Page"), undoManager: undoManager) {
            runtime.createPage(name)
        }
    }

    private func movePage(_ name: String, to index: Int) {
        runtime.changeLayout(String(localized: "Move Page"), undoManager: undoManager) {
            runtime.movePage(name, to: index)
        }
    }

    /// Renames a page, or merges it into the page named. Typing the label a
    /// page is shown with leaves it alone: built-in page names are shown in
    /// the app's language but stored in English.
    private func renamePage(_ name: String, to newName: String, actionName: String? = nil) {
        renamingPage = nil
        removingPage = nil
        let typed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, typed != PageName.label(name) else { return }
        // A page's label in the app's language means that page.
        let target = shelfPages.map(\.name).first { PageName.label($0) == typed && $0 != name } ?? typed
        let merging = shelfPages.contains { $0.name == target }
        runtime.changeLayout(actionName ?? (merging ? String(localized: "Merge Pages") : String(localized: "Rename Page")), undoManager: undoManager) {
            runtime.renamePage(name, to: target)
        }
    }

    // MARK: - Actions

    private func openRequestedSettings() {
        guard let id = model.settingsWidgetID else { return }
        model.settingsWidgetID = nil
        requestedPage = (id, model.settingsPage)
        model.settingsPage = .general
        selection = id
        inspectorShown = true
    }

    private func remove(_ widget: LoadedWidget) {
        removalTarget = nil
        if selection == widget.id { selection = nil }
        Task { @MainActor in
            do {
                try await runtime.removeWidget(id: widget.id)
                ToastCenter.shared.show(String(localized: "Removed \(widget.displayName)"), on: .hub)
            } catch {
                actionError = ActionError(
                    title: String(localized: "Couldn’t Remove \(widget.displayName)"),
                    message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                )
            }
        }
    }

    private func duplicate(_ widget: LoadedWidget) {
        let name = duplicateName
        duplicateName = ""
        duplicateTarget = nil
        do {
            selection = try runtime.duplicateWidget(id: widget.id, label: name)
            ToastCenter.shared.show(String(localized: "Made a copy of \(widget.displayName)"), on: .hub)
        } catch {
            actionError = ActionError(
                title: String(localized: "Couldn’t Duplicate \(widget.displayName)"),
                message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            )
        }
    }
}

/// A chip's second line: what the widget shows in the menu bar right now,
/// "Turned off" when it is switched off, or nothing. Observes the widget's own card
/// model, so the board follows refreshes as the popup does (the runtime does
/// not publish them).
private struct ShelfChipSubtitle: View {
    @ObservedObject var model: WidgetCardModel
    let disabled: Bool

    var body: some View {
        if disabled {
            Text("Turned off")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let reading = model.snapshot.statusLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
                  // A lone "—" is a placeholder, not a reading.
                  reading.contains(where: { $0.isLetter || $0.isNumber }) {
            Text(reading)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

/// The board's pages in as many columns as fit, each page going to the next
/// column in turn (page order reads left to right, then down) and stacking
/// right under the page above it, so a short page leaves no gap below it.
private struct ShelfLanesLayout: Layout {
    let columnWidth: CGFloat
    let spacing: CGFloat

    private func columns(for width: CGFloat?, count: Int) -> Int {
        guard let width, width.isFinite else { return max(count, 1) }
        let fit = Int((width + spacing) / (columnWidth + spacing))
        return min(max(fit, 1), max(count, 1))
    }

    /// Each page's origin, and the board's size.
    private func arrange(_ width: CGFloat?, _ subviews: Subviews) -> (origins: [CGPoint], size: CGSize) {
        let count = columns(for: width, count: subviews.count)
        var heights = Array(repeating: CGFloat(0), count: count)
        var origins: [CGPoint] = []
        for (index, subview) in subviews.enumerated() {
            let column = index % count
            let height = subview.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
            let y = heights[column] == 0 ? 0 : heights[column] + spacing
            origins.append(CGPoint(x: CGFloat(column) * (columnWidth + spacing), y: y))
            heights[column] = y + height
        }
        let used = min(count, subviews.count)
        let width = CGFloat(used) * columnWidth + CGFloat(max(used - 1, 0)) * spacing
        return (origins, CGSize(width: width, height: heights.max() ?? 0))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let origins = arrange(bounds.width, subviews).origins
        for (subview, origin) in zip(subviews, origins) {
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(width: columnWidth, height: nil)
            )
        }
    }
}

/// Where the arrow keys take the choice on the shelf board: up and down
/// within a page, left and right to the next page with widgets, at the same
/// row or its last. With nothing chosen, any arrow chooses the first widget.
enum ShelfNavigation {
    static func next(from selection: String?, in pages: [[String]], dx: Int, dy: Int) -> String? {
        guard let column = selection.flatMap({ id in pages.firstIndex { $0.contains(id) } }),
              let row = pages[column].firstIndex(of: selection!) else {
            return pages.first { !$0.isEmpty }?.first
        }
        if dy != 0 {
            let target = min(max(row + dy, 0), pages[column].count - 1)
            return pages[column][target]
        }
        var next = column + dx
        while pages.indices.contains(next) {
            if !pages[next].isEmpty { return pages[next][min(row, pages[next].count - 1)] }
            next += dx
        }
        return selection
    }
}

