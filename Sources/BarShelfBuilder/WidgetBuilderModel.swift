import AppKit
import Foundation
import MenubucketCore

/// Wizard state for the widget builder. Steps: source → display → details.
/// The model owns the "test run" (executes the source once, detects JSON,
/// exposes field keys) and the live preview (runs the real WorkflowEngine on
/// the scaffolded workflow), so the preview is what the widget will actually
/// render — not a mock.
@MainActor
package final class WidgetBuilderModel: ObservableObject {
    package enum Step: Int, CaseIterable {
        case source, display, details
        package var title: String {
            switch self {
            // Not "Source": a word for developers.
            case .source: return String(localized: "Data Source", comment: "Widget builder step title: where the widget's data comes from")
            case .display: return String(localized: "Display", comment: "Widget builder step title")
            case .details: return String(localized: "Details", comment: "Widget builder step title")
            }
        }
    }

    package enum SourceKind: String, CaseIterable, Identifiable {
        case command, shellScript, httpJSON, pastedJSON, folder, staticText
        package var id: String { rawValue }
        package var label: String {
            switch self {
            case .command: return String(localized: "Run a command")
            case .shellScript: return String(localized: "Shell script")
            case .httpJSON: return String(localized: "HTTP JSON")
            case .pastedJSON: return String(localized: "Paste JSON")
            case .folder: return String(localized: "Watch a folder")
            case .staticText: return String(localized: "Static text")
            }
        }
        /// One line under the choice: what it is for.
        package var summary: String {
            switch self {
            case .command: return String(localized: "Runs a command line tool and shows what it prints.")
            case .shellScript: return String(localized: "Several commands joined with pipes, run as one script.")
            case .httpJSON: return String(localized: "Reads a web address that answers in JSON, such as an API.")
            case .pastedJSON: return String(localized: "Shows JSON you paste in. Good for trying a layout.")
            case .folder: return String(localized: "Lists the newest files in a folder.")
            case .staticText: return String(localized: "Text you type, such as a note or a link list.")
            }
        }
        package var symbol: String {
            switch self {
            case .command: return "terminal"
            case .shellScript: return "chevron.left.forwardslash.chevron.right"
            case .httpJSON: return "network"
            case .pastedJSON: return "curlybraces"
            case .folder: return "folder"
            case .staticText: return "text.alignleft"
            }
        }
    }

    /// One HTTP request header (auth etc.) for the HTTP JSON source.
    package struct HeaderPair: Identifiable, Equatable {
        package let id = UUID()
        package var key: String = ""
        package var value: String = ""

        package init() {}
    }

    package struct CommandTemplate: Identifiable, Equatable {
        package let id: String
        package let title: String
        package let command: String
        package let suggestedName: String
        package let suggestedIcon: String
    }

    package static let commandTemplates: [CommandTemplate] = [
        .init(
            id: "github-actions",
            title: String(localized: "GitHub Actions runs"),
            command: "gh run list --limit 5 --json name,status,conclusion",
            suggestedName: "GitHub Actions",
            suggestedIcon: "bolt.fill"
        ),
        .init(
            id: "kubernetes-pods",
            title: String(localized: "Kubernetes pods"),
            command: "kubectl get pods -o json | jq '[.items[] | {name: .metadata.name, phase: .status.phase}]'",
            suggestedName: "Kubernetes Pods",
            suggestedIcon: "network"
        ),
        .init(
            id: "disk-usage",
            title: String(localized: "Disk usage"),
            command: #"df -h / | tail -1 | awk '{print "{\"used\":\""$3"\",\"free\":\""$4"\",\"pct\":\""$5"\"}"}'"#,
            suggestedName: "Disk Usage",
            suggestedIcon: "gauge.with.dots.needle.50percent"
        ),
        .init(
            id: "homebrew-outdated",
            title: String(localized: "Homebrew outdated"),
            command: "brew outdated --json=v2 | jq '[.formulae[] | {name, current: .installed_versions[0], latest: .current_version}]'",
            suggestedName: "Homebrew Outdated",
            suggestedIcon: "cube.box"
        ),
        .init(
            id: "docker-containers",
            title: String(localized: "Docker containers"),
            command: "docker ps --format '{{json .}}' | jq -s '[.[] | {name: .Names, status: .Status}]'",
            suggestedName: "Docker Containers",
            suggestedIcon: "cube.box"
        ),
        .init(
            id: "recent-git-commits",
            title: String(localized: "Recent git commits"),
            command: #"git -C ~/your/repo log -5 --pretty=format:'{"hash":"%h","msg":"%s"}' | jq -s ."#,
            suggestedName: "Recent Commits",
            suggestedIcon: "clock"
        ),
    ]

    package enum DisplayKind: String, CaseIterable, Identifiable {
        case list, grid, table, value, meter, text
        package var id: String { rawValue }
        package var label: String {
            switch self {
            case .list: return String(localized: "List", comment: "Widget display style")
            case .grid: return String(localized: "Grid", comment: "Widget display style")
            case .table: return String(localized: "Table", comment: "Widget display style")
            case .value: return String(localized: "Single value")
            case .meter: return String(localized: "Meter", comment: "Widget display style")
            case .text: return String(localized: "Plain text")
            }
        }
    }

    /// Per-row click action for list/table displays.
    package enum RowActionKind: String, CaseIterable, Identifiable {
        case none, copy, openURL, openFile
        /// What Create offers. Not `openFile`: BarShelf opens only files under
        /// folders the widget declares, and these widgets declare none.
        package static let offered: [RowActionKind] = [.none, .copy, .openURL]
        package var id: String { rawValue }
        package var label: String {
            switch self {
            case .none: return String(localized: "Nothing", comment: "Row click action: do nothing")
            case .copy: return String(localized: "Copy a field")
            case .openURL: return String(localized: "Open a field as a URL")
            case .openFile: return String(localized: "Open a field as a file")
            }
        }
        /// Label for the field being acted on.
        package var fieldPrompt: String {
            switch self {
            case .none: return ""
            case .copy: return String(localized: "Field to copy")
            case .openURL: return String(localized: "URL field")
            case .openFile: return String(localized: "File-path field")
            }
        }
    }

    /// A meter's drawing style in the builder (mirrors scaffold `MeterStyle`).
    package enum MeterStyle: String, CaseIterable, Identifiable {
        case bar, ring
        package var id: String { rawValue }
        package var label: String { self == .bar ? String(localized: "Bar", comment: "Meter style") : String(localized: "Ring", comment: "Meter style") }
    }

    /// One editable meter in the display step: a numeric field scaled by
    /// `maxValue`, with an optional label and a bar/ring style.
    package struct MeterSpec: Identifiable, Equatable {
        package let id = UUID()
        package var field = ""
        package var maxValue: Double = 100
        package var label = ""
        package var style: MeterStyle = .bar
        package var showsPercent = false

        package init() {}
    }

    @Published package var step: Step = .source

    // Source
    @Published package var sourceKind: SourceKind = .command
    // A test run's result belongs to the text it ran: editing that text drops it.
    @Published package var commandText = "" {
        didSet { if commandText != oldValue { invalidateTest() } }
    }
    @Published package var scriptText = "# Any shell — pipe, jq, awk…\necho '{\"value\": 42}'" {
        didSet { if scriptText != oldValue { invalidateTest() } }
    }
    @Published package var httpURL = "https://api.github.com/repos/Open330/barshelf" {
        didSet { if httpURL != oldValue { invalidateTest() } }
    }
    @Published package var httpHeaders: [HeaderPair] = [] {
        // An empty row is not sent, so adding one changes nothing.
        didSet { if Self.sentHeaders(httpHeaders) != Self.sentHeaders(oldValue) { invalidateTest() } }
    }
    @Published package var pastedJSONText = """
    [
      { "name": "Deploy API", "status": "success", "age": "2m ago" },
      { "name": "Nightly checks", "status": "running", "age": "14m ago" }
    ]
    """
    @Published package var folderPath = "~/Downloads"
    @Published package var folderLimit = 12
    @Published package var staticContent = "Hello from BarShelf"

    // Test-run results (command source)
    @Published package var testRunning = false
    @Published package var testOutput = ""
    @Published package var testError: String?
    /// Non-nil when stdout parsed as JSON — drives field pickers.
    @Published package var detectedIsJSONArray = false
    @Published package var detectedFields: [String] = []
    private var lastJSON: JSONValue?
    /// Counts test runs, so one still going when its source changes is ignored.
    private var testGeneration = 0

    // Display
    @Published package var displayKind: DisplayKind = .list {
        didSet { if !suggestingDisplay { displayChosen = true } }
    }
    /// What the last test result filled in by itself. New data replaces it, but
    /// not a field someone chose.
    private var filledListField = ""
    private var filledValuePath = ""
    private var filledColumns: [WidgetBuilderScaffold.Column] = []
    /// The person picked the display; a test result no longer changes it.
    private var displayChosen = false
    private var suggestingDisplay = false
    @Published package var listField = ""
    /// Optional second line (subtitle) and trailing (right-aligned) fields for
    /// list rows — native title + subtitle + status rows.
    @Published package var listSecondaryField = ""
    @Published package var listTrailingField = ""
    @Published package var valuePath = ""
    @Published package var valueCaption = ""
    /// One or more meters (display step). Each renders as a bar or ring; the
    /// scaffold stacks them into a grouped meter panel.
    @Published package var meters: [MeterSpec] = [MeterSpec()]
    @Published package var tableColumns: [WidgetBuilderScaffold.Column] = []

    // Refine (list/table over a structured source)
    @Published package var filterEnabled = false
    @Published package var filterField = ""
    @Published package var filterIsNot = false
    @Published package var filterValue = ""
    @Published package var sortEnabled = false
    @Published package var sortField = ""
    @Published package var sortDescending = false
    @Published package var limitEnabled = false
    @Published package var limitCount = 10
    @Published package var rowActionKind: RowActionKind = .none
    @Published package var rowActionField = ""

    // Details
    @Published package var name = ""
    @Published package var icon = "square.grid.2x2"
    @Published package var group = "My Widgets"
    /// Typing a new page's name, rather than picking a page.
    @Published package var addingGroup = false
    @Published package var size = "M"
    /// nil → onOpen only; otherwise interval seconds.
    @Published package var refreshSeconds: Int? = nil
    @Published package var appearanceAccent: String?
    @Published package var appearanceDensity: WidgetAppearance.Density = .regular
    @Published package var appearanceShowHeader = true
    @Published package var showInMenuBar = true

    // Result
    @Published package var createdPath: URL?
    /// The created widget's id, to show it in the popup.
    @Published package var createdWidgetID: String?
    @Published package var createError: String?

    package var existingGroups: [String]
    package var onClose: (() -> Void)?
    package var onCreated: ((String, Bool) -> Void)?

    private let exec = ExecService()
    private var userEditedName = false
    /// What the person picked or typed in the icon picker; nil is "Default".
    /// `icon` follows it only while it names a real SF Symbol.
    private var chosenIcon: String?
    private static let defaultIcon = "square.grid.2x2"
    /// The icon the widget gets when nobody picks one: the template's, or a grid.
    private var suggestedIcon = WidgetBuilderModel.defaultIcon

    private var pristineSignature: [String] = []

    package init(existingGroups: [String]) {
        self.existingGroups = existingGroups
        self.group = existingGroups.first ?? "My Widgets"
        pristineSignature = draftSignature
    }

    // MARK: - Step gating

    package var canAdvanceFromSource: Bool {
        switch sourceKind {
        case .command: return !commandText.trimmingCharacters(in: .whitespaces).isEmpty
        case .shellScript: return !scriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .httpJSON: return httpURLHost != nil
        case .pastedJSON: return parsedPastedJSON != nil
        case .folder: return !folderPath.trimmingCharacters(in: .whitespaces).isEmpty
        case .staticText: return !staticContent.isEmpty
        }
    }

    /// Displays valid for the current source: a plain-text command or static
    /// text can only render as text/value; folder is always a list.
    package var availableDisplays: [DisplayKind] {
        switch sourceKind {
        case .folder:
            return [.list, .grid]
        case .staticText:
            return [.text]
        case .command, .shellScript, .httpJSON, .pastedJSON:
            return [.list, .table, .value, .meter, .text]
        }
    }

    package var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && canAdvanceFromSource
    }

    // MARK: - Details prefill

    package func applyCommandTemplate(_ template: CommandTemplate) {
        commandText = template.command
        invalidateTest(clearFieldMappings: true)
        if !userEditedName {
            name = template.suggestedName
        }
        suggestedIcon = template.suggestedIcon
        resolveIcon()
    }

    package func selectSource(_ kind: SourceKind) {
        let changed = sourceKind != kind
        sourceKind = kind
        if changed {
            invalidateTest(clearFieldMappings: true)
            // A template's icon belongs to the source it came with.
            suggestedIcon = Self.defaultIcon
            resolveIcon()
        }
        if !availableDisplays.contains(displayKind) {
            suggestDisplay(availableDisplays.first ?? .text)
        }
        if kind == .pastedJSON {
            analyzePastedJSON()
        }
    }

    package func setName(_ value: String) {
        userEditedName = true
        name = value
    }

    /// The icon picker's choice: `nil` is "Default", the suggested icon. A
    /// name that is not an SF Symbol is kept for the field but never written
    /// to the manifest.
    package var iconChoice: String? {
        get { chosenIcon }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            chosenIcon = trimmed.isEmpty ? nil : trimmed
            resolveIcon()
        }
    }

    package static func isKnownSymbol(_ name: String) -> Bool {
        NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
    }

    private func resolveIcon() {
        if let chosenIcon, Self.isKnownSymbol(chosenIcon) {
            icon = chosenIcon
        } else {
            icon = suggestedIcon
        }
    }

    // MARK: - Command test run

    package func runTest() {
        let argv = testArgv
        guard let first = argv.first, !first.isEmpty else { return }
        invalidateTest()
        testRunning = true
        let generation = testGeneration

        Task {
            let result = await exec.run(
                command: argv,
                discover: [first, "PATH"],
                timeoutMs: 10_000,
                workingDirectory: nil
            )
            await MainActor.run {
                guard generation == self.testGeneration else { return }
                self.testRunning = false
                switch result {
                case let .failure(error):
                    self.testError = error.localizedDescription
                case let .success(data):
                    let text = String(data: data, encoding: .utf8) ?? ""
                    self.testOutput = String(text.prefix(4_000))
                    self.analyzeJSON(data)
                }
            }
        }
    }

    package func fetchHTTPPreview() {
        let params: HttpSource.Params
        do {
            var object: [String: JSONValue] = ["url": .string(httpURL)]
            let headers = headerDictionary
            if !headers.isEmpty {
                object["headers"] = .object(headers.mapValues { .string($0) })
            }
            params = try HttpSource.Params(from: .object(object))
        } catch {
            testError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return
        }

        invalidateTest()
        testRunning = true
        let generation = testGeneration
        Task {
            do {
                let json = try await HttpSource.fetch(params)
                let data = try JSONEncoder().encode(json)
                await MainActor.run {
                    guard generation == self.testGeneration else { return }
                    self.testRunning = false
                    self.testOutput = String(data: data, encoding: .utf8) ?? String(describing: json)
                    self.applyDetectedJSON(json)
                    self.testError = nil
                }
            } catch {
                await MainActor.run {
                    guard generation == self.testGeneration else { return }
                    self.testRunning = false
                    // With macOS's error code: its words are in the
                    // user's language, which the explanation cannot read.
                    self.testError = ErrorText.message(for: error)
                }
            }
        }
    }

    package func useSampleJSON() {
        let sample: JSONValue = .array([
            .object([
                "name": .string("Deploy API"),
                "status": .string("success"),
                "age": .string("2m ago"),
            ]),
            .object([
                "name": .string("Nightly checks"),
                "status": .string("running"),
                "age": .string("14m ago"),
            ]),
            .object([
                "name": .string("Docs publish"),
                "status": .string("queued"),
                "age": .string("1h ago"),
            ]),
        ])
        invalidateTest()
        applyDetectedJSON(sample)
        if let data = try? JSONEncoder().encode(sample),
           let text = String(data: data, encoding: .utf8) {
            testOutput = text
            if sourceKind == .pastedJSON {
                pastedJSONText = text
            }
        }
        testError = nil
    }

    package func setPastedJSON(_ value: String) {
        pastedJSONText = value
        analyzePastedJSON()
    }

    /// Forgets the last test result and ignores one still running. Another
    /// source or template also starts the display and field choices afresh:
    /// they were made for data that is gone.
    private func invalidateTest(clearFieldMappings: Bool = false) {
        testGeneration += 1
        testRunning = false
        testError = nil
        testOutput = ""
        lastJSON = nil
        detectedFields = []
        detectedIsJSONArray = false
        if clearFieldMappings {
            listField = ""
            valuePath = ""
            tableColumns = []
            listSecondaryField = ""
            listTrailingField = ""
            meters = [MeterSpec()]
            filterEnabled = false
            filterField = ""
            filterValue = ""
            sortEnabled = false
            sortField = ""
            rowActionKind = .none
            rowActionField = ""
            displayChosen = false
            suggestDisplay(.list)
        }
    }

    /// Follows the data until someone picks a display: a list of a single
    /// object, or of plain text, makes a widget that only shows an error.
    private func suggestDisplay(_ kind: DisplayKind) {
        guard !displayChosen, availableDisplays.contains(kind), kind != displayKind else { return }
        suggestingDisplay = true
        displayKind = kind
        suggestingDisplay = false
    }

    private func analyzeJSON(_ data: Data) {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            suggestDisplay(.text)
            return
        }
        applyDetectedJSON(json)
    }

    private func analyzePastedJSON() {
        guard let data = pastedJSONText.data(using: .utf8),
              let json = try? JSONDecoder().decode(JSONValue.self, from: data)
        else {
            if sourceKind == .pastedJSON {
                lastJSON = nil
                detectedFields = []
                detectedIsJSONArray = false
            }
            return
        }
        applyDetectedJSON(json)
    }

    private func applyDetectedJSON(_ json: JSONValue) {
        lastJSON = json
        switch json {
        case let .array(items):
            detectedIsJSONArray = true
            suggestDisplay(.list)
            // Union of keys across the first few objects.
            var keys: [String] = []
            var seen: Set<String> = []
            for item in items.prefix(5) {
                if case let .object(obj) = item {
                    for key in obj.keys.sorted() where seen.insert(key).inserted {
                        keys.append(key)
                    }
                }
            }
            detectedFields = keys
            if listField.isEmpty || (listField == filledListField && !keys.contains(listField)) {
                filledListField = keys.first ?? ""
                listField = filledListField
            }
            fillValuePath(keys.first)
            if tableColumns.isEmpty || (tableColumns == filledColumns && !filledColumns.allSatisfy { keys.contains($0.field) }) {
                filledColumns = keys.prefix(2).map {
                    WidgetBuilderScaffold.Column(title: $0.capitalized, field: $0)
                }
                tableColumns = filledColumns
            }
        case let .object(obj):
            detectedIsJSONArray = false
            detectedFields = obj.keys.sorted()
            suggestDisplay(obj.isEmpty ? .text : .value)
            fillValuePath(detectedFields.first)
        default:
            detectedIsJSONArray = false
            detectedFields = []
            suggestDisplay(.text)
        }
    }

    private func fillValuePath(_ field: String?) {
        guard valuePath.isEmpty || (valuePath == filledValuePath && !detectedFields.contains(valuePath))
        else { return }
        filledValuePath = field ?? ""
        valuePath = filledValuePath
    }

    package var hasStructuredJSON: Bool { lastJSON != nil || parsedPastedJSON != nil }
    package var isCommandJSON: Bool { lastJSON != nil }

    package var usesStructuredSource: Bool {
        sourceKind == .command || sourceKind == .shellScript
            || sourceKind == .httpJSON || sourceKind == .pastedJSON
    }

    /// argv used for the source "test run" — a shell script runs under `/bin/sh -c`,
    /// and a command that uses shell syntax (pipes, globs, …) does too.
    private var testArgv: [String] {
        switch sourceKind {
        case .shellScript: return ["/bin/sh", "-c", scriptText]
        default: return Self.commandArgv(commandText)
        }
    }

    /// Non-empty request headers keyed for the HTTP source.
    private var headerDictionary: [String: String] { Self.sentHeaders(httpHeaders) }

    private static func sentHeaders(_ pairs: [HeaderPair]) -> [String: String] {
        var out: [String: String] = [:]
        for pair in pairs {
            let key = pair.key.trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { out[key] = pair.value }
        }
        return out
    }

    package var parsedPastedJSON: JSONValue? {
        guard let data = pastedJSONText.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    package var pastedJSONError: String? {
        pastedJSONText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? String(localized: "Paste JSON to continue.")
            : (parsedPastedJSON == nil ? String(localized: "JSON is not valid yet.") : nil)
    }

    private var httpURLHost: String? {
        guard let url = URL(string: httpURL),
              url.scheme?.lowercased() == "https",
              let host = url.host,
              !host.isEmpty
        else { return nil }
        return host
    }

    // MARK: - Spec assembly

    package func makeSpec(usePreviewDefaults: Bool = false) -> WidgetBuilderScaffold.Spec {
        let source: WidgetBuilderScaffold.Source
        switch sourceKind {
        case .command:
            let structuredDisplay = effectiveDisplay != .text
            source = .command(argv: Self.commandArgv(commandText), json: isCommandJSON || structuredDisplay)
        case .shellScript:
            let structuredDisplay = effectiveDisplay != .text
            source = .command(
                argv: ["/bin/sh", "-c", scriptText],
                json: isCommandJSON || structuredDisplay
            )
        case .httpJSON:
            source = .httpJSON(
                url: httpURL.trimmingCharacters(in: .whitespacesAndNewlines),
                headers: headerDictionary
            )
        case .pastedJSON:
            source = .staticJSON(parsedPastedJSON ?? Self.placeholderJSON)
        case .folder:
            source = .folder(
                path: (folderPath as NSString).expandingTildeInPath,
                limit: max(1, folderLimit)
            )
        case .staticText:
            source = .staticText(staticContent)
        }

        let display: WidgetBuilderScaffold.Display
        switch effectiveDisplay {
        case .list:
            display = .list(field: sourceKind == .folder ? nil : nonEmpty(listField))
        case .grid:
            // Folder grid is driven by `folderGrid`; the display value is unused.
            display = .list(field: nil)
        case .table:
            display = .table(columns: tableColumns.filter { !$0.field.isEmpty })
        case .value:
            display = .value(valuePath: listOrValuePath(), caption: nonEmpty(valueCaption))
        case .meter:
            let built = meters
                .filter { !$0.field.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { spec in
                    WidgetBuilderScaffold.Meter(
                        valuePath: spec.field.trimmingCharacters(in: .whitespaces),
                        maxValue: spec.maxValue > 0 ? spec.maxValue : 100,
                        label: nonEmpty(spec.label),
                        style: spec.style == .ring ? .ring : .bar,
                        showsPercent: spec.showsPercent
                    )
                }
            display = .meters(built.isEmpty
                ? [WidgetBuilderScaffold.Meter(valuePath: detectedFields.first ?? "value", showsPercent: false)]
                : built)
        case .text:
            display = .text
        }

        return WidgetBuilderScaffold.Spec(
            name: resolvedName(usePreviewDefaults: usePreviewDefaults),
            icon: icon,
            group: group.trimmingCharacters(in: .whitespaces).isEmpty ? "My Widgets" : group,
            size: size,
            refreshIntervalSec: refreshSeconds,
            source: source,
            display: display,
            refine: refineApplicable ? buildRefine() : nil,
            rowAction: refineApplicable ? buildRowAction() : .none,
            folderGrid: sourceKind == .folder && effectiveDisplay == .grid,
            listSecondary: listSupportsExtraFields ? nonEmpty(listSecondaryField) : nil,
            listTrailing: listSupportsExtraFields ? nonEmpty(listTrailingField) : nil,
            // The card draws the name and icon (R13 P3); the widget's own
            // content never repeats them.
            showHeader: false,
            appearance: manifestAppearance,
            publishesMenuBarReading: canPublishMenuBarReading
        )
    }

    /// Secondary/trailing list fields apply only to a structured list display
    /// (not folder lists, tables, or scalar arrays).
    private var listSupportsExtraFields: Bool {
        effectiveDisplay == .list && usesStructuredSource
    }

    /// Filter/sort/limit + row actions only apply to array (list/table)
    /// displays over a structured source.
    package var refineApplicable: Bool {
        usesStructuredSource && (effectiveDisplay == .list || effectiveDisplay == .table)
    }

    private func buildRefine() -> WidgetBuilderScaffold.Refine? {
        var filter: WidgetBuilderScaffold.Filter?
        if filterEnabled, !filterField.trimmingCharacters(in: .whitespaces).isEmpty {
            filter = .init(field: filterField, isNot: filterIsNot, value: Self.coerce(filterValue))
        }
        var sort: WidgetBuilderScaffold.SortBy?
        if sortEnabled, !sortField.trimmingCharacters(in: .whitespaces).isEmpty {
            sort = .init(field: sortField, descending: sortDescending)
        }
        let limit = limitEnabled ? max(1, limitCount) : nil
        let refine = WidgetBuilderScaffold.Refine(filter: filter, sort: sort, limit: limit)
        return refine.isEmpty ? nil : refine
    }

    private func buildRowAction() -> WidgetBuilderScaffold.RowAction {
        let field = rowActionField.trimmingCharacters(in: .whitespaces)
        guard rowActionKind != .none, !field.isEmpty else { return .none }
        switch rowActionKind {
        case .none: return .none
        case .copy: return .copy(field: field)
        case .openURL: return .openURL(field: field)
        case .openFile: return .openFile(field: field)
        }
    }

    /// Coerce a typed filter value: bare numbers and true/false keep their JSON
    /// type so filtering numeric/bool fields works; everything else is a string.
    package static func coerce(_ raw: String) -> JSONValue {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed == "true" { return .bool(true) }
        if trimmed == "false" { return .bool(false) }
        if trimmed.range(of: "^-?[0-9]+(\\.[0-9]+)?$", options: .regularExpression) != nil,
           let number = Double(trimmed) {
            return .number(number)
        }
        return .string(raw)
    }

    /// The chosen display, clamped to what the source supports.
    package var effectiveDisplay: DisplayKind {
        availableDisplays.contains(displayKind) ? displayKind : (availableDisplays.first ?? .text)
    }

    private func listOrValuePath() -> String { valuePath }
    private func nonEmpty(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    private func resolvedName(usePreviewDefaults: Bool) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return usePreviewDefaults ? suggestedPreviewName : trimmed
    }

    package var previewTitle: String { resolvedName(usePreviewDefaults: true) }

    private var suggestedPreviewName: String {
        switch sourceKind {
        case .command: return String(localized: "Command Widget")
        case .shellScript: return String(localized: "Script Widget")
        case .httpJSON: return String(localized: "HTTP JSON Widget")
        case .pastedJSON: return String(localized: "Pasted JSON Widget")
        case .folder: return String(localized: "Folder Widget")
        case .staticText: return String(localized: "Text Widget")
        }
    }

    private static let placeholderJSON: JSONValue = .object([
        "message": .string("Paste valid JSON to preview"),
    ])

    package var previewAppearance: WidgetAppearance {
        WidgetAppearance(
            accent: appearanceAccent,
            density: appearanceDensity,
            showHeader: appearanceShowHeader
        )
    }

    private var manifestAppearance: WidgetAppearance {
        // The card's own header carries the name and icon. Written out either
        // way: an unset value on a builder widget means one made before the
        // card header existed, whose content still draws its own title
        // (`WidgetPrefs.effectiveAppearance`).
        WidgetAppearance(
            accent: appearanceAccent,
            density: appearanceDensity == .regular ? nil : appearanceDensity,
            showHeader: appearanceShowHeader
        )
    }

    package var canPublishMenuBarReading: Bool {
        switch effectiveDisplay {
        case .value: return !valuePath.isEmpty
        case .meter: return true
        default: return false
        }
    }

    // MARK: - Live preview

    package enum Preview {
        case tree(UINode, menuBarReading: String?)
        case failure(String)
    }

    /// Runs the actual scaffold → WorkflowEngine pipeline against the test-run
    /// data (or a synthesized sample) and returns a UINode to render, or an
    /// error message.
    package func previewTree() -> Preview {
        do {
            let files = try WidgetBuilderScaffold.files(for: makeSpec(usePreviewDefaults: true))
            let workflow = try WorkflowDefinition.decode(
                from: Data(files["workflow.json"]!.utf8)
            )
            let sources = previewSources()
            let settings: JSONValue = sourceKind == .folder
                ? .object(["folder": .string((folderPath as NSString).expandingTildeInPath)])
                : .object([:])
            // The size the card is made at and the app's language, as the
            // shelf passes them (`date.relative` reads the language).
            let output = try WorkflowEngine.evaluate(
                workflow, sources: sources, settings: settings,
                widget: .object([
                    "size": .string(size.uppercased()),
                    "locale": .string(WidgetLocalization.appLanguage),
                ])
            )
            // The page's tree, as the card on a shelf page draws it.
            return .tree(output.viewTree.forMenuBarCard(false), menuBarReading: output.statusLabel)
        } catch WidgetBuilderScaffold.ScaffoldError.noColumns {
            return .failure(Self.noColumnsMessage)
        } catch {
            return .failure((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func previewSources() -> [String: JSONValue] {
        switch sourceKind {
        case .command, .shellScript:
            if let json = lastJSON { return ["data": json] }
            return ["data": .string(testOutput.isEmpty ? String(localized: "(run the command to preview)") : testOutput)]
        case .httpJSON:
            if let json = lastJSON { return ["data": json] }
            return ["data": .object([
                "status": .string("preview"),
                "url": .string(httpURL),
            ])]
        case .pastedJSON:
            return ["data": parsedPastedJSON ?? Self.placeholderJSON]
        case .folder:
            // Live directory listing so the preview shows real files.
            if let params = try? FileSource.Params(from: .object([
                "path": .string((folderPath as NSString).expandingTildeInPath),
                "limit": .number(Double(folderLimit)),
            ])), let listing = try? FileSource.list(params) {
                return ["files": listing]
            }
            return ["files": .object(["items": .array([])])]
        case .staticText:
            return [:]
        }
    }

    // MARK: - Create

    private static var noColumnsMessage: String {
        String(localized: "The table has no columns yet. Choose Add column, then pick a field for it.")
    }

    package func create() {
        let spec = makeSpec()
        // Two failures, two messages: the form not making a valid widget
        // (its own words say which field), and the disk refusing the files.
        let files: [String: String]
        do {
            files = try WidgetBuilderScaffold.files(for: spec)
        } catch WidgetBuilderScaffold.ScaffoldError.noColumns {
            createError = Self.noColumnsMessage
            return
        } catch {
            createError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return
        }
        do {
            let root = HeadlessInstaller.defaultWidgetsDirectory
            let dir = root
                .appendingPathComponent(spec.resolvedID, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: dir.path) else {
                createError = String(localized: "A widget with id \"\(spec.resolvedID)\" already exists. Change the name/id or remove the existing widget first.")
                return
            }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let staging = root.appendingPathComponent(
                ".builder-\(spec.resolvedID)-\(UUID().uuidString)", isDirectory: true
            )
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            for (name, contents) in files {
                try contents.write(
                    to: staging.appendingPathComponent(name), atomically: true, encoding: .utf8
                )
            }
            try FileManager.default.moveItem(at: staging, to: dir)
            createdPath = dir
            createdWidgetID = spec.resolvedID
            createError = nil
            onCreated?(spec.resolvedID, showInMenuBar && canPublishMenuBarReading)
        } catch {
            createError = String(localized: "Couldn’t save the new widget’s files. \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
        }
    }

    /// Something typed or chosen that Cancel would throw away: anything
    /// changed since the wizard opened, until the widget is created.
    package var hasDraft: Bool {
        createdPath == nil && draftSignature != pristineSignature
    }

    private var draftSignature: [String] {
        [sourceKind.rawValue, commandText, scriptText, httpURL, pastedJSONText, folderPath, staticContent, name, "\(step.rawValue)"]
            + httpHeaders.flatMap { [$0.key, $0.value] }
    }

    package func revealCreated() {
        guard let createdPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([createdPath])
    }

    // MARK: - Command tokenization (whitespace, honoring simple quotes)

    package static func tokenize(_ input: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        for ch in input.trimmingCharacters(in: .whitespaces) {
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == " " {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    /// Whether a command line needs a real shell to run — i.e. it uses a pipe,
    /// redirect, sequence, subshell, glob, or variable/command substitution
    /// *outside* quotes. Tokenizing such a line and exec'ing argv[0] directly
    /// would pass `|`, `jq`, … as literal arguments and fail (that is exactly
    /// why the gallery command templates broke on test run). Metacharacters that
    /// only appear inside quotes (e.g. an `awk`/`jq` program) do not count.
    package static func needsShell(_ input: String) -> Bool {
        var quote: Character?
        let chars = Array(input)
        for (i, ch) in chars.enumerated() {
            if let q = quote {
                if ch == q { quote = nil }
                continue
            }
            switch ch {
            case "'", "\"":
                quote = ch
            case "|", "&", ";", "<", ">", "`", "(", ")", "*", "?", "$":
                return true
            case "\\":
                // A line continuation / escaped char implies shell semantics.
                if i + 1 < chars.count { return true }
            default:
                break
            }
        }
        return false
    }

    /// argv for a `.command` source: a bare command is tokenized and exec'd
    /// directly, but a shell pipeline/expression runs under `/bin/sh -c` so it
    /// behaves exactly as typed (and as the gallery templates intend).
    package static func commandArgv(_ input: String) -> [String] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return needsShell(trimmed) ? ["/bin/sh", "-c", trimmed] : tokenize(trimmed)
    }
}
