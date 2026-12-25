import RealityKit
import SwiftUI

@main
struct TextureProbeApp: App {
    @State private var model = ProbeModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some SwiftUI.Scene {
        WindowGroup {
            ControlsView()
                .environment(model)
        }
        .defaultSize(width: 560, height: 760)

        ImmersiveSpace(id: "probe") {
            RealityView { content in
                content.add(model.root)
            }
            .task { await model.prepare() }
            .onAppear { model.isSpaceOpen = true }
            .onDisappear {
                model.isSpaceOpen = false
                model.stop()
            }
        }
        .immersionStyle(selection: $model.immersion, in: .mixed, .full)
        .onChange(of: scenePhase) { _, phase in
            // Out of the foreground (the headset taken off, for one) the system takes
            // the GPU away: decoding fails and the Vulkan device is lost for good. So
            // the source is stopped on the way out and built again on the way back.
            print("TextureProbe scene phase:", phase)
            model.isInForeground = phase == .active
        }
    }
}
