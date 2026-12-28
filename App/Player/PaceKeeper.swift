import Foundation
import QuartzCore

/// Keeps a video that drops frames playing at its rate: it is played with cheaper
/// processing, and with the decoder leaving out frames when it is behind (the
/// `yoru-fast` profile of `Quality.conf`), before anything is done to its size. On the headset an 8192×8192 video was measured to reach its full rate that
/// way, and not by drawing it smaller with the default scaler.
///
/// Decided once for a file, and taken back when the next one starts.
@MainActor
final class PaceKeeper {
    private static let counters = ["frame-drop-count", "decoder-frame-drop-count"]

    /// What mpv is started with for the profile to be there.
    static var options: [(name: String, value: String)] {
        Bundle.main.path(forResource: "Quality", ofType: "conf").map { [("include", $0)] } ?? []
    }

    private var counts: [String: Int] = [:]
    private var watch = DroppedFrameWatch()
    private(set) var playsFast = false

    /// For the diagnostics.
    var report: String { playsFast ? "processing: FAST settings (frames were dropped)" : "processing: usual settings" }

    /// A new player: its dropped frames are counted from here.
    func attach(to player: MPVPlayer) {
        counts = [:]
        watch.reset(at: CACurrentMediaTime())
        playsFast = false
        for counter in Self.counters {
            player.observe(counter, format: .int)
        }
    }

    /// Takes the events that are counts of dropped frames, and says so.
    func handle(_ event: MPVEvent, of player: MPVPlayer?) -> Bool {
        switch event {
        case .propertyChanged(let name, let value) where Self.counters.contains(name):
            counts[name] = value.intValue ?? 0
            if watch.record(total: counts.values.reduce(0, +), at: CACurrentMediaTime()), !playsFast, let player {
                playsFast = true
                player.command("apply-profile", "yoru-fast")
                Log.player.info("Frames are being dropped: playing this file with the fast settings")
            }
            return true
        case .playbackRestart:
            // After a seek or a start frames are dropped that say nothing about the speed.
            watch.settle(at: CACurrentMediaTime())
            return false
        default:
            return false
        }
    }

    /// Another file is loaded into the same player: judged afresh, with the usual
    /// settings.
    func fileChanged(in player: MPVPlayer?) {
        watch.reset(at: CACurrentMediaTime())
        if playsFast {
            player?.command("apply-profile", "yoru-fast", "restore")
            playsFast = false
        }
    }
}
