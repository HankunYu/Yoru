import SwiftUI

/// The settings panel's page for what only the headset has: what is done while
/// watching in the space, and what the file's frames are taken for.
///
/// The second is found out by itself and seldom changed, so it is two lines that say
/// what it is and what that rests on; choosing another is a page further in.
struct SpacePage: View {
    @Environment(PlaybackCoordinator.self) private var coordinator
    @State private var detail: PresentationPart?

    var body: some View {
        switch detail {
        case nil: home
        case .projection: ProjectionChoices { detail = nil }
        case .layout: LayoutChoices { detail = nil }
        }
    }

    @ViewBuilder private var home: some View {
        let presentation = coordinator.presentation
        let isInSpace = coordinator.place == .space
        VStack(alignment: .leading, spacing: 10) {
            SpaceHeading(title: "Viewing")
            if !presentation.isImmersive {
                SpaceToggle(
                    title: "Watch in the Space", detail: "The picture stays flat", symbol: "visionpro",
                    isOn: Binding(get: { isInSpace }, set: { coordinator.setPlace($0 ? .space : .window) })
                )
                .padding(.horizontal, 16)
                .frame(minHeight: 72)
                .background(.white.opacity(0.09), in: SpaceMetrics.plate)
            }
            if isInSpace {
                HStack(spacing: 16) {
                    SpaceAction(title: "Recenter in \(PlaybackCoordinator.recenterDelay) Seconds", symbol: "scope") {
                        coordinator.recenterSoon()
                    }
                    SpaceAction(title: "Level Picture", symbol: "arrow.up.and.down") {
                        coordinator.stage.level()
                    }
                }
                // Nothing to turn while the space is not there yet.
                .disabled(!coordinator.isSpaceOpen)
                if !presentation.isImmersive {
                    SpaceToggle(
                        title: "Dark Surroundings", symbol: "moon",
                        isOn: Binding(get: { coordinator.darkensSurroundings }, set: { coordinator.darkensSurroundings = $0 })
                    )
                    .padding(.horizontal, 16)
                    .frame(minHeight: SpaceMetrics.row)
                }
                SpaceToggle(
                    title: "Hand Gestures", symbol: "hand.raised",
                    isOn: Binding(get: { coordinator.usesHandPoses }, set: { coordinator.usesHandPoses = $0 })
                )
                .padding(.horizontal, 16)
                .frame(minHeight: SpaceMetrics.row)
            }

            SpaceHeading(title: "Video Format") {
                // Only where there is something of the user's to let go of.
                if !coordinator.chosenParts.isEmpty {
                    Button {
                        coordinator.restoreAutomaticPresentation()
                    } label: {
                        Label("Restore Automatic", systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(.white.opacity(0.1), in: .capsule)
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(GazeRowStyle(cornerRadius: 22))
                }
            }
            .padding(.top, 8)
            FormatSummary(
                glyph: .projection(presentation.projection), title: "Projection",
                source: source(of: .projection), value: Self.name(of: presentation.projection)
            ) { detail = .projection }
            if let undrawn = coordinator.undrawnProjection, coordinator.source(of: .projection) != .choice {
                Label("This file says its projection is “\(undrawn)”, which Yoru cannot show yet.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
            FormatSummary(
                glyph: .layout(presentation.layout, swapsEyes: presentation.swapsEyes), title: "Stereo Layout",
                source: source(of: .layout), value: Self.name(of: presentation)
            ) { detail = .layout }
        }
    }

    /// What a part rests on, in a word; while the file is still being looked into,
    /// that it is.
    private func source(of part: PresentationPart) -> String {
        let source = coordinator.source(of: part)
        if source != .choice, coordinator.isReadingFile { return String(localized: "Reading…") }
        return switch source {
        case .declaration: String(localized: "From the File")
        case .name: String(localized: "From the File Name")
        case .picture: String(localized: "From the Picture")
        case .nothing: String(localized: "Default")
        case .choice: String(localized: "Adjusted")
        }
    }

    static func name(of kind: ProjectionKind) -> String {
        switch kind {
        case .flat: String(localized: "Flat")
        case .equirectangular180: String(localized: "180° Equirectangular")
        case .equirectangular360: String(localized: "360° Equirectangular")
        case .fisheye: String(localized: "Fisheye")
        case .cubemap: String(localized: "360° Cubemap")
        case .equiAngularCubemap: String(localized: "360° Equi-Angular Cubemap (EAC)")
        }
    }

    /// A projection with what it is set to.
    static func name(of projection: Projection) -> String {
        switch projection {
        case .fisheye(let fieldOfView):
            "\(name(of: .fisheye)) \(fieldOfView.formatted())°"
        case .equirectangular(let region) where projection.kind == nil:
            // A part of the sphere that only a file declares.
            String(localized: "\(Int(region.longitudeSpan.rounded()))° Equirectangular")
        default:
            projection.kind.map(name(of:)) ?? ""
        }
    }

    static func name(of layout: StereoLayout) -> String {
        switch layout {
        case .mono: String(localized: "Mono (2D)")
        case .sideBySide: String(localized: "Side by Side (SBS)")
        case .overUnder: String(localized: "Top-Bottom (TB)")
        }
    }

    /// Which eye comes first, said for the layout it is in.
    static func eyeOrder(of presentation: Presentation) -> String {
        switch (presentation.layout, presentation.swapsEyes) {
        case (.overUnder, true): String(localized: "Right Eye on Top")
        case (.overUnder, false): String(localized: "Left Eye on Top")
        case (_, true): String(localized: "Right Eye on the Left")
        case (_, false): String(localized: "Left Eye on the Left")
        }
    }

    /// The layout with what else is set of it, the eyes' order only where it is not
    /// the usual.
    private static func name(of presentation: Presentation) -> String {
        guard presentation.layout != .mono else { return name(of: .mono) }
        var parts = [name(of: presentation.layout)]
        if presentation.packing == .half {
            parts.append(presentation.layout == .sideBySide ? String(localized: "Half Width") : String(localized: "Half Height"))
        }
        if presentation.swapsEyes { parts.append(eyeOrder(of: presentation)) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Further in

/// The surfaces to choose from, each always in its place, and under them what the
/// chosen one is set to.
private struct ProjectionChoices: View {
    @Environment(PlaybackCoordinator.self) private var coordinator
    let back: () -> Void

    var body: some View {
        let projection = coordinator.presentation.projection
        VStack(alignment: .leading, spacing: 12) {
            SpaceBackRow(title: "Projection", back: back)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(ProjectionKind.allCases) { kind in
                    SpaceTile(
                        glyph: .projection(Projection(kind)), title: Self.shortName(of: kind), isChosen: projection.kind == kind
                    ) {
                        choose(kind)
                    }
                    .accessibilityLabel(SpacePage.name(of: kind))
                }
            }
            switch projection {
            case .fisheye(let fieldOfView):
                SpaceHeading(title: "Field of View") {
                    if let declared = declaredField {
                        Text("Detected: \(declared.formatted())°")
                            .font(.subheadline)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(fields(with: fieldOfView), id: \.self) { field in
                        SpaceOption(title: "\(field.formatted())°", isChosen: field == fieldOfView) {
                            update { $0.projection = .fisheye(fieldOfView: field) }
                        }
                    }
                }
            case .cubemap(let faces, let inset) where faces != .equiAngular:
                SpaceHeading(title: "360° Cubemap")
                SpaceToggle(
                    title: "Top and Bottom Faces Turned",
                    isOn: Binding(
                        get: { faces == .turned },
                        set: { isTurned in update { $0.projection = .cubemap(isTurned ? .turned : .standard, inset: inset) } }
                    )
                )
                .padding(.horizontal, 4)
                .frame(minHeight: SpaceMetrics.row)
            case .cubemap:
                // The whole name of what its tile says in short.
                SpaceHeading(name: SpacePage.name(of: .equiAngularCubemap))
            default:
                EmptyView()
            }
        }
    }

    /// The field of view the file is taken to have by itself, if it is a fisheye's.
    private var declaredField: Double? {
        guard coordinator.reading.projectionSource != .nothing,
              case .fisheye(let fieldOfView) = coordinator.reading.presentation.projection else { return nil }
        return fieldOfView
    }

    /// The fields of view on offer, with the file's own and the one chosen among them.
    private func fields(with current: Double) -> [Double] {
        (Projection.fisheyeFields + [declaredField, current].compactMap { $0 }).sorted()
            .reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }

    /// Choosing the kind already shown changes nothing of what it is set to; choosing
    /// the kind the file is taken for brings back the file's own settings.
    private func choose(_ kind: ProjectionKind) {
        guard coordinator.presentation.projection.kind != kind else { return }
        let read = coordinator.reading.presentation.projection
        update { $0.projection = read.kind == kind ? read : Projection(kind) }
    }

    private func update(_ change: (inout Presentation) -> Void) {
        var presentation = coordinator.presentation
        change(&presentation)
        coordinator.setPresentation(presentation)
    }

    private static func shortName(of kind: ProjectionKind) -> String {
        switch kind {
        case .cubemap: String(localized: "Cubemap")
        case .equiAngularCubemap: String(localized: "EAC")
        default: SpacePage.name(of: kind)
        }
    }
}

/// How the eyes are packed: one of three layouts, then each eye whole or squeezed,
/// then which comes first. Three kinds of choice, each drawn as what it is.
private struct LayoutChoices: View {
    @Environment(PlaybackCoordinator.self) private var coordinator
    let back: () -> Void

    var body: some View {
        let presentation = coordinator.presentation
        VStack(alignment: .leading, spacing: 12) {
            SpaceBackRow(title: "Stereo Layout", back: back)
            HStack(spacing: 12) {
                ForEach(StereoLayout.allCases) { layout in
                    SpaceTile(
                        glyph: .layout(layout, swapsEyes: presentation.swapsEyes), title: SpacePage.name(of: layout),
                        isChosen: presentation.layout == layout, glyphScale: 1.3
                    ) {
                        update { $0.layout = layout }
                    }
                }
            }
            if presentation.layout != .mono {
                let isAcross = presentation.layout == .sideBySide
                SpaceHeading(title: isAcross ? "Each Eye’s Width" : "Each Eye’s Height")
                HStack(spacing: 16) {
                    SpaceOption(
                        title: isAcross ? String(localized: "Full Width") : String(localized: "Full Height"),
                        isChosen: presentation.packing == .full
                    ) {
                        update { $0.packing = .full }
                    }
                    SpaceOption(
                        title: isAcross ? String(localized: "Half Width") : String(localized: "Half Height"),
                        isChosen: presentation.packing == .half
                    ) {
                        update { $0.packing = .half }
                    }
                }
                SpaceToggle(
                    title: "Swap Eyes", state: SpacePage.eyeOrder(of: presentation),
                    isOn: Binding(get: { presentation.swapsEyes }, set: { swaps in update { $0.swapsEyes = swaps } })
                )
                .padding(.horizontal, 4)
                .frame(minHeight: SpaceMetrics.row)
            }
        }
    }

    private func update(_ change: (inout Presentation) -> Void) {
        var presentation = coordinator.presentation
        change(&presentation)
        coordinator.setPresentation(presentation)
    }
}

// MARK: - Parts

private enum SpaceMetrics {
    static let row: CGFloat = 60
    static let radius: CGFloat = 18
    static let plate = RoundedRectangle(cornerRadius: radius, style: .continuous)
}

/// A group's name, with room for one thing at its end.
private struct SpaceHeading<Trailing: View>: View {
    let title: Text
    @ViewBuilder var trailing: Trailing

    init(title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = Text(title)
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            title
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 12)
            trailing
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .frame(minHeight: 22)
    }
}

extension SpaceHeading where Trailing == EmptyView {
    init(title: LocalizedStringKey) {
        self.init(title: title) { EmptyView() }
    }

    /// A name that is already in the user's language.
    init(name: String) {
        title = Text(verbatim: name)
        trailing = EmptyView()
    }
}

/// Something done at once: a symbol and a verb, and no mark of being chosen.
private struct SpaceAction: View {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 72)
                .background(.white.opacity(0.13), in: .rect(cornerRadius: 30, style: .continuous))
        }
        .buttonStyle(GazeRowStyle(cornerRadius: 30))
    }
}

/// A switch with its name, and its state in words before it: told by where the knob
/// is and by what is written, not by its color.
private struct SpaceToggle: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    var symbol: String?
    /// What is written for the state; "On" or "Off" where nothing else is given.
    var state: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 20))
                        .frame(width: 26)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 12)
                Text(state ?? (isOn ? String(localized: "On") : String(localized: "Off")))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .tint(Theme.accent)
    }
}

/// One part of the format as it is now: a drawing of it, its name and what that rests
/// on over the value, and the way further in. One target, all of it.
private struct FormatSummary: View {
    let glyph: FormatGlyph.Subject
    let title: LocalizedStringKey
    let source: String
    let value: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                FormatGlyph(subject: glyph)
                VStack(alignment: .leading, spacing: 2) {
                    (Text(title) + Text(verbatim: " · \(source)"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(value)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 82)
            .background(.white.opacity(0.09), in: SpaceMetrics.plate)
        }
        .buttonStyle(GazeRowStyle(cornerRadius: SpaceMetrics.radius))
    }
}

/// The way back to the page's first face, and the name of this one.
private struct SpaceBackRow: View {
    let title: LocalizedStringKey
    let back: () -> Void

    var body: some View {
        ZStack {
            Text(title)
                .font(.headline)
            HStack {
                Button(action: back) {
                    Label("Space", systemImage: "chevron.left")
                        .font(.body.weight(.medium))
                        .padding(.leading, 12)
                        .padding(.trailing, 16)
                        .frame(minHeight: 44)
                        .background(.white.opacity(0.12), in: .capsule)
                }
                .buttonStyle(GazeRowStyle(cornerRadius: 22))
                Spacer()
            }
        }
        .frame(minHeight: 52)
    }
}

/// The marks of the one chosen among several: a brighter plate, a rim, a tick in a
/// corner and heavier writing, all four, so that none of it is told by color and
/// being looked at does not look the same.
private struct ChosenPlate: ViewModifier {
    let isChosen: Bool

    func body(content: Content) -> some View {
        content
            .fontWeight(isChosen ? .bold : .medium)
            .background(.white.opacity(isChosen ? 0.22 : 0.08), in: SpaceMetrics.plate)
            .overlay {
                SpaceMetrics.plate
                    .strokeBorder(.white.opacity(isChosen ? 0.85 : 0), lineWidth: 1.5)
            }
            .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// One of several to choose, with a drawing of what it is over its name.
private struct SpaceTile: View {
    let glyph: FormatGlyph.Subject
    let title: String
    let isChosen: Bool
    var glyphScale: CGFloat = 1
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                FormatGlyph(subject: glyph, scale: glyphScale)
                Text(title)
                    .font(.subheadline)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 96 + (glyphScale - 1) * 40)
            .overlay(alignment: .topTrailing) {
                if isChosen {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black.opacity(0.75), .white)
                        .padding(8)
                }
            }
            .modifier(ChosenPlate(isChosen: isChosen))
        }
        .buttonStyle(GazeRowStyle(cornerRadius: SpaceMetrics.radius))
    }
}

/// One of a few values to choose, by its name alone.
private struct SpaceOption: View {
    let title: String
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.bold))
                }
                Text(title)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: SpaceMetrics.row)
            .modifier(ChosenPlate(isChosen: isChosen))
        }
        .buttonStyle(GazeRowStyle(cornerRadius: SpaceMetrics.radius))
    }
}

/// A line drawing of a projection or of a stereo layout, 48 by 40 at its own size:
/// the surface's outline in white, what is only there to tell it apart fainter.
struct FormatGlyph: View {
    enum Subject: Equatable {
        case projection(Projection)
        case layout(StereoLayout, swapsEyes: Bool)
    }

    let subject: Subject
    var scale: CGFloat = 1

    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: scale, y: scale)
            switch subject {
            case .projection(let projection): draw(projection, in: &context)
            case .layout(let layout, let swapsEyes): draw(layout, swapsEyes: swapsEyes, in: &context)
            }
        }
        .frame(width: 48 * scale, height: 40 * scale)
        .accessibilityHidden(true)
    }

    private static let line = StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round)

    private func stroke(_ path: Path, faint: Bool = false, in context: inout GraphicsContext) {
        context.stroke(path, with: .color(.white.opacity(faint ? 0.55 : 1)), style: Self.line)
    }

    private func draw(_ projection: Projection, in context: inout GraphicsContext) {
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

    private func draw(_ layout: StereoLayout, swapsEyes: Bool, in context: inout GraphicsContext) {
        let (first, second) = swapsEyes ? ("R", "L") : ("L", "R")
        func letter(_ letter: String, at point: CGPoint) {
            context.draw(
                Text(verbatim: letter).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white), at: point
            )
        }
        switch layout {
        case .mono:
            stroke(Path(roundedRect: CGRect(x: 4, y: 6, width: 40, height: 28), cornerRadius: 4), in: &context)
        case .sideBySide:
            var frame = Path(roundedRect: CGRect(x: 4, y: 6, width: 40, height: 28), cornerRadius: 4)
            frame.move(to: CGPoint(x: 24, y: 6))
            frame.addLine(to: CGPoint(x: 24, y: 34))
            stroke(frame, in: &context)
            letter(first, at: CGPoint(x: 14, y: 20))
            letter(second, at: CGPoint(x: 34, y: 20))
        case .overUnder:
            var frame = Path(roundedRect: CGRect(x: 4, y: 3, width: 40, height: 34), cornerRadius: 4)
            frame.move(to: CGPoint(x: 4, y: 20))
            frame.addLine(to: CGPoint(x: 44, y: 20))
            stroke(frame, in: &context)
            letter(first, at: CGPoint(x: 24, y: 11.5))
            letter(second, at: CGPoint(x: 24, y: 28.5))
        }
    }
}
