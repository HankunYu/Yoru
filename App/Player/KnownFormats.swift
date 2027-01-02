import Foundation
import Observation

/// What is known of how files are to be shown without playing them: what the user chose for
/// each, and what was found by looking into it. The browser says it of a file as the player
/// will show it, and hears of it when either changes.
@MainActor @Observable
final class KnownFormats {
    static let shared = KnownFormats()

    private var choices: [String: PresentationStore.Choice]
    /// Counts what was found by playing: the evidence itself is on disk.
    private(set) var findings = 0
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        choices = PresentationStore.choices(in: defaults)
    }

    /// How many files have something chosen for them.
    var count: Int { choices.count }

    func choice(forLocation location: String) -> PresentationStore.Choice? { choices[location] }

    func save(_ choice: PresentationStore.Choice, forLocation location: String) {
        PresentationStore.save(choice, forLocation: location, in: defaults)
        choices = PresentationStore.choices(in: defaults)
    }

    func forget(location: String) {
        PresentationStore.forget(location: location, in: defaults)
        choices[location] = nil
    }

    func forgetAll() {
        PresentationStore.forgetAll(in: defaults)
        choices = [:]
    }

    func keep(_ evidence: PictureEvidence, for item: BrowserItem) {
        MediaPreviewStore.shared.keep(evidence, for: item)
        findings += 1
    }

    /// How a file is shown when it is played, as far as that is known: with no evidence, by
    /// its name and the user's choice.
    func presentation(ofFileNamed name: String, at location: String, evidence: PictureEvidence?) -> Presentation {
        let evidence = evidence ?? PictureEvidence()
        let read = Presentation.suggested(
            forFileNamed: name, declaration: evidence.declaration,
            frameWidth: evidence.frameWidth, frameHeight: evidence.frameHeight, sample: evidence.sample
        )
        guard let choice = choices[location] else { return read }
        return read.taking(choice.parts, from: choice.presentation)
    }
}
