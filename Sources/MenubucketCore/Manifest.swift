import Foundation

/// Widget manifest (`widget.json`) — full schema v0.1 (M1).
///
/// Unknown top-level keys (e.g. `version`, `$schema`, future fields) are
/// tolerated: `JSONDecoder` ignores keys that are not declared here.
public struct Manifest: Codable, Equatable {
    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var icon: String?
    public var bucket: Bucket?
    public var entry: Entry
    public var source: Source?
    public var refresh: Refresh?
    /// Menu-bar promotion policy. `mode` other than `"none"` makes the widget
    /// eligible for the live status strip; the user's per-widget toggle is the
    /// final say (`WidgetPrefs.menuBarPlacement`).
    public var statusItem: StatusItem?
    public var permissions: Permissions?
    /// M1: decode-only (settings UI is M2).
    public var settings: [Setting]?
    /// R12: author-provided default theming. Lenient decode (invalid values →
    /// nil fields, never a decode failure) via `WidgetAppearance`.
    public var appearance: WidgetAppearance?
    /// The oldest BarShelf this widget runs on, e.g. `"0.3.11"` — for a
    /// widget that uses an expression function or a source field that
    /// version introduced. A host that is too old refuses it and says what
    /// to update, rather than failing with "unknown function"; a host from
    /// before this field existed ignores it.
    public var minHostVersion: String?
    /// How the widget appears as a macOS desktop widget (0.6.1). Optional;
    /// without it BarShelf reads the view tree.
    public var desktop: Desktop?
    /// Display text in other languages (`WidgetLocalizations`). Optional and
    /// lenient: a malformed table is dropped, never a reason to refuse the
    /// widget, and a host that predates it shows the English text.
    public var localizations: WidgetLocalizations?
    /// What the card says before the widget has shown anything, e.g.
    /// "Write your first note" (0.7.32). Optional, translated through
    /// `localizations`; without it the card says it is waiting for the first
    /// refresh. Older hosts ignore it.
    public var emptyHint: String?

    /// `desktop` in widget.json. Decoded leniently: a wrong value is
    /// dropped, never a reason to refuse the widget.
    public struct Desktop: Codable, Equatable, Sendable {
        /// The layout to use when the user leaves Style on Automatic:
        /// `bigValue`, `meters`, `list`, or `grid`.
        public var style: String?
        /// `false` keeps the widget out of the desktop widget's list.
        public var offer: Bool?

        public init(style: String? = nil, offer: Bool? = nil) {
            self.style = style
            self.offer = offer
        }

        public init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            style = (try? container?.decodeIfPresent(String.self, forKey: .style)) ?? nil
            offer = (try? container?.decodeIfPresent(Bool.self, forKey: .offer)) ?? nil
        }
    }

    /// Why this widget cannot run on `hostVersion`, or nil when it can. A
    /// nil host version is a development build, which runs everything.
    public func incompatibility(hostVersion: String?) -> String? {
        guard let required = minHostVersion?.trimmingCharacters(in: .whitespaces), !required.isEmpty,
              let hostVersion, SemanticVersionOrder.isNewer(required, than: hostVersion)
        else { return nil }
        return "Needs BarShelf \(required) or later (this is \(hostVersion)). Update BarShelf to use it."
    }

    public init(
        schemaVersion: Int,
        id: String,
        name: String,
        icon: String? = nil,
        bucket: Bucket? = nil,
        entry: Entry,
        source: Source? = nil,
        refresh: Refresh? = nil,
        statusItem: StatusItem? = nil,
        permissions: Permissions? = nil,
        settings: [Setting]? = nil,
        appearance: WidgetAppearance? = nil,
        minHostVersion: String? = nil,
        desktop: Desktop? = nil,
        localizations: WidgetLocalizations? = nil,
        emptyHint: String? = nil
    ) {
        self.emptyHint = emptyHint
        self.minHostVersion = minHostVersion
        self.desktop = desktop
        self.localizations = localizations
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.icon = icon
        self.bucket = bucket
        self.entry = entry
        self.source = source
        self.refresh = refresh
        self.statusItem = statusItem
        self.permissions = permissions
        self.settings = settings
        self.appearance = appearance
    }

    public struct Bucket: Codable, Equatable {
        public var group: String?
        public var order: Int?
        /// "XS" | "S" | "M" | "L"
        public var size: String?

        public init(group: String? = nil, order: Int? = nil, size: String? = nil) {
            self.group = group
            self.order = order
            self.size = size
        }
    }

    public struct Entry: Codable, Equatable {
        /// "exec" | "script" | "workflow" | "builtin" (M2 handles exec/script/workflow)
        public var kind: String
        /// Script runtime identifier — v1 supports `"deno-ts@1"` only.
        public var runtime: String?
        /// Entry file relative to the widget directory. Defaults:
        /// script → "index.ts", workflow → "workflow.json".
        public var main: String?

        public init(kind: String, runtime: String? = nil, main: String? = nil) {
            self.kind = kind
            self.runtime = runtime
            self.main = main
        }
    }

    public struct Source: Codable, Equatable {
        public var kind: String?
        public var command: [String]?
        /// Binary discovery candidates: "$ENVVAR", "~/abs/path", "/abs/path", "PATH".
        public var discover: [String]?
        public var timeoutMs: Int?
        /// "viewtree" | "data"
        public var output: String?
        /// Builtin adapter name when `output == "data"`.
        public var adapter: String?

        public init(
            kind: String? = nil,
            command: [String]? = nil,
            discover: [String]? = nil,
            timeoutMs: Int? = nil,
            output: String? = nil,
            adapter: String? = nil
        ) {
            self.kind = kind
            self.command = command
            self.discover = discover
            self.timeoutMs = timeoutMs
            self.output = output
            self.adapter = adapter
        }
    }

    public struct Refresh: Codable, Equatable {
        public var onOpen: Bool?
        /// Seconds. `null` (nil) = no interval polling (cache-first default).
        public var interval: Double?
        public var staleAfterSec: Double?
        /// Reserved (unused): adapters return `nextRefreshAtMs` instead.
        public var deadlineField: String?
        /// FSEvents-watched paths (250 ms debounce). `~` expansion supported.
        public var watchPaths: [String]?
        /// Allow relaxed interval polling while the popup is closed.
        public var runInBackground: Bool?
        /// Restrict automatic execution to the visible `onOpen` path. Manual refresh remains
        /// available, but interval/deadline/watch/wake/event automation is disabled.
        public var popupOnly: Bool?
        /// R12 event triggers (`refresh.triggers`). Lenient decode: the array
        /// accepts mixed strings and objects; unrecognized entries are dropped
        /// (never a decode failure). `nil` when the key is absent.
        public var triggers: [TriggerSpec]?

        public init(
            onOpen: Bool? = nil,
            interval: Double? = nil,
            staleAfterSec: Double? = nil,
            deadlineField: String? = nil,
            watchPaths: [String]? = nil,
            runInBackground: Bool? = nil,
            popupOnly: Bool? = nil,
            triggers: [TriggerSpec]? = nil
        ) {
            self.onOpen = onOpen
            self.interval = interval
            self.staleAfterSec = staleAfterSec
            self.deadlineField = deadlineField
            self.watchPaths = watchPaths
            self.runInBackground = runInBackground
            self.popupOnly = popupOnly
            self.triggers = triggers
        }

        private enum CodingKeys: String, CodingKey {
            case onOpen, interval, staleAfterSec, deadlineField, watchPaths
            case runInBackground, popupOnly, triggers
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            onOpen = try container.decodeIfPresent(Bool.self, forKey: .onOpen)
            interval = try container.decodeIfPresent(Double.self, forKey: .interval)
            staleAfterSec = try container.decodeIfPresent(Double.self, forKey: .staleAfterSec)
            deadlineField = try container.decodeIfPresent(String.self, forKey: .deadlineField)
            watchPaths = try container.decodeIfPresent([String].self, forKey: .watchPaths)
            runInBackground = try container.decodeIfPresent(Bool.self, forKey: .runInBackground)
            popupOnly = try container.decodeIfPresent(Bool.self, forKey: .popupOnly)
            // Lenient: decode as raw JSON first, then map each entry through
            // `TriggerSpec(json:)`, silently dropping anything unrecognized.
            if let raw = try container.decodeIfPresent([JSONValue].self, forKey: .triggers) {
                triggers = raw.compactMap(TriggerSpec.init(json:))
            } else {
                triggers = nil
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(onOpen, forKey: .onOpen)
            try container.encodeIfPresent(interval, forKey: .interval)
            try container.encodeIfPresent(staleAfterSec, forKey: .staleAfterSec)
            try container.encodeIfPresent(deadlineField, forKey: .deadlineField)
            try container.encodeIfPresent(watchPaths, forKey: .watchPaths)
            try container.encodeIfPresent(runInBackground, forKey: .runInBackground)
            try container.encodeIfPresent(popupOnly, forKey: .popupOnly)
            try container.encodeIfPresent(triggers?.map(\.json), forKey: .triggers)
        }
    }

    /// Menu-bar promotion config.
    ///
    /// `labelFrom` / `tooltipFrom` remain decode-only: the live text comes from
    /// the value the widget already computes (a workflow's `status.label`, or a
    /// script's `host.render` status), so there is nothing left for a JSON path
    /// to select.
    public struct StatusItem: Codable, Equatable {
        /// `"none"` keeps the widget out of the menu bar. `"icon"` shows the
        /// icon alone, `"text"` the label alone, `"dynamic"` both.
        public var mode: String?
        /// SF Symbol shown beside the label. Falls back to `manifest.icon`.
        public var icon: String?
        public var labelFrom: String?
        public var tooltipFrom: String?
        /// Default text drawn before the value ("CPU 23%"). The user can
        /// override it, and a workflow can supply one per refresh — which is
        /// what a widget whose metric is user-selectable needs, since the
        /// author cannot know at authoring time whether it will be showing
        /// CPU or memory.
        public var label: String?
        /// `"inline"` draws label and value side by side; `"stacked"` puts the
        /// label above the value, the way a system monitor packs two rows into
        /// the menu bar's height. Stacked needs the widget's own status item,
        /// so it implies one. `"metrics"` draws two independent readings from
        /// `status.metrics` and also uses a separate item.
        public var style: String?
        /// Author defaults for numeric/metric presentation.
        public var presentation: MenuBarPresentation?
        /// Each of `status.metrics` is a profile of its own (an account, a
        /// host, a cluster). In the menu bar's cluster layout every profile
        /// gets a chip, labelled by the metric's label; elsewhere nothing
        /// changes.
        public var profiles: Bool?
        /// The card a menu bar item opens leads with the widget's menu bar
        /// reading, large, beside its recent trend. `false` leaves that out —
        /// for a widget whose own view already leads with the same number.
        public var popoverHero: Bool?

        /// Display modes that put the widget in the menu bar.
        public static let promotableModes: Set<String> = ["icon", "text", "dynamic"]

        /// True when the author opted this widget into the menu bar.
        public var isPromotable: Bool {
            Self.promotableModes.contains(mode ?? "none")
        }

        public var showsIcon: Bool { mode == "icon" || mode == "dynamic" }
        public var showsLabel: Bool { mode == "text" || mode == "dynamic" }

        public var isStacked: Bool { style == MenuBarStyle.stacked.rawValue }

        public init(
            mode: String? = nil,
            icon: String? = nil,
            labelFrom: String? = nil,
            tooltipFrom: String? = nil,
            label: String? = nil,
            style: String? = nil,
            presentation: MenuBarPresentation? = nil,
            profiles: Bool? = nil,
            popoverHero: Bool? = nil
        ) {
            self.mode = mode
            self.icon = icon
            self.labelFrom = labelFrom
            self.tooltipFrom = tooltipFrom
            self.label = label
            self.style = style
            self.presentation = presentation
            self.profiles = profiles
            self.popoverHero = popoverHero
        }
    }

    public struct Permissions: Codable, Equatable {
        public var exec: [ExecPermission]?
        public var network: [String]?
        public var readPaths: [String]?
        /// Environment variable names the widget's processes may receive.
        public var env: [String]?
        /// Allow Keychain-backed secret injection into declared env vars.
        public var keychain: Bool?
        /// Allow `host.notify.show` (script runtime).
        public var notifications: Bool?
        /// System telemetry groups the widget's `system` source may read
        /// ("cpu", "memory", "disk", "network", "sensors"). Absent or empty means the
        /// widget reads none — an undeclared group is refused at source time.
        public var system: [String]?
        /// Opt in to per-widget persistent storage (KV + TTL). Required for a
        /// workflow's `storage.*` reads and `store` writes, and for a script's
        /// `host.storage.*` calls to be honored beyond the default quota.
        public var storage: StoragePermission?
        /// Allow `quitApp` actions: quit a running app after the user
        /// confirms each one. Launching apps (`openApp`) needs no grant —
        /// quitting can lose work, so it does.
        public var quitApps: Bool?
        /// A password manager BarShelf unlocks on the user's behalf through a
        /// built-in provider (`VaultBroker`). The widget never sees the
        /// session or a secret: it gets item names and opaque handles, and
        /// asks the host to copy a field.
        public var vault: VaultPermission?
        /// Read the person's unfinished reminders through a `reminders`
        /// workflow source (EventKit). macOS still asks once for Reminders
        /// access; this is the widget's side of that grant.
        public var reminders: Bool?
        /// Read the person's upcoming events through a `calendar` workflow
        /// source (EventKit). macOS still asks once for Calendar access.
        public var calendar: Bool?

        public init(
            exec: [ExecPermission]? = nil,
            network: [String]? = nil,
            readPaths: [String]? = nil,
            env: [String]? = nil,
            keychain: Bool? = nil,
            notifications: Bool? = nil,
            storage: StoragePermission? = nil,
            system: [String]? = nil,
            quitApps: Bool? = nil,
            vault: VaultPermission? = nil,
            reminders: Bool? = nil,
            calendar: Bool? = nil
        ) {
            self.exec = exec
            self.network = network
            self.readPaths = readPaths
            self.env = env
            self.keychain = keychain
            self.notifications = notifications
            self.storage = storage
            self.system = system
            self.quitApps = quitApps
            self.vault = vault
            self.reminders = reminders
            self.calendar = calendar
        }

        private enum CodingKeys: String, CodingKey {
            case exec, network, readPaths, env, keychain, notifications, storage, system, quitApps, vault, reminders, calendar
            /// A stale, never-enforced draft shape. Keep the key solely so
            /// ingestion can reject it with an actionable field-level error.
            case files
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if container.contains(.files) {
                throw DecodingError.dataCorruptedError(
                    forKey: .files,
                    in: container,
                    debugDescription: "permissions.files is unsupported; use permissions.readPaths"
                )
            }
            exec = try container.decodeIfPresent([ExecPermission].self, forKey: .exec)
            network = try container.decodeIfPresent([String].self, forKey: .network)
            readPaths = try container.decodeIfPresent([String].self, forKey: .readPaths)
            env = try container.decodeIfPresent([String].self, forKey: .env)
            keychain = try container.decodeIfPresent(Bool.self, forKey: .keychain)
            notifications = try container.decodeIfPresent(Bool.self, forKey: .notifications)
            storage = try container.decodeIfPresent(StoragePermission.self, forKey: .storage)
            system = try container.decodeIfPresent([String].self, forKey: .system)
            quitApps = try container.decodeIfPresent(Bool.self, forKey: .quitApps)
            vault = try container.decodeIfPresent(VaultPermission.self, forKey: .vault)
            reminders = try container.decodeIfPresent(Bool.self, forKey: .reminders)
            calendar = try container.decodeIfPresent(Bool.self, forKey: .calendar)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(exec, forKey: .exec)
            try container.encodeIfPresent(network, forKey: .network)
            try container.encodeIfPresent(readPaths, forKey: .readPaths)
            try container.encodeIfPresent(env, forKey: .env)
            try container.encodeIfPresent(keychain, forKey: .keychain)
            try container.encodeIfPresent(notifications, forKey: .notifications)
            try container.encodeIfPresent(storage, forKey: .storage)
            try container.encodeIfPresent(system, forKey: .system)
            try container.encodeIfPresent(quitApps, forKey: .quitApps)
            try container.encodeIfPresent(vault, forKey: .vault)
            try container.encodeIfPresent(reminders, forKey: .reminders)
            try container.encodeIfPresent(calendar, forKey: .calendar)
        }
    }

    /// `permissions.vault`: which built-in provider, and how long an unlock
    /// may last. Idle counts only the user's own vault actions, never
    /// background refreshes; the session ends at the cap regardless.
    public struct VaultPermission: Codable, Equatable, Sendable {
        /// The built-in provider id. Only "bitwarden" exists.
        public var provider: String
        /// Lock after this many minutes without a user vault action (1–60, default 10).
        public var idleLockMinutes: Int?
        /// Lock this many minutes after unlocking, whatever happens (5–480, default 60).
        public var maxSessionMinutes: Int?

        public static let providers: Set<String> = ["bitwarden"]

        public init(provider: String, idleLockMinutes: Int? = nil, maxSessionMinutes: Int? = nil) {
            self.provider = provider
            self.idleLockMinutes = idleLockMinutes
            self.maxSessionMinutes = maxSessionMinutes
        }

        public var idleSeconds: TimeInterval { TimeInterval(min(max(idleLockMinutes ?? 10, 1), 60) * 60) }
        public var maxSeconds: TimeInterval { TimeInterval(min(max(maxSessionMinutes ?? 60, 5), 480) * 60) }
    }

    /// Per-widget storage grant. Accepts two JSON shapes for back-compat:
    /// `"storage": true` / `false` (the original script convention) and
    /// `"storage": { "maxBytes": N }`. `granted` is false only for an explicit
    /// `false`; `maxBytes` caps the serialized namespace (host clamps to its
    /// own hard ceiling), nil meaning the host default.
    public struct StoragePermission: Codable, Equatable {
        public var maxBytes: Int?
        public var granted: Bool

        public init(maxBytes: Int? = nil, granted: Bool = true) {
            self.maxBytes = maxBytes
            self.granted = granted
        }

        private enum CodingKeys: String, CodingKey { case maxBytes }

        public init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(),
               let flag = try? single.decode(Bool.self) {
                self.granted = flag
                self.maxBytes = nil
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.maxBytes = try container.decodeIfPresent(Int.self, forKey: .maxBytes)
            self.granted = true
        }

        public func encode(to encoder: Encoder) throws {
            if let maxBytes {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(maxBytes, forKey: .maxBytes)
            } else {
                var single = encoder.singleValueContainer()
                try single.encode(granted)
            }
        }
    }

    /// One exec allowlist entry. `allowedArgs` is a list of argv patterns
    /// (excluding the command itself); `"*"` matches exactly one argument.
    public struct ExecPermission: Codable, Equatable {
        public var command: String
        public var allowedArgs: [[String]]?
        public var env: [String]?
        public var maxOutputBytes: Int?
        public var sensitiveOutput: Bool?
        /// What running this command does, in a few plain words ("Read the
        /// battery level"), shown when BarShelf asks for permission instead
        /// of the command line. Display text only: translated through the
        /// manifest's `localizations`, and left out of the permission hash,
        /// so writing or rewording it never asks the user again.
        public var purpose: String?
        /// The SHA-256 of the script this command is, written when BarShelf
        /// wraps a plugin (0.7.56). It is part of what the person allows, so
        /// another script under the same name asks again. Checked at install
        /// (`XbarPluginInstall.verify`), not before each run.
        public var contentSHA256: String?

        public init(
            command: String,
            allowedArgs: [[String]]? = nil,
            env: [String]? = nil,
            maxOutputBytes: Int? = nil,
            sensitiveOutput: Bool? = nil,
            purpose: String? = nil,
            contentSHA256: String? = nil
        ) {
            self.command = command
            self.allowedArgs = allowedArgs
            self.env = env
            self.maxOutputBytes = maxOutputBytes
            self.sensitiveOutput = sensitiveOutput
            self.purpose = purpose
            self.contentSHA256 = contentSHA256
        }
    }

    /// Declarative widget setting; the settings pane is generated from these.
    public struct Setting: Codable, Equatable {
        public var key: String?
        public var type: String?
        public var label: String?
        public var title: String?
        public var options: [String]?
        /// Human-readable labels for `options`, positionally. Without it a
        /// picker shows the stored values themselves, which is fine for
        /// `grid`/`list` and useless for `value`/`labeled`. Ignored unless it
        /// has exactly as many entries as `options`, so a mismatched manifest
        /// degrades to the raw values rather than mislabelling them.
        public var optionTitles: [String]?
        public var min: Double?
        public var max: Double?
        public var defaultValue: JSONValue?
        /// Options the host appends to an `enum`'s own, read from this Mac:
        /// `system.sensors` lists every readable hardware sensor as
        /// `key:<KEY>`, which a `system` source's `sensors` param reads on its
        /// own. A host that does not know the name shows `options` alone.
        public var optionsSource: String?
        /// One line under the control (BarShelf 0.7.32): an example or the
        /// allowed form ("e.g. 37.57"), so the title can stay short.
        public var hint: String?
        /// A lookup the host offers for this setting. `"place"` (BarShelf
        /// 0.7.46) on a text setting: the person may search for a city by
        /// name, which also fills the widget's latitude and longitude
        /// settings; its default is display text, shown in the app's language.
        /// A host that does not know it shows a plain text field.
        public var lookup: String?
        /// The key of the text setting that labels the row this setting
        /// opens, on an app chooser (`lookup: "app"`), a `directory` or a
        /// website address: unset, the label follows it (the app's name, the
        /// folder as Finder names it, the site's host), so picking Safari
        /// does not leave the row saying "Notes". Optional.
        public var labelKey: String?

        /// `type: "secret"` (BarShelf 0.7.56), for an xbar/SwiftBar plugin: a
        /// password or token. The host keeps it in the Keychain, never among
        /// the saved settings, and gives it only to this widget's plugin.
        public static let secretType = "secret"
        public static let sensorOptionsSource = "system.sensors"
        public static let placeLookup = "place"
        /// `"app"` (BarShelf 0.7.47) on a text setting: the person chooses an app from a list
        /// (or the Applications folder) instead of typing one; the setting
        /// stores the app's bundle ID. A host that does not know it shows a
        /// plain text field.
        public static let appLookup = "app"

        /// Whether this is a text setting an app chooser fills.
        public var looksUpApp: Bool {
            lookup == Self.appLookup && (type == nil || type == "string")
        }

        /// Whether this is the text setting a place search fills.
        public var looksUpPlace: Bool {
            lookup == Self.placeLookup && (type == nil || type == "string")
        }

        private enum CodingKeys: String, CodingKey {
            case key, type, label, title, options, optionTitles, min, max, optionsSource, hint, lookup, labelKey
            case defaultValue = "default"
        }

        public init(
            key: String? = nil,
            type: String? = nil,
            label: String? = nil,
            title: String? = nil,
            options: [String]? = nil,
            optionTitles: [String]? = nil,
            min: Double? = nil,
            max: Double? = nil,
            defaultValue: JSONValue? = nil,
            optionsSource: String? = nil,
            hint: String? = nil,
            lookup: String? = nil,
            labelKey: String? = nil
        ) {
            self.labelKey = labelKey
            self.optionsSource = optionsSource
            self.hint = hint
            self.lookup = lookup
            self.key = key
            self.type = type
            self.label = label
            self.title = title
            self.options = options
            self.optionTitles = optionTitles
            self.min = min
            self.max = max
            self.defaultValue = defaultValue
        }
    }
}

/// R12 refresh trigger (`refresh.triggers`). The manifest array is decoded
/// leniently: strings map to the parameterless cases, `{ "fs": "<path>" }`
/// objects map to `.fs`, and anything else is dropped.
public enum TriggerSpec: Equatable, Sendable {
    /// `NSWorkspace.didWakeNotification`.
    case wake
    /// Every popup open (debounced ≥5 s per widget).
    case popupOpen
    /// Directory/file change (FSEvents), coalesced ~2 s. `~` expansion applies
    /// at watch time.
    case fs(path: String)
    /// `barshelf://refresh?widget=<id>`.
    case url

    /// Lenient parse of one manifest array entry (`nil` when unrecognized).
    public init?(json: JSONValue) {
        switch json {
        case let .string(token):
            switch token {
            case "wake": self = .wake
            case "popup-open", "popupOpen", "open": self = .popupOpen
            case "url": self = .url
            default: return nil
            }
        case let .object(object):
            guard case let .string(path)? = object["fs"],
                  !path.trimmingCharacters(in: .whitespaces).isEmpty
            else { return nil }
            self = .fs(path: path)
        default:
            return nil
        }
    }

    /// Canonical manifest form (round-trips through `init(json:)`).
    public var json: JSONValue {
        switch self {
        case .wake: return .string("wake")
        case .popupOpen: return .string("popup-open")
        case .url: return .string("url")
        case let .fs(path): return .object(["fs": .string(path)])
        }
    }
}

/// Minimal JSON value for schema fields whose type is intentionally open
/// (e.g. `settings[].default`).
public indirect enum JSONValue: Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let array = try? container.decode([JSONValue].self) {
            self = .array(array)
        } else if let object = try? container.decode([String: JSONValue].self) {
            self = .object(object)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "unsupported JSON value"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }
}

extension Manifest {
    public static let supportedSchemaVersion = 1

    public static func decode(from data: Data) throws -> Manifest {
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        guard manifest.schemaVersion == supportedSchemaVersion else {
            throw ManifestDecodingError.unsupportedSchemaVersion(manifest.schemaVersion)
        }
        return manifest
    }
}

/// Errors from the shared widget-manifest ingestion boundary.
public enum ManifestDecodingError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedSchemaVersion(Int)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedSchemaVersion(version):
            return "unsupported widget manifest schemaVersion \(version) "
                + "(supported version: \(Manifest.supportedSchemaVersion))"
        }
    }

    public var recoverySuggestion: String? {
        "Update BarShelf to a version that supports this widget manifest."
    }
}

extension Manifest: Sendable {}
extension Manifest.Bucket: Sendable {}
extension Manifest.Entry: Sendable {}
extension Manifest.Source: Sendable {}
extension Manifest.Refresh: Sendable {}
extension Manifest.StatusItem: Sendable {}
extension Manifest.Permissions: Sendable {}
extension Manifest.StoragePermission: Sendable {}
extension Manifest.ExecPermission: Sendable {}
extension Manifest.Setting: Sendable {}
extension JSONValue: Sendable {}
