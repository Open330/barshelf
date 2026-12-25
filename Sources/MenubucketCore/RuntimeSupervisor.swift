import Darwin
import Foundation

// MARK: - Descriptors / launch plans

/// A widget the supervisor can run (decoupled from the app's LoadedWidget).
public struct ScriptWidgetDescriptor: Sendable {
    public var manifest: Manifest
    public var directory: URL
    public var instanceID: String
    /// Host-provided package generation. A changed value forces the existing
    /// resident process to be terminated before the new descriptor is used.
    public var revision: String?
    /// Host-owned lifetime approval. Invalidating it also blocks a queued load
    /// that reaches the supervisor after its widget was disabled or replaced.
    public var authorization: ScriptRequestAuthorization?

    public init(
        manifest: Manifest,
        directory: URL,
        instanceID: String? = nil,
        revision: String? = nil,
        authorization: ScriptRequestAuthorization? = nil
    ) {
        self.manifest = manifest
        self.directory = directory
        self.instanceID = instanceID ?? manifest.id
        self.revision = revision
        self.authorization = authorization
    }

    public var id: String { instanceID }
}

/// Fully resolved process invocation. Production plans launch deno; tests
/// inject bash stubs — the supervisor never assumes a specific binary.
public struct ScriptLaunchPlan: Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]?
    public var currentDirectory: URL?

    public init(
        executable: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        currentDirectory: URL? = nil
    ) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.currentDirectory = currentDirectory
    }
}

public enum RuntimeSupervisorError: Error, LocalizedError, Equatable {
    case widgetDisabled(String)
    case unknownWidget(String)

    public var errorDescription: String? {
        switch self {
        case let .widgetDisabled(reason): return "widget disabled: \(reason)"
        case let .unknownWidget(id): return "unknown script widget: \(id)"
        }
    }
}

/// Script widget process state, surfaced to the host UI.
public enum ScriptWidgetState: Equatable, Sendable {
    case stopped
    case running
    /// Crash loop (3 crashes / 5 min) — cleared with `restart(widgetId:)`.
    case disabled(reason: String)
}

// MARK: - Configuration / events

/// A sink that suspends (for example on the macOS notification prompt) must
/// recheck this permit immediately before submitting its side effect.
public final class ScriptRequestAuthorization: @unchecked Sendable {
    private let lock = NSLock()
    private var active = true
    private let approved: @Sendable () -> Bool

    public init(isApproved: @escaping @Sendable () -> Bool) { approved = isApproved }

    public var isValid: Bool { lock.withLock { active && approved() } }
    func invalidate() { lock.withLock { active = false } }
}

/// What the host sees of the clipboard without reading it.
public struct ClipboardState: Equatable, Sendable {
    /// Marked as a secret (a password or one-time code) by whoever copied it.
    public var holdsSecret: Bool
    /// Changes whenever the clipboard's content is replaced.
    public var changeCount: Int

    public init(holdsSecret: Bool, changeCount: Int) {
        self.holdsSecret = holdsSecret
        self.changeCount = changeCount
    }
}

public struct RuntimeSupervisorConfiguration: @unchecked Sendable {
    /// Builds the process invocation for a widget (injectable: deno in
    /// production, bash stubs in tests).
    public var makeLaunchPlan: @Sendable (ScriptWidgetDescriptor) throws -> ScriptLaunchPlan
    public var storage: StorageService
    public var secrets: SecretStoring
    /// `host.notify.show` sink; nil → notifications unavailable.
    public var notify: (@Sendable (_ title: String, _ body: String?) async throws -> Void)?
    public var notifyAuthorized: (@Sendable (String, String?, ScriptRequestAuthorization) async throws -> Void)?
    public var audit: AuditLog?
    public var widgetLogs: WidgetLogStore?
    public var locale: @Sendable () -> String
    /// "light" | "dark"
    public var appearance: @Sendable () -> String
    public var now: @Sendable () -> Date
    /// Rechecked for every script request and before launching or acting.
    /// Hosts with a permission store must supply its current approval decision.
    public var isApproved: @Sendable (Manifest) -> Bool
    /// The clipboard's state. `pbpaste` cannot tell a secret from other text,
    /// so a script that reads the clipboard with it is given an empty one
    /// while it holds a secret, or if it changed during the read. nil: every
    /// read is let through.
    public var clipboardState: (@Sendable () async -> ClipboardState)?
    /// Injectable scheduler boundary for deterministic request-ownership tests.
    var beforeRequest: (@Sendable (String) async -> Void)?

    /// Default `host.exec.run` timeout (contract: unanswered-request cap 20 s).
    public var defaultExecTimeoutMs = 20_000
    /// `host.timer.every` floor (host policy `minInterval`).
    public var minTimerIntervalMs: Double = SchedulePolicy.minForegroundIntervalSec * 1000
    /// stdout line limit (1 MB per the contract).
    public var maxStdoutLineBytes = 1_048_576
    /// Bound the protocol messages waiting for the host, by size: a script
    /// may print a burst of small messages (logs) at once, which a count limit
    /// treated as runaway output and killed.
    public var maxBufferedStdoutBytes = 8 * 1_048_576
    /// How long a load may go without a word from the script, while nothing
    /// it asked the host for is running, before the script counts as stuck.
    public var loadTimeoutSec: TimeInterval = 20
    /// The same limit until a new process says its first word: starting Deno
    /// on a busy Mac is not being stuck.
    public var startupTimeoutSec: TimeInterval = 60
    /// Bound the messages waiting for a script that does not read its stdin.
    public var maxPendingStdinBytes = 8 * 1_048_576
    public var maxTimersPerWidget = 128
    /// Crash loop: `crashLoopThreshold` crashes within `crashLoopWindowSec` → disabled.
    public var crashLoopWindowSec: TimeInterval = 300
    public var crashLoopThreshold = 3

    public init(
        makeLaunchPlan: @escaping @Sendable (ScriptWidgetDescriptor) throws -> ScriptLaunchPlan,
        storage: StorageService,
        secrets: SecretStoring,
        notify: (@Sendable (_ title: String, _ body: String?) async throws -> Void)? = nil,
        audit: AuditLog? = nil,
        widgetLogs: WidgetLogStore? = nil,
        locale: @escaping @Sendable () -> String = { Locale.current.identifier },
        appearance: @escaping @Sendable () -> String = { "light" },
        now: @escaping @Sendable () -> Date = { Date() },
        isApproved: @escaping @Sendable (Manifest) -> Bool = { _ in true },
        notifyAuthorized: (@Sendable (String, String?, ScriptRequestAuthorization) async throws -> Void)? = nil
    ) {
        self.makeLaunchPlan = makeLaunchPlan
        self.storage = storage
        self.secrets = secrets
        self.notify = notify
        self.audit = audit
        self.widgetLogs = widgetLogs
        self.isApproved = isApproved
        self.notifyAuthorized = notifyAuthorized
        self.locale = locale
        self.appearance = appearance
        self.now = now
    }
}

/// Host-side callbacks (delivered off the main thread — hop as needed).
public struct RuntimeSupervisorEvents: Sendable {
    public var onRender: @Sendable (_ widgetId: String, _ params: RenderParams, _ revision: Int) -> Void
    public var onLoadComplete: @Sendable (
        _ widgetId: String, _ generation: String, _ error: String?
    ) -> Void
    public var onStateChange: @Sendable (_ widgetId: String, _ state: ScriptWidgetState) -> Void
    public var onWidgetLog: @Sendable (_ widgetId: String, _ level: String, _ message: String) -> Void

    public init(
        onRender: @escaping @Sendable (String, RenderParams, Int) -> Void = { _, _, _ in },
        onLoadComplete: @escaping @Sendable (String, String, String?) -> Void = { _, _, _ in },
        onStateChange: @escaping @Sendable (String, ScriptWidgetState) -> Void = { _, _ in },
        onWidgetLog: @escaping @Sendable (String, String, String) -> Void = { _, _, _ in }
    ) {
        self.onRender = onRender
        self.onLoadComplete = onLoadComplete
        self.onStateChange = onStateChange
        self.onWidgetLog = onWidgetLog
    }
}

// MARK: - Supervisor

/// Host side of the script runtime protocol v1.
///
/// Lifecycle: one resident process per widget. A refresh trigger re-sends
/// `widget.load` when the process is alive and respawns it otherwise.
/// Script → host requests are routed through `JsonRpcDispatcher` with
/// manifest permission enforcement; crashes feed the crash-loop policy
/// (3 crashes within 5 minutes → `disabled`, cleared via `restart`).
public actor RuntimeSupervisor {
    private final class ScriptInstance: @unchecked Sendable {
        let widgetId: String
        let process: Process
        let input: ScriptInput
        let dispatcher: JsonRpcDispatcher
        let epoch: UUID
        let authorization: ScriptRequestAuthorization
        var readTask: Task<Void, Never>?
        var stopping = false {
            didSet { if stopping { authorization.invalidate(); loadWatch?.cancel() } }
        }
        var executions: [UUID: Task<Result<ExecService.Capture, ExecService.ExecError>, Never>] = [:]
        /// The load the script has yet to answer.
        var pendingLoad: String?
        var loadWatch: Task<Void, Never>?
        /// When the script was last heard from, or last given an answer.
        var lastHeard = SuspendingClock.now
        /// Its requests the host is still working on.
        var openRequests = 0
        var hasSpoken = false
        /// Too much was left unread; it is being terminated.
        var inputFailed = false

        init(widgetId: String, process: Process, input: ScriptInput, dispatcher: JsonRpcDispatcher, epoch: UUID, authorization: ScriptRequestAuthorization) {
            self.widgetId = widgetId
            self.process = process
            self.input = input
            self.dispatcher = dispatcher
            self.epoch = epoch
            self.authorization = authorization
        }
    }

    final class LineBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func append(_ chunk: Data, maxBytes: Int? = nil) -> (lines: [Data], overflow: Bool) {
            lock.withLock {
                data.append(chunk)
                var lines: [Data] = []
                var overflow = false
                while let newlineIndex = data.firstIndex(of: UInt8(ascii: "\n")) {
                    let length = data.distance(from: data.startIndex, to: newlineIndex)
                    if let maxBytes, length > maxBytes {
                        overflow = true
                    } else {
                        let line = data.subdata(in: data.startIndex..<newlineIndex)
                        if !line.isEmpty { lines.append(line) }
                    }
                    data.removeSubrange(data.startIndex...newlineIndex)
                }
                if let maxBytes, data.count > maxBytes {
                    data.removeAll(keepingCapacity: false)
                    return (lines, true)
                }
                return (lines, overflow)
            }
        }

        func drain() -> Data {
            lock.withLock {
                let result = data
                data.removeAll(keepingCapacity: false)
                return result
            }
        }
    }

    /// Bridges a GCD timer callback back to the supervisor actor without
    /// retaining the actor for the lifetime of the timer source. Keeping the
    /// actor reference behind a Sendable callback object also makes the
    /// isolation hop explicit to Swift 6's region-based checker.
    private final class TimerCallback: @unchecked Sendable {
        weak var supervisor: RuntimeSupervisor?
        let widgetId: String
        let timerId: String
        let armID: UUID
        let epoch: UInt

        init(
            supervisor: RuntimeSupervisor, widgetId: String, timerId: String,
            armID: UUID, epoch: UInt
        ) {
            self.supervisor = supervisor
            self.widgetId = widgetId
            self.timerId = timerId
            self.armID = armID
            self.epoch = epoch
        }

        func fire() {
            guard let supervisor else { return }
            Task {
                await supervisor.timerFired(
                    widgetId: widgetId,
                    timerId: timerId,
                    armID: armID,
                    epoch: epoch
                )
            }
        }
    }

    private let configuration: RuntimeSupervisorConfiguration
    private let events: RuntimeSupervisorEvents

    private var instances: [String: ScriptInstance] = [:]
    private var descriptors: [String: ScriptWidgetDescriptor] = [:]
    private var revisions: [String: Int] = [:]
    private var crashTimes: [String: [Date]] = [:]
    private var disabledReasons: [String: String] = [:]
    /// Registrations outlive their GCD sources while a widget is inactive.
    private final class TimerRegistration {
        var deadline: DispatchTime
        let repeatingSec: Double?
        var source: DispatchSourceTimer?
        var armID: UUID?

        init(delaySec: Double, repeatingSec: Double?) {
            deadline = .now() + delaySec
            self.repeatingSec = repeatingSec
        }

        func disarm() {
            armID = nil
            source?.cancel()
            source = nil
        }
    }

    private var timers: [String: [String: TimerRegistration]] = [:]
    private var activeTimerWidgetIDs: Set<String>?
    private var repeatingTimersPaused = false
    private var timerActivityRevision: UInt = 0
    private var pendingShutdowns: [String: (epoch: UUID, task: Task<Void, Never>)] = [:]
    /// Invalidates callbacks already queued by a cancelled timer. A callback
    /// may reach the actor after `DispatchSourceTimer.cancel()`; it must not
    /// deliver to a freshly reloaded descriptor with the same widget id.
    private var timerEpochs: [String: UInt] = [:]

    public init(configuration: RuntimeSupervisorConfiguration, events: RuntimeSupervisorEvents) {
        self.configuration = configuration
        self.events = events
    }

    // MARK: - Public API

    /// nil preserves unrestricted timer activity; a finite set allows only
    /// visible/promoted widgets. Inactive registrations keep their deadlines
    /// without keeping a DispatchSource alive or respawning script processes.
    /// `pausingRepeating` holds back every repeating timer, and no other.
    public func setTimerActivity(
        allowing widgetIDs: Set<String>?, pausingRepeating: Bool = false, revision: UInt? = nil
    ) {
        if let revision {
            guard revision >= timerActivityRevision else { return }
            timerActivityRevision = revision
        }
        activeTimerWidgetIDs = widgetIDs
        repeatingTimersPaused = pausingRepeating
        for (widgetId, registrations) in timers {
            for (timerId, registration) in registrations {
                if timerActivityAllowed(widgetId: widgetId, registration) {
                    if registration.source == nil {
                        armTimer(widgetId: widgetId, timerId: timerId, registration: registration)
                    }
                } else {
                    registration.disarm()
                }
            }
        }
    }

    private func timerActivityAllowed(widgetId: String, _ registration: TimerRegistration) -> Bool {
        if repeatingTimersPaused, registration.repeatingSec != nil { return false }
        return activeTimerWidgetIDs?.contains(widgetId) ?? true
    }

    /// Ensures the widget process runs and sends `widget.load`.
    public func load(
        _ widget: ScriptWidgetDescriptor,
        reason: String,
        settings: JSONValue? = nil,
        loadGeneration: String? = nil
    ) async throws {
        guard isApproved(widget) else {
            throw JsonRpcError.permissionDenied("widget permissions are not approved")
        }
        if let previous = descriptors[widget.id],
           previous.revision != widget.revision
            || previous.manifest != widget.manifest
            || previous.directory.standardizedFileURL != widget.directory.standardizedFileURL {
            terminateAndDiscard(widgetId: widget.id)
        }
        descriptors[widget.id] = widget
        if let reason = disabledReasons[widget.id] {
            throw RuntimeSupervisorError.widgetDisabled(reason)
        }
        let instance = try ensureRunning(widget)
        // Foundation's ko_KR/en_US identifiers are not valid Intl locales in
        // Deno. Send BCP-47 spelling and omit Foundation-only @ extensions.
        let locale = configuration.locale().trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "@", maxSplits: 1).first.map(String.init)?
            .replacingOccurrences(of: "_", with: "-") ?? "en"
        let params = WidgetLoadParams(
            widgetId: widget.id,
            reason: reason,
            now: nowMs(),
            locale: locale,
            appearance: configuration.appearance(),
            settings: settings ?? widget.manifest.settingsDefaults(),
            lastRenderRevision: revisions[widget.id],
            loadGeneration: loadGeneration
        )
        try send(method: ScriptMethod.widgetLoad, params: JSONValue.bridged(params), to: instance)
        if let loadGeneration { watchLoad(loadGeneration, of: instance) }
    }

    // MARK: - Load timeout

    /// Fails the load once the script has been silent for `loadTimeoutSec`.
    /// Silence is all that counts: a load may take longer while it keeps
    /// asking the host for things, or waits for a command to finish.
    private func watchLoad(_ generation: String, of instance: ScriptInstance) {
        instance.pendingLoad = generation
        instance.lastHeard = .now
        instance.loadWatch?.cancel()
        instance.loadWatch = Task { [weak self, weak instance] in
            while !Task.isCancelled, let instance,
                  let wait = await self?.remainingLoadTime(generation, of: instance) {
                // Does not count the time the Mac is asleep.
                try? await Task.sleep(for: wait, clock: .suspending)
            }
        }
    }

    /// How long to wait before looking again; nil once the load is over,
    /// which includes this call giving up on it.
    private func remainingLoadTime(_ generation: String, of instance: ScriptInstance) -> Duration? {
        guard instances[instance.widgetId] === instance, !instance.stopping,
              instance.pendingLoad == generation else { return nil }
        let limitSec = instance.hasSpoken
            ? configuration.loadTimeoutSec
            : max(configuration.startupTimeoutSec, configuration.loadTimeoutSec)
        let limit = Duration.seconds(limitSec)
        guard instance.openRequests == 0 else { return limit }
        let remaining = limit - instance.lastHeard.duration(to: .now)
        guard remaining <= .zero else { return remaining }

        let seconds = Int(limitSec.rounded())
        let message = "The script did not answer for \(seconds) seconds and was stopped. "
            + "The next refresh starts it again."
        widgetLog(instance.widgetId, "error", message)
        // The error goes first: it ends the load it belongs to. A stuck
        // script answers nothing again, so the next load needs a new process.
        // Not counted as a crash, and its timers stay.
        events.onLoadComplete(instance.widgetId, generation, message)
        discardInstance(widgetId: instance.widgetId)
        return nil
    }

    /// Forwards a UI `event` action to the script (`widget.action`).
    public func sendAction(widgetId: String, actionId: String, payload: JSONValue? = nil) async throws {
        guard let widget = descriptors[widgetId] else {
            throw RuntimeSupervisorError.unknownWidget(widgetId)
        }
        try requireApproval(widgetId: widgetId)
        if let reason = disabledReasons[widgetId] {
            throw RuntimeSupervisorError.widgetDisabled(reason)
        }
        let instance = try ensureRunning(widget)
        let params = WidgetActionParams(actionId: actionId, payload: payload, now: nowMs())
        try send(method: ScriptMethod.widgetAction, params: JSONValue.bridged(params), to: instance)
    }

    /// Graceful shutdown: SIGTERM, escalating to SIGKILL after 2 s.
    public func stop(widgetId: String) {
        // Discard before signalling the process.  A disable can be followed
        // immediately by an enable/load; keeping this instance registered
        // would let that new load reuse a process that is about to die.
        guard let instance = instances.removeValue(forKey: widgetId) else {
            cancelTimers(widgetId: widgetId)
            descriptors.removeValue(forKey: widgetId)
            return
        }
        instance.stopping = true
        rememberShutdown(widgetId: widgetId, instance: instance)
        for task in instance.executions.values { task.cancel() }
        instance.readTask?.cancel()
        instance.input.close()
        ExecService.terminate(instance.process)
        cancelTimers(widgetId: widgetId)
        descriptors.removeValue(forKey: widgetId)
    }

    /// `stop`, then waits for the host commands the instance had running.
    /// Includes commands a prior `stop` already cancelled but which have not
    /// exited yet. No new request can enter the stopped instance; suspending
    /// sinks must additionally check their invalidated authorization permit.
    public func stopAndWait(widgetId: String) async {
        stop(widgetId: widgetId)
        await pendingShutdowns[widgetId]?.task.value
    }

    private func rememberShutdown(widgetId: String, instance: ScriptInstance) {
        let executions = Array(instance.executions.values)
        guard !executions.isEmpty else { return }
        let previous = pendingShutdowns[widgetId]?.task
        let epoch = UUID()
        let completion = Task {
            await previous?.value
            for execution in executions { _ = await execution.value }
        }
        pendingShutdowns[widgetId] = (epoch, completion)
        Task { [weak self] in
            await completion.value
            await self?.retireShutdown(widgetId: widgetId, epoch: epoch)
        }
    }

    private func retireShutdown(widgetId: String, epoch: UUID) {
        guard pendingShutdowns[widgetId]?.epoch == epoch else { return }
        pendingShutdowns.removeValue(forKey: widgetId)
    }

    /// The widgets with a timer that has yet to fire or repeat.
    public func widgetIDsWithTimers() -> Set<String> {
        Set(timers.filter { !$0.value.isEmpty }.keys)
    }

    /// Stops every widget not in `keeping` (hot-reload cleanup).
    public func retain(widgetIds keeping: Set<String>) {
        let staleDescriptorIDs = Set(descriptors.keys).subtracting(keeping)
        for id in Array(instances.keys) where !keeping.contains(id) {
            stop(widgetId: id)
        }
        // `stop` discards descriptors to keep late timer callbacks from
        // respawning a disabled process, so capture this set before stopping.
        for id in staleDescriptorIDs {
            descriptors.removeValue(forKey: id)
            disabledReasons.removeValue(forKey: id)
            crashTimes.removeValue(forKey: id)
            cancelTimers(widgetId: id)
        }
    }

    public func stopAll() {
        // A crashed process may still own dormant timer registrations.
        for id in Set(instances.keys).union(descriptors.keys).union(timers.keys) {
            stop(widgetId: id)
        }
    }

    private func terminateAndDiscard(widgetId: String) {
        cancelTimers(widgetId: widgetId)
        descriptors.removeValue(forKey: widgetId)
        discardInstance(widgetId: widgetId)
    }

    /// Stops the process and forgets it, leaving the widget's timers.
    private func discardInstance(widgetId: String) {
        guard let instance = instances.removeValue(forKey: widgetId) else { return }
        instance.stopping = true
        rememberShutdown(widgetId: widgetId, instance: instance)
        for task in instance.executions.values { task.cancel() }
        instance.readTask?.cancel()
        instance.input.close()
        ExecService.terminate(instance.process)
    }

    /// "Restart Widget": clears the crash-loop `disabled` state and reloads.
    public func restart(widgetId: String) async throws {
        guard let widget = descriptors[widgetId] else {
            throw RuntimeSupervisorError.unknownWidget(widgetId)
        }
        disabledReasons.removeValue(forKey: widgetId)
        crashTimes.removeValue(forKey: widgetId)
        configuration.audit?.record("widget.restarted", widgetId: widgetId)
        try await load(widget, reason: "manual")
    }

    public func disabledReason(widgetId: String) -> String? {
        disabledReasons[widgetId]
    }

    public func isRunning(widgetId: String) -> Bool {
        instances[widgetId]?.process.isRunning ?? false
    }

    // MARK: - Process lifecycle

    private func ensureRunning(_ widget: ScriptWidgetDescriptor) throws -> ScriptInstance {
        guard isApproved(widget) else {
            throw JsonRpcError.permissionDenied("widget permissions are not approved")
        }
        if let instance = instances[widget.id], instance.process.isRunning {
            return instance
        }
        if let stale = instances.removeValue(forKey: widget.id) {
            rememberShutdown(widgetId: widget.id, instance: stale)
            stale.authorization.invalidate()
            stale.loadWatch?.cancel()
            // Replaced before its exit was reported: that report no longer
            // ends the load, so it would stay in flight for good.
            if let generation = stale.pendingLoad {
                events.onLoadComplete(widget.id, generation, "script exited unexpectedly")
            }
            for task in stale.executions.values { task.cancel() }
            stale.readTask?.cancel()
            stale.input.close()
        }

        let plan = try configuration.makeLaunchPlan(widget)
        let process = Process()
        process.executableURL = plan.executable
        process.arguments = plan.arguments
        process.currentDirectoryURL = plan.currentDirectory ?? widget.directory
        process.environment = ExecService.childEnvironment(
            extraEnvironment: plan.environment, appLanguage: WidgetLocalization.appLanguage
        )

        let stdinPipe = Self.makeStdinPipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let widgetId = widget.id
        let epoch = UUID()
        let isApproved = configuration.isApproved
        let instance = ScriptInstance(
            widgetId: widgetId,
            process: process,
            input: ScriptInput(
                handle: stdinPipe.fileHandleForWriting, limit: configuration.maxPendingStdinBytes
            ),
            dispatcher: makeDispatcher(widgetId: widgetId, epoch: epoch),
            epoch: epoch,
            authorization: ScriptRequestAuthorization(isApproved: {
                isApproved(widget.manifest) && widget.authorization?.isValid != false
            })
        )
        // Strong capture of `instance` is intentional; the handler clears
        // itself on invocation (and the stub/script exits on stdin EOF), so
        // the process→handler→instance cycle breaks at termination.
        process.terminationHandler = { [weak self] finished in
            finished.terminationHandler = nil
            let status = finished.terminationStatus
            Task { await self?.processTerminated(widgetId: widgetId, instance: instance, status: status) }
        }

        do {
            try process.run()
        } catch {
            // A failed launch has no termination callback to break the
            // process → handler → instance ownership cycle.
            process.terminationHandler = nil
            for pipe in [stdinPipe, stdoutPipe, stderrPipe] { ExecService.closePipe(pipe) }
            throw JsonRpcError.internalError("failed to launch script runtime: \(error.localizedDescription)")
        }

        startStderrDrain(widgetId: widgetId, handle: stderrPipe.fileHandleForReading)
        instance.readTask = startStdoutReader(
            widgetId: widgetId, instance: instance, handle: stdoutPipe.fileHandleForReading
        )
        instances[widgetId] = instance
        events.onStateChange(widgetId, .running)
        return instance
    }

    /// stdout: newline-delimited JSON-RPC, 1 MB per-line limit.
    private func startStdoutReader(
        widgetId: String, instance: ScriptInstance, handle: FileHandle
    ) -> Task<Void, Never> {
        let maxLineBytes = configuration.maxStdoutLineBytes
        let maximumBytes = max(1, configuration.maxBufferedStdoutBytes)
        let queued = QueuedBytes()
        let stream = AsyncStream<Data>(bufferingPolicy: .unbounded) { continuation in
            let buffer = LineBuffer()
            continuation.onTermination = { _ in
                // Cancellation must detach the producer even when a
                // descendant still holds the script's stdout pipe open.
                handle.readabilityHandler = nil
            }
            handle.readabilityHandler = { [weak self] readHandle in
                let chunk = readHandle.availableData
                if chunk.isEmpty {
                    readHandle.readabilityHandler = nil
                    continuation.finish()
                    return
                }
                let result = buffer.append(chunk, maxBytes: maxLineBytes)
                // Complete lines ahead of an oversized one are delivered
                // first: they may be the render or reply the host waits for.
                for line in result.lines {
                    guard queued.add(line.count, limit: maximumBytes) else {
                        // Dropping RPC messages silently would strand SDK
                        // requests. Stop the producer and report the overflow.
                        readHandle.readabilityHandler = nil
                        continuation.finish()
                        Task { [weak self] in
                            await self?.handleLineOverflow(widgetId: widgetId, instance: instance,
                                reason: "stdout messages waiting for the host exceeded \(maximumBytes) bytes — terminating script")
                        }
                        return
                    }
                    continuation.yield(line)
                }
                if result.overflow {
                    readHandle.readabilityHandler = nil
                    continuation.finish()
                    Task { [weak self] in
                        await self?.handleLineOverflow(widgetId: widgetId, instance: instance)
                    }
                }
            }
        }
        return Task { [weak self] in
            for await line in stream {
                guard let self else { break }
                await self.handleLine(widgetId: widgetId, instance: instance, line: line)
                queued.remove(line.count)
            }
        }
    }

    /// stderr streams into the widget log.
    private func startStderrDrain(widgetId: String, handle: FileHandle) {
        let logs = configuration.widgetLogs
        let onWidgetLog = events.onWidgetLog
        let buffer = LineBuffer()
        handle.readabilityHandler = { readHandle in
            let chunk = readHandle.availableData
            if chunk.isEmpty {
                let remainder = buffer.drain()
                if !remainder.isEmpty,
                   let text = String(data: remainder, encoding: .utf8),
                   !text.isEmpty {
                    logs?.append(widgetId: widgetId, level: "stderr", message: text)
                    onWidgetLog(widgetId, "stderr", text)
                }
                readHandle.readabilityHandler = nil
                return
            }
            for line in buffer.append(chunk, maxBytes: ExecService.maxStderrBytes).lines {
                guard let text = String(data: line, encoding: .utf8), !text.isEmpty else { continue }
                logs?.append(widgetId: widgetId, level: "stderr", message: text)
                onWidgetLog(widgetId, "stderr", text)
            }
        }
    }

    private func handleLine(widgetId: String, instance: ScriptInstance, line: Data) async {
        // Reader tasks outlive pipe cancellation briefly.  Never route an old
        // process's request through a replacement process with the same id.
        guard instances[widgetId] === instance, !instance.stopping else { return }
        instance.hasSpoken = true
        instance.openRequests += 1
        defer {
            instance.openRequests -= 1
            instance.lastHeard = .now
        }
        do {
            let message = try JsonRpcCodec.decode(line: line)
            guard case let .request(request) = message else {
                throw JsonRpcError.protocolError("host expects requests, not responses")
            }
            if let response = await instance.dispatcher.dispatch(request) {
                guard instances[widgetId] === instance, !instance.stopping else { return }
                try send(response: response, to: instance)
            }
        } catch let error as JsonRpcError {
            widgetLog(widgetId, "error", "protocol error: \(error.message)")
            try? send(response: JsonRpcResponse(id: nil, error: error), to: instance)
        } catch {
            widgetLog(widgetId, "error", "protocol error: \(error)")
        }
    }

    private func handleLineOverflow(widgetId: String, instance: ScriptInstance, reason: String? = nil) {
        guard instances[widgetId] === instance, !instance.stopping else { return }
        widgetLog(
            widgetId, "error",
            reason ?? "stdout line exceeded \(configuration.maxStdoutLineBytes) bytes — terminating script"
        )
        ExecService.terminate(instance.process) // counts as a crash
    }

    private func processTerminated(widgetId: String, instance: ScriptInstance, status: Int32) {
        // Only evict the registry entry if it is still *this* instance — a
        // dead process may already have been replaced by a respawn.
        let wasCurrentInstance = instances[widgetId] === instance
        rememberShutdown(widgetId: widgetId, instance: instance)
        instance.authorization.invalidate()
        if wasCurrentInstance {
            instances.removeValue(forKey: widgetId)
        }
        instance.readTask?.cancel()
        instance.loadWatch?.cancel()
        for task in instance.executions.values { task.cancel() }
        instance.input.close()

        // A package reload can replace a process before its termination
        // callback arrives. Its late state must not fail/clear the replacement
        // generation now running under the same widget id.
        guard wasCurrentInstance else { return }

        if instance.stopping {
            events.onStateChange(widgetId, .stopped)
            return
        }

        widgetLog(widgetId, "error", "script exited with status \(status)")
        let now = configuration.now()
        var recent = (crashTimes[widgetId] ?? []).filter {
            now.timeIntervalSince($0) < configuration.crashLoopWindowSec
        }
        recent.append(now)
        crashTimes[widgetId] = recent

        if recent.count >= configuration.crashLoopThreshold {
            let reason = "crashed \(recent.count) times within \(Int(configuration.crashLoopWindowSec / 60)) minutes"
            disabledReasons[widgetId] = reason
            cancelTimers(widgetId: widgetId)
            configuration.audit?.record(
                "widget.disabled", widgetId: widgetId,
                detail: ["reason": .string(reason)]
            )
            events.onStateChange(widgetId, .disabled(reason: reason))
        } else {
            events.onStateChange(widgetId, .stopped)
        }
    }

    // MARK: - Outbound writes

    /// A pipe for a child's stdin that reports a dead reader as an error
    /// instead of killing the host.
    ///
    /// Writing to a pipe whose reader has exited raises SIGPIPE, and its
    /// default action terminates the *writing* process before `write` can
    /// throw. A script widget that exits — crashes, or finishes on its own —
    /// between the host's last check and its next message (a refresh, an
    /// action, a timer) therefore took all of BarShelf down with it. CI saw
    /// it as `xctest exited with unexpected signal code 13` in whichever
    /// supervisor test lost the race. `F_SETNOSIGPIPE` is scoped to this one
    /// descriptor, so the write fails with EPIPE, `send` throws, and the
    /// termination handler deals with the exit as it does any other.
    static func makeStdinPipe() -> Pipe {
        let pipe = Pipe()
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        return pipe
    }

    private func send(method: String, params: JSONValue?, to instance: ScriptInstance) throws {
        let request = JsonRpcRequest(id: nil, method: method, params: params)
        try write(.request(request), to: instance)
    }

    private func send(response: JsonRpcResponse, to instance: ScriptInstance) throws {
        try write(.response(response), to: instance)
    }

    private func write(_ message: JsonRpcMessage, to instance: ScriptInstance) throws {
        let widgetId = instance.widgetId
        guard !instance.inputFailed else {
            throw JsonRpcError.internalError("script does not read its messages")
        }
        var data = try JsonRpcCodec.encode(message)
        data.append(0x0A)
        do {
            try instance.input.write(data)
        } catch let ScriptInput.Failure.full(limit) {
            instance.inputFailed = true
            let reason = "script left more than \(limit) bytes of messages unread — terminating it"
            widgetLog(widgetId, "error", reason)
            ExecService.terminate(instance.process) // counts as a crash
            throw JsonRpcError.internalError(reason)
        }
    }

    // MARK: - Request routing (script → host)

    private func makeDispatcher(widgetId: String, epoch: UUID) -> JsonRpcDispatcher {
        let dispatcher = JsonRpcDispatcher()
        let beforeRequest = configuration.beforeRequest
        let methods = [
            ScriptMethod.hostRender, ScriptMethod.hostLoadComplete, ScriptMethod.hostExecRun,
            ScriptMethod.hostStorageGet, ScriptMethod.hostStorageSet, ScriptMethod.hostStorageDelete,
            ScriptMethod.hostStorageList, ScriptMethod.hostSecretGet, ScriptMethod.hostSecretSet,
            ScriptMethod.hostTimerOnce, ScriptMethod.hostTimerAfter, ScriptMethod.hostTimerEvery,
            ScriptMethod.hostTimerClear, ScriptMethod.hostNotifyShow, ScriptMethod.hostLog,
        ]
        for method in methods {
            dispatcher.register(method: method) { [weak self] params in
                guard let self else {
                    throw JsonRpcError.internalError("runtime supervisor is gone")
                }
                await beforeRequest?(method)
                return try await self.handleRequest(method: method, widgetId: widgetId, epoch: epoch, params: params)
            }
        }
        return dispatcher
    }

    /// One actor entry checks ownership and approval immediately before routing.
    /// No nonisolated handler closure can yield between approval and execution.
    private func handleRequest(method: String, widgetId: String, epoch: UUID, params: JSONValue?) async throws -> JSONValue {
        guard let instance = instances[widgetId], instance.epoch == epoch, !instance.stopping else {
            throw JsonRpcError.permissionDenied("request belongs to a stopped script instance")
        }
        try requireApproval(widgetId: widgetId)
        switch method {
        case ScriptMethod.hostRender: return try await handleRender(widgetId: widgetId, params: params)
        case ScriptMethod.hostLoadComplete: return try await handleLoadComplete(widgetId: widgetId, params: params)
        case ScriptMethod.hostExecRun: return try await handleExecRun(widgetId: widgetId, params: params)
        case ScriptMethod.hostStorageGet: return try await handleStorageGet(widgetId: widgetId, params: params)
        case ScriptMethod.hostStorageSet: return try await handleStorageSet(widgetId: widgetId, params: params)
        case ScriptMethod.hostStorageDelete: return try await handleStorageDelete(widgetId: widgetId, params: params)
        case ScriptMethod.hostStorageList: return try await handleStorageList(widgetId: widgetId, params: params)
        case ScriptMethod.hostSecretGet: return try await handleSecretGet(widgetId: widgetId, params: params)
        case ScriptMethod.hostSecretSet: return try await handleSecretSet(widgetId: widgetId, params: params)
        case ScriptMethod.hostTimerOnce: return try await handleTimer(widgetId: widgetId, params: params, kind: .once)
        case ScriptMethod.hostTimerAfter: return try await handleTimer(widgetId: widgetId, params: params, kind: .after)
        case ScriptMethod.hostTimerEvery: return try await handleTimer(widgetId: widgetId, params: params, kind: .every)
        case ScriptMethod.hostTimerClear: return try await handleTimer(widgetId: widgetId, params: params, kind: .clear)
        case ScriptMethod.hostNotifyShow: return try await handleNotify(widgetId: widgetId, params: params)
        case ScriptMethod.hostLog: return try await handleLog(widgetId: widgetId, params: params)
        default: throw JsonRpcError.protocolError("unknown host method")
        }
    }

    private func decodeParams<T: Decodable>(_ type: T.Type, from params: JSONValue?) throws -> T {
        guard let params else {
            throw JsonRpcError.protocolError("missing params")
        }
        do {
            return try params.decoded(type)
        } catch {
            throw JsonRpcError.protocolError("invalid params for \(type): \(error)")
        }
    }

    private func manifest(for widgetId: String) throws -> Manifest {
        guard let descriptor = descriptors[widgetId] else {
            throw JsonRpcError.internalError("no descriptor for widget \(widgetId)")
        }
        return descriptor.manifest
    }

    private func requireApproval(widgetId: String) throws {
        guard let descriptor = descriptors[widgetId], isApproved(descriptor) else {
            configuration.audit?.record("permission.blocked", widgetId: widgetId)
            throw JsonRpcError.permissionDenied("widget permissions are not approved")
        }
    }

    private func isApproved(_ widget: ScriptWidgetDescriptor) -> Bool {
        configuration.isApproved(widget.manifest) && widget.authorization?.isValid != false
    }

    // MARK: host.render

    private func handleRender(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let render: RenderParams
        do {
            render = try decodeParams(RenderParams.self, from: params)
        } catch {
            throw JsonRpcError.protocolError("invalid render tree: \(error)")
        }
        let revision = (revisions[widgetId] ?? 0) + 1
        revisions[widgetId] = revision
        events.onRender(widgetId, render, revision)
        return try JSONValue.bridged(RenderResult(revision: revision))
    }

    // MARK: host.load.complete

    private func handleLoadComplete(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let completion = try decodeParams(LoadCompleteParams.self, from: params)
        if let instance = instances[widgetId], instance.pendingLoad == completion.generation {
            instance.pendingLoad = nil
            instance.loadWatch?.cancel()
        }
        events.onLoadComplete(widgetId, completion.generation, completion.error)
        return .null
    }

    // MARK: host.exec.run

    static func isClipboardReader(_ command: String) -> Bool {
        command == "/usr/bin/pbpaste" || command == "pbpaste"
    }

    private func handleExecRun(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let exec = try decodeParams(ExecRunParams.self, from: params)
        let manifest = try manifest(for: widgetId)
        let argv = [exec.command] + (exec.args ?? [])
        let commandLine = argv.joined(separator: " ")

        guard let permission = ExecAllowlist.match(
            command: argv, permissions: manifest.permissions?.exec
        ) else {
            configuration.audit?.record(
                "exec.blocked", widgetId: widgetId,
                detail: ["command": .string(commandLine)]
            )
            throw JsonRpcError.permissionDenied(
                "command not allowed by manifest permissions.exec: \(commandLine)"
            )
        }

        // Env passthrough is restricted to variables declared in the manifest.
        var extraEnvironment: [String: String] = [:]
        let declaredEnv = Set((permission.env ?? []) + (manifest.permissions?.env ?? []))
        for (key, value) in exec.env ?? [:] where declaredEnv.contains(key) {
            extraEnvironment[key] = value
        }

        let source = manifest.source
        let discover = (argv.first == source?.command?.first) ? source?.discover : nil
        let sensitive = exec.sensitive == true || permission.sensitiveOutput == true

        // The instance that asked: it may stop, or be replaced by a reload,
        // while the clipboard check waits.
        let caller = instances[widgetId]
        let readClipboardState = Self.isClipboardReader(exec.command) ? configuration.clipboardState : nil
        let clipboardBefore = await readClipboardState?()
        guard let instance = caller, instances[widgetId] === instance, !instance.stopping else {
            throw JsonRpcError.permissionDenied("script instance has stopped")
        }
        try requireApproval(widgetId: widgetId)
        let timeoutMs = exec.timeoutMs ?? configuration.defaultExecTimeoutMs
        let directory = descriptors[widgetId]?.directory
        let environment = extraEnvironment.isEmpty ? nil : extraEnvironment
        let stdoutLimit = permission.maxOutputBytes ?? ExecService.maxStdoutBytes
        let execution = Task {
            await ExecService.capture(
                command: argv, discover: discover, timeoutMs: timeoutMs,
                workingDirectory: directory, extraEnvironment: environment, stdoutLimit: stdoutLimit
            )
        }
        let executionID = UUID()
        instance.executions[executionID] = execution
        defer { instance.executions.removeValue(forKey: executionID) }
        let outcome = await withTaskCancellationHandler {
            await execution.value
        } onCancel: {
            execution.cancel()
        }
        // Asked again after the read: a secret may have been copied while
        // pbpaste started. A clipboard that changed meanwhile may have held
        // one in between, so that read is withheld too; the next one is not.
        let clipboardAfter = await readClipboardState?()
        let withheld = clipboardBefore?.holdsSecret == true || clipboardAfter != clipboardBefore
        guard instances[widgetId] === instance, !instance.stopping, !Task.isCancelled else {
            throw JsonRpcError.permissionDenied("script instance stopped during command execution")
        }
        try requireApproval(widgetId: widgetId)

        switch outcome {
        case let .failure(error):
            configuration.audit?.record(
                "exec.failed", widgetId: widgetId,
                detail: [
                    "command": .string(sensitive ? exec.command : commandLine),
                    "error": .string(error.errorDescription ?? String(describing: error)),
                ]
            )
            switch error {
            case .binaryNotFound:
                throw JsonRpcError.execNotFound(error.errorDescription ?? "binary not found")
            case .timeout:
                throw JsonRpcError.timeout(error.errorDescription ?? "timed out")
            case .outputTooLarge:
                throw JsonRpcError.protocolError(error.errorDescription ?? "output too large")
            case .emptyCommand, .launchFailed, .nonZeroExit:
                throw JsonRpcError.internalError(error.errorDescription ?? String(describing: error))
            }
        case let .success(capture):
            var detail: [String: JSONValue] = [
                // Sensitive commands are audited by binary only (no args).
                "command": .string(sensitive ? exec.command : commandLine),
                "exitCode": .number(Double(capture.exitCode)),
                "durationMs": .number((capture.durationMs * 10).rounded() / 10),
            ]
            if withheld { detail["withheld"] = .bool(true) }
            configuration.audit?.record("exec.run", widgetId: widgetId, detail: detail)
            let output = withheld ? Data() : capture.stdout
            let stdout = String(data: output, encoding: .utf8) ?? ""
            let stderr = String(data: capture.stderr, encoding: .utf8) ?? ""
            var json: JSONValue?
            switch exec.parse {
            case "json":
                json = try? JSONValue.parse(output)
            case "lines":
                json = .array(
                    stdout.split(separator: "\n", omittingEmptySubsequences: true)
                        .map { .string(String($0)) }
                )
            default:
                break
            }
            // Built directly: bridging `ExecRunResult` encoded megabytes of
            // stdout to JSON text only to parse it straight back.
            return ExecRunResult(
                exitCode: Int(capture.exitCode),
                stdout: stdout,
                stderr: stderr,
                json: json,
                durationMs: capture.durationMs
            ).jsonValue
        }
    }

    // MARK: host.storage.*

    private func handleStorageGet(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let storage = try decodeParams(StorageParams.self, from: params)
        guard let key = storage.key else { throw JsonRpcError.protocolError("storage.get requires key") }
        return configuration.storage.get(widgetId: widgetId, key: key) ?? .null
    }

    private func handleStorageSet(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let storage = try decodeParams(StorageParams.self, from: params)
        guard let key = storage.key else { throw JsonRpcError.protocolError("storage.set requires key") }
        guard let value = storage.value else { throw JsonRpcError.protocolError("storage.set requires value") }
        do {
            try configuration.storage.set(widgetId: widgetId, key: key, value: value, ttlMs: storage.ttlMs)
        } catch let error as JsonRpcError {
            throw error
        } catch {
            throw JsonRpcError.internalError("storage write failed: \(error)")
        }
        return .null
    }

    private func handleStorageDelete(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let storage = try decodeParams(StorageParams.self, from: params)
        guard let key = storage.key else { throw JsonRpcError.protocolError("storage.delete requires key") }
        do {
            try configuration.storage.delete(widgetId: widgetId, key: key)
        } catch {
            throw JsonRpcError.internalError("storage delete failed: \(error)")
        }
        return .null
    }

    private func handleStorageList(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let storage = (try? decodeParams(StorageParams.self, from: params)) ?? StorageParams()
        let keys = configuration.storage.list(widgetId: widgetId, prefix: storage.prefix)
        return .array(keys.map { .string($0) })
    }

    // MARK: host.secret.*

    private func handleSecretGet(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let manifest = try manifest(for: widgetId)
        guard manifest.permissions?.keychain == true else {
            throw JsonRpcError.permissionDenied("secret access requires manifest permissions.keychain: true")
        }
        let secret = try decodeParams(SecretParams.self, from: params)
        configuration.audit?.record(
            "secret.get", widgetId: widgetId, detail: ["key": .string(secret.key)]
        )
        do {
            if let value = try configuration.secrets.get(widgetId: widgetId, key: secret.key) {
                return .string(value)
            }
            return .null
        } catch let error as JsonRpcError {
            throw error
        } catch {
            throw JsonRpcError.internalError("secret read failed: \(error)")
        }
    }

    private func handleSecretSet(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let manifest = try manifest(for: widgetId)
        guard manifest.permissions?.keychain == true else {
            throw JsonRpcError.permissionDenied("secret access requires manifest permissions.keychain: true")
        }
        let secret = try decodeParams(SecretParams.self, from: params)
        guard let value = secret.value else {
            throw JsonRpcError.protocolError("secret.set requires value")
        }
        // Audit records the key only — never the value.
        configuration.audit?.record(
            "secret.set", widgetId: widgetId, detail: ["key": .string(secret.key)]
        )
        do {
            try configuration.secrets.set(widgetId: widgetId, key: secret.key, value: value)
        } catch let error as JsonRpcError {
            throw error
        } catch {
            throw JsonRpcError.internalError("secret write failed: \(error)")
        }
        return .null
    }

    // MARK: host.timer.*

    private enum TimerKind { case once, after, every, clear }

    private func handleTimer(widgetId: String, params: JSONValue?, kind: TimerKind) async throws -> JSONValue {
        let timer = try decodeParams(TimerParams.self, from: params)
        switch kind {
        case .clear: break
        default:
            if timers[widgetId]?[timer.id] == nil,
               (timers[widgetId]?.count ?? 0) >= max(1, configuration.maxTimersPerWidget) {
                throw JsonRpcError.quotaExceeded("timer quota exceeded for \(widgetId)")
            }
        }
        switch kind {
        case .once:
            guard let atMs = timer.atMs else { throw JsonRpcError.protocolError("timer.once requires atMs") }
            let delaySec = max((atMs - nowMs()) / 1000, 0.05)
            scheduleTimer(widgetId: widgetId, timerId: timer.id, delaySec: delaySec, repeatingSec: nil)
        case .after:
            guard let delayMs = timer.delayMs else { throw JsonRpcError.protocolError("timer.after requires delayMs") }
            // The floor `once` has: a script re-arming with no delay must not loop.
            scheduleTimer(widgetId: widgetId, timerId: timer.id, delaySec: max(delayMs / 1000, 0.05), repeatingSec: nil)
        case .every:
            guard let intervalMs = timer.intervalMs else { throw JsonRpcError.protocolError("timer.every requires intervalMs") }
            // Host policy: minimum repeat interval is enforced, not errored.
            let clampedMs = max(intervalMs, configuration.minTimerIntervalMs)
            if clampedMs != intervalMs {
                widgetLog(widgetId, "warn", "timer.every interval \(intervalMs)ms clamped to \(clampedMs)ms (minInterval)")
            }
            scheduleTimer(
                widgetId: widgetId, timerId: timer.id,
                delaySec: clampedMs / 1000, repeatingSec: clampedMs / 1000
            )
        case .clear:
            timers[widgetId]?.removeValue(forKey: timer.id)?.disarm()
        }
        return .null
    }

    private func scheduleTimer(widgetId: String, timerId: String, delaySec: Double, repeatingSec: Double?) {
        timers[widgetId]?[timerId]?.disarm()
        let registration = TimerRegistration(delaySec: delaySec, repeatingSec: repeatingSec)
        timers[widgetId, default: [:]][timerId] = registration
        armTimer(widgetId: widgetId, timerId: timerId, registration: registration)
    }

    private func armTimer(widgetId: String, timerId: String, registration: TimerRegistration) {
        guard timerActivityAllowed(widgetId: widgetId, registration),
              disabledReasons[widgetId] == nil, let widget = descriptors[widgetId],
              configuration.isApproved(widget.manifest) else { return }
        registration.disarm()
        let source = DispatchSource.makeTimerSource(queue: .global())
        // One pending delivery per registration: overdue repeating ticks are
        // coalesced into one event, then scheduled from the delivery time.
        source.schedule(deadline: max(.now(), registration.deadline))
        let armID = UUID()
        let callback = TimerCallback(
            supervisor: self,
            widgetId: widgetId,
            timerId: timerId,
            armID: armID,
            epoch: timerEpochs[widgetId, default: 0]
        )
        source.setEventHandler {
            callback.fire()
        }
        registration.armID = armID
        registration.source = source
        source.resume()
    }

    /// Timer metadata lives host-side: firing respawns a dead script process
    /// before delivering `widget.timer` (unless the widget is disabled).
    private func timerFired(
        widgetId: String, timerId: String, armID: UUID, epoch: UInt
    ) async {
        guard timerEpochs[widgetId, default: 0] == epoch,
              let registration = timers[widgetId]?[timerId], registration.armID == armID,
              timerActivityAllowed(widgetId: widgetId, registration) else { return }
        registration.disarm()
        guard disabledReasons[widgetId] == nil, let widget = descriptors[widgetId],
              configuration.isApproved(widget.manifest) else { return }
        if let interval = registration.repeatingSec {
            registration.deadline = .now() + interval
            armTimer(widgetId: widgetId, timerId: timerId, registration: registration)
        } else {
            timers[widgetId]?.removeValue(forKey: timerId)
        }
        do {
            let instance = try ensureRunning(widget)
            let params = WidgetTimerParams(id: timerId, now: nowMs())
            try send(method: ScriptMethod.widgetTimer, params: JSONValue.bridged(params), to: instance)
        } catch {
            widgetLog(widgetId, "error", "timer \(timerId) delivery failed: \(error)")
        }
    }

    private func cancelTimers(widgetId: String) {
        timerEpochs[widgetId, default: 0] &+= 1
        if let widgetTimers = timers[widgetId] {
            for timer in widgetTimers.values { timer.disarm() }
        }
        timers.removeValue(forKey: widgetId)
    }

    // MARK: host.notify.show / host.log

    private func handleNotify(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let manifest = try manifest(for: widgetId)
        guard manifest.permissions?.notifications == true else {
            throw JsonRpcError.permissionDenied("notifications require manifest permissions.notifications: true")
        }
        let notify = try decodeParams(NotifyParams.self, from: params)
        guard let instance = instances[widgetId],
              configuration.notifyAuthorized != nil || configuration.notify != nil else {
            throw JsonRpcError.internalError("notifications unavailable in this host")
        }
        do {
            if let sink = configuration.notifyAuthorized {
                try await sink(notify.title, notify.body, instance.authorization)
            } else if let sink = configuration.notify {
                try Task.checkCancellation()
                try await sink(notify.title, notify.body)
            }
        } catch let error as JsonRpcError {
            throw error
        } catch {
            throw JsonRpcError.internalError("notification failed: \(error.localizedDescription)")
        }
        return .null
    }

    private func handleLog(widgetId: String, params: JSONValue?) async throws -> JSONValue {
        let log = try decodeParams(LogParams.self, from: params)
        widgetLog(widgetId, log.level, log.message)
        return .null
    }

    // MARK: - Helpers

    private func widgetLog(_ widgetId: String, _ level: String, _ message: String) {
        configuration.widgetLogs?.append(widgetId: widgetId, level: level, message: message)
        events.onWidgetLog(widgetId, level, message)
    }

    private func nowMs() -> Double {
        configuration.now().timeIntervalSince1970 * 1000
    }
}

// MARK: - Deno launch planning

public enum RuntimeLaunchError: Error, LocalizedError, Equatable {
    case denoNotFound
    case sdkNotFound
    case unsupportedRuntime(String)

    public var errorDescription: String? {
        switch self {
        case .denoNotFound:
            return "Deno runtime not found. \(DenoRuntime.installHint)"
        case .sdkNotFound:
            return "BarShelf SDK (sdk/mod.ts) not found — reinstall BarShelf.app, "
                + "or when running from a source checkout launch from the repo root"
        case let .unsupportedRuntime(runtime):
            return "unsupported entry.runtime \"\(runtime)\" (supported: \(DenoRuntime.runtimeIdentifier))"
        }
    }
}

/// Production launch planning: locate deno + the TS SDK, generate the import
/// map, and assemble the sandboxed `deno run` invocation.
public enum DenoRuntime {
    public static let runtimeIdentifier = "deno-ts@1"
    public static let installHint = "Install Deno: brew install deno"

    /// `$DENO_BIN` → `/opt/homebrew/bin/deno` → `/usr/local/bin/deno` →
    /// `~/.deno/bin/deno` → PATH.
    public static let discoverChain = [
        "$DENO_BIN",
        "/opt/homebrew/bin/deno",
        "/usr/local/bin/deno",
        "~/.deno/bin/deno",
        "PATH",
    ]

    public static func locateDeno() -> URL? {
        var searched: [String] = []
        return ExecService.resolveExecutable(
            command0: "deno", discover: discoverChain, workingDirectory: nil, searched: &searched
        )
    }

    /// SDK module, first match wins: development mode `./sdk/mod.ts` (cwd),
    /// bundled mode the app's resource directory, then walking up from the
    /// executable — so `swift run` / `.build/debug/barshelf` find the repo's
    /// `sdk/` regardless of the caller's cwd.
    public static func locateSDKModule(fileManager: FileManager = .default) -> URL? {
        let development = URL(fileURLWithPath: fileManager.currentDirectoryPath)
            .appendingPathComponent("sdk/mod.ts")
        if fileManager.fileExists(atPath: development.path) { return development }
        if let resources = Bundle.main.resourceURL {
            let bundled = resources.appendingPathComponent("sdk/mod.ts")
            if fileManager.fileExists(atPath: bundled.path) { return bundled }
        }
        if var directory = Bundle.main.executableURL?
            .resolvingSymlinksInPath().deletingLastPathComponent() {
            for _ in 0..<6 {
                let candidate = directory.appendingPathComponent("sdk/mod.ts")
                if fileManager.fileExists(atPath: candidate.path) { return candidate }
                let parent = directory.deletingLastPathComponent()
                if parent.path == directory.path { break }
                directory = parent
            }
        }
        return nil
    }

    /// ```
    /// deno run --quiet --no-prompt --no-remote \
    ///   --allow-read=<widget-bundle-dir> \
    ///   --import-map=<generated-import-map.json> \
    ///   <bundle>/index.ts
    /// ```
    public static func makeLaunchPlan(
        widget: ScriptWidgetDescriptor,
        stateDirectory: URL
    ) throws -> ScriptLaunchPlan {
        if let runtime = widget.manifest.entry.runtime, runtime != runtimeIdentifier {
            throw RuntimeLaunchError.unsupportedRuntime(runtime)
        }
        guard let deno = locateDeno() else {
            throw RuntimeLaunchError.denoNotFound
        }
        guard let sdkModule = locateSDKModule() else {
            throw RuntimeLaunchError.sdkNotFound
        }
        let importMapURL = try writeImportMap(
            widgetId: widget.id, sdkModule: sdkModule, stateDirectory: stateDirectory
        )
        let entryURL = try WidgetEntryResolver.resolve(
            directory: widget.directory,
            main: widget.manifest.entry.main,
            defaultName: "index.ts"
        )
        return ScriptLaunchPlan(
            executable: deno,
            arguments: [
                "run", "--quiet", "--no-prompt", "--no-remote",
                "--allow-read=\(widget.directory.path)",
                "--import-map=\(importMapURL.path)",
                entryURL.path,
            ],
            currentDirectory: widget.directory
        )
    }

    /// `{"imports": {"barshelf": "file://<sdk>/mod.ts"}}`
    public static func writeImportMap(
        widgetId: String,
        sdkModule: URL,
        stateDirectory: URL
    ) throws -> URL {
        let widgetState = stateDirectory.appendingPathComponent(
            StorageService.sanitized(widgetId), isDirectory: true
        )
        try FileManager.default.createDirectory(at: widgetState, withIntermediateDirectories: true)
        let importMapURL = widgetState.appendingPathComponent("import-map.json")
        let map = JSONValue.object([
            "imports": .object([
                "barshelf": .string("file://" + sdkModule.path),
            ])
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(map).write(to: importMapURL, options: .atomic)
        return importMapURL
    }
}

/// Bytes of stdout messages read but not yet handled, shared by the pipe
/// reader and the task handling them.
private final class QueuedBytes: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = 0

    /// False, adding nothing, when this would pass `limit`.
    func add(_ count: Int, limit: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard bytes + count <= limit else { return false }
        bytes += count
        return true
    }

    func remove(_ count: Int) {
        lock.lock()
        bytes -= count
        lock.unlock()
    }
}
