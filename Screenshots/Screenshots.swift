import XCTest

/// Walks the app through the screens the App Store pictures show and saves each as a PNG.
/// Run by a script that seeds the simulator with media first and says, through the
/// environment, where the pictures go and in which language.
final class Screenshots: XCTestCase {
    private var app: XCUIApplication!
    private let environment = ProcessInfo.processInfo.environment
    private var output: URL { URL(fileURLWithPath: environment["SHOTS_DIR"] ?? NSTemporaryDirectory()) }
    private var language: String { environment["SHOTS_LANGUAGE"] ?? "en" }
    /// An iPad, or a phone unfolded to a screen of nearly an iPad's shape: used on its side
    /// throughout, where a slab phone is held upright to browse and turned to watch.
    private var isWide: Bool {
        let bounds = UIScreen.main.bounds
        return UIDevice.current.userInterfaceIdiom == .pad || min(bounds.width, bounds.height) / max(bounds.width, bounds.height) > 0.6
    }

    /// The app's own words for what the test taps, by language.
    private static let words: [String: String] = [
        "Settings": "设置", "Playlist and Chapters": "播放列表和章节", "Adjustments": "调整",
        "Pause": "暂停", "Play": "播放", "Close": "关闭", "Shaders": "着色器", "Gestures": "手势",
        "Picture": "画面", "Subtitles": "字幕", "Audio": "音频",
    ]

    private func word(_ english: String) -> String {
        language == "en" ? english : Self.words[english] ?? english
    }

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language == "en" ? "en" : "zh-Hans"))", "-AppleLocale", language == "en" ? "en_US" : "zh_CN"]
    }

    private func save(_ name: String) {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let file = output.appendingPathComponent("\(name).png")
        if environment["SHOTS_HOST_CAPTURE"] != nil {
            // An unfolded phone shows the app on its second screen, which the test cannot
            // capture. The script that runs the test can: ask it, and wait for the picture.
            let request = output.appendingPathComponent("\(name).request")
            try? Data().write(to: request)
            for _ in 0..<150 where FileManager.default.fileExists(atPath: request.path) {
                usleep(200_000)
            }
        } else {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: file)
        }
        try? app.debugDescription.write(to: output.appendingPathComponent("\(name).txt"), atomically: true, encoding: .utf8)
    }

    /// The app's data container. A simulator shares the Mac's file system and keeps every
    /// app's container beside the test's own, so the test can edit the app's files as a
    /// user would through Settings. Found by the config file only this app has.
    private var container: URL? {
        let containers = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent()
        let all = (try? FileManager.default.contentsOfDirectory(at: containers, includingPropertiesForKeys: nil)) ?? []
        return all.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Documents/mpv/script-opts/yoru.conf").path) }
    }

    /// Sets which shaders the player starts with, as Settings would.
    private func setShaders(_ value: String) {
        guard let file = container?.appendingPathComponent("Documents/mpv/script-opts/yoru.conf"),
              let text = try? String(contentsOf: file, encoding: .utf8) else { return XCTFail("no config file") }
        let kept = text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("shaders=") && !$0.hasPrefix("shader-group=") }
        try? (kept.joined(separator: "\n") + "\nshaders=\(value)\n").write(to: file, atomically: false, encoding: .utf8)
    }

    /// Saves a WebDAV server on this Mac as one of the app's, as adding it by hand would.
    private func addServer() {
        guard let folder = container?.appendingPathComponent("Library/Application Support") else { return XCTFail("no container") }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = #"[{"id":"6F1E2B1C-58B7-4E0B-9C3F-2A1D5E7F8A90","kind":"webdav","name":"NAS","host":"http://127.0.0.1:8765","username":""}]"#
        XCTAssertNoThrow(try json.write(to: folder.appendingPathComponent("servers.json"), atomically: false, encoding: .utf8))
    }

    /// Where the player's controls are on an unfolded iPhone Duo, as shares of the screen.
    /// There the player's buttons are not in what a UI test can see, so they are tapped
    /// by position.
    private static let unfoldedControls: [String: CGVector] = [
        "Pause": CGVector(dx: 0.5, dy: 0.474),
        "Playlist and Chapters": CGVector(dx: 0.828, dy: 0.896),
        "Adjustments": CGVector(dx: 0.871, dy: 0.896),
    ]

    /// Taps one of the player's controls: by name where the test can see it, else by position.
    private func tapControl(_ name: String) {
        let button = app.buttons[word(name)].firstMatch
        if button.exists {
            button.tap()
        } else if let place = Self.unfoldedControls[name] {
            app.coordinate(withNormalizedOffset: place).tap()
        }
    }

    /// Brings the player's controls up and pauses, which keeps them up: playing, they
    /// leave after a few seconds, sooner than a picture of them can be relied on.
    /// Call right after opening a video, while the controls it opens with still show.
    private func showControls() {
        let button = app.buttons[word("Adjustments")].firstMatch
        // Where the controls can be seen, make sure of them; elsewhere trust that they are up.
        if button.exists || app.buttons[word("Close")].firstMatch.exists {
            for _ in 0..<3 where !button.exists {
                tapScreen()
                sleep(1)
            }
        }
        tapControl("Pause")
    }

    private func tapScreen() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
    }

    private let film = "Sintel (2010)"

    /// Opens a video of the library, scrolling to it if it is further down.
    private func play(_ title: String) {
        let cell = app.staticTexts[title].firstMatch
        // Clear of the search field that floats over the foot of the list.
        for _ in 0..<5 where !cell.exists || cell.frame.midY > app.frame.height * 0.6 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            sleep(1)
        }
        cell.tap()
        sleep(2)
    }

    /// Has the picture fill the screen as a pinch would, by how much of the way: a wide
    /// film on a phone or an iPad otherwise sits between black bars.
    private func setFill(_ amount: Double?) {
        guard let file = container?.appendingPathComponent("Documents/mpv/mpv.conf"),
              let text = try? String(contentsOf: file, encoding: .utf8) else { return XCTFail("no mpv.conf") }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix("panscan=") }.map(String.init)
        if let amount { lines.append("panscan=\(amount)") }
        try? lines.joined(separator: "\n").write(to: file, atomically: false, encoding: .utf8)
    }

    func testScreens() {
        XCUIDevice.shared.orientation = isWide ? .landscapeLeft : .portrait
        app.launch()
        sleep(6)
        setShaders("")
        setFill(isWide ? 0.6 : 1)
        save("library")

        app.buttons[word("Settings")].firstMatch.tap()
        sleep(2)
        save("settings")
        app.staticTexts[word("Gestures")].firstMatch.tap()
        sleep(1)
        save("gestures")
        app.terminate()

        addServer()
        app.launch()
        sleep(2)
        app.staticTexts["NAS"].firstMatch.tap()
        sleep(8)
        save("server")
        app.terminate()

        // The player, with its controls up over an early frame, then alone with a subtitle.
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        sleep(3)
        play(film)
        showControls()
        save("player")
        tapControl("Adjustments")
        sleep(2)
        save("adjustments")
        let picture = app.buttons[word("Picture")].firstMatch
        if picture.exists {
            picture.tap()
            sleep(1)
            save("adjustments-picture")
        }
        app.terminate()

        // Another film, for the variety of it.
        app.launch()
        sleep(3)
        play("Big Buck Bunny")
        save("player-bunny")
        app.terminate()

        app.launch()
        sleep(3)
        play(film)
        showControls()
        tapControl("Playlist and Chapters")
        sleep(2)
        save("contents")
        app.terminate()

        for (name, shader) in [("subtitles", ""), ("shader-crt", "CRT Television.glsl"), ("shader-vhs", "VHS Tape.glsl"), ("shader-handheld", "Handheld Console.glsl")] {
            setShaders(shader)
            app.launch()
            sleep(3)
            play(film)
            // Until the line of dialogue is up; the controls have gone by then.
            sleep(4)
            save(name)
            app.terminate()
        }
        setShaders("")
        setFill(nil)
    }

    /// The iPhone Duo half-folded, standing on a table: the picture above the fold, the
    /// controls below, where they stay. The fold is set by hand in Device Hub before this runs.
    func testHalfFolded() {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        sleep(4)
        setShaders("")
        setFill(nil)
        play(film)
        save("half-player")
        // By now the line of dialogue is up.
        sleep(2)
        save("half-subtitles")
        tapControl("Pause")
        tapControl("Adjustments")
        sleep(2)
        save("half-adjustments")
        let picture = app.buttons[word("Picture")].firstMatch
        if picture.exists {
            picture.tap()
            sleep(1)
            save("half-adjustments-picture")
        }
        app.terminate()

        app.launch()
        sleep(3)
        play(film)
        sleep(3)
        tapControl("Pause")
        tapControl("Playlist and Chapters")
        sleep(2)
        save("half-contents")
        app.terminate()
    }

    /// The iPhone Duo closed, on its cover screen: a phone like any other, held upright.
    /// Closed by hand in Device Hub before this runs.
    func testFolded() {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        sleep(5)
        setShaders("")
        setFill(nil)
        save("folded-library")
        play(film)
        showControls()
        save("folded-player")
        app.terminate()

        app.launch()
        sleep(3)
        play(film)
        sleep(5)
        save("folded-subtitles")
        app.terminate()
    }
}
