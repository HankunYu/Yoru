import Foundation
import SMB2

/// What is needed to reach one SMB server.
struct SMBCredentials: Sendable {
    let host: String
    /// Empty for guest access.
    let username: String
    let password: String

    /// The login of a saved SMB server; nil if it is gone or of another kind.
    init?(serverID: UUID) {
        guard let (server, password) = ServerStore.login(for: serverID), server.kind == .smb else { return nil }
        self.init(host: server.address, username: server.username, password: password)
    }

    init(host: String, username: String, password: String) {
        self.host = host
        self.username = username
        self.password = password
    }

    /// An account to log in as. Without a password the login is anonymous: nobody's.
    struct Login: Equatable {
        var domain: String?
        var user: String
        var password: String?
    }

    /// The logins to try, in order. A name given as `DOMAIN\\user` is taken apart. Without
    /// a name the visitor is a guest, which servers know in two ways: Samba lets in an
    /// anonymous login, Windows its account named Guest.
    var logins: [Login] {
        guard !username.isEmpty else {
            return [Login(user: "guest", password: nil), Login(user: "guest", password: "")]
        }
        if let slash = username.firstIndex(of: "\\"), slash != username.startIndex {
            let user = String(username[username.index(after: slash)...])
            if !user.isEmpty {
                return [Login(domain: String(username[..<slash]), user: user, password: password)]
            }
        }
        return [Login(user: username, password: password)]
    }
}

struct SMBError: Error, LocalizedError {
    /// An `errno`, as libsmb2 reports failures.
    let code: Int32

    /// What a failed command means, from libsmb2's `errno` and the server's own status.
    /// libsmb2 calls a refused login a refused connection, which it is not.
    init(code: Int32, serverStatus: UInt32) {
        let refusedLogins = [
            SMB2_STATUS_LOGON_FAILURE, SMB2_STATUS_WRONG_PASSWORD, SMB2_STATUS_ACCOUNT_RESTRICTION,
            SMB2_STATUS_ACCOUNT_DISABLED, SMB2_STATUS_ACCOUNT_LOCKED_OUT, SMB2_STATUS_ACCOUNT_EXPIRED,
            SMB2_STATUS_PASSWORD_EXPIRED, SMB2_STATUS_PASSWORD_MUST_CHANGE,
        ].map { UInt32(truncatingIfNeeded: $0) }
        self.code = refusedLogins.contains(serverStatus) ? EACCES : code
    }

    init(code: Int32) {
        self.code = code
    }

    var errorDescription: String? {
        switch code {
        case EACCES, EPERM:
            String(localized: "Wrong username or password.")
        case ENOENT, ENOTDIR:
            String(localized: "The folder could not be opened.")
        case ETIMEDOUT, ECONNREFUSED, EHOSTUNREACH, ENETUNREACH, EHOSTDOWN, ENODEV, ECONNRESET, ECONNABORTED:
            String(localized: "The server could not be reached.")
        default:
            String(cString: strerror(code))
        }
    }
}

/// One entry of a share listing or a remote directory.
struct SMBEntry: Sendable {
    let name: String
    let isDirectory: Bool
    let size: Int?
    let modified: Date?
}

/// One libsmb2 context: a connection to one share of a server, with its own login.
///
/// libsmb2 does not block. It hands out its sockets and is driven from here, so a call
/// waits no longer than `patience` for the server, and `cancel()` wakes it from another
/// thread. Connections are independent of one another; calls on one come one at a time.
final class SMBConnection {
    typealias File = OpaquePointer

    /// What tells an open file from one that took its place: the server's ID for it and
    /// its size. A replacement gets a new ID; a file still being written only grows.
    struct FileStamp {
        let id: UInt64
        let size: Int64
    }

    /// libsmb2 keeps a list of all contexts, which making and destroying one changes
    /// without a lock of its own. Both are over at once.
    private static let registry = NSLock()
    /// The share every server has for calls about itself, such as listing its shares.
    private static let serverShare = "IPC$"

    private var context: OpaquePointer?
    /// True only until the first Bonjour address establishes TCP. Once SMB
    /// negotiation starts, never retry an error as a different endpoint.
    private var tryingAddress = false
    /// A pipe polled along with the sockets; a byte written to it wakes the wait.
    private let wake: (read: Int32, write: Int32)
    /// How long a call may go without anything arriving from the server.
    var patience: TimeInterval

    /// The outcome of one command, set by libsmb2's callback.
    private final class Outcome {
        var status: Int32?
        var data: UnsafeMutableRawPointer?
    }

    init(_ credentials: SMBCredentials, share: String, patience: TimeInterval = 10) throws(SMBError) {
        self.patience = patience
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { throw SMBError(code: errno) }
        wake = (ends[0], ends[1])
        // Thrown past here, `deinit` still runs and closes the pipe.
        if let endpoint = SMBAddress.endpoint(for: credentials.host) {
            tryingAddress = true
            do {
                try connect(credentials, host: endpoint, share: share)
                return
            } catch {
                // libsmb2 also reports immediate connect failures as EIO.
                guard tryingAddress, error.code != ECANCELED, error.code != EACCES,
                      error.code != ENOMEM else { throw error }
                tryingAddress = false
            }
        }
        try connect(credentials, host: credentials.host, share: share)
    }

    private func connect(_ credentials: SMBCredentials, host: String, share: String) throws(SMBError) {
        var refusal = SMBError(code: EACCES)
        for login in credentials.logins {
            guard let context = Self.registry.withLock({ smb2_init_context() }) else { throw SMBError(code: ENOMEM) }
            self.context = context
            if let domain = login.domain {
                smb2_set_domain(context, domain)
            }
            smb2_set_user(context, login.user)
            // libsmb2 logs in anonymously when it has no password.
            if let password = login.password {
                smb2_set_password(context, password)
            }
            do {
                _ = try run { context, callback, data in
                    smb2_connect_share_async(context, host, share, login.user, callback, data)
                }
                return
            } catch {
                discard()
                // Only a refusal is worth asking again as someone else.
                guard error.code == EACCES else { throw error }
                refusal = error
            }
        }
        throw refusal
    }

    deinit {
        discard()
        Darwin.close(wake.read)
        Darwin.close(wake.write)
    }

    // MARK: - Listing

    /// The server's disk shares, without the hidden administrative ones (`IPC$`, `C$`, ...).
    static func shares(of credentials: SMBCredentials) throws(SMBError) -> [SMBEntry] {
        let connection = try SMBConnection(credentials, share: serverShare)
        defer { connection.disconnect() }
        let (status, data) = try connection.run { context, callback, data in
            smb2_share_enum_async(context, SMB2_SHARE_INFO_1, callback, data)
        }
        guard let data else { throw SMBError(code: EIO) }
        defer { connection.context.map { smb2_free_data($0, data) } }
        // A positive status is the server's own refusal, with nothing listed.
        guard status == 0 else { throw SMBError(code: EACCES) }
        let reply = data.assumingMemoryBound(to: smb2_share_enum_reply.self).pointee
        guard let shares = reply.share_info.info_1 else { return [] }
        return (0..<Int(reply.entries_read)).compactMap { index in
            let share = shares[index]
            // The low bits are the kind; flags such as "hidden" sit above them.
            guard share.type & 0xFFFF == UInt32(SMB2_SHARE_TYPE_DISKTREE), share.type & UInt32(SMB2_SHARE_TYPE_HIDDEN) == 0,
                  let name = share.netname.map({ String(cString: $0) }), !name.hasSuffix("$") else { return nil }
            return SMBEntry(name: name, isDirectory: true, size: nil, modified: nil)
        }
    }

    /// The entries of a directory of the share; `path` is empty for its top.
    func contents(of path: [String]) throws(SMBError) -> [SMBEntry] {
        let (_, data) = try run { context, callback, data in
            smb2_opendir_async(context, Self.joined(path), callback, data)
        }
        guard let data, let context else { throw SMBError(code: EIO) }
        let directory = OpaquePointer(data)
        defer { smb2_closedir(context, directory) }
        var entries: [SMBEntry] = []
        // The listing came whole with the reply; reading it asks the server nothing.
        while let entry = smb2_readdir(context, directory)?.pointee {
            let name = String(cString: entry.name)
            if name.hasPrefix(".") { continue }
            let isDirectory = entry.st.smb2_type == UInt32(SMB2_TYPE_DIRECTORY)
            entries.append(SMBEntry(
                name: name,
                isDirectory: isDirectory,
                size: isDirectory ? nil : Int(entry.st.smb2_size),
                modified: Date(timeIntervalSince1970: TimeInterval(entry.st.smb2_mtime))
            ))
        }
        return entries
    }

    // MARK: - Files

    func openFile(_ path: [String]) throws(SMBError) -> File {
        let (_, data) = try run { context, callback, data in
            smb2_open_async(context, Self.joined(path), O_RDONLY, callback, data)
        }
        guard let data else { throw SMBError(code: EIO) }
        return OpaquePointer(data)
    }

    func stamp(of file: File) throws(SMBError) -> FileStamp {
        var status = smb2_stat_64()
        do {
            _ = try withUnsafeMutablePointer(to: &status) { status in
                try run { context, callback, data in
                    smb2_fstat_async(context, file, status, callback, data)
                }
            }
        } catch {
            throw error as? SMBError ?? SMBError(code: EIO)
        }
        return FileStamp(id: status.smb2_ino, size: Int64(status.smb2_size))
    }

    /// Reads at `offset`. Returns the number of bytes read, 0 at the end of the file; it
    /// may be fewer than asked for, as a server takes only so much in one request.
    func read(_ file: File, into buffer: UnsafeMutableRawPointer, count: Int, at offset: Int64) throws(SMBError) -> Int {
        let most = context.map { Int(smb2_get_max_read_size($0)) } ?? 0
        let count = UInt32(min(count, most))
        let (status, _) = try run { context, callback, data in
            smb2_pread_async(context, file, buffer.assumingMemoryBound(to: UInt8.self), count, UInt64(offset), callback, data)
        }
        return Int(status)
    }

    func close(_ file: File) {
        _ = try? run { context, callback, data in
            smb2_close_async(context, file, callback, data)
        }
    }

    // MARK: - Ending

    /// Wakes a call that is waiting, which then fails. Safe from any thread.
    func cancel() {
        var byte: UInt8 = 1
        _ = write(wake.write, &byte, 1)
    }

    /// Tells the server the share is done with, if it still answers, and lets go.
    func disconnect() {
        // A moment only: this is a courtesy, and a server that is gone gets none.
        patience = min(patience, 1)
        _ = try? run { context, callback, data in
            smb2_disconnect_share_async(context, callback, data)
        }
        discard()
    }

    /// Lets go of the connection without a word to the server: the socket is closed and
    /// whatever was under way ends. A server frees what a vanished client had open.
    func discard() {
        guard let context else { return }
        self.context = nil
        Self.registry.withLock { smb2_destroy_context(context) }
    }

    // MARK: - Private

    /// libsmb2 takes paths below the share with either slash.
    private static func joined(_ path: [String]) -> String {
        path.joined(separator: "/")
    }

    /// Starts a command and serves the connection until it is answered. A connection that
    /// gave no answer is discarded: nothing more can come of it.
    private func run(
        _ start: (OpaquePointer, smb2_command_cb, UnsafeMutableRawPointer) -> Int32
    ) throws(SMBError) -> (status: Int32, data: UnsafeMutableRawPointer?) {
        guard let context else { throw SMBError(code: ENOTCONN) }
        let outcome = Outcome()
        let callback: smb2_command_cb = { _, status, data, outcome in
            guard let outcome else { return }
            let box = Unmanaged<Outcome>.fromOpaque(outcome).takeUnretainedValue()
            box.status = status
            box.data = data
        }
        // Kept alive past `discard()`, which answers what is pending through the callback.
        defer { withExtendedLifetime(outcome) {} }
        let started = start(context, callback, Unmanaged.passUnretained(outcome).toOpaque())
        guard started == 0 else {
            discard()
            throw SMBError(code: started < 0 ? -started : EIO)
        }
        do {
            try serve(context, until: outcome)
        } catch {
            discard()
            throw error
        }
        guard let status = outcome.status else { throw SMBError(code: EIO) }
        guard status >= 0 else {
            throw SMBError(code: -status, serverStatus: UInt32(bitPattern: smb2_get_nterror(context)))
        }
        return (status, outcome.data)
    }

    private func serve(_ context: OpaquePointer, until outcome: Outcome) throws(SMBError) {
        var lastHeard = Date()
        while outcome.status == nil {
            var count = 0
            // How long libsmb2 wants to wait on an address before trying the next.
            var connecting: Int32 = -1
            guard let sockets = smb2_get_fds(context, &count, &connecting) else { throw SMBError(code: ENOTCONN) }
            let events = Int16(truncatingIfNeeded: smb2_which_events(context))
            var polled = (0..<count).map { pollfd(fd: sockets[$0], events: events, revents: 0) }
            polled.append(pollfd(fd: wake.read, events: Int16(POLLIN), revents: 0))

            // libsmb2 requests POLLOUT alone while connecting, then includes
            // POLLIN. Give a silent first address one second before falling
            // back to the host name and libsmb2's own address selection.
            if events & Int16(POLLIN) != 0 { tryingAddress = false }
            let timeout = tryingAddress ? min(patience, 1) : patience
            let left = timeout - Date().timeIntervalSince(lastHeard)
            guard left > 0 else { throw SMBError(code: ETIMEDOUT) }
            // libsmb2 keeps its own time only while it is served, a second apart at most.
            var wait = min(Int32(left * 1000) + 1, 1000)
            if connecting >= 0 {
                wait = min(wait, connecting)
            }
            let ready = poll(&polled, nfds_t(polled.count), wait)
            if ready < 0 {
                if errno == EINTR { continue }
                throw SMBError(code: errno)
            }
            if polled[count].revents != 0 { throw SMBError(code: ECANCELED) }
            // A command the server refused is answered and the connection given up in one
            // go, as a login is: what the answer says counts then, not that serving failed.
            if ready == 0 {
                guard smb2_service_fd(context, -1, 0) >= 0 || outcome.status != nil else {
                    throw SMBError(code: ECONNRESET)
                }
                continue
            }
            for socket in polled[..<count] where socket.revents != 0 {
                if socket.revents & Int16(POLLIN) != 0 {
                    lastHeard = Date()
                }
                guard smb2_service_fd(context, socket.fd, Int32(socket.revents)) >= 0 || outcome.status != nil else {
                    throw SMBError(code: ECONNRESET)
                }
            }
        }
    }
}
