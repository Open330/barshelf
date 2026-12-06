import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// An app on this Mac, as a chooser lists it.
struct ChoosableApp: Identifiable, Equatable {
    let bundleID: String
    let name: String
    let url: URL

    var id: String { bundleID }

    init?(url: URL) {
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return nil }
        self.bundleID = bundleID
        self.url = url
        self.name = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
    }

    /// The app a stored value names: a bundle ID (what the chooser stores),
    /// an `.app` path, or an app's name (typed before there was a chooser).
    /// Nil when this Mac has no such app.
    static func resolve(_ value: String, among apps: [ChoosableApp] = []) -> ChoosableApp? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("/") {
            let path = (trimmed as NSString).expandingTildeInPath
            return FileManager.default.fileExists(atPath: path) ? ChoosableApp(url: URL(fileURLWithPath: path)) : nil
        }
        if let match = apps.first(where: { $0.bundleID.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return match
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmed) {
            return ChoosableApp(url: url)
        }
        let name = (trimmed as NSString).deletingPathExtension
        return apps.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// The folders apps live in, top level only (and Utilities).
    static let searchFolders: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        URL(fileURLWithPath: "/Applications/Utilities"),
        URL(fileURLWithPath: "/System/Applications"),
        URL(fileURLWithPath: "/System/Applications/Utilities"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]

    /// Every app in `searchFolders`, one per bundle ID, sorted by name.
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
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// A text setting with `lookup: "app"`: the chosen app's icon and name, and
/// a pop-up to choose another (open apps first, then every installed app,
/// then the Applications folder). Stores the app's bundle ID; writes its
/// name to `labelKey`'s setting when the manifest names one.
struct AppSettingChooser: View {
    let title: String
    @Binding var value: String
    /// Called with the chosen app, after `value` is set.
    var onChoose: (ChoosableApp) -> Void = { _ in }

    @State private var installed: [ChoosableApp] = []

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: Spacing.xs) {
                current
                Spacer(minLength: Spacing.xs)
                Menu("Choose…") {
                    let running = runningApps
                    if !running.isEmpty {
                        Section("Open Now") {
                            ForEach(running) { item(for: $0) }
                        }
                    }
                    Section("Applications") {
                        ForEach(installed) { item(for: $0) }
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
        .task {
            installed = await Task.detached(priority: .userInitiated) { ChoosableApp.installed() }.value
        }
    }

    @ViewBuilder
    private var current: some View {
        if let app = ChoosableApp.resolve(value, among: installed) {
            HStack(spacing: Spacing.xs) {
                Image(nsImage: Self.icon(for: app, size: 20))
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
            // A value this Mac has no app for (an app since removed): said
            // as stored, so the person sees what the row will try to open.
            Label {
                Text(verbatim: value).lineLimit(1).truncationMode(.middle)
            } icon: {
                Image(systemName: "questionmark.app.dashed")
            }
            .foregroundStyle(.secondary)
            .help("This app isn’t on this Mac.")
        }
    }

    private func item(for app: ChoosableApp) -> some View {
        Button {
            choose(app)
        } label: {
            Label {
                Text(verbatim: app.name)
            } icon: {
                Image(nsImage: Self.icon(for: app, size: 16))
            }
        }
    }

    /// Open apps with a Dock icon, by name.
    private var runningApps: [ChoosableApp] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { $0.bundleURL.flatMap(ChoosableApp.init(url:)) }
            .filter { seen.insert($0.bundleID).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func choose(_ app: ChoosableApp) {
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

    static func icon(for app: ChoosableApp, size: CGFloat) -> NSImage {
        let icon = (NSWorkspace.shared.icon(forFile: app.url.path).copy() as? NSImage) ?? NSImage()
        icon.size = NSSize(width: size, height: size)
        return icon
    }
}
