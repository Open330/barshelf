import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct ShelfEditingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while the shelf is in edit mode (`PagerState.isEditing`): cards
    /// show their drag handle, width and remove controls, and their content
    /// stops taking clicks so a drag never presses a widget's button.
    var shelfIsEditing: Bool {
        get { self[ShelfEditingKey.self] }
        set { self[ShelfEditingKey.self] = newValue }
    }
}

/// Where a card is drawn, which decides which of its controls make sense.
enum CardPlacement {
    /// On a shelf page: every control, including reorder and page moves.
    case shelf
    /// Alone, from its own menu bar item: nothing about pages or pins.
    case single
    /// In the card a menu bar item opens, which draws the header, the
    /// controls and the widget's reading itself (`MenuBarWidgetPopover`).
    case menuBar
}

/// Pinning rules. The pinned strip above the pages has room for two compact
/// cards; a third would push the pages themselves off the popup.
enum PinnedShelf {
    static let capacity = 2

    /// Pinned widgets that are actually shown: enabled, in pin order, capped.
    static func displayedIDs(pinned: [String], enabledIDs: Set<String>) -> [String] {
        Array(pinned.filter(enabledIDs.contains).prefix(capacity))
    }

    /// Pinned and enabled, beyond the cap. Only reachable through older
    /// preferences or a duplicated pinned widget, since Pin is disabled at
    /// the cap — but those exist, so they are still accounted for.
    static func overflowIDs(pinned: [String], enabledIDs: Set<String>) -> [String] {
        Array(pinned.filter(enabledIDs.contains).dropFirst(capacity))
    }

    /// Whether `id` can be pinned right now (always true for an unpin).
    static func canPin(_ id: String, pinned: [String], enabledIDs: Set<String>) -> Bool {
        pinned.contains(id) || pinned.filter(enabledIDs.contains).count < capacity
    }
}

extension WidgetRuntime {
    /// Ids of widgets currently on a page (enabled).
    var enabledWidgetIDs: Set<String> {
        Set(widgets.filter { !prefs.isDisabled($0.id) }.map(\.id))
    }

    func canPin(_ id: String) -> Bool {
        PinnedShelf.canPin(id, pinned: prefs.pinned, enabledIDs: enabledWidgetIDs)
    }
}

/// The pasteboard type a dragged card carries: its widget id as plain text,
/// which is what card and page-dot drop targets read.
enum CardDrag {
    static let types: [UTType] = [.plainText]

    /// Called as a drag starts (SwiftUI asks for the item then).
    static func provider(for widgetID: String) -> NSItemProvider {
        MainActor.assumeIsolated { CardDragSession.shared.begin() }
        return NSItemProvider(object: widgetID as NSString)
    }

    /// Reads the dragged widget id and hands it over on the main queue.
    static func receive(_ providers: [NSItemProvider], perform: @escaping @MainActor @Sendable (String) -> Void) -> Bool {
        MainActor.assumeIsolated { CardDragSession.shared.end() }
        guard let provider = providers.first else { return false }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let id = object as? String else { return }
            DispatchQueue.main.async { perform(id) }
        }
        return true
    }
}

/// Whether a card is being dragged. AppKit tells a drop target, not the
/// source, when a drag ends, and a drag dropped outside or cancelled tells
/// no one: so the end is a drop, or the mouse button found up again.
@MainActor
final class CardDragSession: ObservableObject {
    static let shared = CardDragSession()

    @Published private(set) var isActive = false
    private var timer: Timer?
    /// Reads the mouse button; replaced in tests.
    var buttonIsDown: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

    func begin() {
        isActive = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    /// Ends the drag once the button is up.
    func check() {
        if !buttonIsDown() { end() }
    }

    func end() {
        timer?.invalidate()
        timer = nil
        isActive = false
    }
}
