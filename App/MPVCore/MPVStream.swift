import Foundation
import Libmpv
import os

extension MPVStreamError {
    /// Why reading failed, in words for whoever was watching or waiting.
    var reason: String {
        switch self {
        case .interrupted, .unanswered: String(localized: "The server could not be reached.")
        case .unavailable(.unauthorized): String(localized: "Wrong username or password.")
        case .unavailable(.notFound): String(localized: "The file is no longer on the server.")
        case .unavailable(.replaced): String(localized: "The file on the server was replaced by another.")
        case .unavailable(.unsupported): String(localized: "The server answered in a way that cannot be played from.")
        }
    }
}

/// A byte stream the app serves to mpv for a custom URL scheme (libmpv's `stream_cb`).
/// mpv calls it from its own threads, one call at a time.
protocol MPVStreamSource: AnyObject {
    /// The total size in bytes, if known.
    var size: Int64? { get }
    /// Reads up to `count` bytes. Returns the number read, 0 at the end.
    ///
    /// A read that threw leaves the source usable: after a `seek`, reading may be tried
    /// again, and the source sets up again whatever connection it needs for that.
    func read(into buffer: UnsafeMutableRawPointer, count: Int) throws(MPVStreamError) -> Int
    func seek(to offset: Int64) -> Bool
    /// Makes a read that is waiting return soon, and later ones fail. The one call that
    /// may arrive from another thread while a read is running.
    func cancel()
    func close()
}

extension MPVStreamSource {
    func cancel() {}
}

/// Why a read gave nothing.
enum MPVStreamError: Error, Equatable, Sendable {
    /// The connection dropped or the server did not answer in time. Reading again may
    /// work once the network is back.
    case interrupted
    /// The source stopped waiting for an answer sooner than its timeout, to try again at
    /// once. Nothing is known to be wrong yet: the server may only be slow to begin.
    case unanswered
    /// Reading again would fail the same way.
    case unavailable(Reason)

    enum Reason: Sendable {
        /// The server refused the login.
        case unauthorized
        /// The file is gone.
        case notFound
        /// Another file took the place of the one being read.
        case replaced
        /// The server answered in a way the stream cannot read from.
        case unsupported
    }
}

/// Counts the bytes mpv has read through app-served streams, so the interface can show a
/// transfer rate from the moment a file starts opening. mpv's own `cache-speed` only
/// starts once its cache is running, which is after the slowest part.
enum MPVStreamMeter {
    private static let total = OSAllocatedUnfairLock<Int64>(initialState: 0)

    static var bytesRead: Int64 {
        total.withLock { $0 }
    }

    fileprivate static func add(_ count: Int) {
        guard count > 0 else { return }
        total.withLock { $0 += Int64(count) }
    }
}

/// Opens the stream for a URL of a registered scheme; nil if it cannot be opened.
typealias MPVStreamOpener = @Sendable (_ url: String) -> (any MPVStreamSource)?
/// Told what a retried stream is going through; called on an mpv thread.
typealias MPVStreamStatusHandler = @Sendable (MPVStreamStatus) -> Void

/// Keeps an opener, and the streams it opened, alive for as long as mpv may call them.
final class MPVStreamProtocol: Sendable {
    private let opener: MPVStreamOpener
    private let retry: MPVStreamRetryPolicy?
    private let onStatus: MPVStreamStatusHandler
    /// Every stream opened so far. mpv may still call a stream's `cancel_fn` while and
    /// after it closes it, so what its cookie points at has to outlive the stream; it is
    /// kept here until the registration goes, which is after the handle.
    private let boxes = OSAllocatedUnfairLock<[SourceBox]>(initialState: [])

    init(opener: @escaping MPVStreamOpener, retry: MPVStreamRetryPolicy?, onStatus: @escaping MPVStreamStatusHandler) {
        self.opener = opener
        self.retry = retry
        self.onStatus = onStatus
    }

    /// The layers between a source and mpv: retries nearest the source, the cache on top,
    /// so a block is retried where it stopped and cached only once whole.
    private func served(_ source: any MPVStreamSource) -> any MPVStreamSource {
        guard let retry else { return BlockCachedStream(source) }
        return BlockCachedStream(RetryingStream(source, policy: retry, onStatus: onStatus))
    }

    /// Registers `scheme` with `handle`. Streams are served through a `BlockCachedStream`,
    /// over a `RetryingStream` when `retry` is given. The returned object must outlive the
    /// handle.
    ///
    /// - Parameters:
    ///   - retry: How long failed reads are tried again; nil to fail at the first.
    ///   - onStatus: Told when a retried stream loses, regains or gives up its source.
    static func register(
        _ scheme: String, opener: @escaping MPVStreamOpener, retry: MPVStreamRetryPolicy? = nil,
        onStatus: @escaping MPVStreamStatusHandler = { _ in }, on handle: OpaquePointer
    ) -> MPVStreamProtocol {
        let registration = MPVStreamProtocol(opener: opener, retry: retry, onStatus: onStatus)
        mpv_stream_cb_add_ro(handle, scheme, Unmanaged.passUnretained(registration).toOpaque()) { userData, url, info in
            guard let userData, let url, let info else { return MPV_ERROR_LOADING_FAILED.rawValue }
            let registration = Unmanaged<MPVStreamProtocol>.fromOpaque(userData).takeUnretainedValue()
            guard let source = registration.opener(String(cString: url)) else {
                return MPV_ERROR_LOADING_FAILED.rawValue
            }
            let box = SourceBox(registration.served(source))
            registration.boxes.withLock { $0.append(box) }
            info.pointee.cookie = Unmanaged.passUnretained(box).toOpaque()
            info.pointee.read_fn = { cookie, buffer, count in
                guard let cookie, let buffer, let source = SourceBox.source(cookie) else { return -1 }
                // mpv has one answer for a read that failed and it is the end of the file;
                // what failed is told through the stream's status instead.
                guard let read = try? source.read(into: buffer, count: Int(count)) else { return -1 }
                MPVStreamMeter.add(read)
                return Int64(read)
            }
            info.pointee.seek_fn = { cookie, offset in
                guard let cookie, let source = SourceBox.source(cookie) else { return Int64(MPV_ERROR_GENERIC.rawValue) }
                return source.seek(to: offset) ? offset : Int64(MPV_ERROR_GENERIC.rawValue)
            }
            info.pointee.size_fn = { cookie in
                guard let cookie, let source = SourceBox.source(cookie) else { return Int64(MPV_ERROR_UNSUPPORTED.rawValue) }
                return source.size ?? Int64(MPV_ERROR_UNSUPPORTED.rawValue)
            }
            info.pointee.cancel_fn = { cookie in
                guard let cookie else { return }
                SourceBox.source(cookie)?.cancel()
            }
            info.pointee.close_fn = { cookie in
                guard let cookie else { return }
                Unmanaged<SourceBox>.fromOpaque(cookie).takeUnretainedValue().take()?.close()
            }
            return 0
        }
        return registration
    }

    /// What a stream's cookie points at. It lets go of the stream when mpv closes it, but
    /// stays valid itself: a late `cancel_fn` finds nothing instead of freed memory.
    private final class SourceBox: Sendable {
        private let held: OSAllocatedUnfairLock<(any MPVStreamSource)?>

        init(_ source: any MPVStreamSource) {
            held = OSAllocatedUnfairLock(uncheckedState: source)
        }

        /// The stream behind `cookie`, or nil once it is closed. The caller's reference
        /// keeps it alive for the call, outside the lock.
        static func source(_ cookie: UnsafeMutableRawPointer) -> (any MPVStreamSource)? {
            Unmanaged<SourceBox>.fromOpaque(cookie).takeUnretainedValue().held.withLockUnchecked { $0 }
        }

        /// Hands the stream over for closing and forgets it.
        func take() -> (any MPVStreamSource)? {
            held.withLockUnchecked { source in
                defer { source = nil }
                return source
            }
        }
    }
}
