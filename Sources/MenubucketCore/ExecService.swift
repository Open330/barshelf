import Darwin
import Foundation

/// Runs widget commands as isolated subprocesses.
///
/// Guarantees:
/// - No shell — `executableURL` is invoked directly with an argv array.
/// - Binary discovery: `$ENVVAR` → `~`-expanded absolute paths → literal "PATH"
///   (env PATH plus `/opt/homebrew/bin:/usr/local/bin:~/.cargo/bin` fallbacks).
/// - `timeoutMs` enforced (SIGTERM, escalating to SIGKILL after 2s).
/// - stdout capped at 1 MB; stderr drained on a separate pipe (capped at 64 KB).
public final class ExecService: Sendable {
    private static let posixUTF8Locales: [String] =
        ((try? FileManager.default.contentsOfDirectory(atPath: "/usr/share/locale")) ?? [])
            .filter { $0.hasSuffix(".UTF-8") }.sorted()
    public static let maxStdoutBytes = 1_048_576
    public static let maxStderrBytes = 65_536
    public static let fallbackPathDirectories = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        ("~/.cargo/bin" as NSString).expandingTildeInPath,
    ]

    /// Minimal process environment plus explicitly authorized/injected values.
    ///
    /// `appLanguage` is the language BarShelf's own interface is shown in. A
    /// child speaks it too — `/bin/date` names the month, a script picks its
    /// strings from `LANG` — even when BarShelf was started from a shell
    /// whose `LANG` is another language, so a card never mixes "2026년" with
    /// "Nov". A widget's own `LANG` (in `extraEnvironment`) still wins.
    public static func childEnvironment(
        extraEnvironment: [String: String]? = nil,
        hostEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        locale: Locale = .current,
        appLanguage: String? = nil
    ) -> [String: String] {
        var environment: [String: String] = [:]
        for key in ["HOME", "TMPDIR", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE", "LC_TIME", "LC_NUMERIC"] {
            if let value = hostEnvironment[key], !value.isEmpty { environment[key] = value }
        }
        let wanted = appLanguage.map(Self.languageCode)
        let region = locale.region?.identifier
        // A shell's LC_ALL overrides every category, the pinned LC_NUMERIC
        // below included: it becomes the LANG it effectively was.
        if let all = environment["LC_ALL"], !["C", "POSIX"].contains(all) {
            environment["LANG"] = all
            environment["LC_ALL"] = nil
        }
        // GUI apps launched by launchd usually have no LANG. Commands such as
        // /bin/date would otherwise produce English inside a localized app.
        if environment["LANG"] == nil {
            let base = locale.identifier.components(separatedBy: "@")[0].replacingOccurrences(of: "-", with: "_")
            let candidate = base.contains(".") ? base : base + ".UTF-8"
            let language = wanted
                ?? locale.language.languageCode?.identifier ?? String(base.prefix { $0 != "_" })
            // ICU locales such as ko_US or en_DE do not necessarily exist as
            // POSIX locales. Use the language's usual one instead.
            environment["LANG"] = Self.posixUTF8Locales.contains(candidate) && Self.languageCode(candidate) == language
                ? candidate
                : Self.posixLocale(language: language, region: region) ?? "en_US.UTF-8"
        }
        // Started from a shell in another language than the app shows: the
        // child speaks the app's language, and a time format in another
        // language goes.
        if let wanted {
            // Even "C": it would hold every category in English.
            environment["LC_ALL"] = nil
            if let lang = environment["LANG"], Self.languageCode(lang) != wanted,
               let replacement = Self.posixLocale(language: wanted, region: region) {
                environment["LANG"] = replacement
            }
            if let time = environment["LC_TIME"], Self.languageCode(time) != wanted {
                environment["LC_TIME"] = nil
            }
        }
        // Widget scripts parse and print numbers with awk, sed and printf:
        // localize dates and words, never the decimal point, whatever the UI
        // language or the shell's LC_NUMERIC. A widget's own value still wins.
        environment["LC_NUMERIC"] = "C"
        let systemPath = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        environment["PATH"] = (hostEnvironment["PATH"].map { $0.isEmpty ? nil : $0 } ?? nil)
            .map { "\($0):\(systemPath)" } ?? systemPath
        if let extraEnvironment {
            environment.merge(extraEnvironment) { _, injected in injected }
        }
        return environment
    }

    /// "ko" from "ko", "ko-KR", "ko_KR.UTF-8".
    static func languageCode(_ identifier: String) -> String {
        String(identifier.prefix { $0 != "_" && $0 != "-" && $0 != "." }).lowercased()
    }

    /// An installed UTF-8 POSIX locale for `language`: in `region` when there
    /// is one, else the language's usual one (en_US, not the alphabetically
    /// first en_AU, whose dates read "Thu  1 Jan"), else any.
    static func posixLocale(language: String, region: String?) -> String? {
        var candidates: [String] = []
        if let region { candidates.append("\(language)_\(region)") }
        if let usual = usualRegion[language] { candidates.append("\(language)_\(usual)") }
        candidates.append("\(language)_\(language.uppercased())")
        for candidate in candidates.map({ $0 + ".UTF-8" }) where posixUTF8Locales.contains(candidate) {
            return candidate
        }
        return posixUTF8Locales.first { $0.hasPrefix(language + "_") }
    }

    /// Where a language's default POSIX locale is, when it is not the
    /// language code upper-cased (de_DE, fr_FR).
    private static let usualRegion: [String: String] = [
        "en": "US", "ko": "KR", "ja": "JP", "zh": "CN", "pt": "BR", "sv": "SE",
        "da": "DK", "nb": "NO", "cs": "CZ", "el": "GR", "uk": "UA", "he": "IL",
    ]

    public init() {}

    public enum ExecError: Error, LocalizedError, Sendable {
        case emptyCommand
        case binaryNotFound(command: String, searched: [String])
        case launchFailed(String)
        case timeout(ms: Int)
        case outputTooLarge(limit: Int)
        case nonZeroExit(code: Int32, stderr: String)

        public var errorDescription: String? {
            switch self {
            case .emptyCommand:
                return "empty command"
            case let .binaryNotFound(command, searched):
                return "'\(command)' not found (searched: \(searched.joined(separator: ", ")))"
            case let .launchFailed(reason):
                return "failed to launch: \(reason)"
            case let .timeout(ms):
                return "timed out after \(ms) ms"
            case let .outputTooLarge(limit):
                return "output exceeded \(limit) bytes"
            case let .nonZeroExit(code, stderr):
                let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return detail.isEmpty ? "exited with code \(code)" : "exited with code \(code): \(detail)"
            }
        }
    }

    /// Raw process outcome — non-zero exits are *not* errors here (the script
    /// runtime surfaces `exitCode` to widgets; the exec-widget pipeline maps
    /// non-zero to `ExecError.nonZeroExit` itself in `runSync`).
    public struct Capture: Sendable {
        public var exitCode: Int32
        public var stdout: Data
        public var stderr: Data
        public var durationMs: Double

        public init(exitCode: Int32, stdout: Data, stderr: Data, durationMs: Double) {
            self.exitCode = exitCode
            self.stdout = stdout
            self.stderr = stderr
            self.durationMs = durationMs
        }
    }

    private let queue = DispatchQueue(label: "dev.barshelf.exec", qos: .utility, attributes: .concurrent)

    /// Serializes launch with cancellation, including cancellation before the
    /// dispatch queue starts. The handle is cleared before capture returns.
    private final class ProcessControl: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private var process: Process?
        private var leaderStarted: Date?
        private var pipes: [CapturePipe] = []

        var isCancelled: Bool { lock.withLock { cancelled } }

        func launch(_ process: Process, pipes: [CapturePipe]) throws -> Bool {
            try lock.withLock {
                guard !cancelled else { return false }
                try process.run()
                self.process = process
                self.leaderStarted = ExecService.startTime(of: process.processIdentifier)
                self.pipes = pipes
                return true
            }
        }

        func cancel() {
            lock.withLock {
                cancelled = true
                stop()
            }
        }

        func terminate() { lock.withLock { stop() } }

        private func stop() {
            guard let process else { return }
            // A dead leader's PID/group number alone is no longer identity.
            if let leaderStarted, ExecService.startTime(of: process.processIdentifier) == leaderStarted {
                ExecService.terminate(process)
            }
            ExecService.terminatePipeInheritors(group: process.processIdentifier, pipes: pipes)
        }

        func finish() {
            lock.withLock {
                process = nil
                pipes = []
            }
        }
    }

    /// Keep the read endpoint alive even when cancelled readers close theirs.
    /// Its kernel identity cannot be recycled while this CLOEXEC fd is open.
    private final class CapturePipe: @unchecked Sendable {
        let descriptor: Int32
        let identity: UInt64

        init(_ handle: FileHandle) throws {
            let duplicate = fcntl(handle.fileDescriptor, F_DUPFD_CLOEXEC, 0)
            guard duplicate >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            guard let endpoint = ExecService.pipeEndpoint(pid: getpid(), descriptor: duplicate) else {
                _ = Darwin.close(duplicate)
                throw POSIXError(.EIO)
            }
            descriptor = duplicate
            identity = endpoint.handle
        }

        deinit { _ = Darwin.close(descriptor) }
    }

    // Preserve the existing result/error API while reporting cancellation.
    private static var cancellationError: ExecError { .launchFailed("cancelled") }

    private final class CaptureState: @unchecked Sendable {
        private let lock = NSLock()
        private var stdout = Data()
        private var stderr = Data()
        private var stdoutOverflowed = false
        private var timedOut = false

        func appendStdout(_ chunk: Data, limit: Int) -> Bool {
            lock.withLock {
                stdout.append(chunk)
                if stdout.count > limit {
                    stdoutOverflowed = true
                    return true
                }
                return false
            }
        }

        func appendStderr(_ chunk: Data, limit: Int) {
            lock.withLock {
                guard stderr.count < limit else { return }
                stderr.append(chunk.prefix(limit - stderr.count))
            }
        }

        func markTimedOut() {
            lock.withLock { timedOut = true }
        }

        func snapshot() -> (stdout: Data, stderr: Data, overflowed: Bool, timedOut: Bool) {
            lock.withLock { (stdout, stderr, stdoutOverflowed, timedOut) }
        }
    }

    /// Runs `command` and delivers stdout data (or an error) on an arbitrary queue.
    /// `workingDirectory` doubles as the base for `./relative` command paths
    /// (used by widgets shipping their own scripts). `extraEnvironment` is
    /// merged over a minimal environment (declared value/secret injection).
    public func run(
        command: [String],
        discover: [String]?,
        timeoutMs: Int,
        workingDirectory: URL?,
        extraEnvironment: [String: String]? = nil,
        stdoutLimit: Int = ExecService.maxStdoutBytes,
        completion: @escaping @Sendable (Result<Data, ExecError>) -> Void
    ) {
        queue.async {
            completion(Self.runSync(
                command: command,
                discover: discover,
                timeoutMs: timeoutMs,
                workingDirectory: workingDirectory,
                extraEnvironment: extraEnvironment,
                stdoutLimit: stdoutLimit
            ))
        }
    }

    /// Cancellable async execution, using the same stdout mapping as `runSync`.
    public func run(
        command: [String],
        discover: [String]?,
        timeoutMs: Int,
        workingDirectory: URL?,
        extraEnvironment: [String: String]? = nil,
        stdoutLimit: Int = ExecService.maxStdoutBytes
    ) async -> Result<Data, ExecError> {
        Self.stdoutResult(await Self.capture(
            command: command,
            discover: discover,
            timeoutMs: timeoutMs,
            workingDirectory: workingDirectory,
            extraEnvironment: extraEnvironment,
            stdoutLimit: stdoutLimit
        ))
    }

    public static func runSync(
        command: [String],
        discover: [String]?,
        timeoutMs: Int,
        workingDirectory: URL?,
        extraEnvironment: [String: String]? = nil,
        stdoutLimit: Int = ExecService.maxStdoutBytes
    ) -> Result<Data, ExecError> {
        stdoutResult(captureSync(
            command: command,
            discover: discover,
            timeoutMs: timeoutMs,
            workingDirectory: workingDirectory,
            extraEnvironment: extraEnvironment,
            stdoutLimit: stdoutLimit
        ))
    }

    private static func stdoutResult(_ result: Result<Capture, ExecError>) -> Result<Data, ExecError> {
        switch result {
        case let .failure(error):
            return .failure(error)
        case let .success(capture):
            if capture.exitCode != 0 {
                let stderrText = String(data: capture.stderr, encoding: .utf8) ?? ""
                return .failure(.nonZeroExit(code: capture.exitCode, stderr: stderrText))
            }
            return .success(capture.stdout)
        }
    }

    /// Runs off the caller's executor; task cancellation terminates the child
    /// and returns `launchFailed("cancelled")` after bounded cleanup.
    public static func capture(
        command: [String],
        discover: [String]?,
        timeoutMs: Int,
        workingDirectory: URL?,
        extraEnvironment: [String: String]? = nil,
        stdoutLimit: Int = ExecService.maxStdoutBytes,
        stdin: Data? = nil
    ) async -> Result<Capture, ExecError> {
        let control = ProcessControl()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: captureSync(
                        command: command,
                        discover: discover,
                        timeoutMs: timeoutMs,
                        workingDirectory: workingDirectory,
                        extraEnvironment: extraEnvironment,
                        stdoutLimit: stdoutLimit,
                        stdin: stdin,
                        control: control
                    ))
                }
            }
        } onCancel: {
            control.cancel()
        }
    }

    public static func captureSync(
        command: [String],
        discover: [String]?,
        timeoutMs: Int,
        workingDirectory: URL?,
        extraEnvironment: [String: String]? = nil,
        stdoutLimit: Int = ExecService.maxStdoutBytes
    ) -> Result<Capture, ExecError> {
        captureSync(
            command: command, discover: discover, timeoutMs: timeoutMs,
            workingDirectory: workingDirectory, extraEnvironment: extraEnvironment,
            stdoutLimit: stdoutLimit, control: ProcessControl()
        )
    }

    private static func captureSync(
        command: [String],
        discover: [String]?,
        timeoutMs: Int,
        workingDirectory: URL?,
        extraEnvironment: [String: String]?,
        stdoutLimit: Int,
        stdin: Data? = nil,
        control: ProcessControl
    ) -> Result<Capture, ExecError> {
        defer { control.finish() }
        guard !control.isCancelled else { return .failure(cancellationError) }
        guard let executableName = command.first, !executableName.isEmpty else {
            return .failure(.emptyCommand)
        }
        var searched: [String] = []
        guard let executableURL = resolveExecutable(
            command0: executableName,
            discover: discover,
            workingDirectory: workingDirectory,
            searched: &searched
        ) else {
            return .failure(.binaryNotFound(command: executableName, searched: searched))
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = Array(command.dropFirst())
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }
        // Start from a minimal environment. Widgets receive declared values
        // through `extraEnvironment`; inheriting the whole app environment can
        // leak unrelated tokens from shells, IDEs, or launch agents.
        process.environment = childEnvironment(
            extraEnvironment: extraEnvironment, appLanguage: WidgetLocalization.appLanguage
        )

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        // Optional input, written after launch on its own queue so a child
        // that never reads cannot block us; the timeout already runs.
        let stdinPipe = stdin.map { _ in Pipe() }
        process.standardInput = stdinPipe ?? FileHandle.nullDevice

        let captureState = CaptureState()
        let readGroup = DispatchGroup()
        let readQueue = DispatchQueue(label: "dev.barshelf.exec.read", attributes: .concurrent)

        let startedAt = Date()
        do {
            let pipes = try [CapturePipe(stdoutPipe.fileHandleForReading), CapturePipe(stderrPipe.fileHandleForReading)]
            guard try control.launch(process, pipes: pipes) else {
                Self.closePipe(stdoutPipe)
                Self.closePipe(stderrPipe)
                return .failure(cancellationError)
            }
        } catch {
            Self.closePipe(stdoutPipe)
            Self.closePipe(stderrPipe)
            return .failure(.launchFailed(ErrorText.message(for: error)))
        }

        if let stdin, let stdinPipe {
            let writer = stdinPipe.fileHandleForWriting
            // A child that exits without reading must not SIGPIPE the app.
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global(qos: .userInitiated).async {
                try? writer.write(contentsOf: stdin)
                try? writer.close()
            }
        }

        let deadline = ReadDeadline(DispatchTime.now() + .milliseconds(max(timeoutMs, 1)))
        readGroup.enter()
        readQueue.async {
            defer { readGroup.leave() }
            let handle = stdoutPipe.fileHandleForReading
            Self.drain(handle, until: deadline.value, cancelled: { control.isCancelled }, timedOut: { captureState.markTimedOut() }) { chunk in
                if captureState.appendStdout(chunk, limit: stdoutLimit) {
                    control.terminate()
                    return true
                }
                return false
            }
            try? handle.close()
        }

        readGroup.enter()
        readQueue.async {
            defer { readGroup.leave() }
            let handle = stderrPipe.fileHandleForReading
            Self.drain(handle, until: deadline.value, cancelled: { control.isCancelled }, timedOut: { captureState.markTimedOut() }) { chunk in
                captureState.appendStderr(chunk, limit: maxStderrBytes)
                return false
            }
            try? handle.close()
        }

        let timeoutItem = DispatchWorkItem {
            captureState.markTimedOut()
            control.terminate()
        }
        DispatchQueue.global().asyncAfter(
            deadline: .now() + .milliseconds(max(timeoutMs, 1)),
            execute: timeoutItem
        )

        process.waitUntilExit()
        // Exited in time: the timer has nothing left to stop, and the readers
        // get a moment past the deadline to drain what is already buffered.
        // A process ending at 995 ms of 1000 was reported as timed out while
        // its output was still being read. A descendant that keeps the pipe
        // open is still cut off, a second later.
        timeoutItem.cancel()
        if !captureState.snapshot().timedOut {
            deadline.extend(to: DispatchTime.now() + .seconds(1))
        }
        readGroup.wait()

        let capture = captureState.snapshot()

        if control.isCancelled { return .failure(cancellationError) }
        if capture.overflowed {
            return .failure(.outputTooLarge(limit: stdoutLimit))
        }
        if capture.timedOut {
            // A pipe reader can reach its deadline after the leader exited
            // and cancelled the process timer. Our pinned endpoints still
            // identify any surviving inheritors before finish releases them.
            control.terminate()
            return .failure(.timeout(ms: timeoutMs))
        }
        return .success(Capture(
            exitCode: process.terminationStatus,
            stdout: capture.stdout,
            stderr: capture.stderr,
            durationMs: Date().timeIntervalSince(startedAt) * 1000
        ))
    }

    /// Every resource-limit and lifecycle exit gets the same bounded grace
    /// period, including scripts that deliberately ignore SIGTERM.
    ///
    /// Foundation starts each command as the leader of its own process group
    /// (measured: pgid == pid), and a SIGTERM'd shell's children went with it.
    /// The SIGKILL that follows covers the whole group too: a descendant that
    /// ignores SIGTERM outlives a parent that obeys it, and used to keep
    /// running after cancel, revoke or timeout. Only members that started
    /// before the request are killed — if the whole group has gone, its id
    /// may already lead a new, unrelated group. A descendant that moves to a
    /// group of its own (`setsid`, `setpgrp`) is out of reach, as it would be
    /// for a shell.
    static func terminate(_ process: Process) {
        guard process.isRunning else { return }
        let group = process.processIdentifier
        let requestedAt = Date()
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            for member in groupMembers(group) where startTime(of: member).map({ $0 < requestedAt }) == true {
                _ = kill(member, SIGKILL)
            }
        }
    }

    /// Processes whose process group is `group`.
    static func groupMembers(_ group: pid_t) -> [pid_t] {
        let size = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), nil, 0)
        guard size > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.stride + 8)
        let filled = pids.withUnsafeMutableBytes { buffer in
            proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), buffer.baseAddress, Int32(buffer.count))
        }
        guard filled > 0 else { return [] }
        return pids.prefix(Int(filled) / MemoryLayout<pid_t>.stride).filter { $0 > 0 }
    }

    static func startTime(of pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec)
            + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }

    static func pipeEndpoint(pid: pid_t, descriptor: Int32) -> (handle: UInt64, peer: UInt64)? {
        var info = pipe_fdinfo()
        let size = Int32(MemoryLayout<pipe_fdinfo>.stride)
        guard proc_pidfdinfo(pid, descriptor, PROC_PIDFDPIPEINFO, &info, size) == size,
              info.pipeinfo.pipe_handle != 0 else { return nil }
        return (info.pipeinfo.pipe_handle, info.pipeinfo.pipe_peerhandle)
    }

    /// A pipe-holding child can survive a naturally exited leader. Prove its
    /// relationship via our still-open output pipe, not a possibly reused pgid.
    /// Signal only pinned inheritors; unrelated members of a reused group are
    /// never selected. Descendants that left the original group remain outside
    /// the same process-group contract as normal termination.
    private static func terminatePipeInheritors(group: pid_t, pipes: [CapturePipe]) {
        let identities = Set(pipes.map(\.identity))
        guard !identities.isEmpty else { return }
        let members = groupMembers(group).compactMap { pid -> (pid_t, Date)? in
            guard let started = startTime(of: pid),
                  holdsPipe(pid: pid, peers: identities),
                  getpgid(pid) == group, startTime(of: pid) == started else { return nil }
            return (pid, started)
        }
        guard !members.isEmpty else { return }
        for (pid, started) in members where startTime(of: pid) == started {
            _ = kill(pid, SIGTERM)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            for (pid, started) in members where startTime(of: pid) == started {
                _ = kill(pid, SIGKILL)
            }
        }
    }

    private static func holdsPipe(pid: pid_t, peers: Set<UInt64>) -> Bool {
        func matches(_ descriptor: Int32) -> Bool {
            pipeEndpoint(pid: pid, descriptor: descriptor).map { peers.contains($0.peer) } ?? false
        }
        if matches(STDOUT_FILENO) || matches(STDERR_FILENO) { return true }
        // An inheritor may have moved stdout/stderr to another descriptor.
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return false }
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(),
            count: Int(size) / MemoryLayout<proc_fdinfo>.stride + 8)
        let filled = descriptors.withUnsafeMutableBytes {
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
        }
        guard filled > 0 else { return false }
        return descriptors.prefix(Int(filled) / MemoryLayout<proc_fdinfo>.stride)
            .contains { $0.proc_fdtype == UInt32(PROX_FDTYPE_PIPE) && matches($0.proc_fd) }
    }

    /// Foundation can retain pipe endpoints after a failed Process launch.
    /// Close both ends explicitly instead of relying on object destruction.
    static func closePipe(_ pipe: Pipe) {
        try? pipe.fileHandleForReading.close()
        try? pipe.fileHandleForWriting.close()
    }

    // MARK: - Binary discovery

    /// A descendant may inherit a pipe after the launched process exits.
    /// Poll for readable bytes/EOF with the same deadline as the process,
    /// rather than blocking indefinitely in FileHandle.availableData.
    private static func drain(_ handle: FileHandle, until currentDeadline: () -> DispatchTime,
                              cancelled: () -> Bool, timedOut: () -> Void, onChunk: (Data) -> Bool) {
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            guard !cancelled() else { return }
            let deadline = currentDeadline()
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline.uptimeNanoseconds else { timedOut(); return }
            let remaining = (deadline.uptimeNanoseconds - now) / 1_000_000 + 1
            var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
            // Recheck cancellation even if a descendant keeps the pipe open.
            let ready = poll(&descriptor, 1, Int32(min(remaining, 100)))
            if ready == 0 { continue }
            if ready < 0 {
                if errno == EINTR { continue }
                return
            }
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(handle.fileDescriptor, bytes.baseAddress, bytes.count)
            }
            if count == 0 { return }
            if count < 0 {
                if errno == EINTR { continue }
                return
            }
            if onChunk(Data(buffer.prefix(count))) { return }
        }
    }

    public static func resolveExecutable(
        command0: String,
        discover: [String]?,
        workingDirectory: URL?,
        searched: inout [String]
    ) -> URL? {
        let fm = FileManager.default

        func executableURL(atPath path: String) -> URL? {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDirectory),
                  !isDirectory.boolValue,
                  fm.isExecutableFile(atPath: path)
            else { return nil }
            return URL(fileURLWithPath: path)
        }

        func matchesCommandIdentity(_ candidate: URL) -> Bool {
            let trustedBareCommand = command0.contains("/")
                ? nil
                : searchPATH(for: command0, executableURL: executableURL)
            return executableMatchesCommandIdentity(
                command0: command0,
                candidate: candidate,
                workingDirectory: workingDirectory,
                trustedBareCommand: trustedBareCommand
            )
        }

        var refused: [String] = []
        defer { searched += refused }
        func authorizedExecutableURL(atPath path: String) -> URL? {
            guard let candidate = executableURL(atPath: path), matchesCommandIdentity(candidate) else {
                return nil
            }
            // The approval names a bare command (`gh`), which means the
            // user's own. A file of that name a widget brought along is a
            // different program; it has to be declared by its path (`./gh`).
            if !command0.contains("/"), isInsideWidgetPackage(candidate) {
                refused.append("\(path) is inside a widget's folder")
                return nil
            }
            return candidate
        }

        if let discover, !discover.isEmpty {
            for candidate in discover {
                if candidate == "PATH" {
                    searched.append("PATH")
                    if let found = searchPATH(for: command0, executableURL: authorizedExecutableURL) {
                        return found
                    }
                } else if candidate.hasPrefix("$") {
                    let variable = String(candidate.dropFirst())
                    searched.append(candidate)
                    guard let value = ProcessInfo.processInfo.environment[variable], !value.isEmpty else {
                        continue
                    }
                    let expanded = (value as NSString).expandingTildeInPath
                    if let found = authorizedExecutableURL(atPath: expanded) {
                        return found
                    }
                } else {
                    let expanded = (candidate as NSString).expandingTildeInPath
                    searched.append(expanded)
                    if let found = authorizedExecutableURL(atPath: expanded) {
                        return found
                    }
                }
            }
            return nil
        }

        // No discover list: relative/absolute paths resolve directly, bare names via PATH.
        if command0.hasPrefix("./") || command0.hasPrefix("../") {
            let base = workingDirectory ?? URL(fileURLWithPath: fm.currentDirectoryPath)
            let path = base.appendingPathComponent(command0).standardizedFileURL.path
            searched.append(path)
            return executableURL(atPath: path)
        }
        if command0.contains("/") {
            let expanded = (command0 as NSString).expandingTildeInPath
            searched.append(expanded)
            return executableURL(atPath: expanded)
        }
        searched.append("PATH")
        return searchPATH(for: command0, executableURL: { path in
            guard let file = executableURL(atPath: path) else { return nil }
            guard isInsideWidgetPackage(file) else { return file }
            refused.append("\(path) is inside a widget's folder")
            return nil
        })
    }

    /// Whether the file, or what it links to, lies in a widget's folder: this
    /// one's, or another's. A `widget.json` that is no manifest (it names no
    /// `entry`) is some other project's file.
    static func isInsideWidgetPackage(_ file: URL) -> Bool {
        let locations = [file.standardizedFileURL, file.standardizedFileURL.resolvingSymlinksInPath()]
        return locations.contains { location in
            var folder = location.deletingLastPathComponent()
            while true {
                let file = folder.appendingPathComponent("widget.json")
                if FileManager.default.fileExists(atPath: file.path) {
                    // One that cannot be parsed here counts: the manifest
                    // decoder may accept what this parser does not.
                    let parsed = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
                    guard let object = parsed as? [String: Any], object["entry"] == nil else { return true }
                }
                let parent = folder.deletingLastPathComponent()
                guard folder.path != "/", parent.path != folder.path else { return false }
                folder = parent
            }
        }
    }

    static func executableMatchesCommandIdentity(
        command0: String,
        candidate: URL,
        workingDirectory: URL?,
        trustedBareCommand: URL?
    ) -> Bool {
        let canonicalCandidate = candidate.standardizedFileURL.resolvingSymlinksInPath()
        if !command0.contains("/") {
            guard candidate.lastPathComponent == command0 else { return false }
            if canonicalCandidate.lastPathComponent == command0 { return true }
            guard let trustedBareCommand else { return false }
            return canonicalCandidate.path
                == trustedBareCommand.standardizedFileURL.resolvingSymlinksInPath().path
        }

        let declared: URL
        if command0.hasPrefix("./") || command0.hasPrefix("../") {
            let base = workingDirectory
                ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            declared = base.appendingPathComponent(command0)
        } else {
            declared = URL(fileURLWithPath: (command0 as NSString).expandingTildeInPath)
        }
        return canonicalCandidate.path
            == declared.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func searchPATH(
        for name: String,
        executableURL: (String) -> URL?
    ) -> URL? {
        var directories: [String] = []
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            directories.append(contentsOf: envPath.split(separator: ":").map(String.init))
        }
        directories.append(contentsOf: fallbackPathDirectories)
        for directory in directories where !directory.isEmpty {
            if let found = executableURL((directory as NSString).appendingPathComponent(name)) {
                return found
            }
        }
        return nil
    }
}

/// The readers' deadline: the timeout, moved later once the process has
/// exited in time so buffered output can still be read.
private final class ReadDeadline: @unchecked Sendable {
    private let lock = NSLock()
    private var deadline: DispatchTime

    init(_ deadline: DispatchTime) { self.deadline = deadline }

    var value: () -> DispatchTime {
        { [self] in
            lock.lock()
            defer { lock.unlock() }
            return deadline
        }
    }

    func extend(to later: DispatchTime) {
        lock.lock()
        if later > deadline { deadline = later }
        lock.unlock()
    }
}
