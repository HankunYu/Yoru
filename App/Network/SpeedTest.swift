import Foundation

/// Measures how a server delivers one file: how long it takes to open, how fast it reads
/// on, and how soon it answers after a jump elsewhere in the file. It reads the source's
/// own stream, without the retries and the cache that playback puts in front of it, so
/// what it finds is the link's and the server's.
final class SpeedTest: @unchecked Sendable {
    struct Limits: Sendable {
        /// Reading on stops after this long, or after this much, whichever comes first.
        var duration: TimeInterval = 10
        var bytes: Int64 = 512 << 20
        /// How many places in the file are jumped to, and how much is asked for at each:
        /// little, so that the time is the wait for an answer and not the reading.
        var jumps = 5
        var jumpRead = 64 << 10
    }

    /// Files smaller than this are over before a rate can be told.
    static let smallestFile: Int64 = 32 << 20

    /// What has been measured so far; with `stage` at `.done`, the result.
    struct Measurement: Equatable, Sendable {
        enum Stage: Sendable {
            case opening, reading, jumping, done
        }

        var stage = Stage.opening
        /// From nothing to a file that can be read: connecting, logging in and opening.
        var openTime: TimeInterval?
        var bytesRead: Int64 = 0
        var readTime: TimeInterval = 0
        /// The rate over the last moments of reading, in bytes a second.
        var recentSpeed: Double = 0
        /// The median wait for the first bytes after a jump.
        var jumpTime: TimeInterval?

        /// The rate over all of the reading, in bytes a second.
        var speed: Double { readTime > 0 ? Double(bytesRead) / readTime : 0 }
    }

    let limits: Limits
    private let open: @Sendable () throws -> any MPVStreamSource
    private let now: @Sendable () -> TimeInterval
    /// Guards `stream` and `isCancelled` for `cancel()`.
    private let lock = NSLock()
    private var stream: (any MPVStreamSource)?
    private var isCancelled = false

    /// - Parameters:
    ///   - now: The time in seconds, from any fixed point.
    ///   - open: Opens the file. Called once, by `run`.
    init(
        limits: Limits = Limits(),
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        open: @escaping @Sendable () throws -> any MPVStreamSource
    ) {
        self.limits = limits
        self.now = now
        self.open = open
    }

    /// Runs the test on the calling thread, which it blocks. Throws what opening or
    /// reading threw, and `CancellationError` after `cancel()`.
    func run(progress: (Measurement) -> Void) throws -> Measurement {
        var measurement = Measurement()
        progress(measurement)
        let started = now()
        let stream = try open()
        defer {
            lock.withLock { self.stream = nil }
            stream.close()
        }
        lock.withLock { self.stream = stream }
        measurement.openTime = now() - started

        let chunk = 1 << 20
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16)
        defer { buffer.deallocate() }

        measurement.stage = .reading
        progress(measurement)
        let readStarted = now()
        var mark = (time: readStarted, bytes: Int64(0))
        while measurement.readTime < limits.duration, measurement.bytesRead < limits.bytes {
            let read = try self.read(from: stream, into: buffer, count: chunk, at: measurement.bytesRead)
            if read == 0 { break }
            let time = now()
            measurement.bytesRead += Int64(read)
            measurement.readTime = time - readStarted
            if time - mark.time >= 0.25 {
                measurement.recentSpeed = Double(measurement.bytesRead - mark.bytes) / (time - mark.time)
                mark = (time, measurement.bytesRead)
                progress(measurement)
            }
        }

        measurement.stage = .jumping
        progress(measurement)
        if let size = stream.size, size > Int64(limits.jumpRead) {
            // Far apart and out of order, as dragging through a film goes.
            let places = [0.9, 0.1, 0.7, 0.3, 0.5].prefix(limits.jumps)
            var waits: [TimeInterval] = []
            for place in places {
                let offset = Int64(Double(size - Int64(limits.jumpRead)) * place)
                let asked = now()
                guard stream.seek(to: offset) else { break }
                _ = try read(from: stream, into: buffer, count: limits.jumpRead, at: offset)
                waits.append(now() - asked)
            }
            if !waits.isEmpty {
                measurement.jumpTime = waits.sorted()[waits.count / 2]
            }
        }

        measurement.stage = .done
        progress(measurement)
        return measurement
    }

    /// Ends a test that is running: `run` throws soon. Safe from any thread.
    func cancel() {
        lock.withLock {
            isCancelled = true
            stream?.cancel()
        }
    }

    /// One read at `offset`, where the stream stands. A read the source gave up early to
    /// ask again is asked again, as playback does; any other failure ends the test.
    private func read(
        from stream: any MPVStreamSource, into buffer: UnsafeMutableRawPointer, count: Int, at offset: Int64
    ) throws -> Int {
        var unanswered = 0
        while true {
            guard !lock.withLock({ isCancelled }) else { throw CancellationError() }
            do {
                return try stream.read(into: buffer, count: count)
            } catch {
                guard !lock.withLock({ isCancelled }) else { throw CancellationError() }
                guard error == .unanswered, unanswered < 2, stream.seek(to: offset) else { throw error }
                unanswered += 1
            }
        }
    }
}
