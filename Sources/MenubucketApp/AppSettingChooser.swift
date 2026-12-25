import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// An app on this Mac, as a chooser lists it: its bundle ID (what is
/// stored), its name as Finder shows it, and its icon at menu size.
struct ChoosableApp: Identifiable, Equatable, @unchecked Sendable {
    let bundleID: String
    let name: String
    let url: URL
    /// Loaded once, with the entry, off the main thread.
    let icon: NSImage

    var id: String { bundleID }

    static func == (lhs: ChoosableApp, rhs: ChoosableApp) -> Bool {
        lhs.bundleID == rhs.bundleID && lhs.url == rhs.url
    }

    init?(url: URL, iconSize: CGFloat = 16) {
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return nil }
        self.bundleID = bundleID
        self.url = url
        self.name = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
        let icon = (NSWorkspace.shared.icon(forFile: url.path).copy() as? NSImage) ?? NSImage()
        icon.size = NSSize(width: iconSize, height: iconSize)
        self.icon = icon
    }

    /// The app a stored value names, found the way `openApp` finds it
    /// (`ActionRouter.applicationURL`): a bundle ID (what the chooser
    /// stores), a path to a bundle, or a bundle's file name ("Notes"),
    /// typed before there was a chooser. Nil when this Mac has no such app.
    static func resolve(_ value: String, iconSize: CGFloat = 16) -> ChoosableApp? {
        ActionRouter.applicationURL(for: value).flatMap { ChoosableApp(url: $0, iconSize: iconSize) }
    }

    /// The name of the app a stored value names, in the app's language
    /// ("메모" for Notes on a Korean Mac), without loading its icon: a row
    /// label that follows the chosen app. Nil when this Mac has no such app.
    /// Looked up once per value (a Launch Services query): a workflow's
    /// refresh asks for it on the main actor. A miss is not kept, so an app
    /// installed later is found.
    static func displayName(for value: String) -> String? {
        guard !value.isEmpty else { return nil }
        if let cached = displayNames.object(forKey: value as NSString) { return cached as String }
        guard let url = ActionRouter.applicationURL(for: value) else { return nil }
        let name = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
        displayNames.setObject(name as NSString, forKey: value as NSString)
        return name
    }

    // NSCache is thread-safe; the static is only read and written through its own API.
    nonisolated(unsafe) private static let displayNames = NSCache<NSString, NSString>()

    /// What a "Custom name" field shows for a stored label: nothing when the
    /// label only follows the app (unset, the manifest's default, or the
    /// app's own name, which choosing an app used to store).
    static func customName(stored: String?, defaultLabel: String?, appName: String?) -> String {
        let label = (stored ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label != defaultLabel, label != appName else { return "" }
        return label
    }

    /// What a typed custom name stores once it is committed (Return or
    /// leaving the field, never per keystroke, so typing "Safari Work" or
    /// composing "메모" is not cut short): nil, back to following the app,
    /// for nothing, the manifest's default or the app's own name.
    static func committedCustomName(_ text: String, defaultLabel: String?, appName: String?) -> String? {
        let name = customName(stored: text, defaultLabel: defaultLabel, appName: appName)
        return name.isEmpty ? nil : name
    }

    /// The folders apps live in, top level only (and Utilities).
    static let searchFolders: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        URL(fileURLWithPath: "/Applications/Utilities"),
        URL(fileURLWithPath: "/System/Applications"),
        URL(fileURLWithPath: "/System/Applications/Utilities"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]

    /// Every app in `folders`, one per bundle ID, sorted by name.
    static func installed(in folders: [URL] = searchFolders) -> [ChoosableApp] {
        var seen = Set<String>()
        var apps: [ChoosableApp] = []
        for folder in folders {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            )) ?? []
            for url in items where url.pathExtension == "app" {
                guard let app = ChoosableApp(url: url), seen.insert(app.bundleID).inserted else { continue }
                apps.append(app)
            }
        }
        return sorted(apps)
    }

    /// Open apps with a Dock icon, by name, without BarShelf itself.
    @MainActor
    static func running() -> [ChoosableApp] {
        var seen = Set<String>()
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { $0.bundleURL.flatMap { ChoosableApp(url: $0) } }
            .filter { seen.insert($0.bundleID).inserted }
        return sorted(apps)
    }

    private static func sorted(_ apps: [ChoosableApp]) -> [ChoosableApp] {
        apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// A text setting with `lookup: "app"`: the chosen app's icon and name, and
/// a pop-up to choose another (open apps first, then every installed app,
/// then any app through an open panel). Stores the app's bundle ID.
///
/// Nothing here runs per redraw: the stored value is resolved when it
/// changes, the installed apps are listed once, off the main thread, and
/// the open apps follow launches and quits.
struct AppSettingChooser: View {
    let title: String
    @Binding var value: String
    /// The row's own name for the app, when the widget has one (`labelKey`):
    /// empty follows the app. Offered under "Custom name", closed until set.
    /// Read as stored; written only when the field commits.
    var customName: Binding<String>?
    /// Called with the chosen app, after `value` is set, when it is another
    /// app than before (picking the same one again changes nothing).
    var onChoose: (ChoosableApp) -> Void = { _ in }

    /// The stored value as resolved, and the value it was resolved for:
    /// until they match, nothing is said about the app (no "not on this
    /// Mac" flash while the lookup runs).
    @State private var resolved: (value: String, app: ChoosableApp?)?
    @State private var installed: [ChoosableApp] = []
    @State private var running: [ChoosableApp] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            chooserRow
            if let customName {
                CustomNameField(title: title, placeholder: resolvedAppName ?? "", name: customName)
            }
        }
    }

    /// The chosen app's name, once looked up: the custom name's placeholder.
    private var resolvedAppName: String? {
        guard let resolved, resolved.value == value else { return nil }
        return resolved.app?.name
    }

    private var chooserRow: some View {
        LabeledContent(title) {
            HStack(spacing: Spacing.xs) {
                current
                Spacer(minLength: Spacing.xs)
                Menu("Choose…") {
                    if !running.isEmpty {
                        Section("Open Now") {
                            ForEach(running) { item(for: $0) }
                        }
                    }
                    if !installed.isEmpty {
                        Section("Applications") {
                            ForEach(installed) { item(for: $0) }
                        }
                    }
                    Divider()
                    Button("Choose App…", action: chooseFromFolder)
                }
                .menuStyle(.button)
                .fixedSize()
                .controlSize(.small)
                .accessibilityLabel("Choose \(title)")
            }
        }
        .task(id: value) {
            let value = value
            let app = await Task.detached(priority: .userInitiated) {
                ChoosableApp.resolve(value, iconSize: 20)
            }.value
            guard !Task.isCancelled else { return }
            resolved = (value, app)
        }
        .task {
            running = ChoosableApp.running()
            installed = await Task.detached(priority: .utility) { ChoosableApp.installed() }.value
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            running = ChoosableApp.running()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            running = ChoosableApp.running()
        }
    }

    @ViewBuilder
    private var current: some View {
        if let resolved, resolved.value == value {
            if let app = resolved.app {
                HStack(spacing: Spacing.xs) {
                    Image(nsImage: app.icon)
                        .accessibilityHidden(true)
                    Text(verbatim: app.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help(app.bundleID)
                .accessibilityElement(children: .combine)
            } else if value.isEmpty {
                Text("None").foregroundStyle(.secondary)
            } else {
                // A value this Mac has no app for (an app since removed):
                // said as stored, so the person sees what the row will try
                // to open.
                Label {
                    Text(verbatim: value).lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(systemName: "questionmark.app.dashed")
                }
                .foregroundStyle(.secondary)
                .help("This app isn’t on this Mac.")
            }
        } else {
            // Still looking it up (a few milliseconds): the row's height,
            // and nothing to read yet.
            Color.clear.frame(width: 1, height: 20).accessibilityHidden(true)
        }
    }

    private func item(for app: ChoosableApp) -> some View {
        Button {
            choose(app)
        } label: {
            Label {
                Text(verbatim: app.name)
            } icon: {
                Image(nsImage: app.icon)
            }
        }
    }

    private func choose(_ app: ChoosableApp) {
        guard app.bundleID != value else { return }
        value = app.bundleID
        onChoose(app)
    }

    private func chooseFromFolder() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let app = ChoosableApp(url: url) else { return }
        choose(app)
    }
}

/// A row label's optional "Custom name" (a setting's `labelKey`), under
/// the app, folder or website the label otherwise follows: closed while
/// empty, its placeholder the name it follows. Read as stored; written
/// only when the field commits (Return, leaving it, closing settings), so
/// typing "Safari Work" or composing "메모" is not cut short.
struct CustomNameField: View {
    let title: String
    let placeholder: String
    @Binding var name: String
    @State private var expanded = false
    /// The name as typed, kept here while the field is edited.
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        DisclosureGroup("Custom name", isExpanded: $expanded) {
            TextField(placeholder, text: $draft)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(commit)
                .accessibilityLabel("Custom name for \(title)")
                .padding(.top, Spacing.xxs)
        }
        .font(.callout)
        .onAppear { show(name) }
        // Another widget's settings, or the name reset by a new choice.
        .onChange(of: name) { _, stored in
            if !focused { show(stored) }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { commit() }
        }
        .onDisappear(perform: commit)
        .onReceive(NotificationCenter.default.publisher(for: .commitTypedText)) { _ in commit() }
    }

    private func show(_ stored: String) {
        draft = stored
        expanded = !stored.isEmpty
    }

    /// Writes the typed name, then shows it as stored (empty when it only
    /// repeats the name the label follows).
    private func commit() {
        guard draft != name else { return }
        name = draft
        draft = name
    }
}
