import Foundation
import Libmpv
import Metal
import QuartzCore
import RealityKit

/// What mpv draws to: the drawable queue behind the fork's frame target interface
/// (`mpv/frame_target.h`). mpv calls in from its video output thread.
final class FrameTargetHost: @unchecked Sendable {
    private let format: mpv_frame_target_format
    private let transfer: mpv_frame_target_transfer
    private let headroom: Float
    private let lock = NSLock()
    // -- protected by lock
    private var drawables: TextureResource.DrawableQueue?
    private var width = 0, height = 0
    /// 0 until there is a queue: the target then describes itself as not ready.
    private var generation: UInt64 = 0
    private var drawable: TextureResource.Drawable?
    private var token: UInt64 = 0
    private var acquiredAt = 0.0
    private var presented = 0, timeouts = 0, failures = 0
    private var acquireTotal = 0.0, renderTotal = 0.0
    private var windowStart = CACurrentMediaTime()

    init(format: mpv_frame_target_format, transfer: mpv_frame_target_transfer, headroom: Float) {
        self.format = format
        self.transfer = transfer
        self.headroom = headroom
    }

    /// Gives the target its textures, or new ones of another size. mpv learns of it
    /// through `mpv_frame_target_changed`.
    func configure(drawables: TextureResource.DrawableQueue, width: Int, height: Int) {
        drawables.allowsNextDrawableTimeout = true
        lock.withLock {
            self.drawables = drawables
            self.width = width
            self.height = height
            generation += 1
        }
    }

    /// The struct for `mpv_set_frame_target`. mpv keeps the host alive until it calls
    /// `release`, which can be after the player was told to stop.
    func makeTarget() -> mpv_frame_target {
        mpv_frame_target(
            ctx: Unmanaged.passRetained(self).toOpaque(),
            describe: { context, description in
                Unmanaged<FrameTargetHost>.fromOpaque(context!).takeUnretainedValue().describe(&description!.pointee)
            },
            acquire: { context, generation, texture, token in
                Unmanaged<FrameTargetHost>.fromOpaque(context!).takeUnretainedValue()
                    .acquire(generation: generation, texture: texture!, token: token!)
            },
            complete: { context, token, presented in
                Unmanaged<FrameTargetHost>.fromOpaque(context!).takeUnretainedValue()
                    .complete(token: token, isPresented: presented != 0)
            },
            release: { context in
                print("TextureProbe: frame target released")
                Unmanaged<FrameTargetHost>.fromOpaque(context!).release()
            }
        )
    }

    private func describe(_ result: inout mpv_frame_target_desc) {
        lock.withLock {
            result.width = Int32(width)
            result.height = Int32(height)
            result.generation = generation
        }
        result.format = format
        result.transfer = transfer
        result.headroom = headroom
    }

    private func acquire(
        generation: UInt64, texture: UnsafeMutablePointer<UnsafeMutableRawPointer?>, token: UnsafeMutablePointer<UInt64>
    ) -> mpv_frame_target_status {
        let start = CACurrentMediaTime()
        let (queue, current) = lock.withLock { (drawables, self.generation) }
        guard let queue else { return MPV_FRAME_TARGET_UNAVAILABLE }
        guard generation == current else { return MPV_FRAME_TARGET_RECONFIGURE }
        // Outside the lock: this can wait.
        guard let next = try? queue.nextDrawable() else {
            lock.withLock { timeouts += 1 }
            return MPV_FRAME_TARGET_UNAVAILABLE
        }
        let isCurrent = lock.withLock {
            guard self.generation == current else { return false }
            drawable = next
            self.token += 1
            token.pointee = self.token
            acquiredAt = CACurrentMediaTime()
            acquireTotal += acquiredAt - start
            return true
        }
        // The queue was replaced meanwhile; its drawable goes with it.
        guard isCurrent else { return MPV_FRAME_TARGET_RECONFIGURE }
        texture.pointee = Unmanaged.passUnretained(next.texture as AnyObject).toOpaque()
        return MPV_FRAME_TARGET_OK
    }

    private func complete(token: UInt64, isPresented: Bool) {
        let finished: TextureResource.Drawable? = lock.withLock {
            guard token == self.token, let drawable else { return nil }
            self.drawable = nil
            if isPresented {
                presented += 1
                renderTotal += CACurrentMediaTime() - acquiredAt
            } else {
                failures += 1
            }
            return drawable
        }
        // There is no way to give a drawable back but to present it, drawn or not.
        finished?.present()
    }

    /// What happened since the last call.
    func takeStats() -> PatternRenderer.Stats {
        lock.withLock {
            let now = CACurrentMediaTime()
            let elapsed = max(now - windowStart, 0.001)
            let stats = PatternRenderer.Stats(
                presentedPerSecond: Double(presented) / elapsed,
                timeoutsPerSecond: Double(timeouts) / elapsed,
                acquireMilliseconds: presented > 0 ? acquireTotal / Double(presented) * 1000 : 0,
                renderMilliseconds: presented > 0 ? renderTotal / Double(presented) * 1000 : 0,
                failuresPerSecond: Double(failures) / elapsed
            )
            presented = 0; timeouts = 0; failures = 0; acquireTotal = 0; renderTotal = 0
            windowStart = now
            return stats
        }
    }
}

/// mpv with gpu-next drawing into the drawable queue through the frame target interface.
final class MPVSource: @unchecked Sendable {
    private let handle: OpaquePointer
    private let host: FrameTargetHost
    private let onVideoSize: @Sendable (Int, Int) -> Void
    private let lock = NSLock()
    private let destroyed = DispatchSemaphore(value: 0)
    private var isRunning = true

    /// - Parameter onVideoSize: called on the event thread with the size of the frame as
    ///   displayed (cropped, pixel aspect applied, turned), when it is known and whenever
    ///   it changes.
    init?(
        url: String, host: FrameTargetHost, extraOptions: [(String, String)] = [],
        onVideoSize: @escaping @Sendable (Int, Int) -> Void
    ) {
        guard let handle = mpv_create() else { return nil }
        self.handle = handle
        self.host = host
        self.onVideoSize = onVideoSize
        let options = [
            ("vo", "gpu-next"), ("gpu-api", "vulkan"), ("gpu-context", "moltenvk-texture"),
            ("hwdec", "videotoolbox"), ("video-sync", "audio"), ("loop-file", "inf"),
            ("subs-fallback", "yes"), ("msg-level", "all=warn,vo=v,vd=v"),
        ]
        for (name, value) in options + extraOptions {
            mpv_set_option_string(handle, name, value)
        }
        mpv_request_log_messages(handle, "v")
        guard mpv_initialize(handle) >= 0 else {
            mpv_destroy(handle)
            return nil
        }
        var target = host.makeTarget()
        mpv_set_frame_target(handle, &target)
        // What reaches the video output: after the filters, with crop and pixel aspect.
        mpv_observe_property(handle, 1, "video-out-params", MPV_FORMAT_NODE)

        let thread = Thread { [self] in readEvents() }
        thread.name = "MPVSource events"
        thread.start()

        command(["loadfile", url])
    }

    /// Stops and waits until the player is gone. Its decoder and its hold on the target's
    /// textures are gigabytes at the largest sizes: a next player started while this one
    /// is still being taken down has both to pay for, and the app can be killed for it.
    func stop() {
        lock.withLock { isRunning = false }
        // The event thread destroys the player when it sees the shutdown.
        command(["quit"])
        if destroyed.wait(timeout: .now() + 5) == .timedOut {
            print("TextureProbe: the player was not gone after 5 s")
        }
    }

    /// A command as typed into mpv's console, such as "seek 30" or "cycle pause".
    func run(_ command: String) {
        guard lock.withLock({ isRunning }) else { return }
        mpv_command_string(handle, command)
    }

    /// The host has textures now, or other ones.
    func targetChanged() {
        guard lock.withLock({ isRunning }) else { return }
        mpv_frame_target_changed(handle)
    }

    func takeStats() -> PatternRenderer.Stats {
        var stats = host.takeStats()
        guard lock.withLock({ isRunning }) else { return stats }
        let names = ["video-params/w", "video-params/h", "video-params/gamma", "hwdec-current",
                     "video-target-params/gamma", "video-target-params/sig-peak",
                     "frame-drop-count", "decoder-frame-drop-count", "avsync", "time-pos", "pause"]
        stats.writerStatus = names.compactMap { name in
            guard let value = mpv_get_property_string(handle, name) else { return nil }
            defer { mpv_free(value) }
            return "\(name.split(separator: "/").last ?? "") \(String(cString: value))"
        }.joined(separator: ", ")
        return stats
    }

    private func command(_ arguments: [String]) {
        var pointers: [UnsafePointer<CChar>?] = arguments.map { UnsafePointer(strdup($0)) }
        pointers.append(nil)
        mpv_command_async(handle, 0, &pointers)
        for pointer in pointers { free(UnsafeMutablePointer(mutating: pointer)) }
    }

    private func readEvents() {
        while true {
            guard let event = mpv_wait_event(handle, -1)?.pointee else { continue }
            switch event.event_id {
            case MPV_EVENT_SHUTDOWN:
                mpv_terminate_destroy(handle)
                destroyed.signal()
                return
            case MPV_EVENT_LOG_MESSAGE:
                let message = event.data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
                print("mpv [\(String(cString: message.prefix!))] \(String(cString: message.level!)): \(String(cString: message.text!))", terminator: "")
            case MPV_EVENT_PROPERTY_CHANGE:
                let property = event.data.assumingMemoryBound(to: mpv_event_property.self).pointee
                guard property.format == MPV_FORMAT_NODE, let data = property.data else { break }
                let node = data.assumingMemoryBound(to: mpv_node.self).pointee
                guard node.format == MPV_FORMAT_NODE_MAP, let list = node.u.list?.pointee else { break }
                // One snapshot of the parameters, not fields read at different moments.
                var values: [String: Int] = [:]
                for index in 0..<Int(list.num) {
                    guard let key = list.keys[index], list.values[index].format == MPV_FORMAT_INT64 else { continue }
                    values[String(cString: key)] = Int(list.values[index].u.int64)
                }
                guard let width = values["dw"], let height = values["dh"], width > 0, height > 0 else { break }
                let isTurned = (values["rotate"] ?? 0) % 180 != 0
                onVideoSize(isTurned ? height : width, isTurned ? width : height)
            case MPV_EVENT_END_FILE:
                let end = event.data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                print("mpv end of file, reason \(end.reason.rawValue), error \(end.error)")
            default:
                break
            }
        }
    }
}
