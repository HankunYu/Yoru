import Foundation
import QuartzCore

/// What mpv draws to.
enum MPVVideoOutput {
    /// A Metal layer, presented to through a swapchain (`gpu-context=moltenvk`).
    case layer(CAMetalLayer)
    /// Textures the app hands out one frame at a time (`gpu-context=moltenvk-texture`).
    case textures(any FrameTarget)
}

/// Where a playback stood, so that another mpv can take it up: what is not kept in the
/// file's saved position, or is not kept at all when resuming is turned off.
struct PlaybackSnapshot {
    var position: Double
    var isPaused: Bool
    var speed: Double
    /// Track numbers as mpv takes them, "no" for none; nil before the tracks are known.
    var audioTrack: String?
    var subtitleTrack: String?

    /// Options for the one file the snapshot was taken of.
    var fileOptions: [String] {
        var options = [String(format: "start=%.3f", position), "pause=\(isPaused ? "yes" : "no")"]
        if let audioTrack { options.append("aid=\(audioTrack)") }
        if let subtitleTrack { options.append("sid=\(subtitleTrack)") }
        return options
    }
}

/// One playback: the mpv instance, the file it plays and the folder it moves through,
/// the model the controls read, and what is saved of it. It knows no view: whatever shows
/// the picture gives it an output to start with and may come and go around it.
@MainActor
final class PlayerSession {
    let model = PlayerModel()
    // The file being played; replaced when moving through the folder.
    private(set) var target: PlaybackTarget
    private(set) var player: MPVPlayer?

    /// Sees every event before the session does; returns whether it dealt with it.
    var interceptEvent: ((MPVEvent) -> Bool)?
    /// Asked before the session moves to another file of the folder; says whether it
    /// took the move over. If it did the session loads nothing into its own player:
    /// whoever holds the session ends it and starts another with the file.
    var onTargetRequest: ((PlaybackTarget) -> Bool)?

    private let endAction = YoruOptions.load().endAction
    // The app saves positions on its own schedule too, and must not when resuming is off.
    private let resumesPlayback = PlayerOptions.load().resumesPlayback
    private var eventTask: Task<Void, Never>?
    private var resumeSaveTask: Task<Void, Never>?
    private var nowPlaying: NowPlayingSession?

    init(target: PlaybackTarget, onClose: @escaping () -> Void) {
        self.target = target
        model.onClose = onClose
        MediaPreviewStore.shared.suspend()
    }

    deinit {
        MediaPreviewStore.shared.resume()
    }

    /// The options every output starts mpv with; the output adds its own.
    private static var commonOptions: [(name: String, value: String)] {
        var options: [(name: String, value: String)] = [
            ("vo", "gpu-next"),
            ("gpu-api", "vulkan"),
            ("hwdec", "videotoolbox"),
            ("keep-open", "yes"),
            // Its hook runs youtube-dl, and iOS lets an app start no other process: all it
            // adds is errors and a delay to an address that fails to open.
            ("ytdl", "no"),
            // Without this mpv's audio output asks to mix with other apps, and an app
            // that mixes never becomes the system's "now playing" app: nothing shows on
            // the lock screen or in Control Center, and remote controls do nothing.
            ("audio-exclusive", "yes"),
            // Headroom for the adjustments panel's volume boost.
            ("volume-max", "200"),
            ("save-position-on-quit", "yes"),
            ("input-default-bindings", "yes"),
            ("watch-later-dir", ConfigDirectory.url.appending(path: "watch_later").path),
            // FFmpeg's TLS (GnuTLS) finds no trust store in the sandbox, so MPVKit turns
            // verification off by default; it is turned back on against Mozilla's CA list,
            // bundled. mpv.conf is read after these, so `tls-verify=no` there still works
            // for a server with a certificate of its own making.
            ("tls-verify", "yes"),
            ("tls-ca-file", Bundle.main.path(forResource: "cacert", ofType: "pem") ?? ""),
            // Lets WatchHistory map saved positions back to files.
            ("write-filename-in-watch-later-config", "yes"),
            // What is remembered per file: the position (`start` has to be listed, it is
            // not implied), the chosen tracks and their timing. Narrower than mpv's default
            // list, which would also bring back the speed and the zoom, and `vid`, which
            // the app turns off in the background.
            ("watch-later-options", "start,aid,sid,sub-visibility,sub-delay,audio-delay"),
            // A track picked by number means nothing in the next file, and its timing and
            // loop points belong to this one. Speed and picture adjustments carry over.
            ("reset-on-next-file", "aid,sid,secondary-sid,sub-visibility,sub-delay,audio-delay,ab-loop-a,ab-loop-b"),
            // Default and fallback subtitle font; see ConfigDirectory for why it is bundled.
            ("sub-font", "Noto Sans CJK SC"),
            ("osd-font", "Noto Sans CJK SC"),
        ]
        #if DEBUG
        options.append(("log-file", ConfigDirectory.url.appending(path: "mpv.log").path))
        #endif
        return options
    }

    /// Starts mpv on `output` and loads the target.
    ///
    /// - Parameters:
    ///   - options: What this output needs on top of the common options.
    ///   - prepare: Called with the new player before anything is loaded into it.
    ///   - snapshot: Where an earlier mpv left this same file, to go on from there.
    func start(
        output: MPVVideoOutput, options: [(name: String, value: String)],
        resuming snapshot: PlaybackSnapshot? = nil,
        prepare: (MPVPlayer) -> Void = { _ in }
    ) {
        guard player == nil else { return }
        do {
            let player = try MPVPlayer(
                output: output,
                configDirectory: ConfigDirectory.url,
                options: Self.commonOptions + options,
                streamProtocols: MediaSources.streamProtocols
            )
            self.player = player
            if let snapshot {
                player.setProperty("speed", String(snapshot.speed))
            }
            prepare(player)
            model.attach(player)
            model.onStep = { [weak self] offset in self?.step(offset) }
            model.onSelectPlaylistEntry = { [weak self] index in self?.play(at: index) }
            model.onReachedEnd = { [weak self] in self?.playbackReachedEnd() }
            model.onInterrupted = { [weak self] in self?.saveResumePosition() }
            model.onReload = { [weak self] in
                guard let self else { return }
                load(target)
            }
            nowPlaying = NowPlayingSession(model: model)
            startSavingResumePosition()
            eventTask = Task { [weak self] in
                for await event in player.events {
                    self?.handle(event)
                }
            }
            load(target, resuming: snapshot)
        } catch {
            Log.player.error("Starting mpv failed: \(error.description, privacy: .public)")
            model.report(error: error.description)
        }
    }

    /// Ends the playback: saves where it was and shuts mpv down. `completion` runs once
    /// mpv is gone, with everything it held given back.
    func stop(completion: (@MainActor @Sendable () -> Void)? = nil) {
        eventTask?.cancel()
        eventTask = nil
        nowPlaying?.invalidate()
        nowPlaying = nil
        model.detach()
        resumeSaveTask?.cancel()
        resumeSaveTask = nil
        forgetOrSaveResumePosition(isQuitting: true)
        guard let player else {
            completion?()
            return
        }
        self.player = nil
        player.destroy {
            Task { @MainActor in
                WatchHistory.shared.reload()
                completion?()
            }
        }
    }

    /// Makes `target` the file the next player starts with. Only between players: one
    /// that runs is given another file by the model's own moves through the folder.
    func retarget(_ target: PlaybackTarget) {
        guard player == nil else { return }
        self.target = target
    }

    /// Where the playback stands now; nil while nothing is loaded.
    func snapshot() -> PlaybackSnapshot? {
        guard player != nil, !model.isIdle else { return nil }
        func selected(_ tracks: [MediaTrack]) -> String? {
            guard !model.tracks.isEmpty else { return nil }
            return tracks.first(where: \.isSelected).map { String($0.id) } ?? "no"
        }
        return PlaybackSnapshot(
            position: model.position, isPaused: model.isPaused, speed: model.speed,
            audioTrack: selected(model.audioTracks), subtitleTrack: selected(model.subtitleTracks)
        )
    }

    /// Opens `target` in the running player, replacing whatever is playing.
    private func load(_ target: PlaybackTarget, resuming snapshot: PlaybackSnapshot? = nil) {
        guard let player else { return }
        self.target = target
        let index = target.queue?.index(of: target)
        model.hasPrevious = index.map { $0 > 0 } ?? false
        model.hasNext = index.map { $0 + 1 < (target.queue?.items.count ?? 0) } ?? false
        let items = target.queue?.items ?? []
        model.playlist = items.count > 1 ? items.enumerated().map { PlaylistEntry(id: $0, title: $1.title) } : []
        model.playlistIndex = index
        // Whatever thumbnail the browser already has serves as the lock screen artwork.
        // Looked up without generating: generation is suspended during playback.
        model.artwork = nil
        if let item = index.map({ items[$0] }) {
            Task { [weak self] in
                let image = await MediaPreviewStore.shared.existingPreview(for: item)?.image
                // The player may have moved on to another file meanwhile.
                if self?.target.itemURL == item.url {
                    self?.model.artwork = image
                }
            }
        }
        model.initialSubtitleChoice = target.initialSubtitleChoice
        model.discLanguages = (target.audioLanguages, target.subtitleLanguages)
        model.awaitsDiscTrackChoice = target.isOwnPlaylist && !WatchHistory.shared.hasEntry(forLocation: target.location)
        let scheme = URL(string: target.location)?.scheme
        model.beginLoading(isServedByApp: scheme.map { MediaSources.streamProtocols.keys.contains($0) } ?? false)

        // Given up front rather than added once the file is loaded, so they take part in
        // mpv's track selection, and a remembered `sid` can point at one of them.
        player.command("change-list", "sub-files", "clr", "")
        for subtitle in target.externalSubtitles {
            player.command("change-list", "sub-files", "append", subtitle)
        }
        // Options for this file alone. Values are length-prefixed: a title may hold commas.
        var options: [String] = []
        if target.forcesCache {
            options.append("cache=yes")
        }
        if target.isOwnPlaylist {
            options.append("load-unsafe-playlists=yes")
            // A disc's clips. Some discs carry stream tables with wrong checksums, which
            // FFmpeg only believes after seeing each a dozen times over; until then it
            // guesses at the streams, and gives up on PCM audio. The tables come ten
            // times a second, so this much is read before the streams are settled.
            options.append("demuxer-lavf-probesize=\(24 << 20)")
        }
        if let title = target.title {
            options.append("force-media-title=%\(title.utf8.count)%\(title)")
        }
        if model.hostsSubtitles {
            // The app shows them: off for mpv whatever was saved with the file.
            options += ["sub-visibility=no", "secondary-sub-visibility=no"]
        }
        // Last, so they win over what was said above and, in mpv, over the saved position.
        options += snapshot?.fileOptions ?? []
        if options.isEmpty {
            player.command("loadfile", target.location)
        } else {
            player.command("loadfile", target.location, "replace", "-1", options.joined(separator: ","))
        }
    }

    /// Moves to the previous (-1) or next (1) file of the folder.
    private func step(_ offset: Int) {
        guard let index = target.queue?.index(of: target) else { return }
        play(at: index + offset)
    }

    /// Switches to the file at `index` of the folder.
    private func play(at index: Int) {
        guard let queue = target.queue, queue.items.indices.contains(index) else { return }
        let next = queue.target(at: index)
        if let onTargetRequest, onTargetRequest(next) { return }
        // mpv saves the outgoing file's position itself when another file is loaded over
        // it. For a file left at its end that would bring back the very entry that was
        // just removed, so saving is switched off across the load.
        let isFinished = model.isNearEnd
        forgetOrSaveResumePosition()
        if isFinished {
            player?.setProperty("save-position-on-quit", "no")
        }
        load(next)
        if isFinished, resumesPlayback {
            player?.setProperty("save-position-on-quit", "yes")
        }
        // The file being left may have been paused, by the user or at its end.
        player?.setProperty("pause", "no")
    }

    private func playbackReachedEnd() {
        switch endAction {
        case .next where model.hasNext:
            step(1)
        case .close:
            model.onClose?()
        case .next, .stay:
            break
        }
    }

    /// Saves where the current file was left; a file left at its end or in its credits
    /// is forgotten instead, so it starts over next time.
    /// - Parameter isQuitting: mpv is about to quit, which would write the position again.
    private func forgetOrSaveResumePosition(isQuitting: Bool = false) {
        saveResumePosition()
        if isQuitting, model.isNearEnd {
            player?.setProperty("save-position-on-quit", "no")
        }
    }

    private func handle(_ event: MPVEvent) {
        if interceptEvent?(event) == true { return }
        switch event {
        case .fileLoaded:
            // A disc title's chapters are in its playlist, where mpv does not look.
            if !target.chapters.isEmpty {
                player?.setProperty("chapter-list", node: .array(target.chapters.enumerated().map { index, time in
                    .map(["title": .string(String(localized: "Chapter \(index + 1)")), "time": .double(time)])
                }))
            }
            model.handle(event)
        case .log(let prefix, let level, let text):
            Log.mpv.info("[\(prefix, privacy: .public)] \(level, privacy: .public): \(text, privacy: .public)")
            #if DEBUG
            // os.Logger doesn't reach `devicectl --console`; mirror mpv logs to stdout while debugging.
            print("[mpv/\(prefix)] \(level): \(text)", terminator: "")
            #endif
            model.handle(event)
        case .endFile(.endOfFile):
            // Only reached when mpv.conf sets `keep-open=no`; otherwise mpv pauses on the
            // last frame and the model reports the end. There is no frame to stay on here.
            if case .lost = model.connection {
                // Not the file's end: the connection was lost, which the model says.
                model.handle(event)
            } else if endAction == .next, model.hasNext {
                step(1)
            } else {
                model.onClose?()
            }
        case .shutdown:
            // mpv quit on its own, e.g. the `q` key on a keyboard: leave the player.
            model.onClose?()
        default:
            model.handle(event)
        }
    }

    /// Writes the resume file now, or removes it when the file is as good as finished.
    ///
    /// mpv writes it when it quits, but deletes the previous one as soon as a file is
    /// opened, and iOS can end the app with no chance to quit mpv: swiped away in the app
    /// switcher, or killed in the background. So the position is also saved whenever the
    /// app stops being active, and every so often while playing.
    func saveResumePosition() {
        guard resumesPlayback, model.canSaveResumePosition else { return }
        // Near the end there is nothing worth resuming, and what an earlier save left
        // behind has to go too.
        player?.command(model.isNearEnd ? "delete-watch-later-config" : "write-watch-later-config")
    }

    private func startSavingResumePosition() {
        resumeSaveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { return }
                self?.saveResumePosition()
            }
        }
    }
}
