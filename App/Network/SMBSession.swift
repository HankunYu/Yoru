import Foundation
import os

/// The shared browsing connections to one saved server: one `SMBConnection` for each share
/// looked into, opened when first needed, all confined to one serial queue.
final class SMBSession: Sendable {
    private let serverID: UUID
    private let queue: DispatchQueue
    // Only touched on `queue`.
    private nonisolated(unsafe) var connections: [String: SMBConnection] = [:]

    private static let sessions = OSAllocatedUnfairLock<[UUID: SMBSession]>(initialState: [:])

    private init(serverID: UUID) {
        self.serverID = serverID
        queue = DispatchQueue(label: "com.hankunyu.Yoru.smb.\(serverID.uuidString)", qos: .userInitiated)
    }

    static func session(for serverID: UUID) -> SMBSession {
        sessions.withLock { sessions in
            if let session = sessions[serverID] { return session }
            let session = SMBSession(serverID: serverID)
            sessions[serverID] = session
            return session
        }
    }

    /// Drops the session of a removed server.
    static func invalidate(_ serverID: UUID) {
        _ = sessions.withLock { $0.removeValue(forKey: serverID) }
    }

    /// The server's shares. Asked on a connection of its own each time: it is rare, and
    /// what it proves is that the server can be reached and logged in to now.
    func shares() async throws -> [SMBEntry] {
        try await onQueue { credentials throws(SMBError) in try SMBConnection.shares(of: credentials) }
    }

    /// Runs `body` with the connection to `share`, opening it first if needed.
    ///
    /// A connection kept from an earlier call may have gone stale (servers drop idle
    /// sessions, and the phone changes networks), so a failure on a reused connection is
    /// retried once on a fresh one. A failure on a fresh connection is reported.
    func run<T: Sendable>(
        in share: String, _ body: @escaping @Sendable (SMBConnection) throws(SMBError) -> T
    ) async throws -> T {
        try await onQueue { [self] credentials throws(SMBError) in
            if let reused = connections[share] {
                if let result = try? body(reused) { return result }
                connections[share] = nil
                reused.discard()
            }
            let fresh = try SMBConnection(credentials, share: share)
            let result = try body(fresh)
            connections[share] = fresh
            return result
        }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable (SMBCredentials) throws(SMBError) -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    guard let credentials = SMBCredentials(serverID: serverID) else {
                        throw SMBError(code: ENOENT)
                    }
                    continuation.resume(returning: try work(credentials))
                } catch {
                    #if DEBUG
                    // os.Logger doesn't reach `devicectl --console`.
                    print("[smb] request failed: \(error)")
                    #endif
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
