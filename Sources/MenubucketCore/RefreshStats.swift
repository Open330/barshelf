import Foundation

/// Per-widget refresh statistics shown in the app settings "Monitoring" tab
/// (R08): last refresh time, success/failure counts, average / most recent
/// duration, and the last error. Pure model — aggregation is unit-tested.
public struct WidgetRefreshStats: Codable, Equatable, Sendable {
    public var successCount: Int = 0
    public var failureCount: Int = 0
    /// Completion time of the most recent refresh (success or failure).
    public var lastRefreshAt: Date?
    /// Completion time of the most recent *successful* refresh.
    public var lastSuccessAt: Date?
    /// Duration of the most recent refresh that reported one (ms).
    public var lastDurationMs: Double?
    /// Running sum/count of reported durations (for the average).
    public var totalDurationMs: Double = 0
    public var durationSampleCount: Int = 0
    /// Message of the most recent failure; cleared by the next success.
    public var lastError: String?
    /// The failure the last success followed, kept so that a widget that
    /// fails now and then can still say why. Replaced when a later failure
    /// is recovered from; while the widget is failing, `lastError` is newer.
    ///
    /// In memory only (see `CodingKeys`): the text can carry a command's
    /// whole stderr, which should not stay on disk once the widget works.
    public var recoveredError: String?
    public var recoveredErrorAt: Date?

    private enum CodingKeys: String, CodingKey {
        case successCount, failureCount, lastRefreshAt, lastSuccessAt
        case lastDurationMs, totalDurationMs, durationSampleCount, lastError
    }

    public init() {}

    public var totalCount: Int { successCount + failureCount }

    public var averageDurationMs: Double? {
        guard durationSampleCount > 0 else { return nil }
        return totalDurationMs / Double(durationSampleCount)
    }

    /// `nil` until the first refresh completes.
    public var lastOutcomeWasSuccess: Bool? {
        guard totalCount > 0 else { return nil }
        return lastError == nil
    }

    public mutating func recordSuccess(durationMs: Double?, at date: Date) {
        successCount += 1
        if let lastError {
            recoveredError = lastError
            recoveredErrorAt = lastRefreshAt
        }
        lastRefreshAt = date
        lastSuccessAt = date
        lastError = nil
        recordDuration(durationMs)
    }

    public mutating func recordFailure(
        error: String?, durationMs: Double?, at date: Date
    ) {
        failureCount += 1
        lastRefreshAt = date
        lastError = error ?? "unknown error"
        recordDuration(durationMs)
    }

    private mutating func recordDuration(_ durationMs: Double?) {
        guard let durationMs, durationMs.isFinite, durationMs >= 0 else { return }
        lastDurationMs = durationMs
        totalDurationMs += durationMs
        durationSampleCount += 1
    }
}

/// In-memory stats keyed by widget id, with a lightweight JSON persistence
/// ("메모리 + 간단 JSON 지속"): records are written on a throttle, so stats
/// survive relaunches without a write per refresh tick.
/// Thread-safe (`record*` may be called from any queue).
public final class RefreshStatsStore: @unchecked Sendable {
    public static let defaultFileName = "refresh-stats.json"

    private let lock = NSLock()
    private var statsByWidget: [String: WidgetRefreshStats]
    private let fileURL: URL?
    private let persistQueue = DispatchQueue(
        label: "dev.barshelf.refresh-stats", qos: .utility
    )
    private var pendingPersist: DispatchWorkItem?
    /// Window for disk writes; 0 (tests) persists synchronously.
    ///
    /// A throttle, not a debounce. It used to cancel and reschedule on every
    /// record with a 2 s delay, and a widget refreshing every 2 s landed right
    /// on that edge — one encode and atomic write per refresh. Now the first
    /// record opens the window and the write at its end reads the latest
    /// stats (`persistNow` snapshots them under the lock when it runs).
    private let persistDebounce: TimeInterval

    public init(fileURL: URL? = nil, persistDebounce: TimeInterval = 30) {
        self.fileURL = fileURL
        self.persistDebounce = persistDebounce
        statsByWidget = fileURL.flatMap {
            JSONFile.load(LenientDictionary<WidgetRefreshStats>.self, from: $0, decoder: Self.decoder)?.entries
        } ?? [:]
    }

    // MARK: - Recording

    public func recordSuccess(
        widgetID: String, durationMs: Double? = nil, at date: Date = Date()
    ) {
        mutate(widgetID) { $0.recordSuccess(durationMs: durationMs, at: date) }
    }

    public func recordFailure(
        widgetID: String, error: String? = nil,
        durationMs: Double? = nil, at date: Date = Date()
    ) {
        mutate(widgetID) {
            $0.recordFailure(error: error, durationMs: durationMs, at: date)
        }
    }

    /// Drops stats of removed widgets (hot-reload cleanup).
    public func retain(widgetIDs: Set<String>) {
        lock.lock()
        let before = statsByWidget.count
        statsByWidget = statsByWidget.filter { widgetIDs.contains($0.key) }
        let changed = statsByWidget.count != before
        lock.unlock()
        if changed { schedulePersist() }
    }

    // MARK: - Reading

    public func stats(for widgetID: String) -> WidgetRefreshStats? {
        lock.lock()
        defer { lock.unlock() }
        return statsByWidget[widgetID]
    }

    public var all: [String: WidgetRefreshStats] {
        lock.lock()
        defer { lock.unlock() }
        return statsByWidget
    }

    // MARK: - Persistence

    private func mutate(
        _ widgetID: String, _ change: (inout WidgetRefreshStats) -> Void
    ) {
        lock.lock()
        var stats = statsByWidget[widgetID] ?? WidgetRefreshStats()
        change(&stats)
        statsByWidget[widgetID] = stats
        lock.unlock()
        schedulePersist()
    }

    private func schedulePersist() {
        guard fileURL != nil else { return }
        if persistDebounce <= 0 {
            persistQueue.sync { persistNow() }
            return
        }
        lock.lock()
        // Already scheduled: that write will pick up this record too.
        guard pendingPersist == nil else {
            lock.unlock()
            return
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pendingPersist = nil
            self.lock.unlock()
            self.persistNow()
        }
        pendingPersist = item
        lock.unlock()
        persistQueue.asyncAfter(deadline: .now() + persistDebounce, execute: item)
    }

    /// Writes now if anything is waiting on the throttle (app quit).
    public func flush() {
        lock.lock()
        let pending = pendingPersist
        pendingPersist = nil
        lock.unlock()
        guard let pending else { return }
        pending.cancel()
        persistQueue.sync { persistNow() }
    }

    /// Best-effort snapshot write (a lost trailing write only costs stats).
    private func persistNow() {
        guard let fileURL else { return }
        lock.lock()
        let snapshot = statsByWidget
        lock.unlock()
        // Stats are advisory: logged, never announced, never failing a refresh.
        JSONFile.save(snapshot, to: fileURL, encoder: Self.encoder, announce: false)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
