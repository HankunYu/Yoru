import Foundation
import QuartzCore

/// How the frames of the file being played are to be shown, and what that rests on: the
/// user's choice kept for the file, the file's name, what the file declares and what a
/// frame of it looks like.
///
/// It decides nothing about where the picture goes. Whoever plays the file reads
/// `presentation` once the file is adopted, and is told through `onChange` of every
/// change after that: the user's choosing, or the file having been looked into.
@MainActor @Observable
final class FilePresentation {
    private(set) var presentation = Presentation()
    /// What the file is taken for without the user's word, and what that rests on: its
    /// name at first, the file itself once it has been looked into.
    private(set) var reading = PresentationReading()
    /// The parts of the presentation the user chose for this file.
    private(set) var chosenParts: Set<PresentationPart> = []
    /// The surface the file declares, where it is one that cannot be drawn yet.
    private(set) var undrawnProjection: String?
    /// Whether the file is still to be looked into, or is being: until then its
    /// presentation rests on its name alone.
    var isUnread: Bool { unread != nil }

    /// Called after `presentation` changed for the file adopted, with what it was.
    @ObservationIgnored var onChange: ((_ old: Presentation) -> Void)?

    @ObservationIgnored private var target: PlaybackTarget?
    private var unread: UUID?
    // Whether the file was looked into at all.
    @ObservationIgnored private var wasRead = false

    // MARK: - The file

    /// Takes `target` as the file: by its name and by what the user chose for it.
    /// `onChange` is not called.
    func adopt(_ target: PlaybackTarget) {
        self.target = target
        let choice = KnownFormats.shared.choice(forLocation: target.location)
        reading = Presentation.reading(ofFileNamed: Self.name(of: target))
        chosenParts = choice?.parts ?? []
        presentation = reading.presentation.taking(chosenParts, from: choice?.presentation ?? reading.presentation)
        undrawnProjection = nil
        wasRead = false
        // What the name says stands until the file has been looked into: the file's own
        // word comes before it. Only where the user chose it all is there nothing to
        // look for.
        unread = chosenParts.count == PresentationPart.allCases.count ? nil : target.id
    }

    /// Nothing plays any more.
    func forget() {
        target = nil
        unread = nil
    }

    /// Takes what is kept of the file's picture, if it is all that looking into the file
    /// would give: from an earlier look, or from the making of its thumbnail
    /// (`MediaPreviewStore.evidence`). Says whether the file is read now.
    @discardableResult
    func adoptKeptEvidence() -> Bool {
        guard let target, unread == target.id else { return unread == nil }
        guard let kept = keptEvidence(for: target) else { return false }
        unread = nil
        apply(kept, to: target)
        return true
    }

    /// Finds out how the file's picture is laid out and shows it so, but for the parts
    /// the user chose: from what is kept of the file, or else by looking into it. What
    /// is found by looking is kept for the next time.
    ///
    /// - Parameter decodesLargePictures: Whether a picture beyond 4K may be decoded for
    ///   a frame to look at; not beside a player, for want of memory.
    func read(decodesLargePictures: Bool) async {
        guard let target, unread == target.id else { return }
        let started = CACurrentMediaTime()
        var evidence = keptEvidence(for: target)
        let wasKept = evidence != nil
        if evidence == nil {
            evidence = await PresentationProbe.evidence(
                for: PlaybackLocation(location: target.location, forcesCache: target.forcesCache),
                wantsFrame: Self.wantsFrame(of: target), decodesLargePictures: decodesLargePictures
            )
            if let evidence, Self.suffices(evidence, for: target), let item = Self.item(of: target) {
                KnownFormats.shared.keep(evidence, for: item)
            }
        }
        guard unread == target.id, self.target?.id == target.id else { return }
        unread = nil
        let took = Int(((CACurrentMediaTime() - started) * 1000).rounded())
        Log.scene("The file's picture \(wasKept ? "was known" : evidence == nil ? "could not be looked into" : "was looked into"), \(took) ms")
        guard let evidence else { return }
        apply(evidence, to: target)
    }

    /// Leaves the file unlooked into: it is shown as its name has it.
    func skipReading() {
        unread = nil
    }

    /// What the file says of its picture, learned while it plays: it stands for the
    /// look into the file that was not taken, and is not kept as one.
    func take(_ declaration: PictureDeclaration, frameWidth: Int, frameHeight: Int) {
        guard let target, !wasRead else { return }
        unread = nil
        apply(PictureEvidence(declaration: declaration, frameWidth: frameWidth, frameHeight: frameHeight), to: target)
    }

    // MARK: - The user's choice

    /// Shows the frames another way. The parts that change are the user's choice from
    /// then on, remembered for the file, whatever the file turns out to look like; the
    /// others go on following what is found out of it.
    func choose(_ presentation: Presentation) {
        let parts = presentation.parts(differingFrom: self.presentation)
        guard !parts.isEmpty, let target else { return }
        chosenParts.formUnion(parts)
        KnownFormats.shared.save(.init(presentation: presentation, parts: chosenParts), forLocation: target.location)
        show(presentation)
    }

    /// Changes what the frames are shown as, as the user's choice.
    func update(_ change: (inout Presentation) -> Void) {
        var changed = presentation
        change(&changed)
        choose(changed)
    }

    /// Shows the frames on another kind of surface. Choosing the kind already shown
    /// changes nothing of what it is set to; choosing the kind the file is taken for
    /// brings back the file's own settings.
    func choose(_ kind: ProjectionKind) {
        guard presentation.projection.kind != kind else { return }
        let read = reading.presentation.projection
        update { $0.projection = read.kind == kind ? read : Projection(kind) }
    }

    /// The field of view the file is taken to have by itself, if it is a fisheye's.
    var readFisheyeField: Double? {
        guard reading.projectionSource != .nothing,
              case .fisheye(let fieldOfView) = reading.presentation.projection else { return nil }
        return fieldOfView
    }

    /// Lets go of what the user chose for the file, and shows it as it is taken for
    /// by itself.
    func restoreAutomatic() {
        guard !chosenParts.isEmpty, let target else { return }
        chosenParts = []
        KnownFormats.shared.forget(location: target.location)
        show(reading.presentation)
        // A file whose every part was chosen was never looked into.
        guard !wasRead, unread == nil else { return }
        unread = target.id
        Task { await read(decodesLargePictures: false) }
    }

    /// What a part of the presentation rests on.
    func source(of part: PresentationPart) -> PresentationSource {
        chosenParts.contains(part) ? .choice : reading.source(of: part)
    }

    // MARK: - Private

    /// Shows the file as the evidence has it, but for the parts the user chose. Not
    /// remembered as a choice: only what the user chooses is.
    private func apply(_ evidence: PictureEvidence, to target: PlaybackTarget) {
        wasRead = true
        undrawnProjection = Presentation.undrawnProjection(in: evidence.declaration)
        reading = Presentation.reading(
            ofFileNamed: Self.name(of: target), declaration: evidence.declaration,
            frameWidth: evidence.frameWidth, frameHeight: evidence.frameHeight, sample: evidence.sample
        )
        Log.scene("The file declares \(String(describing: evidence.declaration)), read as \(String(describing: reading)), chosen \(chosenParts.map(\.rawValue).sorted())")
        show(reading.presentation.taking(chosenParts, from: presentation))
    }

    private func show(_ presentation: Presentation) {
        guard presentation != self.presentation else { return }
        let old = self.presentation
        self.presentation = presentation
        onChange?(old)
    }

    private func keptEvidence(for target: PlaybackTarget) -> PictureEvidence? {
        guard let item = Self.item(of: target), let kept = MediaPreviewStore.shared.evidence(for: item),
              Self.suffices(kept, for: target) else { return nil }
        return kept
    }

    private static func name(of target: PlaybackTarget) -> String {
        let name = target.title ?? URL(string: target.location)?.lastPathComponent ?? target.location
        return name.removingPercentEncoding ?? name
    }

    /// A name that tells it all needs no frame, only the file's word against it.
    private static func wantsFrame(of target: PlaybackTarget) -> Bool {
        let hints = NameHints(fileNamed: name(of: target))
        return hints.layout == nil || hints.projection == nil
    }

    private static func suffices(_ evidence: PictureEvidence, for target: PlaybackTarget) -> Bool {
        evidence.sample != nil || !wantsFrame(of: target)
    }

    /// The browser's item the file came from: what tells one version of a file from
    /// another, by size and date. Nil for a file that was not picked in the browser,
    /// of which nothing is kept.
    private static func item(of target: PlaybackTarget) -> BrowserItem? {
        target.queue?.items.first { $0.url == target.itemURL }
    }
}
