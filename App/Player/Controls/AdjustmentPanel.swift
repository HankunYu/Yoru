import SwiftUI

/// The second-level panel that slides in beside or below the picture. It holds one of two
/// things: the adjustments (how the file looks and sounds) or the contents (where to go in
/// it: playlist and chapters). Playback continues while it is open.
struct SidePanel: View {
    let model: PlayerModel
    /// What is in it, for a panel that always holds the same; nil for one panel that
    /// goes by what the model says.
    var content: SidePanelContent?

    var body: some View {
        VStack(spacing: 0) {
            if model.adjustmentsRiseFromBottom {
                Capsule()
                    .fill(.white.opacity(0.35))
                    .frame(width: 36, height: 5)
                    .padding(.top, 8)
                    .accessibilityHidden(true)
            }
            switch content ?? model.sidePanelContent {
            case .adjustments: AdjustmentPanel(model: model)
            case .contents: ContentsPanel(model: model)
            case .info: InfoPanel(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #if !os(visionOS)
        .foregroundStyle(.white)
        #endif
        .modifier(SidePanelOutline())
    }
}

/// Gives the panel its surface and cuts the scrolling content off along the same outline,
/// not its bounding box.
private struct SidePanelOutline: ViewModifier {
    private static let minimumRadius: CGFloat = 22

    func body(content: Content) -> some View {
        #if os(visionOS)
        // One surface, the system's glass, as the bar and its popover have: the panel
        // floats by the bar, clear of the display's corners.
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        content.clipShape(shape).glassBackgroundEffect(in: shape)
        #else
        if #available(iOS 26, *) {
            // Concentric with the display's own corners, whatever the panel's distance from them.
            outlined(content, by: ConcentricRectangle(corners: .concentric(minimum: .fixed(Self.minimumRadius)), isUniform: true))
        } else {
            outlined(content, by: RoundedRectangle(cornerRadius: Self.minimumRadius, style: .continuous))
        }
        #endif
    }

    private func outlined(_ content: Content, by shape: some Shape) -> some View {
        content.clipShape(shape).surface(in: shape)
    }
}

/// The panel's top row: a segmented choice of pages and the close button.
struct SidePanelHeader<Page: Hashable>: View {
    let model: PlayerModel
    let pages: [(Page, LocalizedStringKey)]
    @Binding var selection: Page

    var body: some View {
        HStack(spacing: 10) {
            Picker("Page", selection: $selection) {
                ForEach(pages, id: \.0) { page, title in
                    Text(title).tag(page)
                }
            }
            .pickerStyle(.segmented)
            SidePanelCloseButton(model: model)
        }
        #if os(visionOS)
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 12)
        #else
        .padding(.horizontal, 14)
        .padding(.top, model.adjustmentsRiseFromBottom ? 8 : 14)
        .padding(.bottom, 14)
        #endif
    }
}

struct SidePanelCloseButton: View {
    let model: PlayerModel

    var body: some View {
        Button("Close", systemImage: "xmark") { model.hideAdjustments() }
            #if os(visionOS)
            .labelStyle(.iconOnly)
            .buttonBorderShape(.circle)
            .quietButton()
            #else
            .buttonStyle(GlassCircleButtonStyle())
            #endif
    }
}

extension View {
    /// Fades scrolling content out toward an edge it goes on beyond, instead of slicing
    /// through a row. At its end nothing is faded.
    func sidePanelScrollFade() -> some View {
        modifier(SidePanelScrollFade())
    }
}

private struct SidePanelScrollFade: ViewModifier {
    /// How strongly each edge fades, 0...1: with the first points scrolled past it, not
    /// all at once.
    private struct Edges: Equatable {
        var top = 0.0
        var bottom = 0.0
    }

    @State private var edges = Edges()

    private static let reach: CGFloat = 44

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Edges.self) { scroll in
                let above = scroll.contentOffset.y + scroll.contentInsets.top
                let below = scroll.contentSize.height + scroll.contentInsets.bottom
                    - scroll.contentOffset.y - scroll.containerSize.height
                return Edges(top: Self.strength(above), bottom: Self.strength(below))
            } action: { _, edges in
                self.edges = edges
            }
            .mask {
                VStack(spacing: 0) {
                    fade(edges.top, from: .top, to: .bottom)
                    Color.black
                    fade(edges.bottom, from: .bottom, to: .top)
                }
            }
    }

    private static func strength(_ hidden: CGFloat) -> Double {
        min(max(hidden / reach, 0), 1)
    }

    private func fade(_ strength: Double, from edge: UnitPoint, to inside: UnitPoint) -> some View {
        LinearGradient(colors: [.black.opacity(1 - strength), .black], startPoint: edge, endPoint: inside)
            .frame(height: Self.reach)
    }
}

/// Everything adjusted while watching, beyond picking a track: timing, subtitle appearance,
/// picture and playback. Changes apply at once, so they can be judged against the picture.
struct AdjustmentPanel: View {
    let model: PlayerModel
    @State private var tab = Self.lastTab

    // The page last looked at, for as long as the app runs: the panel opens where it
    // was left.
    private static var lastTab = Tab.allCases[0]

    private enum Tab: CaseIterable {
        case subtitles
        case audio
        case picture
        case playback

        var title: LocalizedStringKey {
            switch self {
            case .subtitles: "Subtitles"
            case .audio: "Audio"
            case .picture: "Picture"
            case .playback: "Playback"
            }
        }
    }

    var body: some View {
        SidePanelHeader(model: model, pages: Tab.allCases.map { ($0, $0.title) }, selection: $tab)
            .onChange(of: tab, initial: true) { _, page in
                Self.lastTab = page
                if page == .picture { model.refreshShaderLibrary() }
            }
        #if os(visionOS)
        // The system's form, as the settings' pages are.
        Form { page }
            .contentMargins(.top, 12, for: .scrollContent)
            .sidePanelScrollFade()
            // Each page from its top.
            .id(tab)
        #else
        ScrollView {
            VStack(spacing: 22) { page }
                .padding(.horizontal, 18)
                .padding(.bottom, 20)
        }
        .sidePanelScrollFade()
        #endif
    }

    @ViewBuilder private var page: some View {
        switch tab {
        case .subtitles: SubtitleAdjustments(model: model)
        case .audio: AudioAdjustments(model: model)
        case .picture: PictureAdjustments(model: model)
        case .playback: PlaybackAdjustments(model: model)
        }
    }
}

// MARK: - Tabs

private struct SubtitleAdjustments: View {
    let model: PlayerModel

    var body: some View {
        PanelSection {
            #if os(visionOS)
            Toggle("Show Subtitles", isOn: model.binding(.subtitlesVisible))
                .tint(Theme.accent)
            secondSubtitle
            #endif
            DelayRow(model: model, number: .subtitleDelay)
        }
        PanelSection {
            SliderRow(
                title: "Size",
                valueText: model.number(.subtitleScale).formatted(.percent.precision(.fractionLength(0))),
                value: model.binding(.subtitleScale),
                range: 0.5...2,
                step: 0.05
            )
            SliderRow(
                title: "Vertical Position",
                valueText: "\(Int(model.number(.subtitlePosition).rounded()))",
                value: model.binding(.subtitlePosition),
                range: 60...100,
                step: 1
            )
        }
        PanelSection {
            Row(title: "Color") { colorDots }
            SliderRow(
                title: "Outline",
                valueText: String(format: "%.1f", model.number(.subtitleOutline)),
                value: model.binding(.subtitleOutline),
                range: 0...6,
                step: 0.5
            )
            SliderRow(
                title: "Shadow",
                valueText: String(format: "%.1f", model.number(.subtitleShadow)),
                value: model.binding(.subtitleShadow),
                range: 0...4,
                step: 0.5
            )
            Toggle("Bold", isOn: model.binding(.subtitleBold))
                .tint(Theme.accent)
            Toggle("Background Box", isOn: Binding(
                get: { model.text(.subtitleBorderStyle) == "background-box" },
                set: { model.set(.subtitleBorderStyle, to: $0 ? "background-box" : "outline-and-shadow") }
            ))
            .tint(Theme.accent)
        }
        PanelSection {
            NotedToggle(
                title: "Override Styled Subtitles",
                note: "Subtitles with their own styling (ASS) keep it unless this is on.",
                isOn: Binding(
                    get: { model.text(.subtitleStyleOverride) == "force" },
                    set: { model.set(.subtitleStyleOverride, to: $0 ? "force" : "scale") }
                )
            )
        }
        PanelSection {
            Button("Use This Look as Default") { saveAsDefault() }
                .panelButton()
        }
        #if !os(visionOS)
        Toggle("Show Subtitles", isOn: model.binding(.subtitlesVisible))
            .tint(Theme.accent)
        if model.hostsSubtitles {
            Text(model.hostedSubtitleIsPicture
                ? "This subtitle is made of pictures, which can't be shown on a 180° or 360° video. Choose a text subtitle."
                : "On a 180° or 360° video subtitles are shown as plain text, without their own styling.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        secondSubtitle
        #endif
    }

    private var colorDots: some View {
        HStack(spacing: Self.dotSpacing) {
            ForEach(Self.colors, id: \.self) { color in
                Button {
                    model.set(.subtitleColor, to: color)
                } label: {
                    Circle()
                        .fill(Color(subtitleColor: color))
                        .frame(width: Self.dot, height: Self.dot)
                        .overlay {
                            Circle().strokeBorder(.white, lineWidth: isSelected(color) ? 2.5 : 0)
                                .padding(-4)
                        }
                        #if os(visionOS)
                        // Seen from a distance: not told by its ring alone.
                        .overlay {
                            if isSelected(color) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: Self.dot * 0.45, weight: .bold))
                                    .foregroundStyle(.black.opacity(0.75))
                            }
                        }
                        #endif
                        .frame(width: Self.dotTarget, height: Self.dotTarget)
                        #if os(visionOS)
                        .contentShape([.interaction, .hoverEffect], .circle)
                        #else
                        .contentShape(.rect)
                        #endif
                }
                .buttonStyle(.plain)
            }
        }
    }

    #if os(visionOS)
    // What is aimed at with the eyes has room of its own.
    private static let dot: CGFloat = 28
    private static let dotTarget: CGFloat = 52
    private static let dotSpacing: CGFloat = 0
    #else
    private static let dot: CGFloat = 26
    private static let dotTarget: CGFloat = 26
    private static let dotSpacing: CGFloat = 10
    #endif

    private var secondSubtitle: some View {
        #if os(visionOS)
        Picker("Second Subtitle", selection: Binding(
            get: { model.secondarySubtitleID },
            set: { id in model.selectSecondarySubtitle(model.subtitleTracks.first { $0.id == id }) }
        )) {
            Text("Off").tag(Int?.none)
            ForEach(model.subtitleTracks) { track in
                Text(track.displayName).tag(Int?.some(track.id))
            }
        }
        #else
        Row(title: "Second Subtitle") {
            Menu {
                Toggle("Off", isOn: Binding(
                    get: { model.secondarySubtitleID == nil },
                    set: { _ in model.selectSecondarySubtitle(nil) }
                ))
                ForEach(model.subtitleTracks) { track in
                    Toggle(track.displayName, isOn: Binding(
                        get: { model.secondarySubtitleID == track.id },
                        set: { _ in model.selectSecondarySubtitle(track) }
                    ))
                }
            } label: {
                Text(secondaryName)
                    .lineLimit(1)
                    .modifier(PanelChip())
            }
            .menuOrder(.fixed)
        }
        #endif
    }

    private var secondaryName: String {
        model.subtitleTracks.first { $0.id == model.secondarySubtitleID }?.displayName ?? String(localized: "Off")
    }

    /// `#AARRGGBB`, as mpv spells colors.
    private static let colors = ["#FFFFFFFF", "#FFFFE066", "#FF7FE0FF", "#FF9CF29C", "#FFFFA8C8"]

    private func isSelected(_ color: String) -> Bool {
        model.text(.subtitleColor).caseInsensitiveCompare(color) == .orderedSame
    }

    /// Writes the current look into mpv.conf, where Settings reads size and position too.
    private func saveAsDefault() {
        let previous = PlayerOptions.load()
        var options = previous
        options.subtitleScale = model.number(.subtitleScale)
        options.subtitlePosition = Int(model.number(.subtitlePosition).rounded())
        options.save(changedFrom: previous)

        var file = KeyValueFile(url: PlayerOptions.fileURL)
        file.set(PlayerText.subtitleColor.rawValue, to: "\"\(model.text(.subtitleColor))\"")
        file.set(PlayerNumber.subtitleOutline.rawValue, to: String(format: "%g", model.number(.subtitleOutline)))
        file.set(PlayerNumber.subtitleShadow.rawValue, to: String(format: "%g", model.number(.subtitleShadow)))
        file.set(PlayerFlag.subtitleBold.rawValue, to: model.flag(.subtitleBold) ? "yes" : "no")
        file.set(PlayerText.subtitleBorderStyle.rawValue, to: model.text(.subtitleBorderStyle))
        file.set(PlayerText.subtitleStyleOverride.rawValue, to: model.text(.subtitleStyleOverride))
        file.save()
    }
}

private extension Color {
    /// A color from mpv's `#AARRGGBB` spelling; white if it does not parse.
    init(subtitleColor text: String) {
        let digits = text.dropFirst()
        guard digits.count == 8, let value = UInt32(digits, radix: 16) else {
            self = .white
            return
        }
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: Double(value >> 24) / 255
        )
    }
}

private struct AudioAdjustments: View {
    let model: PlayerModel

    var body: some View {
        PanelSection {
            DelayRow(model: model, number: .audioDelay)
        }
        PanelSection(footer: "Raises quiet audio above its normal level, on top of the system volume. May distort when set high.") {
            SliderRow(
                title: "Volume Boost",
                valueText: "\(Int(model.number(.volume).rounded()))%",
                value: model.binding(.volume),
                range: 100...200,
                step: 5
            )
        }
        PanelSection(
            footer: "Evens out loud and quiet passages, so speech stays audible without effects being loud. Stays on for other videos."
        ) {
            Toggle("Normalize Volume", isOn: Binding(
                get: { model.normalizesVolume },
                set: model.setNormalizesVolume
            ))
            .tint(Theme.accent)
        }
    }
}

private struct PictureAdjustments: View {
    let model: PlayerModel

    private static let equalizer: [(PlayerNumber, LocalizedStringKey)] = [
        (.brightness, "Brightness"), (.contrast, "Contrast"), (.saturation, "Saturation"), (.gamma, "Gamma"),
    ]

    @Environment(FilePresentation.self) private var picture
    // A picture around the viewer has its shape from its projection: stretching or
    // turning its frame only breaks it.
    private var hasShapeToSet: Bool { !picture.presentation.isImmersive }

    #if os(visionOS)
    @State private var choosesFormat = false

    var body: some View {
        if choosesFormat {
            FormatChoices { choosesFormat = false }
        } else {
            FormatSection { choosesFormat = true }
            adjustments
        }
    }
    #else
    var body: some View {
        VideoFormat(model: model)
        adjustments
    }
    #endif

    @ViewBuilder private var adjustments: some View {
        if hasShapeToSet {
            PanelSection { shape }
        }
        rest
    }

    /// How the frame is fitted and turned.
    @ViewBuilder private var shape: some View {
        PanelPicker(title: "Aspect", selection: Binding(get: { model.aspectMode }, set: model.setAspectMode)) {
            Text("Fit").tag(AspectMode.fit)
            Text("Fill").tag(AspectMode.fill)
            Text("Stretch").tag(AspectMode.stretch)
            Text(verbatim: "16:9").tag(AspectMode.wide)
            Text(verbatim: "4:3").tag(AspectMode.standard)
        }
        #if os(visionOS)
        PanelPicker(title: "Rotation", selection: model.binding(.rotation)) { rotations }
        #else
        Row(title: "Rotation") {
            Picker("Rotation", selection: model.binding(.rotation)) { rotations }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
        }
        #endif
    }

    private var rotations: some View {
        ForEach([0.0, 90, 180, 270], id: \.self) { degrees in
            Text(verbatim: "\(Int(degrees))°").tag(degrees)
        }
    }

    @ViewBuilder private var rest: some View {
        PanelSection {
            ForEach(Self.equalizer, id: \.0) { number, title in
                SliderRow(
                    title: title,
                    valueText: "\(Int(model.number(number).rounded()))",
                    value: model.binding(number),
                    range: -100...100,
                    step: 1
                )
            }
            Button("Reset Picture") {
                for (number, _) in Self.equalizer {
                    model.set(number, to: 0)
                }
            }
            .panelButton()
        }
        PanelSection {
            Toggle("Debanding", isOn: model.binding(.deband))
                .tint(Theme.accent)
        }
        ShaderAdjustments(model: model)
    }
}

#if !os(visionOS)
/// What the frames are: the surface a surrounding picture belongs on, and how a pair of
/// eyes is packed. A 180° or 360° picture is looked around in by dragging; one eye of a
/// pair is shown.
private struct VideoFormat: View {
    let model: PlayerModel
    @Environment(FilePresentation.self) private var picture

    var body: some View {
        let presentation = picture.presentation
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Video Format")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                // Only where there is something of the user's to let go of.
                if !picture.chosenParts.isEmpty {
                    Button("Restore Automatic") { picture.restoreAutomatic() }
                        .font(.caption.weight(.semibold))
                        .tint(.white)
                }
            }
            Row(title: "Projection", detail: PresentationNames.source(of: .projection, in: picture)) {
                Picker("Projection", selection: Binding(
                    get: { presentation.projection.kind ?? .equirectangular180 }, set: { picture.choose($0) }
                )) {
                    ForEach(ProjectionKind.allCases) { kind in
                        Text(verbatim: PresentationNames.name(of: kind)).tag(kind)
                    }
                }
                .pickerStyle(.menu)
                .tint(.white)
            }
            if let undrawn = picture.undrawnProjection, picture.source(of: .projection) != .choice {
                Text("This file says its projection is “\(undrawn)”, which Yoru cannot show yet.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            }
            if presentation.isImmersive {
                if case .fisheye(let fieldOfView) = presentation.projection {
                    Row(title: "Field of View") {
                        Picker("Field of View", selection: Binding(
                            get: { fieldOfView }, set: { field in picture.update { $0.projection = .fisheye(fieldOfView: field) } }
                        )) {
                            ForEach(fields(with: fieldOfView), id: \.self) { field in
                                Text(verbatim: "\(field.formatted())°").tag(field)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(.white)
                    }
                }
                Row(title: "Stereo Layout", detail: PresentationNames.source(of: .layout, in: picture)) {
                    Picker("Stereo Layout", selection: Binding(
                        get: { presentation.layout }, set: { layout in picture.update { $0.layout = layout } }
                    )) {
                        ForEach(StereoLayout.allCases) { layout in
                            Text(verbatim: PresentationNames.name(of: layout)).tag(layout)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(.white)
                }
                if presentation.layout != .mono {
                    Toggle(isOn: Binding(
                        get: { presentation.swapsEyes }, set: { swaps in picture.update { $0.swapsEyes = swaps } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Swap Eyes")
                            Text(verbatim: PresentationNames.eyeOrder(of: presentation))
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .tint(Theme.accent)
                }
                Button("Look Straight Ahead") { model.resetView?() }
                    .buttonStyle(PanelButtonStyle())
                Text("Drag to look around, pinch to widen or narrow the view.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    /// The fields of view on offer, with the file's own and the one chosen among them.
    private func fields(with current: Double) -> [Double] {
        (Projection.fisheyeFields + [picture.readFisheyeField, current].compactMap { $0 }).sorted()
            .reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }
}
#endif

/// The user's own shaders and color tables, from the config directory's shaders folder.
private struct ShaderAdjustments: View {
    let model: PlayerModel
    @State private var showsSingleShaders = false
    @State private var isNamingGroup = false
    @State private var groupName = ""

    private var library: ShaderLibrary { model.shaderLibrary }

    var body: some View {
        #if os(visionOS)
        Section("Shaders") { rows }
        #else
        VStack(alignment: .leading, spacing: 12) {
            Text("Shaders")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            rows
        }
        .padding(.top, 6)
        .animation(.snappy(duration: 0.2), value: showsSingleShaders)
        #endif
    }

    @ViewBuilder private var rows: some View {
        if library.isEmpty {
            Text("Copy .glsl shaders or .cube color tables into the mpv/shaders folder with the Files app, and they are listed here.")
                .font(PanelMetrics.note)
                .foregroundStyle(PanelMetrics.noteStyle)
        }
        // A group naming nothing that is here has nothing to switch.
        ForEach(library.groups.filter { !library.existing($0.shaders).isEmpty }) { group in
            Toggle(isOn: Binding(
                get: { model.activeGroup == group.file },
                set: { model.setShaderGroup(group, isOn: $0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: group.title)
                        .lineLimit(2)
                    let missing = library.missingCount(in: group)
                    if missing > 0 {
                        Text("\(missing) files missing")
                            .font(PanelMetrics.note)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .tint(Theme.accent)
            .contextMenu {
                Button("Delete Group", systemImage: "trash", role: .destructive) { model.deleteShaderGroup(group) }
            }
        }
        if !library.shaders.isEmpty {
            // With groups to switch, the single files are for making new ones.
            if library.groups.isEmpty {
                singleShaders
            } else {
                #if os(visionOS)
                DisclosureGroup("Single Shaders", isExpanded: $showsSingleShaders) { singleShaders }
                #else
                Button {
                    showsSingleShaders.toggle()
                } label: {
                    HStack {
                        Text("Single Shaders")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(showsSingleShaders ? 90 : 0))
                    }
                    .font(.subheadline.weight(.medium))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showsSingleShaders {
                    singleShaders
                }
                #endif
            }
        }
        // A selection made by hand can be kept as a group.
        if model.activeGroup == nil, model.activeShaders.count > 1 {
            Button("Save as Group") {
                groupName = ""
                isNamingGroup = true
            }
            .panelButton()
            .alert("Save as Group", isPresented: $isNamingGroup) {
                TextField("Name", text: $groupName)
                Button("Save") { model.saveShadersAsGroup(named: groupName) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The shaders that are on, in their order, become one switch.")
            }
        }
        if !library.tables.isEmpty {
            PanelPicker(title: "Color Table", selection: Binding(get: { model.colorTable }, set: model.setColorTable)) {
                Text("None").tag(String?.none)
                ForEach(library.tables, id: \.self) { table in
                    Text(verbatim: ShaderLibrary.title(of: table)).tag(String?.some(table))
                }
            }
        }
    }

    @ViewBuilder private var singleShaders: some View {
        ForEach(library.shaders, id: \.self) { shader in
            Toggle(isOn: Binding(
                get: { model.activeShaders.contains(shader) },
                set: { model.setShader(shader, isOn: $0) }
            )) {
                HStack(spacing: 8) {
                    // Shaders apply in the order they were switched on.
                    if let index = model.activeShaders.firstIndex(of: shader), model.activeShaders.count > 1 {
                        Text(verbatim: "\(index + 1)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.black)
                            .frame(width: 18, height: 18)
                            .background(Theme.accent, in: .circle)
                    }
                    Text(verbatim: ShaderLibrary.title(of: shader))
                        .lineLimit(2)
                }
            }
            .tint(Theme.accent)
        }
    }
}

private struct PlaybackAdjustments: View {
    let model: PlayerModel
    @State private var isEnteringTime = false
    @State private var enteredTime = ""

    var body: some View {
        PanelSection {
            SliderRow(
                title: "Speed",
                valueText: PlayerModel.format(speed: model.speed),
                value: Binding(get: { model.speed }, set: model.setSpeed),
                range: 0.25...4,
                step: 0.05
            )
            Button("Normal Speed") { model.setSpeed(1) }
                .panelButton()
        }
        PanelSection {
            Row(title: "Jump to Time") {
                Button(PlayerModel.format(time: model.position)) {
                    enteredTime = ""
                    isEnteringTime = true
                }
                .monospacedDigit()
                #if os(visionOS)
                .quietButton()
                #else
                .buttonStyle(PanelButtonStyle())
                #endif
            }
            .alert("Jump to Time", isPresented: $isEnteringTime) {
                TextField("Time", text: $enteredTime, prompt: Text(verbatim: "1:23:45"))
                    .keyboardType(.numbersAndPunctuation)
                Button("Jump") {
                    if let time = PlayerModel.time(from: enteredTime) {
                        model.seek(toTime: time)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Seconds, minutes:seconds or hours:minutes:seconds.")
            }
            PanelPicker(title: "Skip Interval", selection: Binding(get: { model.skipInterval }, set: model.setSkipInterval)) {
                SkipIntervalChoices()
            }
        }
        loop
        #if os(visionOS)
        // On iOS these are a menu of the top bar; the headset's bar has no room for one.
        Section {
            Button("File Info") { model.showInfo() }
            Toggle("Statistics", isOn: Binding(get: { model.showsStats }, set: { _ in model.toggleStats() }))
                .tint(Theme.accent)
            if model.offersDiagnostics {
                Toggle("Diagnostics", isOn: Binding(get: { model.showsDiagnostics }, set: { model.showsDiagnostics = $0 }))
                    .tint(Theme.accent)
            }
        }
        handGestures
        #endif
    }

    #if os(visionOS)
    @Environment(PlaybackCoordinator.self) private var coordinator

    /// Only with the picture in the space, where alone the hands are watched.
    @ViewBuilder private var handGestures: some View {
        if coordinator.place == .space {
            Section {
                NotedToggle(
                    title: "Hand Gestures", note: "Hold up a fist to pause and an open hand to play.",
                    isOn: Binding(get: { coordinator.usesHandPoses }, set: { coordinator.usesHandPoses = $0 })
                )
            }
        }
    }
    #endif

    @ViewBuilder private var loop: some View {
        #if os(visionOS)
        Section {
            loopPoint("A", number: .loopStart)
            loopPoint("B", number: .loopEnd)
            clearLoop
        } header: {
            Text("A-B Loop")
        } footer: {
            Text("Repeats the part between A and B.")
        }
        #else
        VStack(alignment: .leading, spacing: 10) {
            Text("A-B Loop")
                .font(.subheadline.weight(.medium))
            HStack(spacing: 10) {
                loopPoint("A", number: .loopStart)
                loopPoint("B", number: .loopEnd)
                clearLoop
            }
            Text("Repeats the part between A and B.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
        }
        #endif
    }

    private var clearLoop: some View {
        Button("Clear") {
            model.clear(.loopStart)
            model.clear(.loopEnd)
        }
        .panelButton()
        .disabled(!model.isSet(.loopStart) && !model.isSet(.loopEnd))
    }

    /// A button placing one end of the loop at the current position; shows where it is once placed.
    private func loopPoint(_ name: String, number: PlayerNumber) -> some View {
        let place = model.isSet(number) ? PlayerModel.format(time: model.number(number)) : "–"
        return Button {
            model.set(number, to: model.position)
        } label: {
            #if os(visionOS)
            LabeledContent {
                Text(verbatim: place)
                    .monospacedDigit()
            } label: {
                Text(verbatim: name)
            }
            #else
            VStack(spacing: 2) {
                Text(verbatim: name)
                    .font(.subheadline.weight(.semibold))
                Text(verbatim: place)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: .infinity)
            #endif
        }
        .panelButton()
    }
}

// MARK: - Rows

/// What notes in the panel are written in.
private enum PanelMetrics {
    #if os(visionOS)
    static let note = Font.footnote
    static let noteStyle = HierarchicalShapeStyle.secondary
    #else
    static let note = Font.caption
    static let noteStyle = Color.white.opacity(0.6)
    #endif
}

/// Rows that belong together: a section of the system's form on visionOS, where the
/// form draws a plate about them. On iOS the panel has its rows one under another.
private struct PanelSection<Content: View>: View {
    var footer: LocalizedStringKey?
    @ViewBuilder let content: Content

    var body: some View {
        #if os(visionOS)
        SettingsSection(footer: footer) { content }
        #else
        content
        if let footer {
            Text(footer)
                .font(PanelMetrics.note)
                .foregroundStyle(PanelMetrics.noteStyle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        #endif
    }
}

/// A switch with a line about it.
private struct NotedToggle: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    @Binding var isOn: Bool

    var body: some View {
        #if os(visionOS)
        Toggle(isOn: $isOn) {
            Text(title)
            Text(note)
        }
        .tint(Theme.accent)
        #else
        VStack(alignment: .leading, spacing: 6) {
            Toggle(title, isOn: $isOn)
                .tint(Theme.accent)
            Text(note)
                .font(PanelMetrics.note)
                .foregroundStyle(PanelMetrics.noteStyle)
        }
        #endif
    }
}

/// One of a few values, in a menu.
private struct PanelPicker<Value: Hashable, Options: View>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    @ViewBuilder let options: Options

    var body: some View {
        #if os(visionOS)
        Picker(title, selection: $selection) { options }
        #else
        Row(title: title) {
            Picker(title, selection: $selection) { options }
                .pickerStyle(.menu)
                .tint(.white)
        }
        #endif
    }
}

/// A delay stepped in tenths of a second.
private struct DelayRow: View {
    let model: PlayerModel
    let number: PlayerNumber

    private static let step = 0.1

    var body: some View {
        #if os(visionOS)
        LabeledContent("Delay") {
            HStack(spacing: 16) {
                Text(verbatim: valueText)
                    .monospacedDigit()
                Button("Reset") { model.set(number, to: 0) }
                    .quietButton()
                    .disabled(isZero)
                Stepper("Delay") { step(by: Self.step) } onDecrement: { step(by: -Self.step) }
                    .labelsHidden()
            }
        }
        #else
        VStack(spacing: 10) {
            HStack {
                Text("Delay")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(verbatim: valueText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
            HStack(spacing: 10) {
                Button { step(by: -Self.step) } label: {
                    Text(verbatim: "−0.1").frame(maxWidth: .infinity)
                }
                .buttonRepeatBehavior(.enabled)
                Button("Reset") { model.set(number, to: 0) }
                    .disabled(isZero)
                Button { step(by: Self.step) } label: {
                    Text(verbatim: "+0.1").frame(maxWidth: .infinity)
                }
                .buttonRepeatBehavior(.enabled)
            }
            .buttonStyle(PanelButtonStyle())
        }
        #endif
    }

    private var value: Double { model.number(number) }
    private var valueText: String { String(format: "%+.1f s", value) }
    private var isZero: Bool { abs(value) < 0.001 }

    private func step(by amount: Double) {
        // Rounded so repeated steps do not drift off the tenths.
        model.set(number, to: ((value + amount) * 10).rounded() / 10)
    }
}

private struct SliderRow: View {
    let title: LocalizedStringKey
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        #if os(visionOS)
        VStack(spacing: 10) {
            LabeledContent(title) {
                Text(verbatim: valueText)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range, step: step)
                .accessibilityLabel(title)
        }
        .padding(.vertical, 4)
        #else
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(verbatim: valueText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
            Slider(value: $value, in: range, step: step)
                .tint(Theme.accent)
        }
        #endif
    }
}

/// A titled row with a control at its trailing edge.
private struct Row<Content: View>: View {
    let title: LocalizedStringKey
    /// A word under the title: where its value comes from, say.
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
        #if os(visionOS)
        LabeledContent {
            content
        } label: {
            Text(title)
            if let detail { Text(verbatim: detail) }
        }
        #else
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                if let detail {
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 12)
            content
        }
        #endif
    }
}

private extension View {
    /// A button of the panel: a row of the form on visionOS, a chip elsewhere.
    @ViewBuilder
    func panelButton() -> some View {
        #if os(visionOS)
        self
        #else
        buttonStyle(PanelButtonStyle())
        #endif
    }
}

#if !os(visionOS)
private struct PanelChip: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(.white.opacity(0.12), in: .rect(cornerRadius: 12, style: .continuous))
    }
}

private struct PanelButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(PanelChip())
            .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.6 : 1)
    }
}
#endif

private extension PlayerModel {
    func binding(_ number: PlayerNumber) -> Binding<Double> {
        Binding(get: { self.number(number) }, set: { self.set(number, to: $0) })
    }

    func binding(_ flag: PlayerFlag) -> Binding<Bool> {
        Binding(get: { self.flag(flag) }, set: { self.set(flag, to: $0) })
    }
}
