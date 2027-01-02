import SwiftUI

/// What the file's frames are taken for, as a section of the settings panel's Picture page.
/// It is found out by itself and seldom changed, so it is one line that says what it is;
/// choosing another, and what each part rests on, is a page further in (`FormatChoices`).
struct FormatSection: View {
    @Environment(PlaybackCoordinator.self) private var coordinator
    let choose: () -> Void

    var body: some View {
        Section {
            FormatSummary(presentation: coordinator.presentation, action: choose)
            if let undrawn = coordinator.undrawnProjection, coordinator.source(of: .projection) != .choice {
                Label("This file says its projection is “\(undrawn)”, which Yoru cannot show yet.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The whole format on one page: the surface, then how the eyes are packed on it, so that
/// setting both takes no way back between them. Those two never move; what only some of
/// their values can be set to comes under both. Each choice shows at once.
struct FormatChoices: View {
    @Environment(PlaybackCoordinator.self) private var coordinator
    let back: () -> Void

    var body: some View {
        let presentation = coordinator.presentation
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 10) {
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
                    Button("Picture", systemImage: "chevron.left", action: back)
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

/// The format as it is now, both its parts in a line, and the way to change it.
private struct FormatSummary: View {
    let presentation: Presentation
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                ProjectionGlyph(projection: presentation.projection, size: .small)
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

/// A surface to choose, with a drawing of it over its name. The one chosen is told by a
/// brighter plate, a rim, a tick and heavier writing: never by color, and not by the look of
/// being looked at.
private struct ProjectionTile: View {
    let kind: ProjectionKind
    let isChosen: Bool
    let action: () -> Void

    // No tighter than the form's own corners, which would cut into the outer tiles.
    private static let plate = RoundedRectangle(cornerRadius: 30, style: .continuous)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ProjectionGlyph(projection: Projection(kind))
                Text(shortName)
                    .font(.subheadline)
                    .fontWeight(isChosen ? .bold : .medium)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 104)
            .background(.white.opacity(isChosen ? 0.22 : 0.08), in: Self.plate)
            .choiceMark(isChosen, in: Self.plate)
            .contentShape(.interaction, Self.plate)
            .litWhenLookedAt(in: Self.plate)
        }
        .bareButtonStyle()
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
