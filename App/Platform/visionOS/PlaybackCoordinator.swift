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
        didSet {
            guard place != oldValue else { return }
            isHDRTipDue = false
            followRoom()
            arrangeSpace()
        }
    }
    /// How the current file's frames are to be shown, and what that rests on.
    let picture = FilePresentation()
    var presentation: Presentation { picture.presentation }
    /// What a flat screen in the space stands in.
    var surroundings = UserDefaults.standard.string(forKey: "surroundings").flatMap(Surroundings.init) ?? .gallery {
        didSet { UserDefaults.standard.set(surroundings.rawValue, forKey: "surroundings") }
    }
    /// How wide the viewer has made the screen where there is room for it to grow.
    private(set) var screenWidth = UserDefaults.standard.object(forKey: "screenWidth") as? Float ?? ScreenFit.usualWidth {
        didSet { UserDefaults.standard.set(screenWidth, forKey: "screenWidth") }
    }
    /// Whether the picture in the window lights the real surfaces near it.
    var screenLighting = UserDefaults.standard.bool(forKey: "screenLighting") {
        didSet { UserDefaults.standard.set(screenLighting, forKey: "screenLighting") }
    }
    var lightStrength: Float = UserDefaults.standard.object(forKey: "lightStrength") as? Float ?? 0.7 {
        didSet { UserDefaults.standard.set(lightStrength, forKey: "lightStrength") }
    }
    var thermalState = ProcessInfo.processInfo.thermalState

    /// What a flat picture is watched in: nil for the window, in the viewer's room.
    var watchedIn: Surroundings? { place == .space ? surroundings : nil }

    /// Whether what a picture around the viewer leaves open shows the real room, and not
    /// black. Apart from what a flat picture is watched in: they are chosen for other reasons.
    var showsRoom = UserDefaults.standard.bool(forKey: "showsRoom") {
        didSet {
            guard showsRoom != oldValue else { return }
            UserDefaults.standard.set(showsRoom, forKey: "showsRoom")
            followRoom()
        }
    }
    /// How much of the room's light is left beside such a picture, 1 for all of it.
    var roomBrightness: Double = UserDefaults.standard.object(forKey: "roomBrightness") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(roomBrightness, forKey: "roomBrightness") }
    }
    static let roomBrightnessRange = 0.1...1.0

    /// Whether the real room is there beside the picture in the space.
    var seesRoom: Bool { place == .space && showsRoom && presentation.projection.isPartlyOpen }

    /// Whether there is anything to choose for what is around the picture.
    var hasScenes: Bool { !presentation.isImmersive || presentation.projection.isPartlyOpen }

    /// The place the app has built around it, if that is what is seen.
    var scenery: Surroundings? { surroundings.isBuilt && showsFlatInSpace ? surroundings : nil }

    private var showsFlatInSpace: Bool {
        place == .space && isSpaceOpen && session != nil && !presentation.isImmersive
    }

    /// The lamps the picture in the window may have now, nil for none.
    var lightBudget: LightBudget? {
        guard screenLighting, place == .window, session != nil, !presentation.isImmersive else { return nil }
        switch thermalState {
        case .critical: return nil
        case .serious: return .reduced
        default: return .full
        }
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
    @ObservationIgnored let lighting: RoomLighting
    @ObservationIgnored let sceneryStage: SceneryStage
    @ObservationIgnored let stage: SpaceStage
    @ObservationIgnored private let tracking = HeadsetTracking()

    var model: PlayerModel? { session?.model }
    var isActive: Bool { opened != nil }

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
    // What mpv draws now.
    @ObservationIgnored private var shown: PictureFrame?
    @ObservationIgnored private let pace = PaceKeeper()
    var reading: PresentationReading { picture.reading }
    var chosenParts: Set<PresentationPart> { picture.chosenParts }
    var undrawnProjection: String? { picture.undrawnProjection }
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

    init() {
        lighting = RoomLighting(host: output.host)
        sceneryStage = SceneryStage(host: output.host)
        stage = SpaceStage(tracking: tracking, scenery: sceneryStage)
        output.onTargetChange = { [weak self] in self?.session?.player?.outputTexturesChanged() }
        picture.onChange = { [weak self] old in self?.presentationChanged(from: old) }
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

    /// What a part of the presentation rests on.
    func source(of part: PresentationPart) -> PresentationSource {
        picture.source(of: part)
    }

    /// Lets go of what the user chose for the file, and shows it as it is taken for
    /// by itself.
    func restoreAutomaticPresentation() {
        picture.restoreAutomatic()
    }

    /// The file is to be shown another way than it was.
    private func presentationChanged(from old: Presentation) {
        output.presentation = presentation
        followRoom()
        applyStereoTag()
        leaveFrameAsItIs()
        // A picture made to surround the viewer says nothing on a flat screen.
        // And one made flat comes back to the window, where a flat picture starts out.
        if presentation.isImmersive {
            place = .space
        } else if old.isImmersive {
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

    // MARK: - What is around the picture

    func watch(in surroundings: Surroundings?) {
        if let surroundings { self.surroundings = surroundings }
        setPlace(surroundings == nil ? .window : .space)
    }

    /// Whether the picture can be pulled larger and smaller now.
    var canResizeScreen: Bool { showsFlatInSpace && surroundings.isOpen }

    func resizeScreen(to width: Float) {
        screenWidth = ScreenFit.width(pulledTo: width)
        guard let geometry = output.geometry else { return }
        let screen = surroundings.screen(grownTo: screenWidth)
        let meters = Measurement(
            value: Double(geometry.screenSize(maxWidth: screen.width, maxHeight: screen.height).x), unit: UnitLength.meters
        )
        model?.say(
            meters.formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0)))),
            symbol: "arrow.up.left.and.arrow.down.right", for: .seconds(1.2)
        )
    }

    // MARK: - HDR

    /// The picture has the real room around it, or no longer: in the window, and beside a
    /// picture in the space that leaves it open.
    private func followRoom() {
        let headroom = place == .window || seesRoom ? DisplayP3Textures.roomHeadroom : DisplayP3Textures.headroom
        guard output.headroom != headroom else { return }
        output.headroom = headroom
        refreshHDR()
    }

    /// How HDR is shown changed: mpv draws the frame anew, and what it lights follows.
    private func refreshHDR() {
        guard let shown, shown.isHDR else { return }
        apply(output.settings(for: shown))
        output.host.refreshLight()
    }

    /// Whether what plays goes above white.
    private(set) var showsHDR = false {
        didSet {
            // Once for each time something is opened, not for every file of its folder.
            guard showsHDR, !oldValue, tippedPlayback != playback, !UserDefaults.standard.bool(forKey: Self.hidesHDRTipKey) else { return }
            tippedPlayback = playback
            isHDRTipDue = true
        }
    }

    private var isHDRTipDue = false
    @ObservationIgnored private var tippedPlayback: Int?
    private static let hidesHDRTipKey = "hidesHDRTip"

    /// Whether to say now that HDR is better watched in the space.
    var showsHDRTip: Bool {
        isHDRTipDue && showsHDR && isActive && place == .window && !presentation.isImmersive
    }

    func endHDRTip(forGood: Bool = false) {
        isHDRTipDue = false
        if forGood { UserDefaults.standard.set(true, forKey: Self.hidesHDRTipKey) }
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
            var pinches: [HandAnchor.Chirality: PinchingHand] = [:]
            for await update in updates {
                guard !Task.isCancelled, let self else { return }
                let hand = update.anchor
                if pinches[hand.chirality, default: PinchingHand()].record(
                    thumb: hand.position(of: .thumbTip), index: hand.position(of: .indexFingerTip)
                ) { controlsCarried(by: .hand) }
                let pose = tracking.head.flatMap { HandShape(update.anchor)?.pose(head: $0) }
                switch watches[update.anchor.chirality, default: HandPoseWatch()].record(pose, at: CACurrentMediaTime()) {
                case .fist: press(.fist)
                case .openPalm: press(.openPalm)
                case nil: break
                }
            }
        }
    }

    /// What says that the user is carrying the controls about by the system's bar, which
    /// the system itself does not tell.
    enum CarrySign: String, CaseIterable {
        /// The window is told to be elsewhere.
        case told
        /// The window is found elsewhere when asked.
        case found
        /// A hand in the space moves while it pinches.
        case hand
    }

    @ObservationIgnored private var carrySigns: [CarrySign: Int] = [:]

    func controlsCarried(by sign: CarrySign) {
        guard let model, model.controlsVisible else { return }
        carrySigns[sign, default: 0] += 1
        model.controlsMoved()
    }

    /// The controls went. Says for the log what had kept them: how the system behaves
    /// while a window is carried is only seen on the headset.
    func controlsDidHide(windowPlace: String) {
        let signs = CarrySign.allCases.map { "\($0.rawValue) \(carrySigns[$0] ?? 0)" }.joined(separator: ", ")
        Log.scene("The controls left; carried: \(signs); the window at \(windowPlace), hands \(tracking.handUpdates != nil)")
        carrySigns = [:]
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
            await picture.read(decodesLargePictures: true)
            guard !Task.isCancelled, self.session === session else { return }
            do {
                try await output.prepare()
            } catch {
                session.model.report(error: String(describing: error))
                return
            }
            guard !Task.isCancelled, self.session === session else { return }
            stereoTag = nil
            output.allowsHDR = PlayerOptions.load().outputsHDR
            let options = [("gpu-context", "moltenvk-texture")] + DisplayP3Textures.options + PaceKeeper.options
            let speed = carriedSpeed
            carriedSpeed = nil
            session.start(output: .textures(output.host), options: options, resuming: snapshot) { [pace] player in
                if let speed { player.setProperty("speed", String(speed)) }
                TouchBindings.load(into: player)
                // What reaches the video output: after the filters, with crop and pixel aspect.
                player.observe("video-out-params", format: .node)
                pace.attach(to: player)
            }
            applyStereoTag()
        }
    }

    /// Takes a session's mpv down and gives its textures back, in that order.
    private func stop(_ session: PlayerSession) {
        startup?.cancel()
        startup = nil
        lighting.stop()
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
        picture.forget()
        onClose = nil
        suspended = nil
        carriedSpeed = nil
        asked = nil
        showsHDR = false
        isHDRTipDue = false
        place = .window
    }

    /// What the diagnostics say of the output: the size drawn at and the settings.
    var diagnosticLines: [String] {
        [output.report, pace.report].compactMap { $0 }
    }

    private func apply(_ settings: [(name: String, value: String)]) {
        for setting in settings { session?.player?.setProperty(setting.name, setting.value) }
    }

    private func intercept(_ event: MPVEvent) -> Bool {
        if pace.handle(event, of: session?.player) { return true }
        switch event {
        case .propertyChanged("video-out-params", let value):
            if let frame = PictureFrame(videoOutParams: value) {
                shown = frame
                showsHDR = frame.isHDR && output.allowsHDR
                apply(output.settings(for: frame))
                output.frameChanged(frame)
            }
            return true
        case .playbackRestart:
            lighting.playbackRestarted(paused: session?.model.isPaused == true)
            if let asked {
                Log.scene("The file plays, \(Self.milliseconds(since: asked)) ms after it was asked for")
                self.asked = nil
            }
            return false
        default:
            return false
        }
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
        guard picture.adoptKeptEvidence() else {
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
        lighting.fileChanged()
        output.fileChanged()
        pace.fileChanged(in: session.player)
        applyStereoTag()
        leaveFrameAsItIs()
        if presentation.isImmersive { place = .space }
        return false
    }

    private func adoptPresentation(of target: PlaybackTarget) {
        picture.adopt(target)
        output.presentation = presentation
        followRoom()
    }

    private static func milliseconds(since start: CFTimeInterval) -> Int {
        Int(((CACurrentMediaTime() - start) * 1000).rounded())
    }

    /// A picture around the viewer has its shape from its projection, and the settings
    /// that fit or turn a frame are not offered for it: what an earlier, flat file was
    /// set to must not reach it either.
    private func leaveFrameAsItIs() {
        guard presentation.isImmersive else { return }
        model?.leaveFrameAsItIs()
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
