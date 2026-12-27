import os

/// Unified logging categories. Streamed by `ios-run` / Console.app under subsystem `com.hankunyu.Yoru`.
enum Log {
    static let app = Logger(subsystem: "com.hankunyu.Yoru", category: "app")
    static let mpv = Logger(subsystem: "com.hankunyu.Yoru", category: "mpv")
    static let player = Logger(subsystem: "com.hankunyu.Yoru", category: "player")

    /// A step in keeping the app's scenes in step with the playback. What went wrong
    /// there is only seen on a device, where the unified log is out of reach of
    /// `devicectl --console`: so it is printed too while debugging.
    static func scene(_ text: String) {
        app.info("\(text, privacy: .public)")
        #if DEBUG
        print("[scene] \(text)")
        #endif
    }
}
