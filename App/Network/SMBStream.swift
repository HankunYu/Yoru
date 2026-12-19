import Foundation

/// A remote file read through its own SMB connection, feeding mpv's custom stream protocol.
/// mpv calls in from its own threads; `SMBConnection` serializes them.
///
/// A connection a read failed on is left behind, and the next read opens the file again
/// on a new one, where reading had reached: changing networks breaks a connection for
/// good, and servers drop idle sessions.
final class SMBStream: MPVStreamSource {
    private let credentials: SMBCredentials
    private let path: [String]
    private var connection: SMBConnection
    private var file: SMBConnection.File
    /// The file as first opened, to tell it from another under the same name later.
    private let stamp: SMBConnection.FileStamp?
    /// Where the next read starts.
    private var position: Int64 = 0
    /// Set when the connection failed; the next read opens the file again first.
    private var isBroken = false

    init(credentials: SMBCredentials, path: [String]) throws(SMBError) {
        let connection = try SMBConnection(credentials)
        let file = try connection.openFile(path)
        self.credentials = credentials
        self.path = path
        self.connection = connection
        self.file = file
        stamp = connection.stamp(of: file)
    }

    var size: Int64? {
        // Kept from the first open: a broken connection could not tell.
        stamp?.size ?? connection.size(of: file)
    }

    func read(into buffer: UnsafeMutableRawPointer, count: Int) throws(MPVStreamError) -> Int {
        do throws(SMBError) {
            if isBroken {
                try reopen()
            }
            let read = try connection.read(file, into: buffer, count: count)
            position += Int64(read)
            return read
        } catch {
            isBroken = true
            throw Self.failure(error)
        }
    }

    /// Never fails: a file that cannot be positioned is opened again by the next read.
    func seek(to offset: Int64) -> Bool {
        guard offset >= 0 else { return false }
        position = offset
        if !isBroken, !connection.seek(file, to: offset) {
            isBroken = true
        }
        return true
    }

    func close() {
        connection.close(file)
    }

    /// Opens the file on a new connection, at `position`. The connection it replaces is
    /// freed with it, which closes what it had open.
    private func reopen() throws(SMBError) {
        let fresh = try SMBConnection(credentials)
        let freshFile = try fresh.openFile(path)
        if let stamp {
            guard let current = fresh.stamp(of: freshFile) else { throw SMBError(code: EIO) }
            // Reading on would join two different files into one stream.
            guard current.id == stamp.id, current.size >= stamp.size else { throw SMBError(code: ESTALE) }
        }
        guard fresh.seek(freshFile, to: position) else { throw SMBError(code: EIO) }
        connection = fresh
        file = freshFile
        isBroken = false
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
