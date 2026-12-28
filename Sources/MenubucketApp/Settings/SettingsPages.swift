import BarShelfDock
import BarShelfAutomation
import AppKit
import MenubucketCore
import ServiceManagement
import SwiftUI

/// A preference write that failed, shown where the user made the change.
private struct PrefsErrorSection: View {
    @ObservedObject var appPrefs: AppPrefs
    @State private var showsDetails = false

    var body: some View {
        if let error = appPrefs.lastError {
            Section {
                let explanation = ErrorExplainer.explain(error, context: .save)
                StatusBanner(tone: .critical, message: "\(explanation.cause) \(explanation.fix)") {
                    Button(showsDetails ? "Hide Details" : "Details") { showsDetails.toggle() }
                }
                if showsDetails {
                    RawErrorText(error: error)
                }
            }
        }
    }
}

// MARK: - General

struct GeneralSettingsPage: View {
    @ObservedObject var appPrefs: AppPrefs
    @State private var launchError: String?

    static let symbolPresets = [
        BarShelfStatusIcon.logoSymbol, "tray.full", "square.grid.2x2",
        "menubar.rectangle", "switch.2", "bolt", "gauge", "sparkles",
        "circle.grid.3x3", "rectangle.stack", "app", "terminal",
    ]

    var body: some View {
        SettingsPage(.general) {
            Section {
                MenuBarIconGrid(selection: Binding(
                    get: { appPrefs.preferences.menuBarSymbol },
                    set: { value in appPrefs.update { $0.menuBarSymbol = value } }
                ))
            } header: {
                Text("Menu Bar Icon")
                    .settingsSectionTitle()
            }

            Section {
                // A value of something: segmented (see the rule atop Components).
                Picker(selection: Binding(
                    get: { appPrefs.preferences.popupHeight },
                    set: { value in appPrefs.update { $0.popupHeight = value } }
                )) {
                    Text("Standard").tag(AppPreferences.PopupHeight.standard)
                    Text("Tall").tag(AppPreferences.PopupHeight.tall)
                    Text("Fit to Screen").tag(AppPreferences.PopupHeight.fitScreen)
                } label: {
                    Text("Popup height")
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("Popup height")
            } footer: {
                // Under the row rather than under the label, where the
                // segmented control squeezed it into a narrow column.
                Text("How tall the popup grows before its pages scroll. It is shorter when there is less to show.")
                    .formFooter()
            }

            Section {
                Picker(selection: Binding(
                    get: { appPrefs.preferences.cardTextSize },
                    set: { value in appPrefs.update { $0.cardTextSize = value } }
                )) {
                    Text("Default").tag(AppPreferences.CardTextSize.standard)
                    Text("Large").tag(AppPreferences.CardTextSize.large)
                    Text("Extra Large").tag(AppPreferences.CardTextSize.extraLarge)
                } label: {
                    Text("Text Size")
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Changes text in the popup and menu bar cards.")
                    .formFooter()
            }

            Section {
                Toggle(isOn: Binding(
                    get: { appPrefs.preferences.popupRemembersPage },
                    set: { value in appPrefs.update { $0.popupRemembersPage = value } }
                )) {
                    Text("Reopen on the last page")
                    Text("The popup opens where you left it, after a restart too. Off, it always opens on the first page.")
                }
                .accessibilityLabel("Reopen on the last page")
            }

            Section {
                Toggle(isOn: Binding(
                    get: { appPrefs.preferences.launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                )) {
                    Text("Open at login")
                    Text("Start BarShelf when you sign in to your Mac.")
                }
                .accessibilityLabel("Open at login")
                if AppLocation.shouldMoveToApplications {
                    MoveToApplicationsBanner()
                }
                if let launchError {
                    LoginItemErrorBanner(error: launchError) {
                        if Self.syncLaunchAtLogin(appPrefs) { self.launchError = nil }
                    }
                }

                Toggle(isOn: Binding(
                    get: { appPrefs.preferences.copySoundEnabled },
                    set: { value in appPrefs.update { $0.copySoundEnabled = value } }
                )) {
                    Text("Play a sound when copying")
                    Text("A confirmation always appears; this adds a sound.")
                }
                .accessibilityLabel("Play a sound when copying")
            }

            PrefsErrorSection(appPrefs: appPrefs)
        }
        .onAppear { Self.syncLaunchAtLogin(appPrefs) }
    }

    static func name(for symbol: String) -> String {
        switch symbol {
        case BarShelfStatusIcon.logoSymbol: return "BarShelf"
        case "tray.full": return String(localized: "Tray", comment: "Menu bar icon choice")
        case "square.grid.2x2": return String(localized: "Grid", comment: "Menu bar icon choice")
        case "menubar.rectangle": return String(localized: "Menu Bar", comment: "Menu bar icon choice")
        case "switch.2": return String(localized: "Switches", comment: "Menu bar icon choice")
        case "bolt": return String(localized: "Bolt", comment: "Menu bar icon choice")
        case "gauge": return String(localized: "Gauge", comment: "Menu bar icon choice")
        case "sparkles": return String(localized: "Sparkles", comment: "Menu bar icon choice")
        case "circle.grid.3x3": return String(localized: "Dots", comment: "Menu bar icon choice")
        case "rectangle.stack": return String(localized: "Stack", comment: "Menu bar icon choice")
        case "app": return String(localized: "App", comment: "Menu bar icon choice")
        case "terminal": return String(localized: "Terminal", comment: "Menu bar icon choice")
        default: return symbol
        }
    }

    @ViewBuilder
    static func icon(for symbol: String) -> some View {
        if symbol == BarShelfStatusIcon.logoSymbol {
            Image(nsImage: BarShelfStatusIcon.logoImage()).renderingMode(.template)
        } else {
            Image(systemName: symbol)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        launchError = Self.setLaunchAtLogin(enabled, appPrefs: appPrefs)
        if launchError != nil { Self.syncLaunchAtLogin(appPrefs) }
    }

    /// Registers or unregisters the login item. Returns the system's error if
    /// it failed, for `LoginItemErrorBanner`.
    static func setLaunchAtLogin(_ enabled: Bool, appPrefs: AppPrefs) -> String? {
        // First: turning off an item that a cut-short move left unregistered fails.
        LoginItemMove.userDidChoose()
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            appPrefs.update { $0.launchAtLogin = enabled }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Mirrors the system's answer, writing only when it differs so opening
    /// the page does not rewrite the preferences file. True when it differed.
    @discardableResult
    static func syncLaunchAtLogin(_ appPrefs: AppPrefs) -> Bool {
        let enabled = SMAppService.mainApp.status == .enabled
        guard appPrefs.preferences.launchAtLogin != enabled else { return false }
        appPrefs.update { $0.launchAtLogin = enabled }
        return true
    }
}

/// Open at login could not be changed: where to do it instead, with the
/// system's own error behind Details.
struct LoginItemErrorBanner: View {
    let error: String
    /// Back in BarShelf, perhaps after changing it in System Settings.
    let onReturn: () -> Void
    @State private var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            StatusBanner(tone: .critical, message: String(
                localized: "Couldn't change Open at login. Turn BarShelf on or off in System Settings ▸ General ▸ Login Items."
            )) {
                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                Button(showsDetails ? "Hide Details" : "Details") { showsDetails.toggle() }
            }
            if showsDetails {
                RawErrorText(error: error)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            onReturn()
        }
    }
}

/// The menu bar icon choices as they look in the bar: each one on a strip
/// of menu bar, the chosen one ringed in the accent colour.
private struct MenuBarIconGrid: View {
    @Binding var selection: String

    /// As many columns as fit: six in a wide window, fewer when narrow.
    private let columns = [GridItem(.adaptive(minimum: ControlMetrics.height * 3), spacing: Spacing.xs)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: Spacing.xs) {
            ForEach(choices, id: \.self) { symbol in
                Button { selection = symbol } label: {
                    VStack(spacing: Spacing.xxs) {
                        GeneralSettingsPage.icon(for: symbol)
                            .font(.title3.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: ControlMetrics.height)
                            .background(
                                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                                    .fill(Fill.hover)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                                    .strokeBorder(Color.accentColor, lineWidth: symbol == selection ? ControlMetrics.selectionRing : 0)
                            )
                        Text(GeneralSettingsPage.name(for: symbol))
                            .font(.caption)
                            .foregroundStyle(symbol == selection ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(GeneralSettingsPage.name(for: symbol))
                .accessibilityAddTraits(symbol == selection ? .isSelected : [])
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menu bar icon")
    }

    /// The presets, plus a custom symbol set elsewhere so it stays visible.
    private var choices: [String] {
        GeneralSettingsPage.symbolPresets.contains(selection)
            ? GeneralSettingsPage.symbolPresets
            : GeneralSettingsPage.symbolPresets + [selection]
    }
}

// MARK: - Shortcuts

struct ShortcutsSettingsPage: View {
    @ObservedObject var appPrefs: AppPrefs
    @ObservedObject private var registration = HotkeyRegistrationCoordinator.shared
    @ObservedObject private var dock = DockStore.shared

    var body: some View {
        SettingsPage(.shortcuts) {
            Section {
                LabeledContent {
                    KeyRecorder(
                        shortcut: appPrefs.preferences.popupHotkeyEnabled
                            ? appPrefs.preferences.popupHotkey : "",
                        onRecord: { registration.enable(draft: $0, appPrefs: appPrefs) },
                        onClear: { registration.disable(appPrefs: appPrefs) }
                    )
                } label: {
                    Text("Open BarShelf")
                    Text("Show or hide the popup from any app.")
                }
                if let message = registration.message {
                    StatusBanner(tone: .warning, message: message)
                }
            } header: {
                Text("Global")
                    .settingsSectionTitle()
            }

            ForEach(ShortcutList.sections(dockProfileKeys: dock.configuration.profileHotkeysEnabled), id: \.title) { section in
                Section {
                    ForEach(section.items, id: \.self) { shortcut in
                        LabeledContent(shortcut.title) {
                            KeyCombo(keys: shortcut.keys)
                        }
                    }
                } header: {
                    Text(section.title)
                        .settingsSectionTitle()
                } footer: {
                    if let footer = section.footer {
                        Text(footer)
                            .formFooter()
                    }
                }
            }
        }
    }

    /// Keys as keycaps: "⌘F" one cap, "← →" two, "…" between caps plain.
    private struct KeyCombo: View {
        let keys: String

        var body: some View {
            HStack(spacing: Spacing.xxs) {
                ForEach(Array(keys.split(separator: " ").enumerated()), id: \.offset) { _, part in
                    if part == "…" {
                        Text(part).foregroundStyle(.secondary)
                    } else {
                        KeyCap(String(part))
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(keys)
        }
    }

}

// MARK: - Updates

struct UpdatesSettingsPage: View {
    @ObservedObject var appPrefs: AppPrefs
    @ObservedObject private var status = UpdateStatus.shared

    var body: some View {
        SettingsPage(.updates, stats: stats) {
            Section {
                // The version, the last check and the source are the page's
                // figures; this row says what the last check found.
                HStack(spacing: Spacing.s) {
                    Image(systemName: statusTone.symbol)
                        .font(.title2)
                        .foregroundStyle(statusTone.color)
                        .accessibilityHidden(true)
                    Text(statusLine)
                        .font(.callout)
                    Spacer()
                    Button("Check Now") { UpdateChecker.check(explicit: true) }
                        .buttonStyle(.glass(status.available == nil ? .secondary : .primary))
                        .disabled(status.isChecking)
                }
                .padding(.vertical, Spacing.xxs)
                .accessibilityElement(children: .contain)

                Toggle(isOn: Binding(
                    get: { appPrefs.preferences.checkForUpdatesAutomatically },
                    set: { value in appPrefs.update { $0.checkForUpdatesAutomatically = value } }
                )) {
                    Text("Check for updates automatically")
                    Text("Look for a new version each time BarShelf starts.")
                }
                .toggleStyle(.switch)
                .accessibilityLabel("Check for updates automatically")

                if let skipped = appPrefs.preferences.skippedUpdateVersion {
                    LabeledContent {
                        Button("Stop Skipping") {
                            appPrefs.update { $0.skippedUpdateVersion = nil }
                            // Bring the reminder back now, not at next launch.
                            UpdateChecker.check(explicit: false, prefs: appPrefs)
                        }
                    } label: {
                        Text("Skipping version \(skipped)")
                        Text("You won't be reminded about this version. Newer ones still show up.")
                    }
                }
            }

            if AppVersionInfo.current.build != nil || AppVersionInfo.current.sourceCommit != nil
                || UpdateChecker.isUsingOverriddenFeed {
            Section {
                if let build = AppVersionInfo.current.build {
                    LabeledContent("Build") {
                        Text(build).monospacedDigit().textSelection(.enabled)
                    }
                }
                if let commit = AppVersionInfo.current.sourceCommit {
                    LabeledContent("Source") {
                        HStack(spacing: Spacing.xxs) {
                            if AppVersionInfo.current.isFromDirtyTree {
                                Image(systemName: StatusTone.warning.symbol)
                                    .foregroundStyle(StatusTone.warning.color)
                                    .help("Built from uncommitted changes")
                            }
                            Text(commit).monospacedDigit().textSelection(.enabled)
                        }
                    }
                }
                if UpdateChecker.isUsingOverriddenFeed {
                    StatusBanner(
                        tone: .warning,
                        message: String(localized: "Updates come from \(UpdateChecker.repository) instead of the official releases.")
                    )
                }
            } header: {
                Text("This Copy")
                    .settingsSectionTitle()
            }
            }

            PrefsErrorSection(appPrefs: appPrefs)
        }
    }

    private var stats: [SettingsStat] {
        [
            SettingsStat(value: AppVersionInfo.current.versionLabel,
                         label: String(localized: "Installed version", comment: "Updates summary")),
            SettingsStat(value: status.lastChecked.map { $0.formatted(.relative(presentation: .named)) }
                            ?? String(localized: "Not yet", comment: "Updates summary: never checked for updates"),
                         label: String(localized: "Last checked", comment: "Updates summary")),
            SettingsStat(value: UpdateChecker.isUsingOverriddenFeed
                            ? String(localized: "Custom", comment: "Updates summary: updates come from another repository")
                            : String(localized: "Official", comment: "Updates summary: updates come from the official releases"),
                         label: String(localized: "Update source", comment: "Updates summary"),
                         tone: UpdateChecker.isUsingOverriddenFeed ? .warning : nil),
        ]
    }

    private var statusTone: StatusTone {
        if status.available != nil { return .info }
        if status.lastChecked != nil, !status.isChecking { return .success }
        return .info
    }

    private var statusLine: String {
        if status.isChecking { return String(localized: "Checking…") }
        if let available = status.available { return String(localized: "BarShelf \(available) is available") }
        if status.lastChecked != nil { return String(localized: "BarShelf is up to date") }
        return String(localized: "Not checked yet")
    }
}

// MARK: - Privacy

struct PrivacySettingsPage: View {
    @ObservedObject var runtime: WidgetRuntime
    /// A widget to scroll to and light (set by Advanced's Allow…); taken
    /// and cleared when the page shows it.
    var focusWidgetID: Binding<String?> = .constant(nil)
    @State private var grouping: Grouping = .byWidget
    @State private var confirmingAllowAll = false
    @State private var highlightedID: String?

    enum Grouping: Hashable { case byWidget, byCapability }

    /// Installed widgets with no use in the usage window; nil while there is
    /// nothing to judge by (counting off, or no day with use yet).
    private var unusedStat: SettingsStat? {
        guard runtime.appPrefs.preferences.usageCountsEnabled else { return nil }
        let summary = runtime.usageStore.summary(
            days: UsageCountsSection.windowDays, known: runtime.widgets.map(\.id))
        guard summary.activeDays > 0 else { return nil }
        return SettingsStat(value: "\(summary.neverUsed.count)", label: UsageCountsSection.idleStatLabel(summary))
    }

    var body: some View {
        page
            .settingsJump(request: focusWidgetID, targetIDs: rowIDs, highlightedID: $highlightedID)
    }

    /// The widgets with a permission row on the page now: waiting and denied
    /// always, allowed while the list is grouped by widget.
    private var rowIDs: [String] {
        runtime.widgets.filter { widget in
            switch runtime.permissionState(for: widget) {
            case .notAsked, .denied: return true
            case .allowed: return grouping == .byWidget
            case .notNeeded: return false
            }
        }.map(\.id)
    }

    /// A widget's permission row, addressable for `settingsJump`.
    private func permissionRow(_ widget: LoadedWidget) -> some View {
        PermissionRow(runtime: runtime, widget: widget, isHighlighted: highlightedID == widget.id)
            .id(widget.id)
    }

    @ViewBuilder
    private var page: some View {
        let needing = runtime.widgets.filter { runtime.permissionState(for: $0) != .notNeeded }
        let waiting = needing.filter { runtime.permissionState(for: $0) == .notAsked }
        let denied = needing.filter { runtime.permissionState(for: $0) == .denied }
        let allowed = needing.filter { runtime.permissionState(for: $0) == .allowed }
        SettingsPage(.privacy, stats: Self.stats(allowed: allowed, waiting: waiting, denied: denied, unused: unusedStat)) {
            if needing.isEmpty {
                Section {
                    Text("No installed widget asks for permissions.")
                        .foregroundStyle(.secondary)
                }
            }

            // What needs a decision comes first, grouped by what the widgets
            // could do, riskiest first.
            if !waiting.isEmpty {
                // The page-level decision sits above the groups: on a group's
                // header it read as allowing only that group.
                Section {
                    HStack(spacing: Spacing.xs) {
                        Label {
                            Text(Self.waitingLine(waiting))
                        } icon: {
                            Image(systemName: PermissionWaiting.symbol)
                                .foregroundStyle(PermissionWaiting.tone.color)
                        }
                        Spacer()
                        if Self.distinctManifests(waiting).count > 1 {
                            Button("Allow All…") { confirmingAllowAll = true }
                                .buttonStyle(.glass(.secondary))
                                .controlSize(.small)
                                .help("Allow every widget waiting for you, after one confirmation")
                        }
                    }
                    // Attached once, to the row with the button; inside the
                    // groups' ForEach it was attached once per group.
                    .confirmationDialog(Self.allowAllTitle(waiting), isPresented: $confirmingAllowAll, titleVisibility: .visible) {
                        Button("Allow All") {
                            for widget in Self.distinctManifests(waiting) {
                                runtime.approvePermissions(widgetID: widget.id)
                            }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(Self.allowAllMessage(waiting))
                    }
                }
                let groups = Self.waitingGroups(waiting)
                ForEach(groups, id: \.risk) { group in
                    Section {
                        ForEach(group.widgets) { permissionRow($0) }
                    } header: {
                        HStack {
                            // Neutral title, the tone only on the icon.
                            Label {
                                Text(group.risk.title)
                            } icon: {
                                Image(systemName: group.risk.symbol)
                                    .foregroundStyle(PermissionWaiting.tone.color)
                            }
                            .settingsSectionTitle()
                            Text(verbatim: "\(group.widgets.count)")
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                }
            }
            if !denied.isEmpty {
                Section {
                    ForEach(denied) { permissionRow($0) }
                } header: {
                    Text("Denied")
                        .settingsSectionTitle()
                }
            }

            // Above the allowed list, which grows with every widget: what you
            // use is the shorter answer and was a long scroll away.
            UsageCountsSection(runtime: runtime, appPrefs: runtime.appPrefs)

            if !allowed.isEmpty || !inEffectGroups.isEmpty {
                Section {
                    switch grouping {
                    case .byWidget:
                        if allowed.isEmpty {
                            Text("No widget is allowed yet.").foregroundStyle(.secondary)
                        }
                        ForEach(allowed) { permissionRow($0) }
                    case .byCapability:
                        capabilityRows
                    }
                } header: {
                    HStack {
                        Text("Allowed")
                            .settingsSectionTitle()
                        Spacer()
                        Picker("Group", selection: $grouping) {
                            Text("By Widget").tag(Grouping.byWidget)
                            Text("By Capability").tag(Grouping.byCapability)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                } footer: {
                    Text("BarShelf runs only the commands a widget declared, reaches only the hosts it declared, and reads only the paths it declared, after you allow it. A command you allow runs with your access, network included, so allow only widgets you trust. Revoking stops the widget until you allow it again on its card. Copies of a widget share its permissions.")
                        .formFooter()
                }
            }

            Section {
                LabeledContent {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([AuditLog.defaultFileURL()])
                    }
                    .buttonStyle(.glass(.secondary))
                } label: {
                    Text("Activity log")
                    Text("Every permission decision and every command or request a widget made.")
                }
            }
        }
    }

    struct WaitingGroup {
        let risk: PermissionInventory.Risk
        let widgets: [LoadedWidget]
    }

    /// Waiting widgets by risk, riskiest group first; each group keeps the
    /// page's order.
    static func waitingGroups(_ waiting: [LoadedWidget]) -> [WaitingGroup] {
        let byRisk = Dictionary(grouping: waiting) { PermissionInventory.Risk.of($0.manifest) }
        return PermissionInventory.Risk.allCases.compactMap { risk in
            byRisk[risk].map { WaitingGroup(risk: risk, widgets: $0) }
        }
    }

    /// One widget per manifest: copies share their permissions, so allowing
    /// one allows them all.
    static func distinctManifests(_ widgets: [LoadedWidget]) -> [LoadedWidget] {
        var seen = Set<String>()
        return widgets.filter { seen.insert($0.manifest.id).inserted }
    }

    static func allowAllTitle(_ waiting: [LoadedWidget]) -> String {
        String(localized: "Allow \(distinctManifests(waiting).count) widgets?", comment: "Privacy: Allow All confirmation title")
    }

    /// Names the widgets, and says which ask for sensitive access, so one
    /// confirmation still shows what is being allowed.
    /// Sensitive access first, so it is read before the long list.
    static func allowAllMessage(_ waiting: [LoadedWidget]) -> String {
        let widgets = distinctManifests(waiting)
        let sensitive = widgets.filter { widget in
            WidgetPermissionSummary.lines(for: widget.manifest).contains { $0.tone == .sensitive }
        }
        let sensitiveIDs = Set(sensitive.map(\.id))
        let ordered = sensitive + widgets.filter { !sensitiveIDs.contains($0.id) }
        let names = ordered.map(\.displayName).formatted(.list(type: .and))
        var message = ""
        if !sensitive.isEmpty {
            let names = sensitive.map(\.displayName).formatted(.list(type: .and))
            message = String(localized: "Sensitive access: \(names).", comment: "Privacy: Allow All confirmation, widgets with secrets, vault or environment access") + " "
        }
        message += String(localized: "\(names) will run the commands, reach the hosts and read the paths they declared, with your access.", comment: "Privacy: Allow All confirmation")
        return message
    }

    /// The neutral line above the waiting groups.
    static func waitingLine(_ waiting: [LoadedWidget]) -> String {
        waiting.count == 1
            ? String(localized: "1 widget is waiting for you", comment: "Privacy: above the waiting widgets")
            : String(localized: "\(waiting.count) widgets are waiting for you", comment: "Privacy: above the waiting widgets")
    }

    /// Allowed, waiting and (when any) denied widgets, and how many of the
    /// allowed hold sensitive access: secrets, the vault, environment variables.
    static func stats(allowed: [LoadedWidget], waiting: [LoadedWidget], denied: [LoadedWidget],
                      unused: SettingsStat? = nil) -> [SettingsStat] {
        // Access, not requests: a widget waiting for you holds nothing yet.
        let sensitive = allowed.filter { widget in
            WidgetPermissionSummary.lines(for: widget.manifest).contains { $0.tone == .sensitive }
        }
        var stats = [
            SettingsStat(value: "\(allowed.count)", label: String(localized: "Allowed", comment: "Privacy summary: widgets allowed")),
            SettingsStat(value: "\(waiting.count)", label: String(localized: "Waiting for you", comment: "Privacy summary: widgets waiting for a decision"),
                         tone: waiting.isEmpty ? nil : PermissionWaiting.tone),
            SettingsStat(value: "\(sensitive.count)", label: String(localized: "Sensitive access", comment: "Privacy summary: widgets with access to secrets, the vault or environment variables")),
        ]
        if !denied.isEmpty {
            stats.append(SettingsStat(value: "\(denied.count)", label: String(localized: "Denied", comment: "Privacy summary: widgets denied")))
        }
        // What the usage counts are for: the widgets you could do without.
        if let unused { stats.append(unused) }
        return stats
    }

    /// Access in effect, grouped by kind: allowed widgets and those that
    /// need no approval. Waiting and denied requests are not in effect.
    private var inEffectGroups: [PermissionInventory.Group] {
        PermissionInventory.inEffect(runtime.widgets.map {
            PermissionInventory.Input(id: $0.id, name: $0.displayName, manifest: $0.manifest,
                                      state: runtime.permissionState(for: $0))
        })
    }

    /// The access in effect grouped by kind, each kind expandable.
    @ViewBuilder private var capabilityRows: some View {
        ForEach(inEffectGroups, id: \.kind) { group in
            DisclosureGroup {
                ForEach(group.entries, id: \.self) { entry in
                    CapabilityEntryRow(entry: entry)
                }
            } label: {
                Label {
                    Text(group.kind.title)
                    Text(group.widgetCount == 1
                         ? String(localized: "1 widget")
                         : String(localized: "\(group.widgetCount) widgets"))
                } icon: {
                    Image(systemName: group.kind.symbol)
                }
            }
        }
    }

    /// One command, host or path, and the widgets that may use it.
    private struct CapabilityEntryRow: View {
        let entry: PermissionInventory.Entry

        var body: some View {
            VStack(alignment: .leading, spacing: Spacing.hair) {
                if !entry.detail.isEmpty {
                    Text(entry.detail)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
                Text(entry.widgets.map { "\($0.name) (\(Self.stateText($0.state)))" }.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }

        static func stateText(_ state: WidgetRuntime.PermissionState) -> String {
            switch state {
            case .allowed: return String(localized: "allowed", comment: "Privacy by capability: a widget's permission state")
            case .denied: return String(localized: "denied", comment: "Privacy by capability: a widget's permission state")
            case .notAsked: return String(localized: "waiting", comment: "Privacy by capability: a widget's permission state")
            case .notNeeded: return String(localized: "no approval needed", comment: "Privacy by capability: a widget's permission state")
            }
        }
    }

    private struct PermissionRow: View {
        @ObservedObject var runtime: WidgetRuntime
        let widget: LoadedWidget
        var isHighlighted = false

        var body: some View {
            let state = runtime.permissionState(for: widget)
            HStack(alignment: .top, spacing: Spacing.s) {
                WidgetMark(widget: widget, runtime: runtime)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(widget.displayName).font(.headline)
                    if state == .notAsked, let purpose = WidgetRuntime.permissionPurpose(for: widget) {
                        Text(purpose)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    FlowLayout {
                        ForEach(WidgetPermissionSummary.lines(for: widget.manifest), id: \.self) { line in
                            PermissionChip(line: line)
                        }
                    }
                }
                Spacer(minLength: Spacing.xs)
                switch state {
                case .allowed:
                    // Always there for keyboard, VoiceOver and automation;
                    // quiet (text until hovered) because the decision is made.
                    Button("Revoke") {
                        runtime.revokePermissions(widgetID: widget.id)
                        ToastCenter.shared.show(String(localized: "\(widget.displayName) stopped until you allow it again"), on: .hub)
                    }
                        .buttonStyle(.glass(.plain))
                        .controlSize(.small)
                        // One per row: the name says which widget it stops.
                        .accessibilityLabel(Text("Revoke \(widget.displayName)"))
                        .help("Stop this widget until you allow it again")
                    // The check in the success colour; multicolour drew it
                    // in the accent (blue).
                    Label {
                        Text("Allowed")
                    } icon: {
                        Image(systemName: StatusTone.success.symbol)
                            .foregroundStyle(StatusTone.success.color)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
                case .denied:
                    PermissionDecisionButtons(widgetName: widget.displayName) {
                        runtime.approvePermissions(widgetID: widget.id)
                    }
                case .notAsked:
                    PermissionDecisionButtons(
                        widgetName: widget.displayName,
                        onDeny: { runtime.denyPermissions(widgetID: widget.id) },
                        onAllow: { runtime.approvePermissions(widgetID: widget.id) }
                    )
                case .notNeeded:
                    EmptyView()
                }
            }
            .padding(.vertical, Spacing.xxs)
            .contentShape(Rectangle())
            .jumpHighlight(isHighlighted, tone: PermissionWaiting.tone)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(widget.displayName)
        }
    }
}

// MARK: - Advanced

struct AdvancedSettingsPage: View {
    @ObservedObject var appPrefs: AppPrefs
    @ObservedObject var runtime: WidgetRuntime
    /// Observed separately: refresh stats deliberately do not fire the
    /// runtime's `objectWillChange` (see `RefreshStatsModel`).
    @ObservedObject private var refreshStats: RefreshStatsModel
    @State private var confirmingReset = false
    /// Counts and timings per row: off by default, they are for debugging.
    @State private var showsTiming: Bool
    /// The row the Failing figure asked to jump to, until it is shown.
    @State private var jumpRequest: String?
    /// The row the Failing figure jumped to, lit briefly.
    @State private var highlightedID: String?
    @Environment(\.undoManager) private var undoManager

    init(appPrefs: AppPrefs, runtime: WidgetRuntime, showsTiming: Bool = false) {
        self.appPrefs = appPrefs
        self.runtime = runtime
        _showsTiming = State(initialValue: showsTiming)
        _refreshStats = ObservedObject(wrappedValue: runtime.refreshStats)
    }

    var body: some View {
        page
            .settingsJump(request: $jumpRequest, targetIDs: historyRows.map(\.widget.id),
                          highlightedID: $highlightedID)
    }

    @ViewBuilder
    private var page: some View {
        SettingsPage(.advanced, stats: stats) {
            Section {
                // The multiplier scales every widget's interval, so a larger
                // number means waiting longer between refreshes.
                Picker(selection: Binding(
                    get: { appPrefs.preferences.refreshMultiplier },
                    set: { value in appPrefs.update { $0.refreshMultiplier = value } }
                )) {
                    Text("Faster").tag(0.5)
                    Text("Normal").tag(1.0)
                    Text("Slower").tag(2.0)
                    Text("Slowest").tag(4.0)
                } label: {
                    Text("Refresh speed")
                }
                // Four values of one thing: segmented (the rule atop Components).
                .pickerStyle(.segmented)
                .accessibilityLabel("Refresh speed")
                Text(Self.refreshSpeedEffect(appPrefs.preferences.refreshMultiplier))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle(isOn: Binding(
                    get: { appPrefs.preferences.pauseWhenClosed },
                    set: { value in appPrefs.update { $0.pauseWhenClosed = value } }
                )) {
                    Text("Pause while the popup is closed")
                    Text("Hidden widgets stop refreshing until you open the popup. Menu bar and Dock widgets keep updating; remove them from those surfaces to stop their background updates.")
                }
                .accessibilityLabel("Pause while the popup is closed")
                Text("When this is off, script widgets can keep their timers running in the background. When it is on, those timers pause too, and anything they missed runs once when you next see the widget.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Battery and Network")
                    .settingsSectionTitle()
            }

            Section {
                if runtime.widgets.isEmpty {
                    Text("No widgets installed yet.")
                        .foregroundStyle(.secondary)
                } else {
                    // Failing first, so the red figure above leads somewhere.
                    ForEach(historyRows, id: \.widget.id) { row in
                        DiagnosticsRow(widget: row.widget, runtime: runtime,
                                       stats: refreshStats.stats[row.widget.id],
                                       group: row.group,
                                       showsTiming: showsTiming,
                                       isHighlighted: highlightedID == row.widget.id)
                            // The Failing figure's scroll target; a grouped
                            // Form needs it explicit (as the Shelf's rows have).
                            .id(row.widget.id)
                    }
                }
            } header: {
                Text("Refresh History")
                    .settingsSectionTitle()
            } footer: {
                HStack {
                    Text("How each widget's recent refreshes went.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        showsTiming.toggle()
                    } label: {
                        showsTiming ? Text("Hide Timing") : Text("Show Timing")
                    }
                    .buttonStyle(.link)
                    .help("Show how many refreshes worked and failed, and how long the last one took")
                    Button("Open Logs", action: Self.openLogsFolder)
                        .buttonStyle(.link)
                }
            }

            SetupTransferSection()

            Section {
                LabeledContent {
                    Button("Reset Layout…", role: .destructive) { confirmingReset = true }
                        .disabled(!runtime.hasLayoutChanges)
                } label: {
                    Text("Reset layout")
                    Text("Put every widget back on its original page, in its original order and size.")
                }
            }

            PrefsErrorSection(appPrefs: appPrefs)
        }
        .confirmationDialog(
            "Reset the layout of every page?",
            isPresented: $confirmingReset
        ) {
            Button("Reset Layout", role: .destructive) {
                runtime.changeLayout(String(localized: "Reset Layout"), undoManager: undoManager) {
                    runtime.resetLayout()
                }
            }
        } message: {
            Text("Pages, order, and sizes go back to each widget's defaults. Widgets and their settings stay.")
        }
    }

    /// What the chosen speed does, in terms of what the user sees.
    static func refreshSpeedEffect(_ multiplier: Double) -> String {
        switch multiplier {
        case ..<1: return String(localized: "Widgets refresh twice as often as they ask to. Readings stay fresher; battery and network work harder.")
        case 1: return String(localized: "Each widget refreshes as often as it asks to.")
        case ...2: return String(localized: "Widgets wait twice as long between refreshes, for longer battery life and less network use.")
        default: return String(localized: "Widgets wait four times as long between refreshes: the least battery and network use, the oldest readings.")
        }
    }

    /// The widgets in Refresh History order, each with the group its row,
    /// and the figures above, are drawn from.
    private var historyRows: [(widget: LoadedWidget, group: RefreshHistoryGroup)] {
        let rows = runtime.widgets.map { widget in
            (widget: widget,
             group: RefreshHistoryGroup(lastOutcomeWasSuccess: refreshStats.stats[widget.id]?.lastOutcomeWasSuccess,
                                        permission: runtime.permissionState(for: widget)))
        }
        return Self.refreshHistoryOrder(rows) { $0.group }
    }

    /// What a Refresh History row says about a widget. One classification
    /// for the row and the page's figures, so they never disagree.
    enum RefreshHistoryGroup: Equatable {
        /// The last refresh failed and nothing else is holding it back.
        case failing
        /// It will not run until it is allowed; any earlier error is stale.
        case waitingForPermission
        /// It has not refreshed yet.
        case notRunYet
        /// The last refresh worked.
        case working

        init(lastOutcomeWasSuccess: Bool?, permission: WidgetRuntime.PermissionState) {
            // Permission first: a widget blocked now says so, whether its
            // last run worked (then revoked) or failed.
            if permission == .notAsked || permission == .denied {
                self = .waitingForPermission
                return
            }
            switch lastOutcomeWasSuccess {
            case .some(false): self = .failing
            case nil: self = .notRunYet
            case .some(true): self = .working
            }
        }

        /// The order of the list: what needs you first.
        var rank: Int {
            switch self {
            case .failing: return 0
            case .waitingForPermission, .notRunYet: return 1
            case .working: return 2
            }
        }
    }

    /// Failing, then waiting for permission or not run, then working; within
    /// a group the runtime's order stays (a stable sort).
    static func refreshHistoryOrder<Item>(_ items: [Item], group: (Item) -> RefreshHistoryGroup) -> [Item] {
        items.enumerated()
            .map { (offset: $0.offset, rank: group($0.element).rank, item: $0.element) }
            .sorted { ($0.rank, $0.offset) < ($1.rank, $1.offset) }
            .map(\.item)
    }

    /// The page's figures, from the same groups as the rows.
    struct RefreshHistorySummary: Equatable {
        var working = 0
        var failing = 0
        /// Waiting for permission or for a first refresh.
        var waiting = 0
        /// Where the Failing figure jumps: the first failing row.
        var firstFailingID: String?
    }

    /// Counts `rows` (already in list order) into the page's figures.
    static func refreshHistorySummary(_ rows: [(id: String, group: RefreshHistoryGroup)]) -> RefreshHistorySummary {
        var summary = RefreshHistorySummary()
        for row in rows {
            switch row.group {
            case .working: summary.working += 1
            case .failing:
                summary.failing += 1
                if summary.firstFailingID == nil { summary.firstFailingID = row.id }
            case .waitingForPermission, .notRunYet: summary.waiting += 1
            }
        }
        return summary
    }

    /// Whether a failure's fix is in the widget's Settings (an allowed
    /// folder, a token, an address), so Settings… leads instead of Retry.
    /// An undeclared capability is not: its fix is a widget update.
    static func fixLeadsToSettings(_ explanation: ErrorExplanation) -> Bool {
        explanation.fixIsInWidgetSettings
    }

    /// How the widgets' last refreshes went, as the page's figures. Failing
    /// jumps to the first failing row.
    private var stats: [SettingsStat] {
        let summary = Self.refreshHistorySummary(historyRows.map { (id: $0.widget.id, group: $0.group) })
        return [
            SettingsStat(value: "\(summary.working)",
                         label: String(localized: "Working", comment: "Advanced summary: widgets whose last refresh worked")),
            SettingsStat(value: "\(summary.failing)",
                         label: String(localized: "Failing", comment: "Advanced summary: widgets whose last refresh failed"),
                         tone: summary.failing > 0 ? .critical : nil,
                         action: summary.firstFailingID.map { id -> () -> Void in { jumpRequest = id } },
                         actionHint: summary.firstFailingID == nil ? nil : String(localized: "Shows the first failing widget")),
            SettingsStat(value: "\(summary.waiting)",
                         label: String(localized: "Waiting", comment: "Advanced summary: widgets waiting for permission or for their first refresh")),
        ]
    }

    static func openLogsFolder() {
        let logs = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/BarShelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        NSWorkspace.shared.open(logs)
    }
}

extension AdvancedSettingsPage {
    /// What a working widget last failed with. A widget that is failing or
    /// waiting for permission has something newer to say.
    static func recoveredFailure(_ stats: WidgetRefreshStats?, group: RefreshHistoryGroup) -> (error: String, date: Date)? {
        guard group == .working,
              let error = stats?.recoveredError, !error.isEmpty,
              let date = stats?.recoveredErrorAt else { return nil }
        return (error, date)
    }
}

/// One widget's refresh record: whether the last one worked and when. A
/// failing row says why in plain words, offers the fix, and keeps the raw
/// error behind Details, as the card does; counts and timings show only
/// with Show Timing.
private struct DiagnosticsRow: View {
    let widget: LoadedWidget
    let runtime: WidgetRuntime
    let stats: WidgetRefreshStats?
    let group: AdvancedSettingsPage.RefreshHistoryGroup
    let showsTiming: Bool
    let isHighlighted: Bool
    @State private var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            LabeledContent {
                if hasRun || group == .waitingForPermission {
                    VStack(alignment: .trailing, spacing: Spacing.hair) {
                        Label(outcome.text, systemImage: outcome.tone.symbol)
                            .foregroundStyle(outcome.tone.color)
                        if showsTiming, hasRun {
                            Text(detail)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    // Before the first run there is one thing to say, once.
                    Text(outcome.text).foregroundStyle(.secondary)
                }
            } label: {
                HStack(spacing: Spacing.xs) {
                    WidgetMark(widget: widget, runtime: runtime)
                    VStack(alignment: .leading, spacing: Spacing.hair) {
                        Text(widget.displayName)
                        if hasRun {
                            Text(lastRefresh)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            switch group {
            case .failing:
                failure(ErrorExplainer.explain(stats?.lastError ?? "", context: .refresh))
            case .waitingForPermission:
                permissionBlock
            case .working:
                if let recovered { recoveredFailure(recovered.error, at: recovered.date) }
            case .notRunYet:
                EmptyView()
            }
        }
        .jumpHighlight(isHighlighted, tone: .critical)
        .accessibilityElement(children: hasControls ? .contain : .combine)
    }

    /// Why it failed, what to try, the buttons that try it (the one the fix
    /// names first), and the raw error behind Details: what the card shows.
    private func failure(_ explanation: ErrorExplanation) -> some View {
        let settingsFirst = AdvancedSettingsPage.fixLeadsToSettings(explanation)
        return VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(explanation.cause)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Text(explanation.fix)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Spacing.xxs) {
                if settingsFirst {
                    settingsButton.buttonStyle(.glass(.primary))
                    retryButton.buttonStyle(.glass(.plain))
                } else {
                    retryButton.buttonStyle(.glass(.primary))
                    settingsButton.buttonStyle(.glass(.plain))
                }
                detailsButton
                popupButton
            }
            .controlSize(.small)
            if showsDetails, let error = stats?.lastError, !error.isEmpty {
                RawErrorText(error: error)
            }
        }
        // Under the name, past the widget's mark.
        .padding(.leading, Spacing.l)
    }

    /// The last failure of a widget that works again, shown with the counts:
    /// "56 failed" alone does not say why.
    private var recovered: (error: String, date: Date)? {
        guard showsTiming else { return nil }
        return AdvancedSettingsPage.recoveredFailure(stats, group: group)
    }

    private var hasControls: Bool {
        group == .failing || group == .waitingForPermission || recovered != nil
    }

    private func recoveredFailure(_ error: String, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Last failed \(date.formatted(.relative(presentation: .named)))",
                 comment: "A widget that works again; when its refresh last failed, as a relative time")
            Text(ErrorExplainer.explain(error, context: .refresh).cause)
                .fixedSize(horizontal: false, vertical: true)
            detailsButton.controlSize(.small)
            if showsDetails { RawErrorText(error: error) }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.leading, Spacing.l)
    }

    /// Blocked by permission now: Allow… leads; an error from before the
    /// block stays behind Details.
    private var permissionBlock: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.xxs) {
                // The Privacy page shows what it may do before you allow it.
                Button("Allow…") { HubWindowController.shared.showPrivacy(widgetID: widget.id) }
                    .buttonStyle(.glass(.primary))
                    .accessibilityLabel(Text("Allow \(widget.displayName)"))
                if staleError != nil { detailsButton }
                popupButton
            }
            .controlSize(.small)
            if showsDetails, let error = staleError {
                RawErrorText(error: error)
            }
        }
        .padding(.leading, Spacing.l)
    }

    private var staleError: String? {
        guard let error = stats?.lastError, !error.isEmpty else { return nil }
        return error
    }

    private var retryButton: some View {
        Button("Retry") { runtime.requestRefresh(widgetID: widget.id, feedbackOn: .hub) }
            .accessibilityLabel(Text("Refresh \(widget.displayName)"))
    }

    private var settingsButton: some View {
        Button("Settings…") { HubWindowController.shared.showWidgetSettings(widgetID: widget.id) }
            .accessibilityLabel(Text("Open \(widget.displayName) settings"))
    }

    /// The raw error, as the card's Details shows it.
    private var detailsButton: some View {
        Button {
            showsDetails.toggle()
        } label: {
            showsDetails ? Text("Hide Details") : Text("Details")
        }
        .buttonStyle(.glass(.plain))
    }

    private var popupButton: some View {
        Button("Show in Popup") { WidgetInstaller.shared.reveal(widgetID: widget.id) }
            .buttonStyle(.glass(.plain))
            .help("Open the popup at this widget’s card")
    }

    private var outcome: (text: String, tone: StatusTone) {
        switch group {
        case .waitingForPermission: return (PermissionWaiting.title, PermissionWaiting.tone)
        case .working: return (String(localized: "Working", comment: "A widget's last refresh succeeded"), .success)
        case .failing: return (String(localized: "Failing", comment: "A widget's last refresh failed"), .critical)
        case .notRunYet: return (String(localized: "Not run yet"), .info)
        }
    }

    private var hasRun: Bool { stats?.lastOutcomeWasSuccess != nil }

    private var detail: String {
        let ok = stats?.successCount ?? 0
        let failed = stats?.failureCount ?? 0
        let duration = stats?.lastDurationMs.map { String(localized: "\(Int($0.rounded())) ms", comment: "A duration in milliseconds") } ?? "–"
        return String(localized: "\(ok) ok · \(failed) failed · \(duration)", comment: "Refresh counts: successful, failed, and how long the last one took")
    }

    private var lastRefresh: String {
        guard let last = stats?.lastRefreshAt else { return String(localized: "Never refreshed") }
        return String(localized: "Refreshed \(last.formatted(.relative(presentation: .named)))")
    }
}
