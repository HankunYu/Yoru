import Foundation

/// A remote file read through its own SMB connection, feeding mpv's custom stream protocol.
/// mpv calls `read`, `seek` and `close` one at a time from its own threads; `cancel` may
/// arrive from another while a read is waiting.
///
/// A connection a read failed on is discarded, and the next read opens the file again on
/// a new one, where reading had reached: changing networks breaks a connection for good,
/// and servers drop idle sessions.
final class SMBStream: MPVStreamSource {
    private let credentials: SMBCredentials
    private let share: String
    private let path: [String]
    private var connection: SMBConnection?
    private var file: SMBConnection.File?
    /// The file as first opened, to tell it from another under the same name later.
    private let stamp: SMBConnection.FileStamp
    /// Where the next read starts.
    private var position: Int64 = 0
    /// Guards `connection` and `isCancelled` for `cancel()`.
    private let lock = NSLock()
    private var isCancelled = false

    /// How long a read waits for the server: `early` at first, and `full` once a read was
    /// given up at that and none has worked since. A request that went into a tunnel not
    /// yet through gets no answer, and is best sent again soon; a server that is only slow
    /// to begin, as one whose disks were asleep, has to be waited for.
    private let patience: (early: TimeInterval, full: TimeInterval)
    private var waitsInFull = false

    /// - Parameter isRetried: Whether a failed read is tried again by whoever reads, as
    ///   playback does. A reader that takes the first failure as final is given the full
    ///   wait from the start.
    init(credentials: SMBCredentials, path: [String], isRetried: Bool = true) throws(SMBError) {
        guard let share = path.first, path.count > 1 else { throw SMBError(code: ENOENT) }
        self.credentials = credentials
        self.share = share
        self.path = Array(path.dropFirst())
        patience = (isRetried ? 4 : 10, 10)
        let connection = try SMBConnection(credentials, share: share)
        let file = try connection.openFile(self.path)
        stamp = try connection.stamp(of: file)
        self.connection = connection
        self.file = file
    }

    var size: Int64? { stamp.size }

    func read(into buffer: UnsafeMutableRawPointer, count: Int) throws(MPVStreamError) -> Int {
        // The size is the one first seen: a file that has grown since is read that far.
        let count = Int(min(Int64(count), stamp.size - position))
        guard count > 0 else { return 0 }
        do throws(SMBError) {
            if connection == nil {
                try reopen()
            }
            guard let connection, let file else { throw SMBError(code: ENOTCONN) }
            connection.patience = waitsInFull ? patience.full : patience.early
            let read = try connection.read(file, into: buffer, count: count, at: position)
            waitsInFull = false
            position += Int64(read)
            return read
        } catch {
            discard()
            if error.code == ETIMEDOUT, !waitsInFull, patience.early < patience.full {
                waitsInFull = true
                throw .unanswered
            }
            throw Self.failure(error)
        }
    }

    func seek(to offset: Int64) -> Bool {
        guard offset >= 0 else { return false }
        position = offset
        return true
    }

    func cancel() {
        lock.withLock {
            isCancelled = true
            connection?.cancel()
        }
    }

    func close() {
        guard let connection = lock.withLock({ self.connection }) else { return }
        // A courtesy to a server that still answers; one that is gone is not waited for.
        connection.patience = 1
        if let file {
            connection.close(file)
        }
        connection.disconnect()
        discard()
    }

    /// Lets go of a connection that failed; the next read opens another.
    private func discard() {
        let dropped = lock.withLock {
            defer { connection = nil }
            return connection
        }
        file = nil
        dropped?.discard()
    }

    /// Opens the file on a new connection.
    private func reopen() throws(SMBError) {
        let fresh = try SMBConnection(credentials, share: share)
        let freshFile = try fresh.openFile(path)
        let current = try fresh.stamp(of: freshFile)
        // Reading on would join two different files into one stream.
        guard current.id == stamp.id, current.size >= stamp.size else { throw SMBError(code: ESTALE) }
        let isCancelled = lock.withLock {
            if !self.isCancelled {
                connection = fresh
            }
            return self.isCancelled
        }
        guard !isCancelled else { throw SMBError(code: ECANCELED) }
        file = freshFile
    }

    /// What a failure means for reading again.
    private static func failure(_ error: SMBError) -> MPVStreamError {
        switch error.code {
        case EACCES, EPERM: .unavailable(.unauthorized)
        case ENOENT, ENOTDIR: .unavailable(.notFound)
        case ESTALE: .unavailable(.replaced)
        default: .interrupted
        }
    }
}
