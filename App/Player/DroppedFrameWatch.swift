import Foundation

/// Tells when a video is not keeping up, from mpv's count of the frames it dropped. Says
/// so once for a file: what is done about it is decided once, not turned up and down
/// while the file plays.
struct DroppedFrameWatch {
    /// This many frames dropped within this many seconds is not keeping up.
    static let threshold = 12
    static let window = 4.0
    /// After a seek or a start frames are dropped that say nothing about the speed.
    static let grace = 2.0

    private var samples: [(time: Double, total: Int)] = []
    private var quietUntil = 0.0
    private(set) var hasTripped = false

    /// Another file: its frames are judged afresh.
    mutating func reset(at time: Double) {
        hasTripped = false
        settle(at: time)
    }

    /// Playback started over at another place.
    mutating func settle(at time: Double) {
        samples = []
        quietUntil = time + Self.grace
    }

    /// Takes the count of dropped frames so far; true the one time the file is found not
    /// to keep up.
    mutating func record(total: Int, at time: Double) -> Bool {
        guard time >= quietUntil, !hasTripped else {
            samples = [(time, total)]
            return false
        }
        samples.append((time, total))
        // The newest sample at or before the window's start is what the rest is held against.
        while samples.count > 1, samples[1].time <= time - Self.window {
            samples.removeFirst()
        }
        guard let first = samples.first, time - first.time <= Self.window * 2,
              total - first.total >= Self.threshold else { return false }
        hasTripped = true
        return true
    }
}
