import Foundation
import Libmpv

/// mpv with gpu-next drawing into the app's textures through the frame target interface.
final class MPVSource: @unchecked Sendable {
    private let handle: OpaquePointer
    private let onVideoSize: (Int, Int) -> Void
    private let lock = NSLock()
    private let destroyed = DispatchSemaphore(value: 0)
    private var isRunning = true

    /// - Parameter onVideoSize: called on the event thread with the size of the frame as
    ///   displayed, when it is known and whenever it changes.
    init?(url: String, textures: FrameTextures, options: [(String, String)] = [], onVideoSize: @escaping (Int, Int) -> Void) {
        guard let handle = mpv_create() else { return nil }
        self.handle = handle
        self.onVideoSize = onVideoSize
        let base = [
            ("vo", "gpu-next"), ("gpu-api", "vulkan"), ("gpu-context", "moltenvk-texture"),
            // No going on in software when the hardware decoder is lost: a large picture
            // does not fit in memory that way.
            ("hwdec", "videotoolbox"), ("vd-lavc-software-fallback", "no"), ("loop-file", "inf"), ("mute", "yes"),
            ("msg-level", "all=warn,vo=v,vd=v"),
        ]
        for (name, value) in base + options {
            let status = mpv_set_option_string(handle, name, value)
            if status < 0 { print("MagicWindow: option \(name)=\(value) refused, \(status)") }
        }
        mpv_request_log_messages(handle, "v")
        guard mpv_initialize(handle) >= 0 else {
            mpv_destroy(handle)
            return nil
        }
        // Before anything is loaded: a video output takes the target registered when it
        // starts.
        var target = textures.makeTarget()
        let status = mpv_set_frame_target(handle, &target)
        print("MagicWindow: mpv_set_frame_target \(status)")
        mpv_observe_property(handle, 1, "video-out-params", MPV_FORMAT_NODE)

        let thread = Thread { [self] in readEvents() }
        thread.name = "MPVSource events"
        thread.start()
        command(["loadfile", url])
    }

    /// Stops and waits until the player is gone.
    func stop() {
        lock.withLock { isRunning = false }
        command(["quit"])
        if destroyed.wait(timeout: .now() + 5) == .timedOut {
            print("MagicWindow: the player was not gone after 5 s")
        }
    }

    /// A command as typed into mpv's console, such as "seek 30" or "cycle pause".
    func run(_ command: String) {
        guard lock.withLock({ isRunning }) else { return }
        mpv_command_string(handle, command)
    }

    /// The target has textures now, or other ones, or one of them is free again.
    func targetChanged() {
        guard lock.withLock({ isRunning }) else { return }
        mpv_frame_target_changed(handle)
    }

    /// Properties worth seeing, in one line.
    func status() -> String {
        guard lock.withLock({ isRunning }) else { return "" }
        let names = ["video-params/w", "video-params/h", "video-params/gamma", "video-params/primaries",
                     "hwdec-current", "video-target-params/gamma", "video-target-params/primaries",
                     "video-target-params/sig-peak", "container-fps", "frame-drop-count",
                     "decoder-frame-drop-count", "time-pos", "pause"]
        return names.compactMap { name in
            guard let value = mpv_get_property_string(handle, name) else { return nil }
            defer { mpv_free(value) }
            return "\(name.replacingOccurrences(of: "video-", with: "")) \(String(cString: value))"
        }.joined(separator: ", ")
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
                print("MagicWindow: end of file, reason \(end.reason.rawValue), error \(end.error)")
            default:
                break
            }
        }
    }
}
