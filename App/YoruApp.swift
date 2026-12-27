import AVFoundation
import SwiftUI

@main
struct YoruApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    #endif

    init() {
        // Writing to a socket the other end has closed raises SIGPIPE, which by default
        // kills the process. libsmb2 writes to its sockets without guarding against
        // it, and a server dropping an idle connection is routine; the write then fails
        // with EPIPE instead, which is handled like any other error.
        signal(SIGPIPE, SIG_IGN)
        ConfigDirectory.prepare()
        // Files handed over while the app was not running, or left by an earlier version.
        Inbox.shared.sweep()
        // The container directory is named by its ID; skip anything that does not look like one.
        let containerID = URL.homeDirectory.lastPathComponent
        if UUID(uuidString: containerID) != nil {
            ResumePositions.rebase(
                in: ConfigDirectory.url.appending(path: "watch_later", directoryHint: .isDirectory),
                containerID: containerID
            )
        }
        #if os(visionOS)
        let coordinator = PlaybackCoordinator()
        _coordinator = State(initialValue: coordinator)
        _library = State(initialValue: LibraryState(coordinator: coordinator))
        #endif
        do {
            // Playback category keeps audio going with the screen locked or the app in the background.
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        } catch {
            Log.app.error("Audio session setup failed: \(error, privacy: .public)")
        }
    }

    #if os(visionOS)
    @State private var coordinator: PlaybackCoordinator
    @State private var library: LibraryState
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        // The browser, first: the window the app starts with. It leaves while something
        // plays and comes back where it was; what it showed is kept in `library`.
        // Each of the two is a window there is one of, not a group: asking for one that
        // is there, or on its way back with the app, can never make a second.
        Window("YORU", id: PlaybackCoordinator.Window.browser.rawValue) {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .environment(coordinator)
                .environment(library)
                .modifier(SceneReport(coordinator: coordinator, window: .browser))
        }
        .defaultSize(width: 1100, height: 720)
        .defaultWindowPlacement { _, context in placement(inPlaceOf: .player, among: context.windows) }
        // Files opened from elsewhere come to a window, whichever is there, and not to
        // the immersive space.
        .handlesExternalEvents(matching: ["*"])
        .onChange(of: scenePhase) { _, phase in
            coordinator.setInForeground(phase == .active)
        }

        // The player: the picture alone, with the system's bar and close button under
        // it as any window has them. Closing it ends the playback.
        Window("YORU", id: PlaybackCoordinator.Window.player.rawValue) {
            PlayerWindowView(coordinator: coordinator)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .environment(coordinator)
                .modifier(SceneReport(coordinator: coordinator, window: .player))
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .onOpenURL { library.open($0) }
        }
        // No glass of the system's: the picture stands free, and what needs a backing
        // gives itself one.
        .windowStyle(.plain)
        .defaultSize(width: 1100, height: 620)
        .defaultWindowPlacement { _, context in placement(inPlaceOf: .browser, among: context.windows) }
        .handlesExternalEvents(matching: ["*"])

        ImmersiveSpace(id: PictureSpace.id) {
            PictureSpace(coordinator: coordinator)
        }
        .immersionStyle(selection: Binding(get: { coordinator.immersion }, set: { _ in }), in: .mixed, .full)
    }

    /// One window takes the other's place: where the viewer already looks, not beside it.
    ///
    /// Only the place of a window that is shown. The system still lists one the user
    /// has just closed, and asked to put the browser in its place, and then the player
    /// in the browser's, its home screen stopped answering until its watchdog ended
    /// it (the headset, five times in one evening: `SurfBoard` reports with the main
    /// thread busy for 60 s, each right after a 180° file was closed with the system's
    /// button and another picked; the player's window never came).
    ///
    /// Not with the picture in the space. The player's window is then the controls
    /// alone, and belongs low and within reach, not at eye height where the browser
    /// was: the system has a place for such a panel. And the browser does not come
    /// back to where the controls were left, which is wherever the hands had them
    /// (the user: moved down, they took the browser down with them); it comes in
    /// front of the viewer, the system's own place. Where it stood before cannot be
    /// kept: an app is not told where its windows are.
    private func placement(inPlaceOf other: PlaybackCoordinator.Window, among windows: [WindowProxy]) -> WindowPlacement {
        if coordinator.isPictureInSpace {
            Log.scene("A window is placed apart from \(other.rawValue): the picture is in the space")
            return other == .browser ? WindowPlacement(.utilityPanel) : WindowPlacement()
        }
        guard coordinator.isShown(other), let window = windows.last(where: { $0.id == other.rawValue }) else {
            Log.scene("A window takes the system's own place: \(other.rawValue) is not shown")
            return WindowPlacement()
        }
        Log.scene("A window takes the place of \(other.rawValue)")
        return WindowPlacement(.replacing(window))
    }
    #else
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
    #endif
}

struct RootView: View {
    #if os(visionOS)
    // Kept above the window, which is closed while something plays.
    @Environment(LibraryState.self) private var library

    var body: some View {
        @Bindable var library = library
        BrowserStack(playing: $library.playing, path: $library.path)
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
    }
    #else
    @State private var playing: PlaybackTarget?
    @State private var path: [BrowserItem] = []

    var body: some View {
        BrowserStack(playing: $playing, path: $path)
    }
    #endif
}

#if os(visionOS)
/// Where the browser is and what was picked to play. Picking plays: the browser's
/// window is not there to see to it while something does.
@MainActor @Observable
final class LibraryState {
    var playing: PlaybackTarget? {
        didSet {
            guard playing?.id != oldValue?.id else { return }
            if let playing {
                coordinator.play(playing) { [weak self] in self?.playing = nil }
            } else {
                coordinator.close()
            }
        }
    }
    var path: [BrowserItem] = []
    @ObservationIgnored private let coordinator: PlaybackCoordinator

    init(coordinator: PlaybackCoordinator) {
        self.coordinator = coordinator
    }

    /// A file opened from another app. One opened in place (Files) plays where it is;
    /// a copy handed over (share sheet, AirDrop) is moved into the library first.
    func open(_ url: URL) {
        guard url.isFileURL else { return }
        playing?.endAccess()
        playing = PlaybackTarget(openedInPlace: Inbox.shared.claim(url))
    }
}

/// Tells the coordinator of a window: hands it what opens and closes scenes, and says
/// when the window is shown and when it no longer is.
struct SceneReport: ViewModifier {
    let coordinator: PlaybackCoordinator
    let window: PlaybackCoordinator.Window
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, initial: true) { _, phase in
                coordinator.adopt(PlaybackCoordinator.SceneActions(
                    openWindow: openWindow, dismissWindow: dismissWindow,
                    openImmersiveSpace: openImmersiveSpace, dismissImmersiveSpace: dismissImmersiveSpace
                ))
                coordinator.window(window, isLive: phase != .background)
            }
            .onDisappear { coordinator.window(window, isLive: false) }
    }
}
#endif

/// The browser's pages, on the bindings of whoever keeps what is shown and played.
private struct BrowserStack: View {
    @Binding var playing: PlaybackTarget?
    @Binding var path: [BrowserItem]
    private let transfers = FileTransfers.shared

    var body: some View {
        NavigationStack(path: $path) {
            BrowserView(directory: .documentsDirectory, playing: $playing, path: $path)
                .navigationDestination(for: BrowserItem.self) { item in
                    BrowserView(directory: item.url, playing: $playing, path: $path)
                }
        }
        // Transfers outlive the screen that started them, so their progress shows here.
        .overlay(alignment: .bottom) {
            if let progress = transfers.progress {
                TransferProgressBar(progress: progress, onCancel: transfers.cancel)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: transfers.isActive)
        .alert("Transfer Failed", isPresented: Binding(
            get: { transfers.errorMessage != nil },
            set: { if !$0 { transfers.dismissError() } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(transfers.errorMessage ?? "")
        }
        // Files opened from other apps arrive here. One opened in place (Files) plays where
        // it is; a copy handed over (share sheet, AirDrop) is moved into the library first.
        .onOpenURL { url in
            guard url.isFileURL else { return }
            playing?.endAccess()
            playing = PlaybackTarget(openedInPlace: Inbox.shared.claim(url))
        }
        #if os(iOS)
        .fullScreenCover(item: $playing, onDismiss: nil) { target in
            PlayerScreen(target: target) {
                target.endAccess()
                playing = nil
            }
                .ignoresSafeArea()
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
        #endif
    }
}
