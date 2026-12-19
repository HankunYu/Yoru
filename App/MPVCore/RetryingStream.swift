import Foundation

/// How long a stream whose source fails is read again before it is given up.
struct MPVStreamRetryPolicy: Sendable {
    /// The most time spent on one failure, attempts and waits together. Changing networks,
    /// or the VPN to a home server reconnecting, takes seconds.
    var window: TimeInterval = 60
    /// The wait after the first failed attempt; each next one doubles, up to `maxDelay`.
    var firstDelay: TimeInterval = 0.5
    var maxDelay: TimeInterval = 4
    /// The most one attempt counts toward `window`, about a source's own timeout. An
    /// attempt that appears to take longer was interrupted by the app being suspended,
    /// and the time spent suspended is not time spent trying.
    var attemptLimit: TimeInterval = 10
    /// How long after reading was given up further reads fail at once. mpv does not stop at
    /// the first read that fails: its demuxer asks a few more times before it calls it the
    /// end of the file, and each of those would otherwise be retried for a whole `window`.
    /// A read that comes later, from a seek, is tried afresh.
    var settle: TimeInterval = 1

    /// What playback uses.
    static let playback = MPVStreamRetryPolicy()
}

/// What a retried stream is going through.
enum MPVStreamStatus: Equatable, Sendable {
    /// A read failed and is being tried again. A slow read is not told of, however long
    /// it takes: only a failure shows that the connection is gone.
    case reconnecting
    /// Reading works again.
    case recovered
    /// Reading was given up; the read that follows fails.
    case lost(MPVStreamError)
}

/// Reads a failed read again, from where it stopped, until the source answers.
///
/// mpv takes a failed read for the end of the file: it plays out what it has and stops,
/// and nothing reads again once the network is back. So a failure is kept from mpv for as
/// long as trying again may help.
final class RetryingStream: MPVStreamSource {
    private let source: any MPVStreamSource
    private let policy: MPVStreamRetryPolicy
    private let onStatus: MPVStreamStatusHandler
    /// Where the next read starts.
    private var position: Int64 = 0
    /// Whether the source has to be positioned before it is read: after a seek, and after
    /// a failure, which leaves its position unknown.
    private var needsSeek = false
    /// When reading was last given up, and over what.
    private var givenUp: (at: Date, error: MPVStreamError)?
    /// Guards what follows, and wakes a wait between attempts when the stream is
    /// cancelled. Statuses are told while holding it, so they arrive in order.
    private let state = NSCondition()
    // `cancel()` arrives from another thread.
    private var isCancelled = false
    /// The last status told, to tell only changes.
    private var told = MPVStreamStatus.recovered

    init(_ source: any MPVStreamSource, policy: MPVStreamRetryPolicy, onStatus: @escaping MPVStreamStatusHandler) {
        self.source = source
        self.policy = policy
        self.onStatus = onStatus
    }

    var size: Int64? { source.size }

    func read(into buffer: UnsafeMutableRawPointer, count: Int) throws(MPVStreamError) -> Int {
        if let givenUp, Date().timeIntervalSince(givenUp.at) < policy.settle {
            // Told again: whoever asked this soon may have just been told it was over.
            tell(.lost(givenUp.error))
            throw givenUp.error
        }
        var spent: TimeInterval = 0
        var delay = policy.firstDelay
        while true {
            // A cancelled stream is being closed; nobody is left to tell about it.
            if state.withLock({ isCancelled }) { throw .interrupted }
            let start = Date()
            do throws(MPVStreamError) {
                let read = try attempt(into: buffer, count: count)
                tell(.recovered)
                return read
            } catch {
                needsSeek = true
                spent += min(Date().timeIntervalSince(start), policy.attemptLimit)
                guard error == .interrupted || error == .unanswered, spent + delay <= policy.window else {
                    givenUp = (Date(), error)
                    tell(.lost(error))
                    throw error
                }
                // An unanswered read is tried again without a word: see `MPVStreamError`.
                if error == .interrupted {
                    tell(.reconnecting)
                }
                guard wait(delay) else { throw .interrupted }
                spent += delay
                delay = min(delay * 2, policy.maxDelay)
            }
        }
    }

    func seek(to offset: Int64) -> Bool {
        guard offset >= 0 else { return false }
        position = offset
        // Done by the next read, where a failure can be retried.
        needsSeek = true
        return true
    }

    func cancel() {
        state.withLock {
            isCancelled = true
            state.broadcast()
        }
        source.cancel()
    }

    func close() {
        source.close()
    }

    private func attempt(into buffer: UnsafeMutableRawPointer, count: Int) throws(MPVStreamError) -> Int {
        if needsSeek {
            guard source.seek(to: position) else { throw .interrupted }
            needsSeek = false
        }
        let read = try source.read(into: buffer, count: count)
        position += Int64(read)
        return read
    }

    /// Tells `status` unless it is what was told last. Giving up is always told.
    private func tell(_ status: MPVStreamStatus) {
        state.withLock {
            if case .lost = status {} else if told == status { return }
            told = status
            onStatus(status)
        }
    }

    /// Waits `delay` seconds; false if the stream is cancelled before or meanwhile.
    private func wait(_ delay: TimeInterval) -> Bool {
        let end = Date(timeIntervalSinceNow: delay)
        return state.withLock {
            while !isCancelled, state.wait(until: end) {}
            return !isCancelled
        }
    }
}
