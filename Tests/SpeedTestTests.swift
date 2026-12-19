import Foundation
import Testing
@testable import Yoru

/// A clock that moves only when told to.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval = 100

    var now: TimeInterval { lock.withLock { time } }

    func advance(by interval: TimeInterval) {
        lock.withLock { time += interval }
    }
}

/// A file of zeros whose reads take time on a `TestClock`.
private final class TimedSource: MPVStreamSource, @unchecked Sendable {
    let clock: TestClock
    let length: Int64
    var offset: Int64 = 0
    /// How long a read takes when nothing else is set for it.
    var readTime: TimeInterval = 0.5
    /// How long the first read after each seek takes, in the order of the seeks.
    var timesAfterSeek: [TimeInterval] = []
    private var isAfterSeek = false
    var reads = 0
    /// Calls to `read`, counted from 1, that fail, and with what.
    var failures: [Int: MPVStreamError] = [:]
    var seeks: [Int64] = []
    var isClosed = false

    init(clock: TestClock, length: Int64) {
        self.clock = clock
        self.length = length
    }

    var size: Int64? { length }

    func read(into buffer: UnsafeMutableRawPointer, count: Int) throws(MPVStreamError) -> Int {
        reads += 1
        if let failure = failures[reads] { throw failure }
        if isAfterSeek, !timesAfterSeek.isEmpty {
            clock.advance(by: timesAfterSeek.removeFirst())
        } else {
            clock.advance(by: readTime)
        }
        isAfterSeek = false
        let read = Int(min(Int64(count), length - offset))
        offset += Int64(read)
        return max(read, 0)
    }

    func seek(to offset: Int64) -> Bool {
        seeks.append(offset)
        self.offset = offset
        isAfterSeek = true
        return true
    }

    func close() {
        isClosed = true
    }
}

struct SpeedTestTests {
    private let clock = TestClock()
    private let mebibyte: Int64 = 1 << 20

    private func test(
        _ source: TimedSource, limits: SpeedTest.Limits = SpeedTest.Limits(), openTime: TimeInterval = 0.3
    ) -> SpeedTest {
        let clock = clock
        return SpeedTest(limits: limits, now: { clock.now }) {
            clock.advance(by: openTime)
            return source
        }
    }

    @Test func readsUntilTheTimeIsUp() throws {
        let source = TimedSource(clock: clock, length: 1000 * mebibyte)
        let result = try test(source).run { _ in }
        #expect(result.stage == .done)
        #expect(abs((result.openTime ?? 0) - 0.3) < 0.001)
        // A mebibyte every half second, for ten seconds.
        #expect(result.bytesRead == 20 * mebibyte)
        #expect(abs(result.readTime - 10) < 0.001)
        #expect(abs(result.speed - Double(2 * mebibyte)) < 1)
        #expect(source.isClosed)
    }

    @Test func readsNoMoreThanTheAmount() throws {
        let source = TimedSource(clock: clock, length: 1000 * mebibyte)
        source.readTime = 0.01
        var limits = SpeedTest.Limits()
        limits.bytes = 8 * mebibyte
        let result = try test(source, limits: limits).run { _ in }
        #expect(result.bytesRead == 8 * mebibyte)
    }

    @Test func aFileThatEndsEarlyIsMeasuredAsFarAsItGoes() throws {
        let source = TimedSource(clock: clock, length: 3 * mebibyte)
        let result = try test(source).run { _ in }
        #expect(result.bytesRead == 3 * mebibyte)
        #expect(abs(result.readTime - 1.5) < 0.001)
        #expect(result.jumpTime != nil)
    }

    @Test func theWaitAfterAJumpIsTheMedian() throws {
        let source = TimedSource(clock: clock, length: 1000 * mebibyte)
        source.timesAfterSeek = [0.1, 0.9, 0.2, 0.3, 0.25]
        let result = try test(source).run { _ in }
        #expect(abs((result.jumpTime ?? 0) - 0.25) < 0.001)
        // Five places, all inside the file and no two the same.
        #expect(source.seeks.count == 5)
        #expect(Set(source.seeks).count == 5)
        #expect(source.seeks.allSatisfy { $0 >= 0 && $0 < source.length })
    }

    @Test func tellsOfEachStageInOrder() throws {
        let source = TimedSource(clock: clock, length: 1000 * mebibyte)
        var stages: [SpeedTest.Measurement.Stage] = []
        var speeds: [Double] = []
        _ = try test(source).run { measurement in
            if stages.last != measurement.stage {
                stages.append(measurement.stage)
            }
            if measurement.stage == .reading, measurement.recentSpeed > 0 {
                speeds.append(measurement.recentSpeed)
            }
        }
        #expect(stages == [.opening, .reading, .jumping, .done])
        #expect(!speeds.isEmpty)
        #expect(speeds.allSatisfy { abs($0 - Double(2 * mebibyte)) < 1 })
    }

    @Test func aReadGivenUpEarlyIsAskedAgain() throws {
        let source = TimedSource(clock: clock, length: 1000 * mebibyte)
        source.failures = [3: .unanswered]
        let result = try test(source).run { _ in }
        #expect(result.bytesRead == 20 * mebibyte)
        // Asked again where it stood.
        #expect(source.seeks.first == 2 * mebibyte)
    }

    @Test func aReadThatFailsEndsTheTest() {
        let source = TimedSource(clock: clock, length: 1000 * mebibyte)
        source.failures = [3: .interrupted]
        #expect(throws: MPVStreamError.interrupted) { _ = try test(source).run { _ in } }
        #expect(source.isClosed)

        // And one never answered is not asked for ever.
        let silent = TimedSource(clock: clock, length: 1000 * mebibyte)
        silent.failures = [3: .unanswered, 4: .unanswered, 5: .unanswered]
        #expect(throws: MPVStreamError.unanswered) { _ = try test(silent).run { _ in } }
    }

    @Test func whatOpeningThrowsIsThrown() {
        let test = SpeedTest { throw SMBError(code: EACCES) }
        #expect(throws: SMBError.self) { _ = try test.run { _ in } }
    }

    @Test func aCancelledTestStops() {
        let source = TimedSource(clock: clock, length: 1000 * mebibyte)
        let test = test(source)
        #expect(throws: CancellationError.self) {
            _ = try test.run { measurement in
                if measurement.bytesRead >= 4 * mebibyte {
                    test.cancel()
                }
            }
        }
        #expect(source.offset < 8 * mebibyte)
        #expect(source.isClosed)
    }

    @Test func writesRatesAndTimes() {
        #expect(SpeedTestView.time(0.0384) == "38 ms")
        #expect(SpeedTestView.time(2.5) == "2.50 s")
        #expect(SpeedTestView.speed(Double(50 << 20)).hasSuffix("· 419 Mbps"))
        #expect(SpeedTestView.speed(1_000_000).hasSuffix("· 8.0 Mbps"))
    }
}
