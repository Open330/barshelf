import AppKit
import MenubucketCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Search (⌘F)

/// One flattened, actionable row of the search index.
struct SearchHit: Identifiable {
    let id: String
    let widgetID: String
    let widgetName: String
    let pageIndex: Int
    let text: String
    var action: NodeAction?
}

/// Unified search over widget names and the text nodes of each widget's
/// current snapshot. Selecting a hit reveals its card on the correct page and
/// scrolls it into view; hits carrying a node action execute it directly.
struct SearchOverlay: View {
    @ObservedObject var runtime: WidgetRuntime
    @ObservedObject var pager: PagerState
    @Binding var isPresented: Bool
    @State private var query = ""
    @State private var selection = 0
    /// True while an input method (Korean, Japanese, …) has uncommitted text.
    @State private var isComposing = false
    /// Focus stays in the field, so VoiceOver would otherwise hear neither the
    /// result count nor which row ↑/↓ selected.
    @State private var announcements: SearchAnnouncements
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The popup's text size: search is chrome, and grows with it.
    @Environment(\.cardTextSize) private var textSize
    private var scale: CGFloat { Typography.chromeScale(textSize) }

    init(
        runtime: WidgetRuntime,
        pager: PagerState,
        isPresented: Binding<Bool>,
        announcer: AccessibilityAnnouncing? = nil
    ) {
        self.runtime = runtime
        self.pager = pager
        _isPresented = isPresented
        _announcements = State(initialValue: SearchAnnouncements(
            announcer: announcer ?? AccessibilityAnnouncer.shared
        ))
    }

    var body: some View {
        let hits = self.hits
        return VStack(spacing: 0) {
            HStack(spacing: Spacing.stack) {
                // AppKit-backed field: native ⌘A/⌘C/⌘V/⌘X via the field editor
                // (a .accessory menu-bar app in an NSPopover has no Edit menu, so a
                // plain SwiftUI TextField can't route those), plus autofocus and a
                // built-in search icon + clear button.
                SearchField(text: $query,
                            placeholder: String(localized: "Search widgets and items…"),
                            autofocus: true,
                            isComposing: $isComposing,
                            onSubmit: { execute(hits: hits) },
                            onCancel: { isPresented = false },
                            onMoveSelection: { moveSelection($0, hits: hits) },
                            fontSize: SearchField.fontSize * scale)
                    .frame(height: SearchField.height * scale)
                    .accessibilityLabel("Search widgets and items")
                Button {
                    isPresented = false
                } label: {
                    KeyCap("esc")
                }
                .buttonStyle(.plain)
                .hoverHint("Close", alignment: .trailing)
                // Not while an input method is composing: there Escape
                // cancels the composition, not the search.
                .keyboardShortcut(isComposing ? nil : .cancelAction)
                .accessibilityLabel("Close search")
            }
            .padding(.leading, Spacing.s - Spacing.hair)
            .padding(.trailing, Spacing.stack)
            .frame(height: ControlMetrics.height * scale)
            .background(Capsule().fill(Fill.hover))
            .padding(Spacing.stack)
            if hits.isEmpty {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                EmptyStateView(
                    symbol: "magnifyingglass",
                    title: trimmed.isEmpty ? String(localized: "Type to search") : String(localized: "No matches")
                ) {
                    // Nothing installed matches: the next place to look is
                    // the Gallery, already searching for the same words.
                    if !trimmed.isEmpty {
                        Button {
                            Task { @MainActor in HubWindowController.shared.showGallery(search: trimmed) }
                        } label: {
                            Label(String(localized: "Search the Gallery for “\(trimmed)”",
                                         comment: "Popup search with no results: look among widgets not installed"),
                                  systemImage: "square.grid.2x2")
                                .lineLimit(1)
                        }
                        .buttonStyle(.glass(.secondary))
                        .controlSize(.small)
                    }
                }
                .padding(.bottom, Spacing.xs)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: Spacing.hair) {
                            ForEach(Array(hits.enumerated()), id: \.element.id) { index, hit in
                                resultRow(index: index, hit: hit, hits: hits)
                                    .id(hit.id)
                            }
                        }
                        .padding([.horizontal, .bottom], Spacing.stack)
                    }
                    .frame(maxHeight: 220)
                    .onChange(of: selection) { _, newValue in
                        guard hits.indices.contains(newValue) else { return }
                        withAnimation(Motion.respecting(reduceMotion, Motion.quick)) {
                            proxy.scrollTo(hits[newValue].id, anchor: .center)
                        }
                    }
                }
            }
        }
        // A modal sheet over the shelf, opaque: through glass the page title
        // under it showed through its text at larger sizes, and the glass's
        // adaptive ink turned "Type to search" dark on a dark popup.
        .clipShape(RoundedRectangle(cornerRadius: Radius.surface, style: .continuous))
        .glassSurface(RoundedRectangle(cornerRadius: Radius.surface, style: .continuous), opaque: true)
        // RootView hides and disables the shelf under this overlay. Keeping the
        // search surface as one contained accessibility region prevents its
        // result rows from being interleaved with background controls.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Widget search")
        .onChange(of: query) {
            selection = 0
            announceResults()
        }
        .onChange(of: isComposing) { announceResults() }
        .onDisappear { announcements.cancelAll() }
        // ↑/↓ move the highlighted result and ⏎ activates it: the search
        // field's delegate turns them into moveUp/moveDown/insertNewline.
    }

    /// The widget's tile, the matched text and where it lives. The selected
    /// row is filled with the accent and shows the key that opens it.
    private func resultRow(index: Int, hit: SearchHit, hits: [SearchHit]) -> some View {
        let selected = index == selection
        return Button {
            selection = index
            execute(hits: hits)
        } label: {
            HStack(spacing: Spacing.xs) {
                if let widget = runtime.widgets.first(where: { $0.id == hit.widgetID }) {
                    WidgetMark(widget: widget, runtime: runtime, size: Self.tileSize * scale)
                } else {
                    Color.clear.frame(width: Self.tileSize * scale, height: Self.tileSize * scale)
                }
                Text(hit.text)
                    .chromeFont(.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Spacing.xs)
                Text(hit.widgetName)
                    .chromeFont(.caption)
                    .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(Fill.keyCapInButton)) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                if selected {
                    Text(verbatim: "↵")
                        .chromeFont(.caption, weight: .semibold)
                        .opacity(Fill.keyCapInButton)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, Spacing.xs)
            .frame(height: Self.rowHeight * scale)
            .background(
                RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous)
                    .fill(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(hit.text), \(hit.widgetName)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private static let tileSize: CGFloat = 20
    private static let rowHeight: CGFloat = 34
    private static let rowRadius = Radius.nested(in: Radius.surface, inset: Spacing.stack)

    private func moveSelection(_ delta: Int, hits: [SearchHit]) {
        guard !hits.isEmpty else { return }
        let target = min(max(selection + delta, 0), hits.count - 1)
        guard target != selection else { return }
        selection = target
        let hit = hits[target]
        announcements.selectionMoved(AccessibilityMessages.searchSelection(
            text: hit.text, widgetName: hit.widgetName, index: target, count: hits.count
        ))
    }

    /// The count and the row Return would now activate (the first, since a
    /// new query resets the selection). Nothing for an empty query.
    private func announceResults() {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            announcements.resultsChanged(nil, isComposing: isComposing)
            return
        }
        let hits = self.hits
        announcements.resultsChanged(AccessibilityMessages.searchResults(
            count: hits.count,
            firstText: hits.first?.text,
            firstWidgetName: hits.first?.widgetName
        ), isComposing: isComposing)
    }

    private var hits: [SearchHit] {
        Self.searchHits(query: query, pages: runtime.pages, snapshots: runtime.snapshots)
    }

    static func searchHits(
        query: String, pages: [WidgetPage], snapshots: [String: WidgetSnapshot]
    ) -> [SearchHit] {
        let needle = SearchMatcher(query)
        guard !needle.isEmpty else { return [] }
        var results: [SearchHit] = []
        // A reading shown twice (a list and its summary) is one result.
        var seen: [String: SeenText] = [:]
        for (pageIndex, page) in pages.enumerated() {
            for widget in page.widgets {
                let name = widget.displayName
                // The name in every language the widget carries, so "시스템"
                // finds System while BarShelf is shown in English.
                let names: [String?] = [name, widget.manifest.name]
                    + (widget.manifest.localizations?.allTranslations(of: widget.manifest.name) ?? [])
                let nameMatches = needle.matches(any: names)
                if nameMatches {
                    results.append(SearchHit(
                        id: "widget-\(widget.id)", widgetID: widget.id,
                        widgetName: name, pageIndex: pageIndex,
                        text: name, action: nil
                    ))
                }
                if let tree = snapshots[widget.id]?.viewTree {
                    collect(node: tree, needle: needle, widget: widget, names: names, nameMatches: nameMatches,
                            pageIndex: pageIndex, seen: &seen, into: &results)
                }
            }
        }
        return Array(results.prefix(30))
    }

    /// A text already found: its place in the results and what pressing it
    /// on the card does.
    private struct SeenText {
        let index: Int
        let action: NodeAction?
    }

    private static func collect(
        node: UINode, needle: SearchMatcher, widget: LoadedWidget, names: [String?], nameMatches: Bool,
        pageIndex: Int, seen: inout [String: SeenText], into results: inout [SearchHit]
    ) {
        // Not on the card, so nothing in it is a result.
        if node.hidden == true { return }
        // A button's title is found too, but Return only shows a button that
        // runs something; pressing it stays a click. A button may carry its
        // title in `text`.
        let safeAction = node.action.flatMap { $0.copiesOrOpens ? $0 : nil }
        let shown = [(node.text, node.type == "button" ? safeAction : node.action)]
            + [node.title, node.subtitle, node.label].map { ($0, safeAction) }
        for case let (text?, action) in shown
        where needle.matches(text) || (!nameMatches && needle.matches(any: [text] + names)) {
            let key = "\(widget.id)\u{0}\(text)"
            if let first = seen[key] {
                // "Open" on every row is one result, which cannot know the
                // row meant: it shows the widget and does nothing more.
                if let own = node.action, own != first.action { results[first.index].action = nil }
                continue
            }
            seen[key] = SeenText(index: results.count, action: node.action)
            results.append(SearchHit(
                id: "\(widget.id)-\(node.id ?? text)-\(results.count)",
                widgetID: widget.id, widgetName: widget.displayName,
                pageIndex: pageIndex, text: text, action: action
            ))
        }
        for child in (node.children ?? []) + (node.items ?? []) + [node.child?.node].compactMap({ $0 }) {
            collect(node: child, needle: needle, widget: widget, names: names, nameMatches: nameMatches,
                    pageIndex: pageIndex, seen: &seen, into: &results)
        }
    }

    private func execute(hits: [SearchHit]) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if hits.isEmpty, !trimmed.isEmpty {
            // ⏎ with nothing found does what the one button offers.
            Task { @MainActor in HubWindowController.shared.showGallery(search: trimmed) }
            isPresented = false
            return
        }
        guard hits.indices.contains(selection) else { return }
        let hit = hits[selection]
        // Go through the runtime so RootView can both select the page and
        // scroll/flash the card. This also makes repeated selections of the
        // same result observable as separate reveal requests.
        runtime.reveal(widgetID: hit.widgetID)
        if let action = hit.action {
            ActionRouter.perform(action, widgetID: hit.widgetID, runtime: runtime)
        }
        isPresented = false
    }
}

/// What search says to VoiceOver, and when.
///
/// The results shown are announced once typing pauses. While an input method
/// holds uncommitted text the pause must be longer: Korean keeps the last
/// syllable marked until the next key, so a query can rest mid-composition
/// indefinitely — it must still be announced, but not on every jamo. Each
/// keystroke restarts the wait, so a burst says only its last state.
@MainActor
final class SearchAnnouncements {
    private let settled: AnnouncementDebouncer
    private let composing: AnnouncementDebouncer
    private let selection: AnnouncementDebouncer

    init(
        announcer: AccessibilityAnnouncing,
        settledDelay: Duration = .milliseconds(500),
        composingDelay: Duration = .milliseconds(1200),
        selectionDelay: Duration = .milliseconds(150)
    ) {
        settled = AnnouncementDebouncer(announcer: announcer, delay: settledDelay)
        composing = AnnouncementDebouncer(announcer: announcer, delay: composingDelay)
        selection = AnnouncementDebouncer(announcer: announcer, delay: selectionDelay)
    }

    /// The results changed. `message` is nil for an empty query: nothing to say.
    func resultsChanged(_ message: String?, isComposing: Bool) {
        selection.cancel()
        settled.cancel()
        composing.cancel()
        guard let message else { return }
        (isComposing ? composing : settled).schedule(message)
    }

    /// ↑/↓ chose another row. A pending count would describe the first row.
    func selectionMoved(_ message: String) {
        settled.cancel()
        composing.cancel()
        selection.schedule(message)
    }

    func cancelAll() {
        settled.cancel()
        composing.cancel()
        selection.cancel()
    }
}

/// `NSSearchField` that guarantees the standard editing shortcuts even when the
/// popover isn't the key window and the (`.accessory`) app has no Edit menu —
/// the usual reason ⌘A/⌘C/⌘V do nothing in a menu-bar app's text fields.
final class KeyEquivSearchField: NSSearchField {
    var onWindowAvailable: ((KeyEquivSearchField) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindowAvailable?(self) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard mods == .command, let ch = event.charactersIgnoringModifiers,
              let editor = currentEditor() else {
            return super.performKeyEquivalent(with: event)
        }
        switch ch {
        case "a": editor.selectAll(nil); return true
        case "c": editor.copy(nil); return true
        case "v": editor.paste(nil); return true
        case "x": editor.cut(nil); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }
}

/// SwiftUI wrapper around `NSSearchField`: native selection/clipboard behavior,
/// a built-in magnifier + clear button, and autofocus when it appears.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = String(localized: "Search")
    var autofocus: Bool = false
    /// Each change puts the cursor in the field (⌘F where a page binds it).
    var focusRequest: Int = 0
    /// Set while the field editor holds marked (uncommitted IME) text.
    var isComposing: Binding<Bool>?
    var onSubmit: () -> Void = {}
    var onCancel: () -> Void = {}
    var onMoveSelection: ((Int) -> Void)?
    /// Points; the popup's search passes its chrome size.
    var fontSize: CGFloat = SearchField.fontSize

    static let fontSize: CGFloat = 13
    static let height: CGFloat = 22

    func makeNSView(context: Context) -> NSSearchField {
        let field = KeyEquivSearchField()
        field.delegate = context.coordinator
        field.onWindowAvailable = { [weak coordinator = context.coordinator] field in
            coordinator?.focusIfNeeded(field)
        }
        field.placeholderAttributedString = Self.placeholderText(placeholder, fontSize: fontSize)
        // Preserve AppKit's standard focus ring. Search is opened by ⌘F, so a
        // clear keyboard-focus cue is more useful than blending into the
        // popover chrome.
        field.focusRingType = .default
        field.sendsWholeSearchString = false
        field.font = .systemFont(ofSize: fontSize)
        Self.scaleMagnifier(of: field, to: fontSize)
        field.isEnabled = context.environment.isEnabled
        return field
    }

    /// The placeholder, ending in "…" when the field is narrower than it
    /// ("Find a shortcu" before).
    static func placeholderText(_ placeholder: String, fontSize: CGFloat) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: placeholder, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: NSColor.placeholderTextColor,
            .paragraphStyle: style,
        ])
    }

    /// The magnifier, the clear button and the field's insets, beside the
    /// placeholder's own width.
    static let chromeWidth: CGFloat = 44

    /// The narrowest the field shows all of `placeholder`.
    static func minimumWidth(placeholder: String, fontSize: CGFloat = SearchField.fontSize) -> CGFloat {
        let text = (placeholder as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: fontSize)])
        return (text.width + chromeWidth).rounded(.up)
    }

    /// At a larger text size the built-in magnifier grows with the text;
    /// at the standard size AppKit's own is left alone.
    private static func scaleMagnifier(of field: NSSearchField, to fontSize: CGFloat) {
        guard fontSize > SearchField.fontSize,
              let button = (field.cell as? NSSearchFieldCell)?.searchButtonCell,
              let symbol = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: fontSize, weight: .regular)) else { return }
        symbol.isTemplate = true
        button.image = symbol
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        // SwiftUI retains coordinators between updates. Refresh the callbacks
        // so Enter/arrow keys use the current query, results, and selection.
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        let fontChanged = field.font?.pointSize != fontSize
        if fontChanged {
            field.font = .systemFont(ofSize: fontSize)
            Self.scaleMagnifier(of: field, to: fontSize)
        }
        if fontChanged || field.placeholderAttributedString?.string != placeholder {
            field.placeholderAttributedString = Self.placeholderText(placeholder, fontSize: fontSize)
        }
        // SwiftUI's disabled environment does not automatically disable an
        // AppKit-backed field. Mirror it so an offscreen/blocked widget search
        // cannot stay in the native keyboard focus chain.
        field.isEnabled = context.environment.isEnabled
        context.coordinator.focusIfNeeded(field)
        if focusRequest != context.coordinator.lastFocusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            if field.isEnabled { field.window?.makeFirstResponder(field) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField
        var didFocus = false
        var lastFocusRequest: Int
        init(_ parent: SearchField) {
            self.parent = parent
            lastFocusRequest = parent.focusRequest
        }

        func focusIfNeeded(_ field: NSSearchField) {
            guard parent.autofocus, !didFocus, field.isEnabled,
                  let window = field.window else { return }
            // Attachment can happen after updateNSView; retry on attachment,
            // and re-check before a queued focus request touches a new modal.
            DispatchQueue.main.async { [weak self, weak field, weak window] in
                guard let self, let field, let window,
                      self.parent.autofocus, !self.didFocus, field.isEnabled,
                      field.window === window else { return }
                self.didFocus = window.makeFirstResponder(field)
            }
        }

        func controlTextDidChange(_ note: Notification) {
            guard let f = note.object as? NSSearchField else { return }
            if let isComposing = parent.isComposing {
                let composing = (f.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
                if isComposing.wrappedValue != composing { isComposing.wrappedValue = composing }
            }
            parent.text = f.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView,
                     doCommandBy selector: Selector) -> Bool {
            // Uncommitted input-method text: Return, Escape and the arrows
            // belong to the input method (commit, cancel, choose), not to
            // search. Search sees them again once the text is committed.
            if textView.hasMarkedText() { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit(); return true
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel(); return true
            case #selector(NSResponder.moveUp(_:)):
                guard let move = parent.onMoveSelection else { return false }
                move(-1)
                return true
            case #selector(NSResponder.moveDown(_:)):
                guard let move = parent.onMoveSelection else { return false }
                move(1)
                return true
            default: return false
            }
        }
    }
}
