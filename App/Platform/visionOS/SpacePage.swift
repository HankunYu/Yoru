import SwiftUI

/// The settings panel's page for what only the headset has: how the picture is watched
/// in the space, and what the file's frames are taken for. Sections of the panel's form.
///
/// The second is found out by itself and seldom changed, so it is one line that says
/// what it is; choosing another, and what each part rests on, is a page further in.
struct SpacePage: View {
    @Environment(PlaybackCoordinator.self) private var coordinator
    @State private var choosesFormat = false

    var body: some View {
        if choosesFormat {
            FormatChoices { choosesFormat = false }
        } else {
            home
        }
    }

    @ViewBuilder private var home: some View {
        let presentation = coordinator.presentation
        let isInSpace = coordinator.place == .space
        Section("Viewing") {
            if !presentation.isImmersive {
                SpaceToggle(
                    title: "Watch in the Space", detail: "The picture stays flat", symbol: "visionpro",
                    isOn: Binding(get: { isInSpace }, set: { coordinator.setPlace($0 ? .space : .window) })
                )
            }
            if isInSpace {
                if !presentation.isImmersive {
                    SpaceToggle(
                        title: "Dark Surroundings", symbol: "moon",
                        isOn: Binding(get: { coordinator.darkensSurroundings }, set: { coordinator.darkensSurroundings = $0 })
                    )
                }
                if coordinator.showsRoom {
                    SpaceToggle(
                        title: "Dim Room", symbol: "moon.haze",
                        isOn: Binding(get: { coordinator.dimsRoom }, set: { coordinator.dimsRoom = $0 })
                    )
                }
                SpaceToggle(
                    title: "Hand Gestures", symbol: "hand.raised",
                    isOn: Binding(get: { coordinator.usesHandPoses }, set: { coordinator.usesHandPoses = $0 })
                )
            }
            if #available(visionOS 27, *), !presentation.isImmersive, !isInSpace {
                ScreenLightingControls(coordinator: coordinator)
            }
        }
        #if DEBUG
        // For trying out on the headset; goes when one is chosen.
        Section {
            Picker(selection: Binding(get: { coordinator.hdrWhite }, set: { coordinator.setHDRWhite($0) })) {
                ForEach([Float(203), 140, 100], id: \.self) { Text(verbatim: "\(Int($0))").tag($0) }
            } label: {
                Text(verbatim: "HDR 白色亮度")
            }
            .pickerStyle(.segmented)
        } header: {
            Text(verbatim: "HDR 白色亮度（测试）")
        }
        #endif
        Section {
            FormatSummary(presentation: presentation) { choosesFormat = true }
            if let undrawn = coordinator.undrawnProjection, coordinator.source(of: .projection) != .choice {
                Label("This file says its projection is “\(undrawn)”, which Yoru cannot show yet.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Further in

/// The whole format on one page: the surface, then how the eyes are packed on it, so that
/// setting both takes no way back between them. Those two never move; what only some of
/// their values can be set to comes under both. Each choice shows at once.
private struct FormatChoices: View {
    @Environment(PlaybackCoordinator.self) private var coordinator
    let back: () -> Void

    var body: some View {
        let presentation = coordinator.presentation
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(ProjectionKind.allCases) { kind in
                    ProjectionTile(kind: kind, isChosen: presentation.projection.kind == kind) {
                        coordinator.picture.choose(kind)
                    }
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Button("Space", systemImage: "chevron.left", action: back)
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.circle)
                        .quietButton()
                    Text("Video Format")
                }
                PartHeader(title: "Projection", part: .projection)
            }
        }
        Section {
            Picker("Stereo Layout", selection: binding(\.layout)) {
                ForEach(StereoLayout.allCases) { layout in
                    Text(PresentationNames.name(of: layout)).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            PartHeader(title: "Stereo Layout", part: .layout)
        }
        if hasDetails(presentation) {
            Section {
                projectionDetails(presentation.projection)
                if presentation.layout != .mono { layoutDetails(presentation) }
            }
        }
        // Only where there is something of the user's to let go of.
        if !coordinator.chosenParts.isEmpty {
            Section {
                Button("Restore Automatic") { coordinator.restoreAutomaticPresentation() }
            }
        }
    }

    private func hasDetails(_ presentation: Presentation) -> Bool {
        if presentation.layout != .mono { return true }
        return switch presentation.projection {
        case .fisheye: true
        case .cubemap(let faces, _): faces != .equiAngular
        default: false
        }
    }

    @ViewBuilder private func projectionDetails(_ projection: Projection) -> some View {
        switch projection {
        case .fisheye(let fieldOfView):
            Picker(selection: Binding(
                get: { fieldOfView }, set: { field in coordinator.picture.update { $0.projection = .fisheye(fieldOfView: field) } }
            )) {
                ForEach(fields(with: fieldOfView), id: \.self) { field in
                    Text(verbatim: "\(field.formatted())°").tag(field)
                }
            } label: {
                Text("Field of View")
                if let declared = declaredField {
                    Text("Detected: \(declared.formatted())°")
                }
            }
        case .cubemap(let faces, let inset) where faces != .equiAngular:
            Toggle("Top and Bottom Faces Turned", isOn: Binding(
                get: { faces == .turned },
                set: { isTurned in coordinator.picture.update { $0.projection = .cubemap(isTurned ? .turned : .standard, inset: inset) } }
            ))
            .tint(Theme.accent)
        default:
            EmptyView()
        }
    }

    /// Each eye whole or squeezed, and which comes first.
    @ViewBuilder private func layoutDetails(_ presentation: Presentation) -> some View {
        let isAcross = presentation.layout == .sideBySide
        Picker(isAcross ? "Each Eye’s Width" : "Each Eye’s Height", selection: binding(\.packing)) {
            Text(isAcross ? "Full Width" : "Full Height").tag(Packing.full)
            Text(isAcross ? "Half Width" : "Half Height").tag(Packing.half)
        }
        Toggle(isOn: binding(\.swapsEyes)) {
            Text("Swap Eyes")
            Text(verbatim: PresentationNames.eyeOrder(of: presentation))
        }
        .tint(Theme.accent)
    }

    private var declaredField: Double? { coordinator.picture.readFisheyeField }

    /// The fields of view on offer, with the file's own and the one chosen among them.
    private func fields(with current: Double) -> [Double] {
        (Projection.fisheyeFields + [declaredField, current].compactMap { $0 }).sorted()
            .reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }

    private func binding<Value>(_ part: WritableKeyPath<Presentation, Value>) -> Binding<Value> {
        Binding(
            get: { coordinator.presentation[keyPath: part] },
            set: { value in coordinator.picture.update { $0[keyPath: part] = value } }
        )
    }
}

// MARK: - Parts

/// A switch with a symbol, and a line under its name where there is more to say.
private struct SpaceToggle: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    let symbol: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingLabel(title, detail: detail, symbol: symbol)
        }
        .tint(Theme.accent)
    }
}

/// The format as it is now, both its parts in a line, and the way to change it.
private struct FormatSummary: View {
    let presentation: Presentation
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                ProjectionGlyph(projection: presentation.projection)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Video Format")
                    Text(verbatim: "\(PresentationNames.name(of: presentation.projection)) · \(PresentationNames.summary(of: presentation))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
    }
}

/// The name of one part of the format over its choices, and what it rests on.
private struct PartHeader: View {
    @Environment(PlaybackCoordinator.self) private var coordinator
    let title: LocalizedStringKey
    let part: PresentationPart

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(PresentationNames.source(of: part, in: coordinator.picture))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// A surface to choose, with a drawing of it over its name. The one chosen
/// is told by a brighter plate, a rim, a tick and heavier writing: never by color, and
/// not by the look of being looked at.
private struct ProjectionTile: View {
    let kind: ProjectionKind
    let isChosen: Bool
    let action: () -> Void

    private static let plate = RoundedRectangle(cornerRadius: 18, style: .continuous)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ProjectionGlyph(projection: Projection(kind))
                Text(shortName)
                    .font(.subheadline)
                    .fontWeight(isChosen ? .bold : .medium)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 84)
            .overlay(alignment: .topTrailing) {
                if isChosen {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black.opacity(0.75), .white)
                        .padding(8)
                }
            }
            .background(.white.opacity(isChosen ? 0.22 : 0.08), in: Self.plate)
            .overlay { Self.plate.strokeBorder(.white.opacity(isChosen ? 0.85 : 0), lineWidth: 1.5) }
            .contentShape([.interaction, .hoverEffect], Self.plate)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PresentationNames.name(of: kind))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var shortName: String {
        switch kind {
        case .cubemap: String(localized: "Cubemap")
        case .equiAngularCubemap: String(localized: "EAC")
        default: PresentationNames.name(of: kind)
        }
    }
}

/// A line drawing of a projection, 48 by 40: the surface's outline in white, what is
/// only there to tell it apart fainter.
private struct ProjectionGlyph: View {
    let projection: Projection

    var body: some View {
        Canvas { context, _ in draw(in: &context) }
            .frame(width: 48, height: 40)
            .accessibilityHidden(true)
    }

    private static let line = StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round)

    private func stroke(_ path: Path, faint: Bool = false, in context: inout GraphicsContext) {
        context.stroke(path, with: .color(.white.opacity(faint ? 0.55 : 1)), style: Self.line)
    }

    private func draw(in context: inout GraphicsContext) {
        switch projection {
        case .flat:
            stroke(Path(roundedRect: CGRect(x: 5, y: 8, width: 38, height: 24), cornerRadius: 4), in: &context)
        case .equirectangular(let region) where region.longitudeSpan <= 180:
            // The half ahead: a dome open toward the viewer.
            var dome = Path()
            dome.addArc(center: CGPoint(x: 24, y: 31), radius: 18, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            stroke(dome, in: &context)
            var lines = Path()
            lines.move(to: CGPoint(x: 6, y: 31))
            lines.addQuadCurve(to: CGPoint(x: 42, y: 31), control: CGPoint(x: 24, y: 37))
            lines.move(to: CGPoint(x: 24, y: 13))
            lines.addQuadCurve(to: CGPoint(x: 24, y: 34), control: CGPoint(x: 33, y: 21))
            lines.move(to: CGPoint(x: 9, y: 22))
            lines.addQuadCurve(to: CGPoint(x: 39, y: 22), control: CGPoint(x: 24, y: 27))
            stroke(lines, faint: true, in: &context)
        case .equirectangular:
            stroke(Path(ellipseIn: CGRect(x: 8, y: 4, width: 32, height: 32)), in: &context)
            var lines = Path(ellipseIn: CGRect(x: 17, y: 4, width: 14, height: 32))
            lines.addEllipse(in: CGRect(x: 8, y: 14.5, width: 32, height: 11))
            stroke(lines, faint: true, in: &context)
        case .fisheye:
            // A grid bulging outward, as the lens bends it.
            stroke(Path(ellipseIn: CGRect(x: 7, y: 3, width: 34, height: 34)), in: &context)
            var lines = Path()
            lines.move(to: CGPoint(x: 17, y: 5))
            lines.addQuadCurve(to: CGPoint(x: 17, y: 35), control: CGPoint(x: 10, y: 20))
            lines.move(to: CGPoint(x: 31, y: 5))
            lines.addQuadCurve(to: CGPoint(x: 31, y: 35), control: CGPoint(x: 38, y: 20))
            lines.move(to: CGPoint(x: 9, y: 13))
            lines.addQuadCurve(to: CGPoint(x: 39, y: 13), control: CGPoint(x: 24, y: 6))
            lines.move(to: CGPoint(x: 9, y: 27))
            lines.addQuadCurve(to: CGPoint(x: 39, y: 27), control: CGPoint(x: 24, y: 34))
            stroke(lines, faint: true, in: &context)
            context.fill(Path(ellipseIn: CGRect(x: 22.6, y: 18.6, width: 2.8, height: 2.8)), with: .color(.white))
        case .cubemap(let faces, _):
            // Six faces, three across; the equi-angular one's are spaced by angle.
            stroke(Path(roundedRect: CGRect(x: 6, y: 8, width: 36, height: 24), cornerRadius: 3), in: &context)
            var lines = Path()
            for x in [18.0, 30] {
                lines.move(to: CGPoint(x: x, y: 8))
                lines.addLine(to: CGPoint(x: x, y: 32))
            }
            lines.move(to: CGPoint(x: 6, y: 20))
            lines.addLine(to: CGPoint(x: 42, y: 20))
            if faces == .equiAngular {
                for x in [8.0, 20, 32] {
                    lines.move(to: CGPoint(x: x, y: 14))
                    lines.addQuadCurve(to: CGPoint(x: x + 8, y: 14), control: CGPoint(x: x + 4, y: 12))
                    lines.move(to: CGPoint(x: x, y: 26))
                    lines.addQuadCurve(to: CGPoint(x: x + 8, y: 26), control: CGPoint(x: x + 4, y: 28))
                }
            }
            stroke(lines, faint: true, in: &context)
        }
    }
}

@available(visionOS 27, *)
private struct ScreenLightingControls: View {
    @Bindable var coordinator: PlaybackCoordinator

    var body: some View {
        SpaceToggle(title: "Screen Lighting", symbol: "lightbulb", isOn: $coordinator.screenLighting)
        if coordinator.screenLighting {
            Slider(value: $coordinator.lightStrength, in: 0.1...3, step: 0.1) {
                Text("Screen Lighting")
            } minimumValueLabel: {
                Image(systemName: "sun.min")
            } maximumValueLabel: {
                Image(systemName: "sun.max")
            }
            .labelsHidden()
        }
    }
}
