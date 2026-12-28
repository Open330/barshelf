import AppKit
import ApplicationServices
import Combine
import MenubucketCore

/// One user-owned automation extension, independent of widget permissions.
/// Source + enabled intent are saved atomically; runtime replacement rolls back
/// on registration or persistence errors. Import alone never requests TCC.
@MainActor
package final class AutomationController: ObservableObject {
    package static let shared = AutomationController()
    package struct Configuration: Codable {
        package var source: String
        package var enabled: Bool
        /// Turned off by a lost permission, not by hand: a restart still says so.
        package var stopped: Bool?

        package init(source: String, enabled: Bool, stopped: Bool? = nil) {
            self.source = source
            self.enabled = enabled
            self.stopped = stopped
        }
    }
    @Published package private(set) var source = AutomationScript.example
    @Published package private(set) var isRunning = false
    /// Unsaved edits in the settings editor; nil when the editor shows the
    /// saved script. Kept here rather than in the view, so leaving the page
    /// and coming back does not throw edits away.
    @Published package private(set) var draft: String?
    @Published package private(set) var message: String? {
        didSet {
            if messageIsAboutPermission { stoppedForPermission = true }
            updateStoppedByItself()
        }
    }
    /// Supposed to be on, but not running: it failed, its helper is gone, or
    /// macOS took the permission away. The keys then do nothing, so the menu
    /// bar icon says so. Stays until it runs again or is turned off by hand.
    @Published package private(set) var stoppedByItself = false
    /// Every way it stops, or fails to start, sets the message last.
    private func updateStoppedByItself() {
        let stopped: Bool
        if isRunning { stopped = false }
        // A lost permission also turns the saved setting off.
        else if message == Self.permissionLostMessage || (launchEnabled && message != nil) { stopped = true }
        else { return }
        if stopped != stoppedByItself { stoppedByItself = stopped }
    }
    /// Not running for want of permission. Outlives the message, which an
    /// import or a script that does not compile replaces.
    private var stoppedForPermission = false
    private var messageIsAboutPermission: Bool {
        message == Self.permissionNeededMessage || message == Self.permissionLostMessage
    }
    /// Waiting for the helper runs the run loop, so a permission change can
    /// come in halfway. It is looked at when the work is over.
    private var isApplying = false
    private var permissionCheckIsDue = false
    @Published package private(set) var importSummary: String?
    /// Running bindings that macOS also uses for one of its shortcuts.
    @Published package private(set) var systemShortcutConflicts: [SystemShortcutConflicts.Conflict] = []
    /// What the running extension saw after its last input source switch.
    /// A failed switch is reported here and leaves the extension running:
    /// its other shortcuts still work.
    @Published package private(set) var inputSourceStatus: AutomationInputSource.Status = .idle
    private var runningBindings: [HotkeyGrammar.Combination] = []
    private var engine: AutomationRunning?
    private var launchEnabled = false
    private let fileURL: URL
    private let makeEngine: (AutomationScript) -> AutomationRunning
    private let isTrusted: () -> Bool
    private let hammerspoonRunning: () -> Bool
    /// Set in the app: the extension then runs in the helper process and this
    /// object mirrors it. Nil in the helper itself and in tests, where the
    /// engine runs here.
    private var helper: AutomationHelperClient?

    /// Whether the saved extension starts with the app.
    package var isEnabledAtLaunch: Bool { launchEnabled }
    /// The shortcuts the running extension registered.
    package var activeBindings: [HotkeyGrammar.Combination] { runningBindings }

    /// `makeEngine` defaults to the real engine. Nil rather than a default
    /// closure: a default argument is evaluated off the main actor, where an
    /// engine cannot be made.
    package init(fileURL: URL = AutomationController.defaultFileURL,
         makeEngine: ((AutomationScript) -> AutomationRunning)? = nil,
         isTrusted: @escaping () -> Bool = { AXIsProcessTrusted() },
         hammerspoonRunning: @escaping () -> Bool = {
             NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "org.hammerspoon.Hammerspoon" }
         }) {
        self.fileURL = fileURL
        if let makeEngine {
            self.makeEngine = makeEngine
        } else {
            self.makeEngine = { AutomationEngine(script: $0) }
        }
        self.isTrusted = isTrusted
        self.hammerspoonRunning = hammerspoonRunning
        do {
            // One that cannot be read stays where it is until a save, which
            // sets it aside: it holds a script the user wrote.
            guard let config = try JSONFile.read(Configuration.self, from: fileURL) else { return }
            source = config.source
            launchEnabled = config.enabled
            if config.stopped == true, !config.enabled {
                message = Self.permissionLostMessage
                stoppedForPermission = true
                stoppedByItself = true
            }
        } catch { message = String(localized: "Could not read your saved keyboard extension, so this is the example. When you save, your file is kept in the same folder with \"corrupt\" in its name. \(error.localizedDescription)") }
    }

    /// What a script registers, for the Automation page's figures.
    package struct Summary: Equatable {
        package let shortcuts: Int
        package let remaps: Int
    }

    private var summaryCache: (source: String, summary: Summary?)?

    /// What the saved script registers: its shortcuts and its remapped
    /// keys. Compiled once per saved script; nil when it does not compile.
    package func savedSummary() -> Summary? {
        if let summaryCache, summaryCache.source == source { return summaryCache.summary }
        let script = try? AutomationScript(source: source)
        let summary = script.map {
            Summary(shortcuts: $0.bindings.count, remaps: ($0.remap?.keys.count ?? 0) + $0.keyRemaps.count)
        }
        summaryCache = (source, summary)
        return summary
    }

    /// Reads the system shortcuts again: they change in System Settings with
    /// no notice to other apps.
    package func refreshSystemShortcutConflicts() {
        let conflicts = SystemShortcutConflicts.current(bindings: runningBindings)
        if conflicts != systemShortcutConflicts { systemShortcutConflicts = conflicts }
        if Self.noticeIsOver(inputSourceStatus, allowsRemapping: AppControl.allowsRemapping) {
            inputSourceStatus = .idle
        }
    }

    /// Whether "BarShelf did not switch the input source" no longer applies:
    /// the whole Mac is allowed now.
    package nonisolated static func noticeIsOver(_ status: AutomationInputSource.Status, allowsRemapping: Bool) -> Bool {
        allowsRemapping && status.message == AutomationInputSourceMonitor.keysNotAllowed
    }

    package func startAtLaunch() {
        if let helper {
            // The helper starts the saved extension itself. One that
            // outlived a crashed app is adopted, not restarted, so its keys
            // never stop.
            if launchEnabled {
                if !helper.ensureRunning() { helperLost() }
            } else {
                helper.stop()
            }
            return
        }
        guard launchEnabled else { return }
        apply(source: source, enabled: true)
    }

    /// Runs the extension in the helper process from now on.
    package func useHelper(_ client: AutomationHelperClient) {
        helper = client
        client.onStatus = { [weak self] in self?.mirror($0) }
        client.onHelperLost = { [weak self] in self?.helperLost() }
    }

    /// Takes over what the helper reports.
    private func mirror(_ status: AutomationHelperStatus) {
        isRunning = status.isRunning
        launchEnabled = status.enabled
        if status.isRunning || status.reply?.ok == true { source = status.source }
        message = status.message
        inputSourceStatus = status.inputSourceStatus
        runningBindings = status.bindings.map {
            HotkeyGrammar.Combination(keyCode: $0.keyCode, modifiers: $0.modifiers, canonicalText: $0.text)
        }
        // The dock's profile keys give way to the extension's, as they do
        // when both run in one process.
        InAppHotkeys.shared.setAutomationKeys(Set(status.bindings.map {
            InAppHotkeys.Key(keyCode: $0.keyCode, modifiers: $0.modifiers)
        }))
        refreshSystemShortcutConflicts()
        // The helper reported a loss that is already over.
        if message == Self.permissionLostMessage, !launchEnabled { permissionMayHaveChanged() }
    }

    private func helperLost() {
        isRunning = false
        inputSourceStatus = .idle
        runningBindings = []
        InAppHotkeys.shared.setAutomationKeys([])
        message = String(localized: "The keyboard extension stopped and could not be started again. Turn it off and on, or restart BarShelf.")
    }

    /// `apply` when the extension runs in the helper. The script was already
    /// compiled and the preconditions checked here, so the usual mistakes
    /// are reported without a round trip.
    private func applyThroughHelper(_ helper: AutomationHelperClient, script: AutomationScript, source candidate: String) -> Bool {
        let previousKeys = InAppHotkeys.shared.automation
        InAppHotkeys.shared.setAutomationKeys(Set(script.bindings.map {
            InAppHotkeys.Key(keyCode: $0.combination.keyCode, modifiers: $0.combination.modifiers)
        }))
        guard helper.ensureRunning(), let status = helper.apply(source: candidate) else {
            InAppHotkeys.shared.setAutomationKeys(previousKeys)
            message = String(localized: "The keyboard extension did not respond. Try again, or restart BarShelf.")
            return false
        }
        mirror(status)
        // Reports from before the start may have mentioned the permission;
        // only the result counts.
        stoppedForPermission = messageIsAboutPermission
        guard status.reply?.ok == true else { return false }
        // The helper has written the file. If it was unreadable at launch,
        // it no longer is, and must not be set aside by the next save here.
        _ = try? JSONFile.read(Configuration.self, from: fileURL)
        return true
    }

    /// Records editor text; matching the saved script clears the draft.
    package func setDraft(_ text: String) {
        draft = text == source ? nil : text
    }

    /// Whether putting `text` in the editor (an import, the example) would
    /// throw away edits that were never saved, so the editor should ask.
    package func replacingDraftLosesChanges(with text: String) -> Bool {
        guard let draft else { return false }
        return draft != text
    }

    @discardableResult
    package func apply(source candidate: String, enabled: Bool) -> Bool {
        let nested = isApplying
        isApplying = true
        defer { finishApplying(nested: nested) }
        do {
            let script = try AutomationScript(source: candidate)
            if enabled {
                guard isTrusted() else {
                    throw AutomationFailure(Self.permissionNeededMessage)
                }
                stoppedForPermission = false
                guard !hammerspoonRunning() else {
                    throw AutomationFailure(String(localized: "Quit Hammerspoon before enabling this extension so the same keys are not handled twice."))
                }
            }
            if let helper {
                if enabled { return applyThroughHelper(helper, script: script, source: candidate) }
                // Saving a script without running it: nothing for the helper
                // to do, so it goes away and the file is written here.
                helper.stop()
            }
            let replacement = enabled ? makeEngine(script) : nil
            replacement?.report = { [weak self, weak replacement] message in
                guard let self, let replacement, self.engine === replacement else { return }
                self.message = message
            }
            replacement?.permissionLost = { [weak self, weak replacement] in
                guard let self, let replacement, self.engine === replacement else { return }
                self.disable()
                self.message = Self.permissionLostMessage
                // Only the note for the next launch: it is off either way.
                try? self.save(Configuration(source: self.source, enabled: false, stopped: true))
            }
            replacement?.inputSourceStatusChanged = { [weak self, weak replacement] status in
                // Only the engine that is running now may report: a
                // replacement rolled back after a failed start, or one since
                // replaced, must not overwrite the current state.
                guard let self, let replacement, self.engine === replacement else { return }
                if self.message == self.inputSourceStatus.message { self.message = nil }
                self.inputSourceStatus = status
            }
            replacement?.runtimeFailed = { [weak self, weak replacement] reason in
                guard let self, let replacement, self.engine === replacement else { return }
                // Preserve saved enabled intent for a subsequent launch, but
                // never show a failed input monitor as currently active.
                self.engine = nil
                self.isRunning = false
                self.inputSourceStatus = .idle
                self.message = reason
                NSLog("BarShelf automation stopped: %@", reason)
            }
            let previous = engine
            previous?.stop()
            do {
                try replacement?.start()
                try save(Configuration(source: candidate, enabled: enabled))
            } catch {
                replacement?.stop()
                do { try previous?.start() }
                catch {
                    engine = nil
                    isRunning = false
                    inputSourceStatus = .idle
                    throw AutomationFailure(String(localized: "Could not restore the previous extension: \(error.localizedDescription). Enable it again after resolving the issue."))
                }
                throw error
            }
            engine = replacement
            source = candidate
            launchEnabled = enabled
            isRunning = enabled
            message = nil
            stoppedByItself = false
            inputSourceStatus = .idle
            runningBindings = enabled ? script.bindings.map(\.combination) : []
            refreshSystemShortcutConflicts()
            for conflict in systemShortcutConflicts {
                NSLog("BarShelf automation: %@ is also the macOS shortcut \"%@\" (symbolic hot key %ld); both run",
                      conflict.binding, conflict.systemName, conflict.systemID)
            }
            return true
        } catch {
            message = error.localizedDescription
            NSLog("BarShelf automation could not apply settings: %@", error.localizedDescription)
            return false
        }
    }

    /// Saves an edited script. One that runs, or stopped by itself, runs the
    /// new version; if it still cannot start, the script is saved all the
    /// same and the extension keeps saying that it stopped.
    @discardableResult
    package func saveScript(_ candidate: String) -> Bool {
        guard stoppedByItself, !isRunning else { return apply(source: candidate, enabled: isRunning) }
        if apply(source: candidate, enabled: true) { return true }
        // A new helper went back to the script saved before: leave it running.
        guard !isRunning else { return false }
        guard (try? AutomationScript(source: candidate)) != nil else { return false }
        helper?.stop()
        do {
            try save(Configuration(source: candidate, enabled: launchEnabled, stopped: launchEnabled ? nil : true))
        } catch {
            message = error.localizedDescription
            return false
        }
        source = candidate
        return true
    }

    private func finishApplying(nested: Bool) {
        isApplying = nested
        guard !nested, permissionCheckIsDue else { return }
        permissionCheckIsDue = false
        // On the next turn, so that the caller sees its own result first.
        DispatchQueue.main.async { [weak self] in self?.permissionMayHaveChanged() }
    }

    /// Disabling must always release native resources, even if the file cannot
    /// be saved or the draft being edited currently contains a syntax error.
    package func disable() {
        let nested = isApplying
        isApplying = true
        defer { finishApplying(nested: nested) }
        helper?.stop()
        InAppHotkeys.shared.setAutomationKeys([])
        engine?.stop()
        engine = nil
        isRunning = false
        inputSourceStatus = .idle
        runningBindings = []
        systemShortcutConflicts = []
        launchEnabled = false
        stoppedForPermission = false
        do {
            try save(Configuration(source: source, enabled: false))
            message = nil
        } catch { message = String(localized: "Stopped for this session, but could not save disabled state: \(error.localizedDescription)") }
        stoppedByItself = false
    }

    package func stopForTermination() {
        // A clean quit takes the helper with it; only a crash leaves it
        // running.
        helper?.stop()
        engine?.stop()
    }

    /// Returns a draft for review; does not replace a saved/running extension.
    package func importFile(_ url: URL, excludingFunctionKeys: Bool = false) -> String? {
        importSummary = nil
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard (attributes[.size] as? NSNumber)?.intValue ?? 0 <= 256 * 1024 else {
                throw AutomationFailure(String(localized: "Extension files must be smaller than 256 KB."))
            }
            let contents = try String(contentsOf: url, encoding: .utf8)
            let result = try AutomationImporter.convert(contents, fileExtension: url.pathExtension, excludingFunctionKeys: excludingFunctionKeys)
            importSummary = result.summary
            message = nil
            return result.script
        } catch {
            message = error.localizedDescription
            return nil
        }
    }

    /// Opens the drag-in helper beside Accessibility settings. Once macOS
    /// allows BarShelf, an extension saved as enabled starts without another
    /// click.
    package func requestAccessibility() {
        presentAccessibilityHelper { [weak self] allowed in
            guard let self else { return }
            guard !self.isApplying else { return self.permissionMayHaveChanged() }
            // `apply`, not `startAtLaunch`: a helper that could not start it
            // for want of permission is still alive, and has to be told.
            if allowed, !self.isRunning, self.launchEnabled {
                self.apply(source: self.source, enabled: true)
            } else {
                // What a shortcut last said about one app is being dealt with.
                if allowed, !self.stoppedForPermission { self.dismissMessage() }
                self.permissionMayHaveChanged()
            }
        }
    }

    /// Clears the message, in the helper too.
    package func dismissMessage() {
        // The helper may still hold one that an import cleared here.
        if message != nil { message = nil }
        guard let helper else { return }
        let nested = isApplying
        isApplying = true
        defer { finishApplying(nested: nested) }
        helper.dismissMessage()
    }

    /// Call when macOS may have changed what it allows: it sends no notice.
    /// Settings calls it when it appears or comes back to the front, and the
    /// panel when it sees a change, so that the message follows the permission.
    package func permissionMayHaveChanged() {
        // A start is waiting for the helper; its result sets the message.
        guard !isApplying else {
            permissionCheckIsDue = true
            return
        }
        let trusted = isTrusted()
        if isRunning {
            // The running extension notices a loss itself, within half a
            // minute, and turns off.
            if !trusted {
                message = Self.permissionLostMessage
            } else {
                stoppedForPermission = false
                if messageIsAboutPermission { message = nil }
            }
        } else if !trusted {
            if message == Self.permissionBackMessage { message = Self.permissionLostMessage }
        } else if stoppedForPermission {
            // Saved as on, it was only waiting for macOS. One that is off,
            // by a loss or because it never was on, is the person's to start.
            if launchEnabled { apply(source: source, enabled: true) }
            else {
                message = Self.permissionBackMessage
                stoppedForPermission = false
            }
        }
    }

    package static var permissionNeededMessage: String {
        String(localized: "Allow BarShelf below, then enable the extension again.")
    }
    package static var permissionLostMessage: String {
        String(localized: "macOS no longer allows BarShelf to control apps. Allow it again, then enable the extension.")
    }
    package static var permissionBackMessage: String {
        String(localized: "macOS allows BarShelf now. The extension is off; turn it on to use it.")
    }

    /// Shows the drag-in helper, which calls back when macOS allows BarShelf
    /// and on every change while it is open.
    /// The helper is a view, so the app supplies it; this target has no UI.
    package var presentAccessibilityHelper: (_ onChange: @escaping (_ allowed: Bool) -> Void) -> Void = { _ in }

    /// `~/Library/Application Support/barshelf/automation.json`
    package nonisolated static var defaultFileURL: URL {
        BarShelfDirectories.applicationSupport.appendingPathComponent("automation.json")
    }

    private func save(_ config: Configuration) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try JSONFile.write(config, to: fileURL, encoder: encoder)
    }
}
