import Foundation
import os

/// Unified logging categories. Streamed by `ios-run` / Console.app under subsystem `com.hankunyu.Yoru`.
enum Log {
    static let app = Logger(subsystem: "com.hankunyu.Yoru", category: "app")
    static let mpv = Logger(subsystem: "com.hankunyu.Yoru", category: "mpv")
    static let player = Logger(subsystem: "com.hankunyu.Yoru", category: "player")

    /// A step in keeping the app's scenes in step with the playback. What went wrong
    /// there is only seen on a device, where neither the unified log nor the app's
    /// output can be read as it happens (`devicectl --console` gets the output in
    /// blocks, long after): so debug builds also keep the steps of this run in
    /// `scene.log`, beside mpv's log.
    static func scene(_ text: String) {
        app.info("\(text, privacy: .public)")
        #if DEBUG
        sceneFile?.write(Data("\(Date.now.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(2)))) \(text)\n".utf8))
        #endif
    }

    #if DEBUG
    private static let sceneFile: FileHandle? = {
        let url = ConfigDirectory.url.appending(path: "scene.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return FileHandle(forWritingAtPath: url.path)
    }()
    #endif
}
