import SwiftUI
import UIKit

@main
struct MagicWindowApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @StateObject private var model = ProbeModel()
    @State private var showsControls = true

    var body: some View {
        ZStack {
            PictureView(model: model).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                if showsControls { controls }
                Spacer()
                Text(model.status)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(.black.opacity(0.5))
                    .allowsHitTesting(false)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.black)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Menu(model.file ?? "File") {
                    ForEach(model.files, id: \.self) { name in
                        Button(name) { model.play(name) }
                    }
                    Button("Look again") { model.refreshFiles() }
                }
                Picker("Projection", selection: $model.kind) {
                    ForEach(ProjectionKind.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Layout", selection: $model.layout) {
                    ForEach(StereoLayout.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            HStack {
                Toggle("HDR", isOn: $model.isExtendedRange).fixedSize()
                Toggle("P3", isOn: $model.isWide).fixedSize()
                Toggle("Device", isOn: Binding(get: { model.followsDevice }, set: { model.setFollowsDevice($0) })).fixedSize()
                Picker("Size", selection: $model.megapixelLimit) {
                    Text("own size").tag(0)
                    Text("8 MP").tag(8)
                    Text("16 MP").tag(16)
                }
            }
            HStack {
                Button(model.isPaused ? "Play" : "Pause") { model.togglePause() }
                Button("−10 s") { model.seek(-10) }
                Button("+10 s") { model.seek(10) }
                Button("Reset view") { model.resetView() }
                Button("Center here") { model.centerHere() }
                Button("90°") { model.renderer?.fieldOfView = 90 }
                Button("Snapshot") { model.snapshot() }
            }
        }
        .buttonStyle(.bordered)
        .font(.footnote)
        .padding(8)
        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .onChange(of: model.kind) { model.applyPresentation() }
        .onChange(of: model.layout) { model.applyPresentation() }
        .onChange(of: model.megapixelLimit) { model.applyPresentation() }
        .onChange(of: model.isExtendedRange) { model.restart() }
        .onChange(of: model.isWide) { model.restart() }
    }
}

/// The Metal layer the picture is drawn on, with the gestures that turn the camera.
struct PictureView: UIViewRepresentable {
    let model: ProbeModel

    func makeUIView(context: Context) -> MetalView {
        let view = MetalView()
        view.model = model
        return view
    }

    func updateUIView(_ view: MetalView, context: Context) {}
}

final class MetalView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var model: ProbeModel?
    private var renderer: WindowRenderer?
    private var fieldAtPinchStart: Float = 90

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged)))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let layer = layer as? CAMetalLayer, let window else { return }
        let scale = window.screen.nativeScale
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        if renderer == nil, let made = WindowRenderer(layer: layer) {
            renderer = made
            model?.attach(made)
        }
        renderer?.interfaceOrientation = window.windowScene?.interfaceOrientation ?? .portrait
    }

    @objc private func dragged(_ recognizer: UIPanGestureRecognizer) {
        guard let renderer, renderer.isSurface else { return }
        let moved = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        // The picture follows the finger: a point of it stays under it.
        let perPoint = renderer.fieldOfView * .pi / 180 / Float(max(bounds.width, bounds.height))
        renderer.yaw += Float(moved.x) * perPoint
        if renderer.canTilt {
            renderer.pitch = min(.pi / 2, max(-.pi / 2, renderer.pitch + Float(moved.y) * perPoint))
        }
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        guard let renderer else { return }
        if recognizer.state == .began { fieldAtPinchStart = renderer.fieldOfView }
        renderer.fieldOfView = min(120, max(30, fieldAtPinchStart / Float(recognizer.scale)))
    }
}
