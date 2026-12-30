import SwiftUI

/// The second-level panel that slides in beside or below the picture. It holds one of two
/// things: the adjustments (how the file looks and sounds) or the contents (where to go in
/// it: playlist and chapters). Playback continues while it is open.
struct SidePanel: View {
    let model: PlayerModel

    var body: some View {
        VStack(spacing: 0) {
            if model.adjustmentsRiseFromBottom {
                Capsule()
                    .fill(.white.opacity(0.35))
                    .frame(width: 36, height: 5)
                    .padding(.top, 8)
                    .accessibilityHidden(true)
            }
            switch model.sidePanelContent {
            case .adjustments: AdjustmentPanel(model: model)
            case .contents: ContentsPanel(model: model)
            case .info: InfoPanel(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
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
            Button("Close", systemImage: "xmark") { model.hideAdjustments() }
                .buttonStyle(GlassCircleButtonStyle())
        }
        .padding(.horizontal, 14)
        .padding(.top, model.adjustmentsRiseFromBottom ? 8 : 14)
        .padding(.bottom, 14)
    }
}

extension View {
    /// Fades scrolling content out toward the panel's bottom edge instead of slicing
    /// through a row.
    func sidePanelScrollFade() -> some View {
        scrollIndicators(.hidden)
            .mask {
                LinearGradient(
                    stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9),
                            .init(color: .clear, location: 1)],
                    startPoint: .top, endPoint: .bottom
                )
            }
    }
}

/// Everything adjusted while watching, beyond picking a track: timing, subtitle appearance,
/// picture and playback. Changes apply at once, so they can be judged against the picture.
struct AdjustmentPanel: View {
    let model: PlayerModel
    @State private var tab = Self.lastTab

    /// How large the panel is where it stands by itself, on visionOS: wide enough for
    /// its pages' names side by side in every language of the app.
    static let floatingSize = CGSize(width: 600, height: 560)

    // The page last looked at, for as long as the app runs: the panel opens where it
    // was left. At first on its first page; on visionOS that is the headset's own.
    private static var lastTab = Tab.allCases[0]

    private enum Tab: CaseIterable {
        #if os(visionOS)
        /// What the frames are and where the picture stands: the headset's own page.
        case space
        #endif
        case subtitles
        case audio
        case picture
        case playback

        var title: LocalizedStringKey {
            switch self {
            #if os(visionOS)
            case .space: "Space"
            #endif
            case .subtitles: "Subtitles"
            case .audio: "Audio"
            case .picture: "Picture"
            case .playback: "Playback"
            }
        }

        var symbol: String {
            switch self {
            #if os(visionOS)
            case .space: "view.3d"
            #endif
            case .subtitles: "captions.bubble"
            case .audio: "waveform"
            case .picture: "camera.filters"
            case .playback: "play.circle"
            }
        }
    }

    var body: some View {
        #if os(visionOS)
        // Looked at and pinched, not touched: each page a target of its own with its
        // name under a symbol, where a segmented row had no room for five words. With
        // room between them: the one looked at grows a little, and must not reach onto
        // the plate of the one chosen beside it.
        HStack(spacing: 8) {
            ForEach(Tab.allCases, id: \.self) { page in
                Button { tab = page } label: {
                    VStack(spacing: 6) {
                        Image(systemName: page.symbol)
                            .font(.system(size: 22))
                            .frame(height: 26)
                        Text(page.title)
                            .font(.subheadline.weight(tab == page ? .bold : .regular))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 76)
                    // Chosen is a plate that stays, apart from the one for being looked at.
                    .background(.white.opacity(tab == page ? 0.2 : 0), in: .rect(cornerRadius: 18))
                }
                .buttonStyle(GazePlateStyle(cornerRadius: 18, isChosen: tab == page))
                .accessibilityAddTraits(tab == page ? .isSelected : [])
            }
            // The round face is the button, and what lights up; the room around it is
            // only room.
            Button { model.hideAdjustments() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.12), in: .circle)
            }
            .buttonStyle(GazeButtonStyle())
            .accessibilityLabel("Close")
            .frame(width: 60, height: 76)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .onChange(of: tab) { _, page in Self.lastTab = page }
        Divider().overlay(.white.opacity(0.14)).padding(.horizontal, PanelMetrics.margin)
        #else
        SidePanelHeader(model: model, pages: Tab.allCases.map { ($0, $0.title) }, selection: $tab)
            .onChange(of: tab) { _, page in Self.lastTab = page }
        #endif
        ScrollView {
            VStack(spacing: PanelMetrics.rowSpacing) {
                switch tab {
                #if os(visionOS)
                case .space: SpacePage()
                #endif
                case .subtitles: SubtitleAdjustments(model: model)
                case .audio: AudioAdjustments(model: model)
                case .picture: PictureAdjustments(model: model)
                case .playback: PlaybackAdjustments(model: model)
                }
            }
            .padding(.horizontal, PanelMetrics.margin)
            .padding(.top, PanelMetrics.topInset)
            .padding(.bottom, 20)
            #if os(visionOS)
            // Every switch of the panel is the app's own, lit the app's way.
            .toggleStyle(GazeToggleStyle())
            #endif
        }
        .sidePanelScrollFade()
    }
}

/// The panel's measures. On visionOS what is aimed at with the eyes has room of its
/// own, 60 points each way, and rows are as tall; elsewhere a finger finds it.
private enum PanelMetrics {
    #if os(visionOS)
    static let margin: CGFloat = 24
    static let topInset: CGFloat = 8
    static let rowSpacing: CGFloat = 10
    static let rowHeight: CGFloat = 60
    static let chipHeight: CGFloat = 60
    static let chipRadius: CGFloat = 30
    static let chipSpacing: CGFloat = 16
    static let dot: CGFloat = 30
    static let dotTarget: CGFloat = 60
    static let dotSpacing: CGFloat = 0
    static let segmentsWidth: CGFloat = 300
    #else
    static let margin: CGFloat = 18
    static let topInset: CGFloat = 0
    static let rowSpacing: CGFloat = 22
    static let rowHeight: CGFloat = 0
    static let chipHeight: CGFloat = 38
    static let chipRadius: CGFloat = 12
    static let chipSpacing: CGFloat = 10
    static let dot: CGFloat = 26
    static let dotTarget: CGFloat = 26
    static let dotSpacing: CGFloat = 10
    static let segmentsWidth: CGFloat = 220
    #endif
}

// MARK: - Tabs

private struct SubtitleAdjustments: View {
    let model: PlayerModel

    var body: some View {
        DelayRow(model: model, number: .subtitleDelay)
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
        Row(title: "Color") {
            HStack(spacing: PanelMetrics.dotSpacing) {
                ForEach(Self.colors, id: \.self) { color in
                    Button {
                        model.set(.subtitleColor, to: color)
                    } label: {
                        Circle()
                            .fill(Color(subtitleColor: color))
                            .frame(width: PanelMetrics.dot, height: PanelMetrics.dot)
                            .overlay {
                                Circle().strokeBorder(.white, lineWidth: isSelected(color) ? 2.5 : 0)
                                    .padding(-4)
                            }
                            #if os(visionOS)
                            // Seen from a distance: not told by its ring alone.
                            .overlay {
                                if isSelected(color) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: PanelMetrics.dot * 0.45, weight: .bold))
                                        .foregroundStyle(.black.opacity(0.75))
                                }
                            }
                            #endif
                            .frame(width: PanelMetrics.dotTarget, height: PanelMetrics.dotTarget)
                            .contentShape(.rect)
                    }
                    #if os(visionOS)
                    // Lit as a circle about the dot, not as the square it has room in.
                    .buttonStyle(GazePlateStyle(shape: Circle().inset(by: 6)))
                    #else
                    .buttonStyle(.plain)
                    #endif
                }
            }
        }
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
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Override Styled Subtitles", isOn: Binding(
                get: { model.text(.subtitleStyleOverride) == "force" },
                set: { model.set(.subtitleStyleOverride, to: $0 ? "force" : "scale") }
            ))
            .tint(Theme.accent)
            Text("Subtitles with their own styling (ASS) keep it unless this is on.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
        }
        Button("Use This Look as Default") { saveAsDefault() }
            .buttonStyle(PanelButtonStyle())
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
        #if os(visionOS)
        // A menu is the system's, with the system's highlight: the tracks stand in the
        // page itself.
        VStack(spacing: 4) {
            MenuHeading(title: "Second Subtitle")
            BarMenuRow(title: String(localized: "Off"), isChosen: model.secondarySubtitleID == nil) {
                model.selectSecondarySubtitle(nil)
            }
            ForEach(model.subtitleTracks) { track in
                BarMenuRow(title: track.displayName, isChosen: model.secondarySubtitleID == track.id) {
                    model.selectSecondarySubtitle(track)
                }
            }
        }
        .padding(.horizontal, -14)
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
        DelayRow(model: model, number: .audioDelay)
        SliderRow(
            title: "Volume Boost",
            valueText: "\(Int(model.number(.volume).rounded()))%",
            value: model.binding(.volume),
            range: 100...200,
            step: 5
        )
        Text("Raises quiet audio above its normal level, on top of the system volume. May distort when set high.")
            .font(.caption)
            .foregroundStyle(.white.opacity(0.6))
            .frame(maxWidth: .infinity, alignment: .leading)
        Toggle("Normalize Volume", isOn: Binding(
            get: { model.normalizesVolume },
            set: model.setNormalizesVolume
        ))
        .tint(Theme.accent)
        Text("Evens out loud and quiet passages, so speech stays audible without effects being loud. Stays on for other videos.")
            .font(.caption)
            .foregroundStyle(.white.opacity(0.6))
            .frame(maxWidth: .infinity, alignment: .leading)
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

    var body: some View {
        #if !os(visionOS)
        // On visionOS the page of the space has these.
        VideoFormat(model: model)
        #endif
        if hasShapeToSet { shape }
        rest
    }

    /// How the frame is fitted and turned.
    @ViewBuilder private var shape: some View {
        #if os(visionOS)
        VStack(alignment: .leading, spacing: 8) {
            Text("Aspect")
                .font(.subheadline.weight(.medium))
            GazeChoice(
                options: [
                    (AspectMode.fit, String(localized: "Fit")), (.fill, String(localized: "Fill")),
                    (.stretch, String(localized: "Stretch")), (.wide, "16:9"), (.standard, "4:3"),
                ],
                selection: Binding(get: { model.aspectMode }, set: model.setAspectMode)
            )
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Rotation")
                .font(.subheadline.weight(.medium))
            GazeChoice(options: [0.0, 90, 180, 270].map { ($0, "\(Int($0))°") }, selection: model.binding(.rotation))
        }
        #else
        Row(title: "Aspect") {
            Picker("Aspect", selection: Binding(get: { model.aspectMode }, set: model.setAspectMode)) {
                Text("Fit").tag(AspectMode.fit)
                Text("Fill").tag(AspectMode.fill)
                Text("Stretch").tag(AspectMode.stretch)
                Text(verbatim: "16:9").tag(AspectMode.wide)
                Text(verbatim: "4:3").tag(AspectMode.standard)
            }
            .pickerStyle(.menu)
            .tint(.white)
        }
        Row(title: "Rotation") {
            Picker("Rotation", selection: model.binding(.rotation)) {
                ForEach([0.0, 90, 180, 270], id: \.self) { degrees in
                    Text(verbatim: "\(Int(degrees))°").tag(degrees)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: PanelMetrics.segmentsWidth)
        }
        #endif
    }

    @ViewBuilder private var rest: some View {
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
        .buttonStyle(PanelButtonStyle())
        Toggle("Debanding", isOn: model.binding(.deband))
            .tint(Theme.accent)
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Shaders")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            if library.isEmpty {
                Text("Copy .glsl shaders or .cube color tables into the mpv/shaders folder with the Files app, and they are listed here.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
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
                                .font(.caption)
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
                        #if os(visionOS)
                        .padding(.horizontal, GazeToggleStyle.bleed)
                        .frame(minHeight: 60)
                        #else
                        .contentShape(Rectangle())
                        #endif
                    }
                    #if os(visionOS)
                    .buttonStyle(GazePlateStyle(cornerRadius: 18))
                    .padding(.horizontal, -GazeToggleStyle.bleed)
                    #else
                    .buttonStyle(.plain)
                    #endif
                    if showsSingleShaders {
                        singleShaders
                    }
                }
            }
            // A selection made by hand can be kept as a group.
            if model.activeGroup == nil, model.activeShaders.count > 1 {
                Button("Save as Group") {
                    groupName = ""
                    isNamingGroup = true
                }
                .buttonStyle(PanelButtonStyle())
            }
            #if os(visionOS)
            if !library.tables.isEmpty {
                VStack(spacing: 4) {
                    MenuHeading(title: "Color Table")
                    BarMenuRow(title: String(localized: "None"), isChosen: model.colorTable == nil) {
                        model.setColorTable(nil)
                    }
                    ForEach(library.tables, id: \.self) { table in
                        BarMenuRow(title: ShaderLibrary.title(of: table), isChosen: model.colorTable == table) {
                            model.setColorTable(table)
                        }
                    }
                }
                .padding(.horizontal, -14)
            }
            #else
            if !library.tables.isEmpty {
                Row(title: "Color Table") {
                    Picker("Color Table", selection: Binding(get: { model.colorTable }, set: model.setColorTable)) {
                        Text("None").tag(String?.none)
                        ForEach(library.tables, id: \.self) { table in
                            Text(verbatim: ShaderLibrary.title(of: table)).tag(String?.some(table))
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(.white)
                }
            }
            #endif
        }
        .padding(.top, 6)
        .animation(.snappy(duration: 0.2), value: showsSingleShaders)
        .onAppear { model.refreshShaderLibrary() }
        .alert("Save as Group", isPresented: $isNamingGroup) {
            TextField("Name", text: $groupName)
            Button("Save") { model.saveShadersAsGroup(named: groupName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The shaders that are on, in their order, become one switch.")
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
        SliderRow(
            title: "Speed",
            valueText: PlayerModel.format(speed: model.speed),
            value: Binding(get: { model.speed }, set: model.setSpeed),
            range: 0.25...4,
            step: 0.05
        )
        Button("Normal Speed") { model.setSpeed(1) }
            .buttonStyle(PanelButtonStyle())
        Row(title: "Jump to Time") {
            Button(PlayerModel.format(time: model.position)) {
                enteredTime = ""
                isEnteringTime = true
            }
            .buttonStyle(PanelButtonStyle())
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
        #if os(visionOS)
        VStack(alignment: .leading, spacing: 8) {
            Text("Skip Interval")
                .font(.subheadline.weight(.medium))
            GazeChoice(
                options: SkipInterval.allCases.map { ($0, String(localized: "\($0.rawValue) Seconds")) },
                selection: Binding(get: { model.skipInterval }, set: model.setSkipInterval)
            )
        }
        #else
        Row(title: "Skip Interval") {
            Picker("Skip Interval", selection: Binding(get: { model.skipInterval }, set: model.setSkipInterval)) {
                SkipIntervalChoices()
            }
            .pickerStyle(.menu)
            .tint(.white)
        }
        #endif
        VStack(alignment: .leading, spacing: 10) {
            Text("A-B Loop")
                .font(.subheadline.weight(.medium))
            HStack(spacing: 10) {
                loopPoint("A", number: .loopStart)
                loopPoint("B", number: .loopEnd)
                Button("Clear") {
                    model.clear(.loopStart)
                    model.clear(.loopEnd)
                }
                .buttonStyle(PanelButtonStyle())
                .disabled(!model.isSet(.loopStart) && !model.isSet(.loopEnd))
            }
            Text("Repeats the part between A and B.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
        }
        #if os(visionOS)
        // On iOS these are a menu of the top bar; the headset's bar has no room for one.
        Button("File Info", systemImage: "info.circle") { model.showInfo() }
            .buttonStyle(PanelButtonStyle())
        Toggle("Statistics", isOn: Binding(get: { model.showsStats }, set: { _ in model.toggleStats() }))
            .tint(Theme.accent)
        if model.offersDiagnostics {
            Toggle("Diagnostics", isOn: Binding(get: { model.showsDiagnostics }, set: { model.showsDiagnostics = $0 }))
                .tint(Theme.accent)
        }
        #endif
    }

    /// A button placing one end of the loop at the current position; shows where it is once placed.
    private func loopPoint(_ name: String, number: PlayerNumber) -> some View {
        Button {
            model.set(number, to: model.position)
        } label: {
            VStack(spacing: 2) {
                Text(verbatim: name)
                    .font(.subheadline.weight(.semibold))
                Text(verbatim: model.isSet(number) ? PlayerModel.format(time: model.number(number)) : "–")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PanelButtonStyle())
    }
}

// MARK: - Rows

/// A delay stepped in tenths of a second.
private struct DelayRow: View {
    let model: PlayerModel
    let number: PlayerNumber

    private static let step = 0.1

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Delay")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(verbatim: String(format: "%+.1f s", value))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
            HStack(spacing: PanelMetrics.chipSpacing) {
                Button { step(by: -Self.step) } label: {
                    Text(verbatim: "−0.1").frame(maxWidth: .infinity)
                }
                .buttonRepeatBehavior(.enabled)
                Button("Reset") { model.set(number, to: 0) }
                    .disabled(abs(value) < 0.001)
                Button { step(by: Self.step) } label: {
                    Text(verbatim: "+0.1").frame(maxWidth: .infinity)
                }
                .buttonRepeatBehavior(.enabled)
            }
            .buttonStyle(PanelButtonStyle())
        }
    }

    private var value: Double { model.number(number) }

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
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(verbatim: valueText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
            #if os(visionOS)
            GazeSlider(value: $value, in: range, step: step)
            #else
            Slider(value: $value, in: range, step: step)
                .tint(Theme.accent)
            #endif
        }
    }
}

/// A titled row with a control at its trailing edge.
private struct Row<Content: View>: View {
    let title: LocalizedStringKey
    /// A word under the title: where its value comes from, say.
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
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
        .frame(minHeight: PanelMetrics.rowHeight > 0 ? PanelMetrics.rowHeight : nil)
    }
}

private struct PanelChip: ViewModifier {
    /// The chip's outline: of its face, and of the light on it where it is looked at.
    static let shape = RoundedRectangle(cornerRadius: PanelMetrics.chipRadius, style: .continuous)

    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .frame(minHeight: PanelMetrics.chipHeight)
            .background(.white.opacity(0.12), in: Self.shape)
    }
}

private struct PanelButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(PanelChip())
            #if os(visionOS)
            // The app's own light in the chip's outline: the system's would not know it.
            .modifier(GazeHighlight(shape: PanelChip.shape, isOn: isEnabled))
            .contentShape(PanelChip.shape)
            #endif
            .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.6 : 1)
    }
}

private extension PlayerModel {
    func binding(_ number: PlayerNumber) -> Binding<Double> {
        Binding(get: { self.number(number) }, set: { self.set(number, to: $0) })
    }

    func binding(_ flag: PlayerFlag) -> Binding<Bool> {
        Binding(get: { self.flag(flag) }, set: { self.set(flag, to: $0) })
    }
}
