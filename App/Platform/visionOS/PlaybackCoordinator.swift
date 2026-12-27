import ARKit
import AVFAudio
import QuartzCore
import SwiftUI

/// The one playback of the app on visionOS, owned above its views: the player's window
/// and the immersive space both show it, either can go away, and mpv itself is taken
/// down and built again around the app's time in the background.
///
/// It also keeps the app's scenes in step with the playback. The browser and the player
/// are windows of their own, one at a time: the browser leaves while something plays,
/// and closing the player's window, by the system's button under it, ends the playback
/// and brings the browser back.
@MainActor @Observable
final class PlaybackCoordinator {
    /// Where the picture is shown.
    enum Place {
        /// On a screen in the app's window.
        case window
        /// In the immersive space, with the window left as the controls.
        case space
    }

    /// The app's windows, by the id of their scene.
    enum Window: String {
        case browser, player
    }

    /// What opens and closes the app's scenes. Only views are given these, so the first
    /// window to appear hands them over.
    struct SceneActions {
        let openWindow: OpenWindowAction
        let dismissWindow: DismissWindowAction
        let openImmersiveSpace: OpenImmersiveSpaceAction
        let dismissImmersiveSpace: DismissImmersiveSpaceAction
    }

    private(set) var session: PlayerSession?
    private(set) var place = Place.window {
        didSet { if place != oldValue { arrangeSpace() } }
    }
    /// How the current file's frames are to be shown.
    private(set) var presentation = Presentation()
    /// Whether a flat screen in the space stands in the dark or in the viewer's room.
    var darkensSurroundings = UserDefaults.standard.bool(forKey: "darkensSurroundings") {
        didSet { UserDefaults.standard.set(darkensSurroundings, forKey: "darkensSurroundings") }
    }
    /// Whether a fist or an open hand held up in the space pauses and plays.
    var usesHandPoses = UserDefaults.standard.object(forKey: "usesHandPoses") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(usesHandPoses, forKey: "usesHandPoses")
            followHands()
        }
    }
    /// Whether the immersive space is there right now, with its view.
    private(set) var isSpaceOpen = false

    let output = TextureOutput()
    @ObservationIgnored let stage: SpaceStage
    @ObservationIgnored private let tracking = HeadsetTracking()

    var model: PlayerModel? { session?.model }
    var isActive: Bool { opened != nil }
    /// The surroundings the space is to have for what it shows.
    var immersion: any ImmersionStyle {
        presentation.isImmersive || darkensSurroundings ? .full : .mixed
    }

    // The target playback was opened with, which holds the access to its file.
    private var opened: PlaybackTarget?
    // The file playing now: the same, or another of its folder.
    @ObservationIgnored private var current: PlaybackTarget?
    @ObservationIgnored private var onClose: (() -> Void)?
    @ObservationIgnored private var isInForeground = true
    // Where playback stood when the app left the foreground.
    @ObservationIgnored private var suspended: PlaybackSnapshot?
    /// The speed the last file of the folder played at, for the one that follows it.
    @ObservationIgnored private var carriedSpeed: Double?
    /// When the file was asked for, until it plays: for saying how long each step took.
    @ObservationIgnored private var asked: CFTimeInterval?
    // The last mpv going away; the next one waits for it, since the two together can
    // take more memory than the app is given.
    @ObservationIgnored private var teardown: Task<Void, Never>?
    @ObservationIgnored private var startup: Task<Void, Never>?
    @ObservationIgnored private var spaceLoss: Task<Void, Never>?
    @ObservationIgnored private var handWatch: Task<Void, Never>?
    @ObservationIgnored private var stereoTag: String?
    @ObservationIgnored private var dropCounts: [String: Int] = [:]
    @ObservationIgnored private var dropWatch = DroppedFrameWatch()
    @ObservationIgnored private var playsFast = false
    /// What the current file is taken for without the user's word, and what that
    /// rests on: its name at first, the file itself once it has been looked into.
    private(set) var reading = PresentationReading()
    /// The parts of the presentation the user chose for this file.
    private(set) var chosenParts: Set<PresentationPart> = []
    /// The file that is still to be looked into, or is being: until then its
    /// presentation rests on its name alone.
    private(set) var unprobed: UUID?
    // Whether the current file was looked into at all.
    @ObservationIgnored private var wasProbed = false
    /// The surface the file declares, where it is one that cannot be drawn yet.
    private(set) var undrawnProjection: String?
    @ObservationIgnored private var scenes: SceneActions?
    // The windows the system shows now.
    @ObservationIgnored private var liveWindows: Set<Window> = []
    // Counts the playbacks, so that what is known of one is not taken for the next.
    @ObservationIgnored private var playback = 0
    // The playback the player's window was last seen showing.
    @ObservationIgnored private var playerShownFor: Int?
    // The playback stilled under a window that went away, and whether it was playing.
    @ObservationIgnored private var heldPlayback: (playback: Int, wasPlaying: Bool)?
    // The player's window as it was last asked for: it takes a moment to be there.
    @ObservationIgnored private var playerRequest: (playback: Int, at: ContinuousClock.Instant, attempt: Int)?
    // When the app last came back to the foreground.
    @ObservationIgnored private var returned: ContinuousClock.Instant?
    // Whether the system has the space up, by what it was asked and answered.
    @ObservationIgnored private var isSpaceUp = false
    // The view of the space that is there.
    @ObservationIgnored private var mountedSpace: UUID?
    @ObservationIgnored private var spaceReport: Task<Void, Never>?
    @ObservationIgnored private var windowCheck: Task<Void, Never>?
    @ObservationIgnored private var spaceChange: Task<Void, Never>?

    private static let stereoFilter = "@yoru-stereo"
    private static let dropCounters = ["frame-drop-count", "decoder-frame-drop-count"]

    init() {
        stage = SpaceStage(tracking: tracking)
        output.onTargetChange = { [weak self] in self?.session?.player?.outputTexturesChanged() }
    }

    // MARK: - Playing

    /// Plays `target`, in place of whatever is playing. `onClose` is called when the
    /// playback ends, by the user or on its own.
    func play(_ target: PlaybackTarget, onClose: @escaping () -> Void) {
        shutDown()
        holdPicture(false)
        playback += 1
        opened = target
        current = target
        self.onClose = onClose
        suspended = nil
        asked = CACurrentMediaTime()
        adoptPresentation(of: target)
        place = presentation.isImmersive ? .space : .window
        Log.scene("Playing, playback \(playback); \(sceneState)")
        start()
        arrangeWindows()
    }

    /// Ends the playback.
    func close() {
        guard isActive else { return }
        Log.scene("Closing playback \(playback)")
        let onClose = onClose
        shutDown()
        holdPicture(false)
        onClose?()
        arrangeWindows()
    }

    /// Shows the frames another way. The parts that change are the user's choice from
    /// then on, remembered for the file, whatever the file turns out to look like; the
    /// others go on following what is found out of it.
    func setPresentation(_ presentation: Presentation) {
        let parts = presentation.parts(differingFrom: self.presentation)
        guard !parts.isEmpty, let current else { return }
        chosenParts.formUnion(parts)
        PresentationStore.save(.init(presentation: presentation, parts: chosenParts), forLocation: current.location)
        show(presentation)
    }

    /// What a part of the presentation rests on.
    func source(of part: PresentationPart) -> PresentationSource {
        chosenParts.contains(part) ? .choice : reading.source(of: part)
    }

    /// Whether the current file is still being looked into.
    var isReadingFile: Bool { unprobed != nil && unprobed == current?.id }

    /// Lets go of what the user chose for the file, and shows it as it is taken for
    /// by itself.
    func restoreAutomaticPresentation() {
        guard !chosenParts.isEmpty, let current else { return }
        chosenParts = []
        PresentationStore.forget(location: current.location)
        show(reading.presentation)
        // A file whose every part was chosen was never looked into.
        guard !wasProbed, unprobed == nil else { return }
        unprobed = current.id
        Task { await probe(current, decodesLargePictures: false) }
    }

    private func show(_ presentation: Presentation) {
        let wasImmersive = self.presentation.isImmersive
        self.presentation = presentation
        output.presentation = presentation
        applyStereoTag()
        leaveFrameAsItIs()
        // A picture made to surround the viewer says nothing on a flat screen.
        // And one made flat comes back to the window, where a flat picture starts out.
        if presentation.isImmersive {
            place = .space
        } else if wasImmersive {
            place = .window
        }
    }

    func setPlace(_ place: Place) {
        self.place = place
    }

    // MARK: - The app's scenes

    /// Whether the system shows a window right now.
    func isShown(_ window: Window) -> Bool {
        liveWindows.contains(window)
    }

    func adopt(_ scenes: SceneActions) {
        self.scenes = scenes
    }

    /// A window came to be shown, or stopped being: closed by the user or by the app, or
    /// in the background with the app.
    func window(_ window: Window, isLive: Bool) {
        guard isLive != liveWindows.contains(window) else { return }
        Log.scene("Window \(window.rawValue) \(isLive ? "shown" : "gone"); \(sceneState)")
        if isLive {
            liveWindows.insert(window)
            if window == .player, isActive {
                playerShownFor = playback
                holdPicture(false)
            }
        } else {
            liveWindows.remove(window)
            // Closed under a playback, the player's window was the app's last, and an
            // app without one leaves the foreground: the browser comes at once. Should
            // the app only be on its way out, the browser leaves again on the way back.
            if window == .player, isActive {
                // Whether it was closed is known a moment later; nothing plays on
                // behind the browser until then (the user).
                holdPicture(true)
                if !liveWindows.contains(.browser) {
                    Log.scene("Opening the browser in place of the player's window")
                    scenes?.openWindow(id: Window.browser.rawValue)
                }
            }
        }
        arrangeWindows(after: .seconds(1))
    }

    /// Shows the window that belongs to what the app is doing, and not the other. With
    /// a delay where what happened is only known a moment later: a window leaves the
    /// screen the same way whether it was closed or the headset taken off.
    ///
    /// What is known is kept by playback (`playback` counts them), so that nothing
    /// left over from one decides for the next: the player's window is asked for when
    /// this playback has not been shown in one, and its going away ends the playback
    /// only when this playback had been shown in it. A time alone used to stand for
    /// "asked for": set on the way back to the foreground without asking, it kept the
    /// next file from getting its window and then ended it as closed (the user: one
    /// 180° file closed, the next never seen).
    private func arrangeWindows(after delay: Duration = .zero) {
        windowCheck?.cancel()
        windowCheck = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, isInForeground, let scenes else { return }
            guard isActive else {
                playerRequest = nil
                if !liveWindows.contains(.browser) {
                    Log.scene("Opening the browser: nothing plays")
                    scenes.openWindow(id: Window.browser.rawValue)
                }
                if liveWindows.contains(.player) {
                    Log.scene("Closing the player's window: nothing plays")
                    scenes.dismissWindow(id: Window.player.rawValue)
                }
                return
            }
            if liveWindows.contains(.player) {
                playerShownFor = playback
                playerRequest = nil
                if liveWindows.contains(.browser) {
                    Log.scene("Closing the browser: playback \(playback) has its window")
                    scenes.dismissWindow(id: Window.browser.rawValue)
                }
            } else if playerShownFor == playback {
                // Shown and gone. On the way back to the foreground the windows report
                // themselves one by one: only after that is it the user's doing.
                if let returned, .now - returned < Self.returnGrace {
                    arrangeWindows(after: .seconds(1))
                } else {
                    Log.scene("The player's window was closed: ending playback \(playback)")
                    close()
                }
            } else if let request = playerRequest, request.playback == playback, .now - request.at < Self.windowWait {
                // Asked for, and on its way.
                arrangeWindows(after: .milliseconds(500))
            } else if playerRequest?.playback == playback, playerRequest?.attempt == Self.windowAttempts {
                Log.app.error("The player's window did not come for playback \(self.playback)")
                Log.scene("The player's window did not come: ending playback \(playback)")
                close()
            } else {
                let attempt = playerRequest?.playback == playback ? (playerRequest?.attempt ?? 0) + 1 : 1
                playerRequest = (playback, .now, attempt)
                Log.scene("Asking for the player's window, playback \(playback), attempt \(attempt)")
                scenes.openWindow(id: Window.player.rawValue)
                arrangeWindows(after: .milliseconds(500))
            }
        }
    }

    /// Stills the playback and takes the picture out of the space while the player's
    /// window is gone and it is not yet known why; and gives both back if the window
    /// returns.
    private func holdPicture(_ holds: Bool) {
        guard holds != (heldPlayback != nil) else { return }
        if holds {
            let wasPlaying = model?.isPaused == false
            heldPlayback = (playback, wasPlaying)
            if wasPlaying { session?.player?.setProperty("pause", "yes") }
            stage.root.isEnabled = false
        } else {
            // Only what was playing then, and still is the same playback with its mpv.
            if let held = heldPlayback, held.playback == playback, held.wasPlaying {
                session?.player?.setProperty("pause", "no")
            }
            heldPlayback = nil
            stage.root.isEnabled = true
        }
    }

    // How long the player's window is waited for before it is asked for again, how
    // often it is asked for, and how long the windows have to report themselves back.
    private static let windowWait = Duration.seconds(3)
    private static let windowAttempts = 2
    private static let returnGrace = Duration.seconds(3)

    private var sceneState: String {
        "playback \(isActive ? String(playback) : "none"), windows \(liveWindows.map(\.rawValue).sorted()), "
            + "shown for \(playerShownFor.map(String.init) ?? "none"), foreground \(isInForeground), "
            + "place \(place), space \(isSpaceUp ? "up" : "down") \(mountedSpace == nil ? "unmounted" : "mounted")"
    }

    /// Opens the immersive space while the picture belongs there, and closes it when it
    /// no longer does. Not run when the space opens or closes by itself: the system
    /// closing it is not undone here, but when the app is active again.
    ///
    /// One change at a time, and again until the space is what is wanted: what is
    /// wanted may change while the system is still opening or closing.
    ///
    /// Two things are kept apart. `isSpaceUp` is what the system was last asked for and
    /// answered; `mountedSpace` is the view that is really there, which comes and goes
    /// a moment apart from the answers, and not always in their order.
    private func arrangeSpace() {
        guard spaceChange == nil else { return }
        spaceChange = Task { [weak self] in
            // The actions are taken anew each time: those of a window that has gone
            // may no longer do anything.
            while let self, let scenes {
                if place == .space, isInForeground, !isSpaceUp {
                    let asked = playback
                    Log.scene("Opening the space for playback \(asked)")
                    let result = await scenes.openImmersiveSpace(id: PictureSpace.id)
                    if case .opened = result {
                        Log.scene("The space opened; \(sceneState)")
                        isSpaceUp = true
                        continue
                    }
                    // Refused. It may be up all the same, the last one's leaving having
                    // been told late: the view says so within a moment.
                    Log.scene("The space did not open (\(result)); \(sceneState)")
                    try? await Task.sleep(for: .seconds(1))
                    if mountedSpace != nil {
                        isSpaceUp = true
                    } else if asked == playback, isActive, place == .space, isInForeground {
                        Log.app.error("The immersive space did not open")
                        spaceWasLost()
                    }
                } else if place != .space, isSpaceUp {
                    Log.scene("Closing the space")
                    await scenes.dismissImmersiveSpace()
                    Log.scene("The space closed")
                    isSpaceUp = false
                } else {
                    break
                }
            }
            self?.spaceChange = nil
        }
    }

    /// The space's view is there. `id` names that view: an earlier one may still be on
    /// its way out.
    func spaceDidOpen(_ id: UUID) {
        mountedSpace = id
        isSpaceUp = true
        isSpaceOpen = true
        spaceLoss?.cancel()
        Log.scene("The space's view appeared; \(sceneState)")
        anchorSound()
        stage.enter()
        followHands()
        // What the picture stands on a moment later: the place to look when a file
        // plays and is not seen.
        spaceReport?.cancel()
        spaceReport = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled else { return }
            Log.scene("Three seconds into the space: \(stage.report), material \(output.material != nil), \(sceneState)")
        }
    }

    /// Says where the sound comes from. Left to itself the system has it come from a
    /// window of the app, which with the picture in the space is the controls: moved,
    /// they took the sound along (the user). There it belongs to the space's scene.
    private func anchorSound() {
        let space = mountedSpace == nil ? nil : UIApplication.shared.connectedScenes
            .first { $0.session.role == .immersiveSpaceApplication }?.session.persistentIdentifier
        do {
            if let space {
                try AVAudioSession.sharedInstance().setIntendedSpatialExperience(
                    .headTracked(soundStageSize: .large, anchoringStrategy: .scene(identifier: space))
                )
            } else {
                try AVAudioSession.sharedInstance().setIntendedSpatialExperience(
                    .headTracked(soundStageSize: .automatic, anchoringStrategy: .automatic)
                )
            }
            Log.scene("The sound is anchored to \(space == nil ? "what the system picks" : "the space")")
        } catch {
            Log.app.error("Anchoring the sound failed: \(error, privacy: .public)")
            Log.scene("Anchoring the sound failed: \(error)")
        }
    }

    // MARK: - Recentering

    /// The system recentered the world (the crown held): its windows are ahead of the
    /// viewer again, and so is the picture then.
    func worldRecenter(_ phase: WorldRecenterPhase) {
        switch phase {
        case .began: stage.cancelRecentering()
        case .ended: stage.recenterOnNewWorld()
        @unknown default: break
        }
    }

    /// The space's view is gone: closed by the app, or by the system (the crown, or
    /// the app leaving the foreground). Only the view that is there counts: one that
    /// leaves after the next has come takes nothing with it.
    func spaceDidClose(_ id: UUID) {
        guard id == mountedSpace else {
            Log.scene("An earlier view of the space disappeared; \(sceneState)")
            return
        }
        mountedSpace = nil
        isSpaceOpen = false
        Log.scene("The space's view disappeared; \(sceneState)")
        anchorSound()
        spaceReport?.cancel()
        stage.leave()
        followHands()
        // The app's own doing (a change is under way): the answer to it says the rest.
        guard spaceChange == nil else { return }
        isSpaceUp = false
        if place != .space {
            return
        }
        // Closed under a playback that goes on. Not when the app is on its way out of
        // the foreground, which is only known a moment later: then the space is opened
        // again on the way back. And only for the playback it was closed under.
        let lost = playback
        spaceLoss?.cancel()
        spaceLoss = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled, isInForeground, lost == playback, isActive,
                  mountedSpace == nil, place == .space else { return }
            spaceWasLost()
        }
    }

    /// The picture can no longer be in the space: the user left it (the crown), or it
    /// would not open. A flat picture returns to the window. One made to surround the
    /// viewer says nothing there, so leaving the space ends its playback (the user's
    /// choice); the place in the file is kept as at any end.
    private func spaceWasLost() {
        if presentation.isImmersive {
            Log.scene("Left the space under a surrounding picture: ending playback \(playback)")
            close()
        } else {
            place = .window
        }
    }

    /// Out of the foreground (the headset taken off, for one) the system takes the GPU
    /// away: decoding fails and the Vulkan device is lost for good. So mpv is taken down
    /// on the way out and built again on the way back, where it was.
    func setInForeground(_ isInForeground: Bool) {
        guard isInForeground != self.isInForeground else { return }
        self.isInForeground = isInForeground
        Log.scene("The app is \(isInForeground ? "active" : "not active"); \(sceneState)")
        if !isInForeground { spaceLoss?.cancel() }
        if isInForeground {
            // The windows report themselves back one by one.
            returned = .now
            arrangeWindows(after: .seconds(1))
            arrangeSpace()
        }
        guard isActive else { return }
        if isInForeground {
            if session == nil { start() }
        } else if let session {
            // Comes back paused: whoever puts the headset on needs a moment.
            heldPlayback?.wasPlaying = false
            suspended = session.snapshot().map { snapshot in
                var snapshot = snapshot
                snapshot.isPaused = true
                return snapshot
            }
            stop(session)
        }
    }

    // MARK: - Gestures in the space

    /// Presses the key of a gesture; what it does is up to the bindings.
    func press(_ key: TouchInput.Key) {
        session?.player?.command("keypress", key.rawValue)
    }

    /// Watches the hands for poses while the space is open and the setting is on. The
    /// system offers hands only to an app with an immersive space.
    private func followHands() {
        handWatch?.cancel()
        handWatch = nil
        tracking.followsHands = usesHandPoses && isSpaceOpen
        guard isSpaceOpen else { return }
        handWatch = Task { [weak self, tracking] in
            await tracking.run()
            guard !Task.isCancelled, let updates = tracking.handUpdates else { return }
            var watches: [HandAnchor.Chirality: HandPoseWatch] = [:]
            for await update in updates {
                guard !Task.isCancelled, let self else { return }
                let pose = tracking.head.flatMap { HandShape(update.anchor)?.pose(head: $0) }
                switch watches[update.anchor.chirality, default: HandPoseWatch()].record(pose, at: CACurrentMediaTime()) {
                case .fist: press(.fist)
                case .openPalm: press(.openPalm)
                case nil: break
                }
            }
        }
    }

    // MARK: - mpv

    private func start() {
        guard let current, isInForeground else { return }
        let session = PlayerSession(target: current) { [weak self] in self?.close() }
        session.onTargetRequest = { [weak self, weak session] target in self?.takeOver(target, from: session) ?? false }
        session.interceptEvent = { [weak self] event in self?.intercept(event) ?? false }
        self.session = session
        #if DEBUG
        // For looking at the panel where nothing can press its button: launched with
        // `-opensSettings YES`, the app shows it with every file.
        if UserDefaults.standard.bool(forKey: "opensSettings") { session.model.showAdjustments() }
        #endif
        let snapshot = suspended
        suspended = nil
        let pending = teardown
        startup = Task { [weak self] in
            await pending?.value
            guard let self, !Task.isCancelled, self.session === session else { return }
            if let asked { Log.scene("The last player is gone, \(Self.milliseconds(since: asked)) ms after the file was asked for") }
            // Before anything is shown, so that the picture starts out where it belongs;
            // and before mpv is there, which leaves the decoder the memory.
            await probe(current, decodesLargePictures: true)
            guard !Task.isCancelled, self.session === session else { return }
            do {
                try await output.prepare()
            } catch {
                session.model.report(error: String(describing: error))
                return
            }
            guard !Task.isCancelled, self.session === session else { return }
            stereoTag = nil
            dropCounts = [:]
            dropWatch.reset(at: CACurrentMediaTime())
            playsFast = false
            var options = [("gpu-context", "moltenvk-texture")]
            if let profiles = Bundle.main.path(forResource: "Quality", ofType: "conf") {
                options.append(("include", profiles))
            }
            let speed = carriedSpeed
            carriedSpeed = nil
            session.start(output: .textures(output.host), options: options, resuming: snapshot) { player in
                if let speed { player.setProperty("speed", String(speed)) }
                TouchBindings.load(into: player)
                // What reaches the video output: after the filters, with crop and pixel aspect.
                player.observe("video-out-params", format: .node)
                for counter in Self.dropCounters {
                    player.observe(counter, format: .int)
                }
            }
            applyStereoTag()
        }
    }

    /// Takes a session's mpv down and gives its textures back, in that order.
    private func stop(_ session: PlayerSession) {
        startup?.cancel()
        startup = nil
        self.session = nil
        let pending = teardown
        teardown = Task { [output] in
            await pending?.value
            await withCheckedContinuation { continuation in
                session.stop { continuation.resume() }
            }
            await output.release()
        }
    }

    private func shutDown() {
        guard let opened else { return }
        if let session { stop(session) }
        let pending = teardown
        // The file is let go of only when nothing reads it any more.
        Task {
            await pending?.value
            opened.endAccess()
        }
        self.opened = nil
        current = nil
        unprobed = nil
        onClose = nil
        suspended = nil
        carriedSpeed = nil
        asked = nil
        place = .window
    }

    private func intercept(_ event: MPVEvent) -> Bool {
        switch event {
        case .propertyChanged("video-out-params", let value):
            if let frame = Self.frame(from: value) {
                output.frameChanged(frame)
            }
            return true
        case .propertyChanged(let name, let value) where Self.dropCounters.contains(name):
            dropCounts[name] = value.intValue ?? 0
            if dropWatch.record(total: dropCounts.values.reduce(0, +), at: CACurrentMediaTime()) {
                stepQualityDown()
            }
            return true
        case .playbackRestart:
            if let asked {
                Log.scene("The file plays, \(Self.milliseconds(since: asked)) ms after it was asked for")
                self.asked = nil
            }
            dropWatch.settle(at: CACurrentMediaTime())
            return false
        default:
            return false
        }
    }

    private static func frame(from value: MPVValue) -> TextureOutput.Frame? {
        guard let width = value["dw"]?.intValue, let height = value["dh"]?.intValue, width > 0, height > 0 else {
            return nil
        }
        let isTurned = (value["rotate"]?.intValue ?? 0) % 180 != 0
        let gamma = value["gamma"]?.stringValue
        return TextureOutput.Frame(
            width: isTurned ? height : width, height: isTurned ? width : height,
            decodedWidth: value["w"]?.intValue ?? width, decodedHeight: value["h"]?.intValue ?? height,
            isHDR: gamma == "pq" || gamma == "hlg"
        )
    }

    /// Another file of the folder is to take the place of the one playing. Says whether
    /// that is taken over here, with a player of its own for the file; if not, the
    /// session loads the file into the player that is running.
    ///
    /// The running player will do where the file's picture is known already: chosen by
    /// the user in every part, or kept from an earlier look into the file or from the
    /// making of its thumbnail (`MediaPreviewStore.evidence`). Where it has to be looked
    /// into first, the player goes. A file is looked into before it is shown, and a
    /// picture beyond 4K is not decoded beside a player, for want of memory: a 180°
    /// file picked from the list was shown flat, its name and header saying nothing and
    /// no frame looked at (the user). Stopping the file in the player first does not
    /// make the room, Codex found: the stop is only queued, the decoder and the target
    /// textures are still held when it returns, and events of the outgoing file would
    /// reach the new one. Ending the session is the one way known to give everything
    /// back, and the way every playback starts; the windows and the space are left as
    /// they are.
    private func takeOver(_ target: PlaybackTarget, from session: PlayerSession?) -> Bool {
        // Only the session that plays may ask: one being taken down has nothing to say.
        guard let session, session === self.session, isActive else { return true }
        asked = CACurrentMediaTime()
        adoptPresentation(of: target)
        if unprobed != nil, let kept = keptEvidence(for: target) {
            unprobed = nil
            apply(kept, to: target)
        }
        guard unprobed == nil else {
            Log.scene("Changing to another file of the folder in a player of its own: it has to be looked into, playback \(playback)")
            carriedSpeed = session.model.speed
            suspended = nil
            stop(session)
            current = target
            // A picture made flat stays where the last one was watched.
            if presentation.isImmersive { place = .space }
            start()
            return true
        }
        Log.scene("Changing to another file of the folder in the running player: its picture is known, playback \(playback)")
        current = target
        output.fileChanged()
        dropWatch.reset(at: CACurrentMediaTime())
        if playsFast {
            session.player?.command("apply-profile", "yoru-fast", "restore")
            playsFast = false
        }
        applyStereoTag()
        leaveFrameAsItIs()
        if presentation.isImmersive { place = .space }
        return false
    }

    /// A file that drops frames is played with cheaper processing before anything is
    /// done to its size: on the headset an 8192×8192 video was measured to reach its
    /// full rate that way, and not by drawing it smaller with the default scaler.
    private func stepQualityDown() {
        guard !playsFast, let player = session?.player else { return }
        playsFast = true
        player.command("apply-profile", "yoru-fast")
        Log.player.info("Frames are being dropped: playing this file with the fast settings")
    }

    private func adoptPresentation(of target: PlaybackTarget) {
        let choice = PresentationStore.choice(forLocation: target.location)
        reading = Presentation.reading(ofFileNamed: Self.name(of: target))
        chosenParts = choice?.parts ?? []
        presentation = reading.presentation.taking(chosenParts, from: choice?.presentation ?? reading.presentation)
        output.presentation = presentation
        undrawnProjection = nil
        wasProbed = false
        // What the name says stands until the file has been looked into: the file's own
        // word comes before it. Only where the user chose it all is there nothing to
        // look for.
        unprobed = chosenParts.count == PresentationPart.allCases.count ? nil : target.id
    }

    private static func name(of target: PlaybackTarget) -> String {
        let name = target.title ?? URL(string: target.location)?.lastPathComponent ?? target.location
        return name.removingPercentEncoding ?? name
    }

    /// Finds out how a file's picture is laid out and shows it so, but for the parts
    /// the user chose: from what is kept of the file, or else by looking into it. What
    /// is found by looking is kept for the next time.
    private func probe(_ target: PlaybackTarget, decodesLargePictures: Bool) async {
        guard unprobed == target.id else { return }
        let started = CACurrentMediaTime()
        var evidence = keptEvidence(for: target)
        let wasKept = evidence != nil
        if evidence == nil {
            evidence = await PresentationProbe.evidence(
                for: PlaybackLocation(location: target.location, forcesCache: target.forcesCache),
                wantsFrame: Self.wantsFrame(of: target), decodesLargePictures: decodesLargePictures
            )
            if let evidence, Self.suffices(evidence, for: target), let item = Self.item(of: target) {
                MediaPreviewStore.shared.keep(evidence, for: item)
            }
        }
        guard unprobed == target.id, current?.id == target.id else { return }
        unprobed = nil
        Log.scene("The file's picture \(wasKept ? "was known" : evidence == nil ? "could not be looked into" : "was looked into"), \(Self.milliseconds(since: started)) ms")
        guard let evidence else { return }
        apply(evidence, to: target)
    }

    /// Shows the file as the evidence has it, but for the parts the user chose. Not
    /// remembered as a choice: only what the user chooses is.
    private func apply(_ evidence: PictureEvidence, to target: PlaybackTarget) {
        wasProbed = true
        undrawnProjection = Presentation.undrawnProjection(in: evidence.declaration)
        reading = Presentation.reading(
            ofFileNamed: Self.name(of: target), declaration: evidence.declaration,
            frameWidth: evidence.frameWidth, frameHeight: evidence.frameHeight, sample: evidence.sample
        )
        Log.scene("The file declares \(String(describing: evidence.declaration)), read as \(String(describing: reading)), chosen \(chosenParts.map(\.rawValue).sorted())")
        let suggestion = reading.presentation.taking(chosenParts, from: presentation)
        guard suggestion != presentation else { return }
        show(suggestion)
    }

    /// What is kept of the file's picture, if it is all that looking into the file
    /// would give.
    private func keptEvidence(for target: PlaybackTarget) -> PictureEvidence? {
        guard let item = Self.item(of: target), let kept = MediaPreviewStore.shared.evidence(for: item),
              Self.suffices(kept, for: target) else { return nil }
        return kept
    }

    /// A name that tells it all needs no frame, only the file's word against it.
    private static func wantsFrame(of target: PlaybackTarget) -> Bool {
        let hints = NameHints(fileNamed: name(of: target))
        return hints.layout == nil || hints.projection == nil
    }

    private static func suffices(_ evidence: PictureEvidence, for target: PlaybackTarget) -> Bool {
        evidence.sample != nil || !wantsFrame(of: target)
    }

    /// The browser's item the file came from: what tells one version of a file from
    /// another, by size and date. Nil for a file that was not picked in the browser,
    /// of which nothing is kept.
    private static func item(of target: PlaybackTarget) -> BrowserItem? {
        target.queue?.items.first { $0.url == target.itemURL }
    }

    private static func milliseconds(since start: CFTimeInterval) -> Int {
        Int(((CACurrentMediaTime() - start) * 1000).rounded())
    }

    /// A picture around the viewer has its shape from its projection, and the settings
    /// that fit or turn a frame are not offered for it: what an earlier, flat file was
    /// set to must not reach it either.
    private func leaveFrameAsItIs() {
        guard presentation.isImmersive, let model else { return }
        if model.aspectMode != .fit { model.setAspectMode(.fit) }
        if model.number(.rotation) != 0 { model.set(.rotation, to: 0) }
    }

    /// Tells mpv the layout the material applies, so that it draws subtitles and its
    /// own text once for each eye instead of one line across both.
    private func applyStereoTag() {
        guard let player = session?.player, presentation.stereoTag != stereoTag else { return }
        if stereoTag != nil {
            player.command("vf", "remove", Self.stereoFilter)
        }
        stereoTag = presentation.stereoTag
        if let stereoTag {
            player.command("vf", "add", "\(Self.stereoFilter):format=stereo-in=\(stereoTag)")
        }
    }
}
