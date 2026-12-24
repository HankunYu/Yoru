import RealityKit
import SwiftUI

@main
struct TextureProbeApp: App {
    @State private var model = ProbeModel()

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
    }
}
