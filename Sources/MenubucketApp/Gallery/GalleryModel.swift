import AppKit
import MenubucketCore
import SwiftUI

// MARK: - Model

/// Top-level kind segments for the gallery filter row. `all` disables the
/// kind predicate; the rest match `RegistryWidgetEntry.kind` exactly.
enum GalleryKindFilter: String, CaseIterable, Identifiable {
    case all, exec, workflow, script

    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return String(localized: "All", comment: "Gallery filter: every widget type")
        case .exec: return WidgetTypeName.name("exec")
        case .workflow: return WidgetTypeName.name("workflow")
        case .script: return WidgetTypeName.name("script")
        }
    }
}

@MainActor
final class GalleryModel: ObservableObject {
    @Published var searchText: String = ""
    /// Kind segment + optional category chip. Both narrow `filteredEntries`.
    @Published var kindFilter: GalleryKindFilter = .all
    @Published var selectedCategory: String?
    @Published private(set) var entries: [RegistryWidgetEntry] = []
    /// Curated sets from the registry (`packs`), shown above the widgets.
    @Published private(set) var packs: [RegistryPack] = []
    @Published private(set) var installedIDs: Set<String> = []
    /// Installed widget's `widget.json` version, keyed by entry id — the input
    /// to update detection. Absent means "not installed" or "version unknown".
    @Published private(set) var installedVersions: [String: String] = [:]
    /// Requirement (`requires`) PATH status keyed by entry id. Computed off the
    /// main thread; `.unknown` until the first probe resolves.
    @Published private(set) var requirementStatus: [String: RequirementChecker.Status] = [:]
    /// Goes up with each new look, for the open detail page to look too.
    @Published private(set) var requirementChecks = 0
    /// Why a bundled entry can never be a desktop widget, from its manifest,
    /// keyed by entry id. Read off the main thread once per load.
    @Published private(set) var bundledDesktopReasons: [String: GalleryDesktopText.Reason] = [:]
    private var desktopReasonTask: Task<Void, Never>?
    @Published private(set) var isLoading = false
    @Published private(set) var loadError: String?
    @Published private(set) var warnings: [String] = []
    @Published private(set) var sourceDescription: String?
    @Published private(set) var registryName: String?
    /// A short, user-facing explanation for a fallback or partial registry.
    /// Detailed source errors stay in diagnostics rather than appearing in the
    /// gallery as noisy transport or parser text.
    @Published private(set) var registryNotice: String?
    /// The entry whose detail page is open, or nil for the grid.
    @Published var detailEntryID: String?
    /// The last failed removal, shown on the detail page.
    @Published var removeError: String?
    /// A widget just installed from here: the Gallery stays put and says
    /// where it went, with a way to go and see it.
    @Published var justInstalled: JustInstalled?
    private var justInstalledClear: Task<Void, Never>?

    struct JustInstalled: Equatable {
        let widgetID: String
        let name: String
    }

    /// The app's runtime, for removing widgets. `GalleryView` sets it.
    weak var runtime: WidgetRuntime?

    private let client: RegistryClient
    private let widgetsDirectory: URL
    private let requirementChecker: RequirementChecker
    private var loadTask: Task<Void, Never>?
    private var requirementTask: Task<Void, Never>?
    private var installedStateTask: Task<Void, Never>?
    private var installedWatcher: DirectoryWatcher?
    private var installedWatcherMode: InstalledWatcherMode?
    private var loadGeneration = 0
    private var installedStateGeneration = 0
    private var requirementGeneration = 0
    /// The gallery is in the view hierarchy (hub on the Gallery section).
    private(set) var isGalleryVisible = false
    /// Its window is on screen: not minimized and not fully covered.
    private(set) var isWindowVisible = true
    /// File watching and probes run only while both hold (issue #1).
    var isActive: Bool { isGalleryVisible && isWindowVisible }
    private var hasLoadedOnce = false
    /// A registry load has finished at least once (or entries were injected).
    var hasLoaded: Bool { hasLoadedOnce }

    init(
        client: RegistryClient = GalleryModel.makeDefaultClient(),
        widgetsDirectory: URL? = nil,
        requirementChecker: RequirementChecker = .shared
    ) {
        self.client = client
        self.requirementChecker = requirementChecker
        self.widgetsDirectory = widgetsDirectory
            ?? WidgetRuntime.applicationSupportDirectory
                .appendingPathComponent("widgets", isDirectory: true)
    }

    /// The official gallery pairs each packaged widget with its build's metadata.
    nonisolated static func makeDefaultClient() -> RegistryClient {
        RegistryClient(configuration: RegistryClient.Configuration(
            bundledFallbacks: bundledCatalogURLs,
            useBundledCatalogForPackagedWidgets: true
        ))
    }

    nonisolated static var bundledCatalogURLs: [URL] {
        var fallbacks: [URL] = []
        if let resources = Bundle.main.resourceURL {
            fallbacks.append(
                resources.appendingPathComponent("registry/index.json")
            )
            fallbacks.append(resources.appendingPathComponent("index.json"))
        }
        // A SwiftPM run from the checkout has no app bundle resources.
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Gallery
            .deletingLastPathComponent()  // MenubucketApp
            .deletingLastPathComponent()  // Sources
            .deletingLastPathComponent()  // repo root
        fallbacks.append(repoRoot.appendingPathComponent("registry/preview.json"))
        return fallbacks
    }

    var filteredEntries: [RegistryWidgetEntry] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = entries.filter { entry in
            matchesKind(entry) && matchesCategory(entry) && matchesQuery(entry, query)
        }
        return Self.everydayFirst(matching)
    }

    /// Where a category sits in the gallery: what anyone checks every day
    /// first, tools for developers last. Someone opening the gallery for the
    /// first time should meet the weather before Kubernetes. Categories the
    /// app has no place for go just before Developer.
    static func categoryRank(_ category: String?) -> Int {
        switch category?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "demo", "everyday": return 0
        case "system": return 1
        case "files": return 2
        case "productivity": return 3
        case "media": return 4
        case "security": return 5
        case "developer": return 7
        default: return 6
        }
    }

    /// Entries ordered by `categoryRank`, keeping the registry's order
    /// within a category.
    static func everydayFirst(_ entries: [RegistryWidgetEntry]) -> [RegistryWidgetEntry] {
        entries.enumerated().sorted { lhs, rhs in
            let (left, right) = (categoryRank(lhs.element.category), categoryRank(rhs.element.category))
            return left != right ? left < right : lhs.offset < rhs.offset
        }.map(\.element)
    }

    var filtersAreActive: Bool {
        isSearching || pickerFiltersAreActive
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The type or category picker narrows the list (search aside).
    var pickerFiltersAreActive: Bool {
        kindFilter != .all || selectedCategory != nil
    }

    /// Resets search, type, and category.
    func clearFilters() {
        searchText = ""
        clearPickerFilters()
    }

    func clearPickerFilters() {
        kindFilter = .all
        selectedCategory = nil
    }

    var detailEntry: RegistryWidgetEntry? {
        guard let detailEntryID else { return nil }
        return entries.first { $0.id == detailEntryID }
    }

    func showDetail(_ entry: RegistryWidgetEntry) {
        removeError = nil
        detailEntryID = entry.id
    }

    func closeDetail() {
        removeError = nil
        detailEntryID = nil
    }

    struct GallerySection: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let entries: [RegistryWidgetEntry]
    }

    /// Two shelves: the project's own widgets first, then widgets that show
    /// data from another app, command-line tool, or service
    /// (`collection == "custom"`). Sections respect the active filters and
    /// drop out when they empty.
    var sections: [GallerySection] {
        let filtered = filteredEntries
        let custom = filtered.filter { $0.collection?.lowercased() == "custom" }
        let builtin = filtered.filter { $0.collection?.lowercased() != "custom" }
        var result: [GallerySection] = []
        if !builtin.isEmpty {
            result.append(GallerySection(
                id: "builtin",
                title: String(localized: "BarShelf Widgets"),
                subtitle: String(localized: "Made by the BarShelf project, ready to add."),
                entries: builtin
            ))
        }
        if !custom.isEmpty {
            result.append(GallerySection(
                id: "custom",
                title: String(localized: "Connected Widgets"),
                subtitle: String(localized: "Show information from another app, command-line tool, or web service. Some need that tool installed first."),
                entries: custom
            ))
        }
        return result
    }

    private func matchesKind(_ entry: RegistryWidgetEntry) -> Bool {
        guard kindFilter != .all else { return true }
        return entry.kind == kindFilter.rawValue
    }

    private func matchesCategory(_ entry: RegistryWidgetEntry) -> Bool {
        guard let category = selectedCategory else { return true }
        return categories(of: entry).contains { Self.category($0, matches: category) }
    }

    /// Two registry categories that the app shows under one label ("demo"
    /// and "everyday" are both "Everyday") are one chip and one filter.
    static func category(_ value: String, matches selected: String) -> Bool {
        GalleryEntryText.categoryLabel(value)
            .caseInsensitiveCompare(GalleryEntryText.categoryLabel(selected)) == .orderedSame
    }

    /// One value per label, first seen first, in `categoryRank` order, then
    /// by label.
    static func distinctCategories(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for value in values where !value.isEmpty {
            let key = GalleryEntryText.categoryLabel(value).lowercased()
            if seen.insert(key).inserted { ordered.append(value) }
        }
        return ordered.sorted {
            let (left, right) = (categoryRank($0), categoryRank($1))
            if left != right { return left < right }
            return GalleryEntryText.categoryLabel($0)
                .localizedStandardCompare(GalleryEntryText.categoryLabel($1)) == .orderedAscending
        }
    }

    /// Every word of the query must appear in some field — the registry's own
    /// or the app's words for it (`GalleryEntryText`) — ignoring case and
    /// accents, so "battery menu" and "배터리" both work.
    private func matchesQuery(_ entry: RegistryWidgetEntry, _ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        var fields = [entry.name, entry.description, entry.category, entry.author].compactMap { $0 }
        if let kind = entry.kind { fields.append(WidgetTypeName.name(kind)) }
        fields.append(contentsOf: entry.tags ?? [])
        fields.append(contentsOf: GalleryEntryText.searchTerms(for: entry))
        return words.allSatisfy { word in
            fields.contains { $0.localizedStandardContains(word) }
        }
    }

    /// Category chip labels for an entry: its curated `category` plus its tags.
    /// Chips filter on this same set so either source matches a selection.
    private func categories(of entry: RegistryWidgetEntry) -> [String] {
        var values: [String] = []
        if let category = entry.category?.trimmingCharacters(in: .whitespaces),
           !category.isEmpty {
            values.append(category)
        }
        values.append(contentsOf: entry.tags ?? [])
        return values
    }

    /// Distinct curated categories across the (kind-filtered) registry,
    /// sorted so the picker is stable. Tags are left to search: there are
    /// too many to pick from. A registry with no categories offers its tags.
    var availableCategories: [String] {
        let curated = entries.contains {
            !($0.category?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
        }
        let values = entries.filter(matchesKind).flatMap { entry in
            curated
                ? [entry.category?.trimmingCharacters(in: .whitespaces) ?? ""]
                : (entry.tags ?? [])
        }
        return Self.distinctCategories(values)
    }

    /// True when the registry advertises a strictly newer version than the
    /// installed `widget.json` — drives the card's primary "Update" button.
    func updateAvailable(for entry: RegistryWidgetEntry) -> Bool {
        guard installedIDs.contains(entry.id) else { return false }
        // An update this BarShelf would refuse is not one to offer.
        guard Self.needsNewerHost(entry) == nil else { return false }
        return SemanticVersionOrder.isNewer(
            entry.version, than: installedVersions[entry.id]
        )
    }

    /// Why this BarShelf cannot install `entry`, or nil.
    static func needsNewerHost(
        _ entry: RegistryWidgetEntry, hostVersion: String? = WidgetRuntime.hostVersion
    ) -> String? {
        guard let required = entry.minHostVersion, let host = hostVersion,
              SemanticVersionOrder.isNewer(required, than: host)
        else { return nil }
        return String(localized: "Needs BarShelf \(required) or later")
    }

    func onWindowShown() {
        isGalleryVisible = true
        // A second call during the same appearance must not restart a fetch.
        if !hasLoadedOnce && loadTask == nil {
            refresh(force: false)
        }
        guard isWindowVisible else { return }
        startWatchingInstalledWidgets()
        refreshInstalledStates()
        // A CLI may have been installed while BarShelf was running. Recheck
        // only when the gallery becomes visible (and on manual refresh), not
        // continuously while cards render.
        requirementChecker.invalidateCache()
        recomputeRequirements()
    }

    /// The hub window was minimized, covered, or brought back (issue #1).
    /// While it is out of sight nothing watches the disk; coming back
    /// rescans once, which catches anything installed in the meantime.
    func setWindowVisible(_ visible: Bool) {
        guard visible != isWindowVisible else { return }
        isWindowVisible = visible
        guard isGalleryVisible else { return }
        if visible {
            startWatchingInstalledWidgets()
            refreshInstalledStates()
            recheckRequirements()
        } else {
            suspendBackgroundWork()
        }
    }

    /// Whether a file watcher is running — for tests.
    var isWatchingInstalledWidgets: Bool { installedWatcher != nil }

    /// Called when the Gallery section leaves the view hierarchy, including
    /// when its containing hub window closes. Keeping an FSEvents stream alive
    /// while the gallery is hidden would otherwise wake the app for unrelated
    /// filesystem activity.
    func onWindowHidden() {
        isGalleryVisible = false
        loadTask?.cancel()
        loadTask = nil
        // A cancelled load returns before its normal cleanup. Clearing this
        // here keeps a later appearance from inheriting a stuck spinner and a
        // disabled refresh button.
        loadGeneration += 1
        isLoading = false
        suspendBackgroundWork()
    }

    private func suspendBackgroundWork() {
        requirementTask?.cancel()
        requirementTask = nil
        // A requirement probe is deliberately detached from the main actor.
        // Invalidate its result as well as cancelling it, because a blocking
        // PATH probe can complete after cancellation.
        requirementGeneration += 1
        installedStateTask?.cancel()
        installedStateTask = nil
        installedStateGeneration += 1
        installedWatcher?.cancel()
        installedWatcher = nil
        installedWatcherMode = nil
    }

    /// Screenshot/preview support: inject entries directly (no registry
    /// fetch, no requirement probes) so offscreen renders are deterministic.
    func setEntries(forPreview entries: [RegistryWidgetEntry], packs: [RegistryPack] = []) {
        self.entries = entries
        self.packs = packs
        self.hasLoadedOnce = true
        self.bundledDesktopReasons = Self.bundledDesktopReasons(for: entries)
    }

    /// The desktop line for an entry: its bundled manifest when there is
    /// one, else whatever the registry summary settles.
    func desktopUnavailableReason(for entry: RegistryWidgetEntry) -> GalleryDesktopText.Reason? {
        bundledDesktopReasons[entry.id] ?? GalleryDesktopText.reason(for: entry.permissions)
    }

    nonisolated static func bundledDesktopReasons(
        for entries: [RegistryWidgetEntry]
    ) -> [String: GalleryDesktopText.Reason] {
        var reasons: [String: GalleryDesktopText.Reason] = [:]
        for entry in entries {
            if let reason = GalleryDesktopText.bundledReason(for: entry) { reasons[entry.id] = reason }
        }
        return reasons
    }

    private func recomputeDesktopReasons() {
        desktopReasonTask?.cancel()
        let entries = entries
        let generation = loadGeneration
        desktopReasonTask = Task { [weak self] in
            let reasons = await Task.detached(priority: .utility) {
                Self.bundledDesktopReasons(for: entries)
            }.value
            guard !Task.isCancelled, let self, self.loadGeneration == generation else { return }
            self.bundledDesktopReasons = reasons
        }
    }

    func refresh(force: Bool) {
        loadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        loadError = nil
        if force {
            requirementChecker.invalidateCache()
            // Do not make CLI availability wait on the registry request. A
            // forced refresh may fail or fall back to stale data, while the
            // already visible cards can still reflect a newly installed tool.
            recomputeRequirements()
        }
        loadTask = Task { [weak self, client] in
            do {
                let result = try await client.load(forceRefresh: force)
                guard !Task.isCancelled, let self,
                      self.loadGeneration == generation
                else { return }
                self.entries = result.index.widgets
                self.packs = result.index.packs
                self.warnings = result.warnings
                self.sourceDescription = result.source.displayName
                self.registryName = result.index.name
                self.registryNotice = Self.notice(for: result)
                self.hasLoadedOnce = true
                self.recomputeRequirements()
                self.recomputeDesktopReasons()
            } catch {
                guard !Task.isCancelled, let self,
                      self.loadGeneration == generation
                else { return }
                self.loadError = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
            guard !Task.isCancelled, let self,
                  self.loadGeneration == generation
            else { return }
            self.isLoading = false
            self.loadTask = nil
            self.refreshInstalledStates()
        }
    }

    private nonisolated static func notice(
        for result: RegistryClient.LoadResult
    ) -> String? {
        let warningText = result.warnings.joined(separator: " ").lowercased()
        if warningText.contains("refresh failed"), case .cache = result.source {
            return String(localized: "Couldn’t refresh the online widget list. Showing the widgets from last time.")
        }
        if case .bundled = result.source,
           warningText.contains("unavailable") || warningText.contains("failed") {
            return String(localized: "The online widget list isn’t available, so BarShelf is showing the widgets it came with.")
        }
        if !result.warnings.isEmpty {
            return String(localized: "Some details of the online widget list couldn’t be loaded.")
        }
        return nil
    }

    /// The runtime to remove widgets through: the one `GalleryView` was
    /// given (the hub always passes its own).
    var resolvedRuntime: WidgetRuntime? { runtime }

    /// Removes an installed widget through the runtime (directory, cached
    /// snapshot, permissions, preferences). Failures land in `removeError`;
    /// the entry stays installed until the runtime has finished.
    func remove(_ entry: RegistryWidgetEntry) {
        removeError = nil
        guard let runtime = resolvedRuntime else {
            removeError = String(localized: "BarShelf couldn’t remove this widget right now. Try again from the Shelf page.")
            return
        }
        Task { @MainActor in
            do {
                try await runtime.removeWidget(id: entry.id)
                installedIDs.remove(entry.id)
                installedVersions[entry.id] = nil
                refreshInstalledStates()
            } catch {
                removeError = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    /// Requirement status per tool, for the detail page. Probes off the
    /// main thread (cached by `RequirementChecker`).
    func requirementStatuses(
        for requirements: [GalleryRequirement]
    ) async -> [GalleryRequirement: RequirementChecker.Status] {
        let checker = requirementChecker
        return await Task.detached(priority: .utility) {
            var result: [GalleryRequirement: RequirementChecker.Status] = [:]
            for requirement in requirements {
                result[requirement] = checker.status(forRequires: requirement.name)
            }
            return result
        }.value
    }

    /// Whether `brew` commands can be suggested on this Mac.
    func hasHomebrew() async -> Bool {
        let checker = requirementChecker
        return await Task.detached(priority: .utility) { checker.isAvailable("brew") }.value
    }

    /// Looks for the tools again: one may have been installed meanwhile.
    func recheckRequirements() {
        requirementChecker.invalidateCache()
        requirementChecks += 1
        recomputeRequirements()
    }

    struct PackContents {
        struct Member: Identifiable {
            enum State: Equatable {
                case installed
                case addable
                case versionBlocked(reason: String)
            }

            let entry: RegistryWidgetEntry
            let state: State
            var id: String { entry.id }
        }

        let members: [Member]

        var addableEntries: [RegistryWidgetEntry] {
            members.filter { $0.state == .addable }.map(\.entry)
        }

        var allInstalled: Bool {
            !members.isEmpty && members.allSatisfy { $0.state == .installed }
        }
    }

    /// The resolved widgets in pack order and their current installation state.
    func contents(
        of pack: RegistryPack, hostVersion: String? = WidgetRuntime.hostVersion
    ) -> PackContents {
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let members = pack.widgetIDs.compactMap { byID[$0] }.map { entry in
            let state: PackContents.Member.State
            if installedIDs.contains(entry.id) {
                state = .installed
            } else if let reason = Self.needsNewerHost(entry, hostVersion: hostVersion) {
                state = .versionBlocked(reason: reason)
            } else {
                state = .addable
            }
            return PackContents.Member(entry: entry, state: state)
        }
        return PackContents(members: members)
    }

    /// Rechecks which widgets the pack can add when its button is pressed.
    func installPack(_ pack: RegistryPack) {
        let additions = contents(of: pack).addableEntries
        WidgetInstaller.shared.installPack(name: pack.name, entries: additions) { [weak self] in
            self?.refreshInstalledStates()
        }
    }

    /// Kicks off the existing GUI install flow (per-widget confirmation
    /// dialog with the permission summary, then the completion alert).
    func install(_ entry: RegistryWidgetEntry) {
        let name = GalleryEntryText.title(for: entry)
        WidgetInstaller.shared.install(registryEntry: entry, onInstalledOne: { [weak self] id in
            self?.announceInstalled(JustInstalled(widgetID: id, name: name))
        }) { [weak self] in
            self?.refreshInstalledStates()
        }
    }

    /// Shows the "added to your shelf" notice for a few seconds.
    func announceInstalled(_ installed: JustInstalled) {
        justInstalled = installed
        AccessibilityAnnouncer.shared.announce(String(localized: "\(installed.name) is on your shelf"))
        justInstalledClear?.cancel()
        justInstalledClear = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.justInstalled = nil
        }
    }

    /// Installed = an entry in the widgets directory holds a valid manifest
    /// with the entry's id (`HeadlessInstaller.installedPackages`, the
    /// installer's own rule), whatever it is called. A package that is a
    /// symbolic link counts too: BarShelf runs it, though it is not updated
    /// through the link. File access runs at utility priority, so
    /// a registry with many entries never blocks the gallery's main actor.
    /// A generation check drops late results when another filesystem event or
    /// registry refresh supersedes the scan.
    func refreshInstalledStates() {
        guard isActive else { return }
        installedStateTask?.cancel()
        installedStateGeneration += 1
        let generation = installedStateGeneration
        let entries = entries
        let widgetsDirectory = widgetsDirectory
        installedStateTask = Task { @MainActor [weak self] in
            let scanTask = Task.detached(priority: .utility) {
                Self.readInstalledState(
                    for: entries, widgetsDirectory: widgetsDirectory
                )
            }
            let state = await withTaskCancellationHandler(operation: {
                await scanTask.value
            }, onCancel: {
                scanTask.cancel()
            })
            guard !Task.isCancelled,
                  let self,
                  self.installedStateGeneration == generation
            else { return }
            if self.installedIDs != state.ids {
                self.installedIDs = state.ids
            }
            if self.installedVersions != state.versions {
                self.installedVersions = state.versions
            }
        }
    }

    /// Keeps cards in sync with installs performed by another process while
    /// the gallery is visible. Watching both the directory and its parent also
    /// covers the first CLI install, which creates `widgets/` itself.
    private func startWatchingInstalledWidgets() {
        guard installedWatcher == nil else { return }
        installWatcher(mode: desiredInstalledWatcherMode)
    }

    private enum InstalledWatcherMode: Equatable {
        case widgetsDirectory
        case parentDirectory
    }

    private var desiredInstalledWatcherMode: InstalledWatcherMode {
        FileManager.default.fileExists(atPath: widgetsDirectory.path)
            ? .widgetsDirectory
            : .parentDirectory
    }

    private func installWatcher(mode: InstalledWatcherMode) {
        do {
            let paths: [String]
            switch mode {
            case .widgetsDirectory:
                paths = [widgetsDirectory.path]
            case .parentDirectory:
                paths = [widgetsDirectory.deletingLastPathComponent().path]
            }
            installedWatcher = try DirectoryWatcher(
                paths: paths,
                debounce: 0.25
            ) { [weak self] in
                self?.handleInstalledWidgetDirectoryChange()
            }
            installedWatcherMode = mode
        } catch {
            // A failed watcher must not break the gallery. The installer
            // completion callback still refreshes its own cards.
            installedWatcher = nil
            installedWatcherMode = nil
        }
    }

    private func handleInstalledWidgetDirectoryChange() {
        guard isActive else { return }
        let desiredMode = desiredInstalledWatcherMode
        if installedWatcherMode != desiredMode {
            installedWatcher?.cancel()
            installedWatcher = nil
            installedWatcherMode = nil
            installWatcher(mode: desiredMode)
        }
        refreshInstalledStates()
    }

    private struct InstalledState: Sendable {
        let ids: Set<String>
        let versions: [String: String]
    }

    private nonisolated static func readInstalledState(
        for entries: [RegistryWidgetEntry], widgetsDirectory: URL
    ) -> InstalledState {
        // By the manifest inside, not the folder name: starters seeded on
        // first run live in `today/`, not `dev.barshelf.today/`. One scan of
        // the folder's children, the same choice the installer updates.
        let packages = HeadlessInstaller.installedPackages(
            in: widgetsDirectory, isCancelled: { Task.isCancelled }
        )
        var installed: Set<String> = []
        var versions: [String: String] = [:]
        for entry in entries {
            guard !Task.isCancelled else {
                return InstalledState(ids: installed, versions: versions)
            }
            guard let package = packages[entry.id] else { continue }
            installed.insert(entry.id)
            versions[entry.id] = package.version
        }
        return InstalledState(ids: installed, versions: versions)
    }

    deinit {
        loadTask?.cancel()
        requirementTask?.cancel()
        installedStateTask?.cancel()
        // The watcher cancels itself when released.
    }

    /// Resolves `requires` PATH status for every entry off the main thread
    /// (RequirementChecker caches, so this is a one-time cost per binary), then
    /// publishes the map back on the main actor.
    func recomputeRequirements() {
        guard isActive else { return }
        requirementTask?.cancel()
        requirementGeneration += 1
        let generation = requirementGeneration
        let pending: [(id: String, requires: String)] = entries.compactMap { entry in
            guard let requires = entry.requires?
                .trimmingCharacters(in: .whitespaces), !requires.isEmpty
            else { return nil }
            return (entry.id, requires)
        }
        guard !pending.isEmpty else {
            requirementStatus = [:]
            return
        }
        let checker = requirementChecker
        requirementTask = Task.detached(priority: .utility) {
            var resolved: [String: RequirementChecker.Status] = [:]
            for item in pending {
                if Task.isCancelled { return }
                resolved[item.id] = checker.status(forRequires: item.requires)
            }
            let result = resolved
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled,
                      self.requirementGeneration == generation
                else { return }
                self.requirementStatus = result
            }
        }
    }
}
