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
        do {
            // Playback category keeps audio going with the screen locked or the app in the background.
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        } catch {
            Log.app.error("Audio session setup failed: \(error, privacy: .public)")
        }
    }

    #if os(visionOS)
    @State private var coordinator = PlaybackCoordinator()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .environment(coordinator)
        }
        // No glass of the system's: the picture stands free, and what needs a backing
        // gives itself one.
        .windowStyle(.plain)
        .defaultSize(width: 1100, height: 720)
        // Files opened from elsewhere come to this window, not to the immersive space
        // or to a second window made for them.
        .handlesExternalEvents(matching: ["*"])
        .onChange(of: scenePhase) { _, phase in
            coordinator.setInForeground(phase == .active)
        }

        ImmersiveSpace(id: PictureSpace.id) {
            PictureSpace(coordinator: coordinator)
        }
        .immersionStyle(selection: Binding(get: { coordinator.immersion }, set: { _ in }), in: .mixed, .full)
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
    @State private var playing: PlaybackTarget?
    @State private var path: [BrowserItem] = []
    private let transfers = FileTransfers.shared
    #if os(visionOS)
    @Environment(PlaybackCoordinator.self) private var coordinator
    #endif

    var body: some View {
        #if os(visionOS)
        // The window is the browser or the player; the browser stays alive underneath,
        // where it was.
        ZStack {
            browser
                .glassBackgroundEffect(displayMode: playing == nil ? .always : .never)
                .opacity(playing == nil ? 1 : 0)
                .allowsHitTesting(playing == nil)
            if playing != nil {
                PlayerWindowView(coordinator: coordinator)
            }
        }
        .modifier(WindowArrangement(coordinator: coordinator))
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onChange(of: playing?.id) {
            guard let playing else {
                coordinator.close()
                return
            }
            coordinator.play(playing) { self.playing = nil }
        }
        #else
        browser
        #endif
    }

    private var browser: some View {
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
