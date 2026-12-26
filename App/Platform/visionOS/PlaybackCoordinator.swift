import ARKit
import QuartzCore
import SwiftUI

/// The one playback of the app on visionOS, owned above its views: the window and the
/// immersive space both show it, either can go away, and mpv itself is taken down and
/// built again around the app's time in the background.
@MainActor @Observable
final class PlaybackCoordinator {
    /// Where the picture is shown.
    enum Place {
        /// On a screen in the app's window.
        case window
        /// In the immersive space, with the window left as the controls.
        case space
    }

    private(set) var session: PlayerSession?
    private(set) var place = Place.window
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
    /// Whether the system shows the immersive space right now.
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
    // The file whose presentation is so far only the default: neither the user nor its
    // name said anything, and it has not been looked into yet.
    @ObservationIgnored private var unprobed: UUID?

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
        opened = target
        current = target
        self.onClose = onClose
        suspended = nil
        adoptPresentation(of: target)
        place = presentation.isImmersive ? .space : .window
        start()
    }

    /// Ends the playback.
    func close() {
        guard isActive else { return }
        let onClose = onClose
        shutDown()
        onClose?()
    }

    /// Shows the frames another way; remembered for the file.
    func setPresentation(_ presentation: Presentation) {
        guard presentation != self.presentation, let current else { return }
        // The user's word stands, whatever the file turns out to look like.
        unprobed = nil
        PresentationStore.save(presentation, forLocation: current.location)
        show(presentation)
    }

    private func show(_ presentation: Presentation) {
        let wasImmersive = self.presentation.isImmersive
        self.presentation = presentation
        output.presentation = presentation
        applyStereoTag()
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

    // MARK: - What the scenes report

    func spaceDidOpen() {
        isSpaceOpen = true
        spaceLoss?.cancel()
        followHands()
    }

    /// The space is gone: closed by the app, or by the system (the crown, or the app
    /// leaving the foreground).
    func spaceDidClose() {
        isSpaceOpen = false
        stage.clear()
        followHands()
        // Closed under a playback that goes on, the picture returns to the window. Not
        // when the app is on its way out of the foreground, which is only known a moment
        // later: then the space is opened again on the way back.
        spaceLoss?.cancel()
        spaceLoss = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled, isInForeground, !isSpaceOpen, place == .space else { return }
            place = .window
        }
    }

    /// The window left the screen. With the app still in the foreground it was closed
    /// under an open space, which would go on playing with nothing to control it: the
    /// playback ends. Whether the app itself is leaving is only known a moment later.
    func windowDidLeave() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, isInForeground, isSpaceOpen else { return }
            close()
        }
    }

    /// Out of the foreground (the headset taken off, for one) the system takes the GPU
    /// away: decoding fails and the Vulkan device is lost for good. So mpv is taken down
    /// on the way out and built again on the way back, where it was.
    func setInForeground(_ isInForeground: Bool) {
        guard isInForeground != self.isInForeground else { return }
        self.isInForeground = isInForeground
        if !isInForeground { spaceLoss?.cancel() }
        guard isActive else { return }
        if isInForeground {
            if session == nil { start() }
        } else if let session {
            // Comes back paused: whoever puts the headset on needs a moment.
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
        session.onTargetChange = { [weak self] target in self?.fileChanged(to: target) }
        session.interceptEvent = { [weak self] event in self?.intercept(event) ?? false }
        self.session = session
        let snapshot = suspended
        suspended = nil
        let pending = teardown
        startup = Task { [weak self] in
            await pending?.value
            guard let self, !Task.isCancelled, self.session === session else { return }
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
            session.start(output: .textures(output.host), options: options, resuming: snapshot) { player in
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

    private func fileChanged(to target: PlaybackTarget) {
        current = target
        output.fileChanged()
        dropWatch.reset(at: CACurrentMediaTime())
        if playsFast {
            session?.player?.command("apply-profile", "yoru-fast", "restore")
            playsFast = false
        }
        adoptPresentation(of: target)
        applyStereoTag()
        if presentation.isImmersive { place = .space }
        // mpv is already playing it: the picture changes when the answer is there.
        Task { await probe(target, decodesLargePictures: false) }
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
        let name = target.title ?? URL(string: target.location)?.lastPathComponent ?? target.location
        let remembered = PresentationStore.presentation(forLocation: target.location)
        presentation = remembered ?? Presentation.suggested(forFileNamed: name.removingPercentEncoding ?? name)
        output.presentation = presentation
        // A name that says something is believed; one that says nothing may only not
        // have been given the tags.
        unprobed = remembered == nil && presentation == Presentation() ? target.id : nil
    }

    /// Looks into a file nothing is known of yet, and shows it as it seems to be. Not
    /// remembered: only the user's choice is.
    private func probe(_ target: PlaybackTarget, decodesLargePictures: Bool) async {
        guard unprobed == target.id else { return }
        let suggestion = await PresentationProbe.suggestion(
            for: PlaybackLocation(location: target.location, forcesCache: target.forcesCache),
            decodesLargePictures: decodesLargePictures
        )
        guard unprobed == target.id, current?.id == target.id else { return }
        unprobed = nil
        guard let suggestion, suggestion != presentation else { return }
        Log.player.info("Showing the file as it looks: \(String(describing: suggestion), privacy: .public)")
        show(suggestion)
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
