import AppKit
import ApplicationServices
import BarShelfAutomation
import Combine
import SwiftUI

/// A small floating panel for allowing BarShelf in System Settings ▸ Privacy &
/// Security ▸ Accessibility: BarShelf's icon to drag into the list, the
/// settings page opened beside it, and the state watched until macOS allows
/// it. From macOS 27.3 that page takes no dropped app, and the person also
/// picks the apps BarShelf may control: the panel lists those steps instead of
/// the icon, and opens the page again to add more.
///
/// Nothing is granted or prompted for automatically; the person does the one
/// thing only they can do, and the panel says when it worked.
///
/// Opened from Automation settings, by `barshelf://accessibility`, or by
/// `barshelf accessibility` — so another Mac can be brought to this point
/// remotely, leaving only the drag.
@MainActor
final class AccessibilityHelper: ObservableObject {
    static let shared = AccessibilityHelper()

    @Published private(set) var isTrusted: Bool
    /// Key remapping needs more than chosen apps from macOS 27.3.
    @Published private(set) var allowsRemapping: Bool

    private var panel: NSPanel?
    private var timer: Timer?
    private var onChange: ((Bool) -> Void)?
    /// The permission `onChange` last heard of; it starts out as not allowed.
    private var reported = false
    private let readTrusted: () -> Bool
    private let readRemapping: () -> Bool

    /// The checks are parameters so tests can turn the permission on and off.
    init(isTrusted: @escaping () -> Bool = { AXIsProcessTrusted() },
         allowsRemapping: @escaping () -> Bool = { AppControl.allowsRemapping }) {
        readTrusted = isTrusted
        readRemapping = allowsRemapping
        self.isTrusted = isTrusted()
        self.allowsRemapping = allowsRemapping()
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    /// Shows the panel and opens Accessibility settings next to it.
    /// `onChange` runs with true when macOS allows BarShelf, at once if it
    /// already does, and then on every change while the panel is open.
    func show(onChange: ((Bool) -> Void)? = nil) {
        isTrusted = readTrusted()
        if panel == nil { panel = makePanel() }
        place()
        NSApp.activate()
        panel?.makeKeyAndOrderFront(nil)
        // Allowed for one app is not allowed for all: more can be added.
        if !isTrusted || AppControl.isPerApp { NSWorkspace.shared.open(Self.settingsURL) }
        startWatching(onChange: onChange)
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func openSettings() {
        NSWorkspace.shared.open(Self.settingsURL)
    }

    var isWatching: Bool { timer != nil }

    func startWatching(onChange: ((Bool) -> Void)? = nil) {
        self.onChange = onChange
        reported = false
        timer?.invalidate()
        // macOS sends no notice when the switch flips; a cheap check each
        // second while the panel is up is how anyone finds out.
        // `assumeIsolated` holds because the timer is scheduled on the main
        // run loop (this method is main-actor), so it fires on the main thread.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        check()
    }

    func check() {
        let trusted = readTrusted()
        let remapping = readRemapping()
        if remapping != allowsRemapping { allowsRemapping = remapping }
        if trusted != isTrusted { isTrusted = trusted }
        // Keep looking for as long as the panel is up: the person can take
        // the permission away again in the list beside it.
        guard trusted != reported else { return }
        reported = trusted
        onChange?(trusted)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered, defer: false
        )
        panel.title = String(localized: "Allow BarShelf")
        // Above System Settings, so the icon can be dragged straight into it.
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let hosting = NSHostingView(rootView: AccessibilityHelperView(helper: self).wordBreakingTypesetting())
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        // `assumeIsolated` holds because the observer is delivered on the
        // main queue.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.timer?.invalidate()
                self?.timer = nil
            }
        }
        // The steps are longer than "allowed": a panel that grows downwards
        // must not end up with its buttons under the Dock.
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepOnScreen() }
        }
        return panel
    }

    private func keepOnScreen() {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        let origin = Self.origin(keeping: panel.frame, inside: screen.visibleFrame)
        if origin != panel.frame.origin { panel.setFrameOrigin(origin) }
    }

    /// Where the panel goes so that all of it can be seen; the top wins when
    /// it is taller than the screen.
    static func origin(keeping frame: NSRect, inside visible: NSRect) -> NSPoint {
        NSPoint(x: max(visible.minX, min(frame.minX, visible.maxX - frame.width)),
                y: min(visible.maxY - frame.height, max(frame.minY, visible.minY)))
    }

    /// Bottom right of the screen, clear of where System Settings opens.
    private func place() {
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let size = panel.frame.size
        let visible = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: visible.maxX - size.width - 24, y: visible.minY + 24))
    }
}

struct AccessibilityHelperView: View {
    @ObservedObject var helper: AccessibilityHelper
    var perApp = AppControl.isPerApp

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if helper.isTrusted {
                Label(perApp ? String(localized: "macOS allows BarShelf.") : String(localized: "BarShelf is allowed in Accessibility."), systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(StatusTone.success.color)
                if helper.allowsRemapping {
                    Text("Keyboard shortcuts and key remapping can run now.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Keyboard shortcuts can run now.")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Moving and focusing windows works in the apps set to Always. To add or change one, click ⓘ next to BarShelf in the list.")
                        Text(AutomationSettingsView.remappingOffMessage)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if perApp { Button("Open Settings") { helper.openSettings() } }
                    Spacer()
                    Button("Done") { helper.close() }
                        .keyboardShortcut(.defaultAction)
                }
            } else if perApp {
                Text("Choose the apps BarShelf may control")
                    .font(.headline)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("1. In the list that opened, click + and choose BarShelf.")
                    Text("2. Click Choose Apps, then + to add the apps whose windows you want to move or focus.")
                    Text("3. Change Ask First to Always next to each app, then click Done.")
                    Group {
                        Text("The page is \(AppControl.settingsPath(perApp: true)). BarShelf is allowed only once at least one app is added.")
                        Text("Already in the list? Click ⓘ next to BarShelf to add apps. If it is still not allowed, remove it with − and add it again.")
                        Text("Key remapping does not work with chosen apps. It needs Override System Protections in step 2, which lets BarShelf read and control everything on this Mac.")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Spacing.xs) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for macOS to allow BarShelf…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Open Settings") { helper.openSettings() }
                    Button("Show in Finder") { helper.revealInFinder() }
                    Spacer()
                }
                .controlSize(.small)
            } else {
                Text("Drag BarShelf into the Accessibility list")
                    .font(.headline)
                HStack(alignment: .center, spacing: Spacing.m) {
                    AppDragIcon(url: Bundle.main.bundleURL)
                        .frame(width: 64, height: 64)
                        .help("Drag this into the list in System Settings")
                        .accessibilityLabel(Text("BarShelf app icon, drag into the Accessibility list"))
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("System Settings ▸ Privacy & Security ▸ Accessibility is open. Drag this icon into its list, then turn BarShelf on.")
                        Text("Already listed? Just turn its switch on. Listed and on, but still not allowed? Select it, remove it with −, and drag it in again.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: Spacing.xs) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for macOS to allow BarShelf…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Open Accessibility Settings") { helper.openSettings() }
                    Button("Show in Finder") { helper.revealInFinder() }
                    Spacer()
                }
                .controlSize(.small)
            }
        }
        .padding(Spacing.m)
        .frame(width: 400)
    }
}

/// The app's icon as a drag source carrying its file URL — what the
/// Accessibility list accepts when an app is dropped onto it.
private struct AppDragIcon: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> DraggableIconView {
        let view = DraggableIconView()
        view.url = url
        view.image = NSWorkspace.shared.icon(forFile: url.path)
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }

    func updateNSView(_ view: DraggableIconView, context: Context) {
        view.url = url
    }

    final class DraggableIconView: NSImageView, NSDraggingSource {
        var url: URL?

        override func mouseDown(with event: NSEvent) {
            guard let url else { return }
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(bounds, contents: image)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        func draggingSession(_ session: NSDraggingSession,
                             sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }
    }
}
