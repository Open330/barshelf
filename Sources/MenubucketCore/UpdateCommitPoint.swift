import Foundation

/// Decides, once, whether an update was cancelled or went ahead. Cancel is
/// pressed on the main thread while the bundle is verified and swapped on
/// another, so whichever comes first has to win: an update reported as
/// cancelled must never replace the app.
public final class UpdateCommitPoint: @unchecked Sendable {
    private enum State { case open, cancelled, committed }

    private let lock = NSLock()
    private var state = State.open

    public init() {}

    /// False when the update already went ahead and can no longer be stopped.
    public func cancel() -> Bool {
        lock.withLock {
            guard state != .committed else { return false }
            state = .cancelled
            return true
        }
    }

    /// Called right before the app is replaced.
    public func commit() throws {
        try lock.withLock {
            guard state != .cancelled else { throw CancellationError() }
            state = .committed
        }
    }
}
