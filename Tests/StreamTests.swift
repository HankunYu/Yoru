import Foundation
import Testing
@testable import Yoru

/// An in-memory source that counts what is asked of it.
private final class CountingSource: MPVStreamSource {
    let data: [UInt8]
    var offset = 0
    var seeks = 0
    var bytesRead = 0
    var failsReads = false
    var reads = 0
    /// Calls to `read`, counted from 1, that fail.
    var failingReads: Set<Int> = []
    /// How long every read takes.
    var readDelay: TimeInterval = 0
    /// What a failing read throws.
    var failure = MPVStreamError.interrupted
    /// The most one read returns, to exercise short reads.
    var chunk = Int.max

    init(count: Int) {
        data = (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 / 251) }
    }

    var size: Int64? { Int64(data.count) }

    func read(into buffer: UnsafeMutableRawPointer, count: Int) throws(MPVStreamError) -> Int {
        reads += 1
        if readDelay > 0 {
            Thread.sleep(forTimeInterval: readDelay)
        }
        if failsReads || failingReads.contains(reads) { throw failure }
        let length = min(count, chunk, data.count - offset)
        guard length > 0 else { return 0 }
        data.withUnsafeBytes { buffer.copyMemory(from: $0.baseAddress! + offset, byteCount: length) }
        offset += length
        bytesRead += length
        return length
    }

    func seek(to offset: Int64) -> Bool {
        seeks += 1
        self.offset = Int(offset)
        return true
    }

    func close() {}
}

struct BlockCachedStreamTests {
    private func read(_ stream: BlockCachedStream, _ count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let read = bytes.withUnsafeMutableBytes { try? stream.read(into: $0.baseAddress!, count: count) }
        return Array(bytes.prefix(read ?? 0))
    }

    private func readAll(_ stream: BlockCachedStream, _ count: Int) -> [UInt8] {
        var result: [UInt8] = []
        while result.count < count {
            let part = read(stream, count - result.count)
            if part.isEmpty { break }
            result += part
        }
        return result
    }

    @Test func readsTheSameBytesAsTheSource() {
        let source = CountingSource(count: 1000)
        source.chunk = 7
        let stream = BlockCachedStream(source, blockSize: 64, blockCount: 2)
        #expect(readAll(stream, 5000) == source.data)
        #expect(read(stream, 10).isEmpty)
        #expect(source.seeks == 0)
    }

    @Test func alternatingRegionsCostOneReadPerBlock() {
        let source = CountingSource(count: 4096)
        let stream = BlockCachedStream(source, blockSize: 256, blockCount: 4)
        var low: Int64 = 0
        var high: Int64 = 3000
        for _ in 0..<50 {
            #expect(stream.seek(to: low))
            #expect(read(stream, 4) == Array(source.data[Int(low)..<Int(low) + 4]))
            low += 4
            #expect(stream.seek(to: high))
            #expect(read(stream, 4) == Array(source.data[Int(high)..<Int(high) + 4]))
            high += 4
        }
        // 200 bytes from each region: one block low, two high (3000 and 3072 onwards).
        #expect(source.bytesRead == 3 * 256)
        #expect(source.seeks <= 3)
    }

    @Test func returnsShortReadsAtBlockAndStreamEnds() {
        let source = CountingSource(count: 100)
        let stream = BlockCachedStream(source, blockSize: 64, blockCount: 2)
        #expect(stream.seek(to: 60))
        #expect(read(stream, 50).count == 4)
        #expect(read(stream, 50).count == 36)
        #expect(read(stream, 50).isEmpty)
        #expect(stream.seek(to: 500))
        #expect(read(stream, 50).isEmpty)
    }

    @Test func aFailedReadIsNotRememberedAsTheEnd() {
        let source = CountingSource(count: 100)
        let stream = BlockCachedStream(source, blockSize: 64, blockCount: 2)
        source.failsReads = true
        var byte: UInt8 = 0
        #expect(throws: MPVStreamError.interrupted) { try stream.read(into: &byte, count: 1) }
        source.failsReads = false
        #expect(read(stream, 4) == Array(source.data[0..<4]))
    }
}

/// Collects the statuses a stream tells, from whatever thread.
private final class StatusLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [MPVStreamStatus] = []

    var statuses: [MPVStreamStatus] { lock.withLock { entries } }

    func add(_ status: MPVStreamStatus) {
        lock.withLock { entries.append(status) }
    }
}

/// Hands a stream to another thread, as libmpv's `cancel_fn` does.
private final class Canceller: @unchecked Sendable {
    let stream: RetryingStream

    init(_ stream: RetryingStream) {
        self.stream = stream
    }

    func cancel() {
        stream.cancel()
    }
}

struct RetryingStreamTests {
    /// Waits short enough for a test, in a window that holds several.
    private static let quick = MPVStreamRetryPolicy(window: 5, firstDelay: 0.01, maxDelay: 0.02)

    private func stream(
        _ source: CountingSource, policy: MPVStreamRetryPolicy = quick, log: StatusLog = StatusLog()
    ) -> RetryingStream {
        RetryingStream(source, policy: policy, onStatus: log.add)
    }

    private func readAll(_ stream: RetryingStream, _ count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        var filled = 0
        while filled < count {
            let read = try bytes.withUnsafeMutableBytes { try stream.read(into: $0.baseAddress! + filled, count: count - filled) }
            if read == 0 { break }
            filled += read
        }
        return Array(bytes.prefix(filled))
    }

    @Test func aFailedReadIsRetriedWhereItStopped() throws {
        let source = CountingSource(count: 100)
        source.chunk = 10
        source.failingReads = [1, 4, 5]
        let log = StatusLog()
        let stream = stream(source, log: log)
        #expect(try readAll(stream, 100) == source.data)
        #expect(source.bytesRead == 100)
        #expect(log.statuses == [.reconnecting, .recovered, .reconnecting, .recovered])
    }

    @Test func anUnansweredReadIsTriedAgainWithoutAWord() throws {
        let source = CountingSource(count: 100)
        source.failingReads = [1]
        source.failure = .unanswered
        let log = StatusLog()
        let stream = stream(source, log: log)
        #expect(try readAll(stream, 100) == source.data)
        #expect(log.statuses.isEmpty)
        // A failure that follows it is told as any other.
        source.failingReads = [source.reads + 1]
        var byte: UInt8 = 0
        #expect(stream.seek(to: 0))
        source.failure = .interrupted
        #expect(try stream.read(into: &byte, count: 1) == 1)
        #expect(log.statuses == [.reconnecting, .recovered])
    }

    @Test func aSlowReadIsNotToldOf() throws {
        let source = CountingSource(count: 100)
        source.readDelay = 0.3
        let log = StatusLog()
        var byte: UInt8 = 0
        #expect(try stream(source, log: log).read(into: &byte, count: 1) == 1)
        #expect(log.statuses.isEmpty)
    }

    @Test func aSeekIsCarriedOutByTheNextRead() throws {
        let source = CountingSource(count: 100)
        let stream = stream(source)
        #expect(stream.seek(to: 40))
        #expect(source.seeks == 0)
        #expect(try readAll(stream, 4) == Array(source.data[40..<44]))
        #expect(source.seeks == 1)
    }

    @Test func retriesStopWhenTheWindowIsSpent() {
        let source = CountingSource(count: 100)
        source.failsReads = true
        let log = StatusLog()
        // Waits of 0.05 and 0.1 fit in 0.2 with what three attempts take; a third, 0.2, does not.
        let policy = MPVStreamRetryPolicy(window: 0.2, firstDelay: 0.05, maxDelay: 1)
        let stream = stream(source, policy: policy, log: log)
        var byte: UInt8 = 0
        #expect(throws: MPVStreamError.interrupted) { try stream.read(into: &byte, count: 1) }
        #expect(source.reads == 3)
        #expect(log.statuses == [.reconnecting, .lost(.interrupted)])
    }

    @Test func aStreamGivenUpIsReadAgainWhenAsked() throws {
        let source = CountingSource(count: 100)
        source.failsReads = true
        let log = StatusLog()
        let stream = stream(source, policy: MPVStreamRetryPolicy(window: 0, settle: 0), log: log)
        var byte: UInt8 = 0
        #expect(throws: MPVStreamError.interrupted) { try stream.read(into: &byte, count: 1) }
        source.failsReads = false
        #expect(try readAll(stream, 4) == Array(source.data[0..<4]))
        #expect(log.statuses == [.lost(.interrupted), .recovered])
    }

    @Test func readsRightAfterGivingUpFailWithoutTrying() throws {
        let source = CountingSource(count: 100)
        source.failsReads = true
        let log = StatusLog()
        let stream = stream(source, policy: MPVStreamRetryPolicy(window: 0, settle: 0.3), log: log)
        var byte: UInt8 = 0
        #expect(throws: MPVStreamError.interrupted) { try stream.read(into: &byte, count: 1) }
        // The source would answer now, but mpv's next reads belong to the one given up.
        source.failsReads = false
        #expect(throws: MPVStreamError.interrupted) { try stream.read(into: &byte, count: 1) }
        #expect(source.reads == 1)
        Thread.sleep(forTimeInterval: 0.4)
        #expect(try readAll(stream, 4) == Array(source.data[0..<4]))
        #expect(log.statuses == [.lost(.interrupted), .lost(.interrupted), .recovered])
    }

    @Test func aFailureThatWouldRepeatIsNotRetried() {
        let source = CountingSource(count: 100)
        source.failsReads = true
        source.failure = .unavailable(.notFound)
        let log = StatusLog()
        let stream = stream(source, log: log)
        var byte: UInt8 = 0
        #expect(throws: MPVStreamError.unavailable(.notFound)) { try stream.read(into: &byte, count: 1) }
        #expect(source.reads == 1)
        #expect(log.statuses == [.lost(.unavailable(.notFound))])
    }

    @Test func cancellingEndsTheRetries() {
        let source = CountingSource(count: 100)
        source.failsReads = true
        let log = StatusLog()
        // A first wait far longer than the test allows, so only the cancel can end it.
        let stream = stream(source, policy: MPVStreamRetryPolicy(window: 60, firstDelay: 30), log: log)
        let canceller = Canceller(stream)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { canceller.cancel() }
        var byte: UInt8 = 0
        let start = ContinuousClock.now
        #expect(throws: MPVStreamError.interrupted) { try stream.read(into: &byte, count: 1) }
        #expect(ContinuousClock.now - start < .seconds(5))
        // Nobody is told that a stream being closed gave up.
        #expect(log.statuses == [.reconnecting])
        source.failsReads = false
        #expect(throws: MPVStreamError.interrupted) { try stream.read(into: &byte, count: 1) }
    }
}
