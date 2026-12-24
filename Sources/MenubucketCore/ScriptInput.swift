import Foundation

/// The host's end of a script's stdin. Writing never waits for the script:
/// what its pipe cannot take yet is kept here and sent as the script reads.
///
/// A plain write stops the caller once the pipe holds 64 KB, and the caller
/// is the supervisor every script widget shares.
final class ScriptInput: @unchecked Sendable {
    enum Failure: Error, Equatable {
        /// More is waiting than the script may leave unread.
        case full(limit: Int)
    }

    private let queue = DispatchQueue(label: "dev.barshelf.script-input")
    private let handle: FileHandle
    private let limit: Int
    private var pending = Data()
    private var sent = 0
    /// Alive only while something waits. Its handler holds `self` until the
    /// source is cancelled: when all is sent, on an error, or in `close`.
    private var source: DispatchSourceWrite?
    private var closed = false

    /// - Parameter limit: Bytes that may wait. One message is taken whatever
    ///   its size when nothing else waits.
    init(handle: FileHandle, limit: Int) {
        self.handle = handle
        self.limit = limit
        let descriptor = handle.fileDescriptor
        // Applies to this end only; the script still reads as usual.
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    }

    /// Throws when the script is gone, or leaves too much unread.
    func write(_ data: Data) throws {
        try queue.sync {
            guard !closed else { throw POSIXError(.EPIPE) }
            let waiting = pending.count - sent
            guard waiting == 0 || waiting + data.count <= limit else {
                throw Failure.full(limit: limit)
            }
            if sent > 0 {
                pending = Data(pending.dropFirst(sent))
                sent = 0
            }
            pending.append(data)
            // With a source armed, earlier bytes are still waiting their turn.
            if source == nil { try flush() }
        }
    }

    /// Ends the script's stdin. What it has not read yet is dropped.
    func close() {
        queue.sync {
            guard !closed else { return }
            closed = true
            clear()
            // The descriptor must outlive a source that watches it.
            if let source { source.cancel() } else { try? handle.close() }
        }
    }

    private func clear() {
        pending = Data()
        sent = 0
    }

    /// Sends what the pipe takes now, and arms the source for the rest.
    private func flush() throws {
        while sent < pending.count {
            let count = pending.withUnsafeBytes { bytes in
                Darwin.write(handle.fileDescriptor, bytes.baseAddress! + sent, bytes.count - sent)
            }
            if count >= 0 {
                sent += count
                continue
            }
            let code = errno
            if code == EINTR { continue }
            if code == EAGAIN {
                arm()
                return
            }
            clear()
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        clear()
    }

    private func arm() {
        guard source == nil else { return }
        let source = DispatchSource.makeWriteSource(fileDescriptor: handle.fileDescriptor, queue: queue)
        source.setEventHandler { [self] in
            guard !closed else { return }
            // An error here means the script exited; its termination handler
            // reports that.
            try? flush()
            if pending.isEmpty { self.source?.cancel() }
        }
        source.setCancelHandler { [self] in
            self.source = nil
            if closed {
                try? handle.close()
            } else if !pending.isEmpty {
                arm()
            }
        }
        self.source = source
        source.activate()
    }
}
