import simd
import Foundation
import Testing
@testable import Yoru

struct PresentationTests {
    @Test func aFullPairHalvesTheFrameForEachEye() {
        let geometry = PictureGeometry(
            frameWidth: 3840, frameHeight: 1080, presentation: Presentation(layout: .sideBySide)
        )
        #expect(geometry.targetWidth == 3840 && geometry.targetHeight == 1080)
        #expect(abs(geometry.eyeAspect - 16.0 / 9) < 0.001)
    }

    /// The same pixels and the same sampling, another screen: the size cannot tell.
    @Test func packingAloneChangesTheScreen() {
        let full = PictureGeometry(frameWidth: 1920, frameHeight: 1080, presentation: Presentation(layout: .sideBySide))
        let half = PictureGeometry(
            frameWidth: 1920, frameHeight: 1080, presentation: Presentation(layout: .sideBySide, packing: .half)
        )
        #expect(abs(full.eyeAspect - 8.0 / 9) < 0.001)
        #expect(abs(half.eyeAspect - 16.0 / 9) < 0.001)
        #expect(full.scale == half.scale && full.leftOffset == half.leftOffset)
    }

    @Test func overUnderPutsTheLeftEyeOnTop() {
        let geometry = PictureGeometry(frameWidth: 1920, frameHeight: 2160, presentation: Presentation(layout: .overUnder))
        #expect(abs(geometry.eyeAspect - 16.0 / 9) < 0.001)
        // Texture coordinates run from the bottom, so the top half is the upper half of v.
        #expect(geometry.leftOffset.y > 0.5 && geometry.rightOffset.y < 0.01)
        let halved = PictureGeometry(
            frameWidth: 1920, frameHeight: 1080, presentation: Presentation(layout: .overUnder, packing: .half)
        )
        #expect(abs(halved.eyeAspect - 16.0 / 9) < 0.001)
    }

    @Test func swappingEyesSwapsTheHalves() {
        let plain = PictureGeometry(frameWidth: 3840, frameHeight: 1080, presentation: Presentation(layout: .sideBySide))
        let swapped = PictureGeometry(
            frameWidth: 3840, frameHeight: 1080, presentation: Presentation(layout: .sideBySide, swapsEyes: true)
        )
        #expect(plain.leftOffset == swapped.rightOffset && plain.rightOffset == swapped.leftOffset)
    }

    @Test func eachEyeStaysInsideItsHalf() {
        let geometry = PictureGeometry(frameWidth: 3840, frameHeight: 1080, presentation: Presentation(layout: .sideBySide))
        #expect(geometry.leftOffset.x > 0 && geometry.leftOffset.x + geometry.scale.x < 0.5)
        #expect(geometry.rightOffset.x > 0.5 && geometry.rightOffset.x + geometry.scale.x < 1)
    }

    @Test func aFrameOverTheBudgetIsReducedInProportion() {
        let geometry = PictureGeometry(
            frameWidth: 8192, frameHeight: 8192, presentation: Presentation(layout: .overUnder),
            maxPixels: 5760 * 5760
        )
        #expect(geometry.targetWidth == 5760 && geometry.targetHeight == 5760)
        let whole = PictureGeometry(frameWidth: 3840, frameHeight: 2160, presentation: Presentation(), maxPixels: 5760 * 5760)
        #expect(whole.targetWidth == 3840 && whole.targetHeight == 2160)
    }

    @Test func aScreenFitsItsBoxEitherWay() {
        let wide = PictureGeometry(frameWidth: 3840, frameHeight: 1600, presentation: Presentation())
        #expect(wide.screenSize(maxWidth: 3.2, maxHeight: 1.8) == [3.2, 3.2 / wide.eyeAspect])
        let tall = PictureGeometry(frameWidth: 1080, frameHeight: 1920, presentation: Presentation())
        #expect(tall.screenSize(maxWidth: 3.2, maxHeight: 1.8).y == 1.8)
    }

    @Test(arguments: [
        ("CityLights_180_SBS_8K.mp4", Projection.equirectangular180, StereoLayout.sideBySide, Packing.full),
        ("PersonLook_5760_360_TB.mp4", .equirectangular360, .overUnder, .full),
        ("DissolveRedWave_NoDof_8192x4096_180_LR.mp4", .equirectangular180, .sideBySide, .full),
        ("Some.Film.2019.1080p.HSBS.mkv", .flat, .sideBySide, .half),
        ("Some.Film.3D.H-OU.mkv", .flat, .overUnder, .full),
        ("Apollo 13 360p.mp4", .flat, .mono, .full),
        ("The 180 Degree Rule.mkv", .flat, .mono, .full),
        ("clip.vr180.mp4", .equirectangular180, .mono, .full),
    ])
    func namesSuggestAPresentation(name: String, projection: Projection, layout: StereoLayout, packing: Packing) {
        let suggestion = Presentation.suggested(forFileNamed: name)
        #expect(suggestion.projection == projection)
        #expect(suggestion.layout == layout)
        #expect(suggestion.packing == packing)
    }

    @Test(arguments: [
        ("Scene_FISHEYE190.mp4", Projection.fisheye(fieldOfView: 190), StereoLayout.sideBySide, false),
        ("Scene_MKX200.mp4", .fisheye(fieldOfView: 200), .sideBySide, false),
        ("Scene_MKX22.mp4", .fisheye(fieldOfView: 220), .sideBySide, false),
        ("Scene_RF52.mp4", .fisheye(fieldOfView: 190), .sideBySide, false),
        ("Scene_VRCA220.mp4", .fisheye(fieldOfView: 220), .sideBySide, false),
        ("Scene_F180_TB.mp4", .fisheye(fieldOfView: 180), .overUnder, false),
        ("Scene_180_RL.mp4", .equirectangular180, .sideBySide, true),
        ("Scene_360_BT.mp4", .equirectangular360, .overUnder, true),
        ("Trip_EAC360.mp4", .cubemap(.equiAngular, inset: 0), .mono, false),
        ("Trip_360_EAC_TB.mp4", .cubemap(.equiAngular, inset: 0), .overUnder, false),
        // Words that are something else where nothing says the file is such a picture.
        ("Album.FLAC.EAC.mkv", .flat, .mono, false),
        ("Cube.1997.BT.1080p.mkv", .flat, .mono, false),
        ("Fisheye.Placebo.mkv", .flat, .mono, false),
    ])
    func namesTellLensesAndCubes(name: String, projection: Projection, layout: StereoLayout, swapsEyes: Bool) {
        let suggestion = Presentation.suggested(forFileNamed: name)
        #expect(suggestion.projection == projection)
        #expect(suggestion.layout == layout)
        #expect(suggestion.swapsEyes == swapsEyes)
    }

    @Test func whatAFileDeclaresComesBeforeItsName() {
        // A film that is flat by its own word, whatever tags it was given.
        let flat = Presentation.suggested(
            forFileNamed: "Film_180_SBS.mp4", declaration: PictureDeclaration(stereoMode: "sbs2l", projection: "rectilinear")
        )
        #expect(flat == Presentation(layout: .sideBySide))
        // One part from the file, the other from the name.
        let mixed = Presentation.suggested(
            forFileNamed: "Trip_TB.mp4", declaration: PictureDeclaration(projection: "half-equirectangular")
        )
        #expect(mixed == Presentation(projection: .equirectangular180, layout: .overUnder))
        // "One picture" loses to a name that says two.
        let named = Presentation.suggested(forFileNamed: "Trip_180_LR.mp4", declaration: PictureDeclaration(stereoMode: "mono"))
        #expect(named == Presentation(projection: .equirectangular180, layout: .sideBySide))
    }

    @Test func declaredSurfacesAreTakenWithTheirSettings() {
        let fisheye = Presentation.suggested(
            forFileNamed: "a.mp4", declaration: PictureDeclaration(projection: "fisheye", horizontalFieldOfView: 195)
        )
        #expect(fisheye.projection == .fisheye(fieldOfView: 195))
        let region = SphereRegion(left: 0.1, top: 0.2, right: 0.3, bottom: 0.25)
        let tile = Presentation.suggested(
            forFileNamed: "a.mp4", declaration: PictureDeclaration(projection: "equirectangular-tile", region: region)
        )
        #expect(tile.projection == .equirectangular(region))
        // Faces of 1024 with 16 unused at each edge.
        let cube = Presentation.suggested(
            forFileNamed: "a.mp4", declaration: PictureDeclaration(projection: "cubemap", cubeLayout: 0, cubePadding: 16),
            frameWidth: 3072, frameHeight: 2048
        )
        #expect(cube.projection == .cubemap(.standard, inset: 16.0 / 1024))
        let pose = SpherePose(yaw: 30, pitch: 0, roll: 0)
        let turned = Presentation.suggested(
            forFileNamed: "a.mp4", declaration: PictureDeclaration(projection: "equirectangular", pose: pose),
            frameWidth: 4096, frameHeight: 2048
        )
        #expect(turned == Presentation(projection: .equirectangular360, pose: pose))
    }

    @Test func anOlderMarkOfASphereIsTheFrontHalfWhereTheEyeIsSquare() {
        let declaration = PictureDeclaration(stereoMode: "sbs2l", projection: "equirectangular")
        let half = Presentation.suggested(forFileNamed: "a.mp4", declaration: declaration, frameWidth: 8192, frameHeight: 4096)
        #expect(half.projection == .equirectangular180)
        let whole = Presentation.suggested(forFileNamed: "a.mp4", declaration: declaration, frameWidth: 8192, frameHeight: 2048)
        #expect(whole.projection == .equirectangular360)
    }

    @Test func aSurfaceThatCannotBeDrawnIsNamedAndLeftToTheName() {
        let declaration = PictureDeclaration(projection: "mesh")
        #expect(Presentation.undrawnProjection(in: declaration) == "mesh")
        #expect(Presentation.undrawnProjection(in: PictureDeclaration(projection: "cubemap", cubeLayout: 3)) == "cubemap")
        #expect(Presentation.undrawnProjection(in: PictureDeclaration(projection: "fisheye")) == nil)
        let guess = Presentation.suggested(forFileNamed: "Trip_180_LR.mp4", declaration: declaration)
        #expect(guess == Presentation(projection: .equirectangular180, layout: .sideBySide))
    }

    @Test(arguments: [
        Projection.flat, .equirectangular180, .equirectangular360,
        .equirectangular(SphereRegion(left: 0.1, top: 0.2, right: 0.3, bottom: 0.25)),
        .fisheye(fieldOfView: 190), .cubemap(.standard, inset: 0.015625), .cubemap(.turned, inset: 0),
        .cubemap(.equiAngular, inset: 0),
    ])
    func aProjectionIsStoredAsOneWord(projection: Projection) throws {
        let data = try JSONEncoder().encode([projection])
        #expect(try JSONDecoder().decode([Projection].self, from: data) == [projection])
        #expect(Projection(word: projection.word) == projection)
    }

    @Test func whatEarlierVersionsStoredStillReads() throws {
        let stored = #"{"projection":"dome180","layout":"sideBySide","packing":"full","swapsEyes":false}"#
        let presentation = try JSONDecoder().decode(Presentation.self, from: Data(stored.utf8))
        #expect(presentation == Presentation(projection: .equirectangular180, layout: .sideBySide))
        // And the two that were there are still written the old way.
        #expect(Projection.equirectangular180.word == "dome180")
        #expect(Projection.equirectangular360.word == "sphere360")
    }

    @Test func oneChoiceThatCannotBeReadDoesNotLoseTheOthers() throws {
        let defaults = try #require(UserDefaults(suiteName: "PresentationTests.\(UUID().uuidString)"))
        let stored = #"""
        [{"location":"/a.mp4","presentation":{"projection":"dome180","layout":"sideBySide","packing":"full","swapsEyes":false}},
         {"location":"/b.mp4","presentation":{"projection":"octahedron","layout":"mono","packing":"full","swapsEyes":false}}]
        """#
        defaults.set(Data(stored.utf8), forKey: "presentations")
        let read = PresentationStore.choice(forLocation: "/a.mp4", in: defaults)
        #expect(read?.presentation.projection == .equirectangular180)
        // What was written before parts were told apart was a choice of the whole.
        #expect(read?.parts == [.projection, .layout])
        #expect(PresentationStore.choice(forLocation: "/b.mp4", in: defaults) == nil)
    }

    @Test func aChoiceIsKeptForItsFile() throws {
        let defaults = try #require(UserDefaults(suiteName: "PresentationTests.\(UUID().uuidString)"))
        var choice = Presentation(projection: .equirectangular180, layout: .sideBySide)
        PresentationStore.save(.init(presentation: choice, parts: [.projection]), forLocation: "/a.mp4", in: defaults)
        PresentationStore.save(.init(presentation: Presentation(), parts: [.layout]), forLocation: "/b.mp4", in: defaults)
        choice.swapsEyes = true
        PresentationStore.save(.init(presentation: choice, parts: [.projection, .layout]), forLocation: "/a.mp4", in: defaults)
        #expect(PresentationStore.choice(forLocation: "/a.mp4", in: defaults) == .init(presentation: choice, parts: [.projection, .layout]))
        #expect(PresentationStore.choice(forLocation: "/b.mp4", in: defaults)?.parts == [.layout])
        #expect(PresentationStore.choice(forLocation: "/c.mp4", in: defaults) == nil)
        PresentationStore.forget(location: "/a.mp4", in: defaults)
        #expect(PresentationStore.choice(forLocation: "/a.mp4", in: defaults) == nil)
        #expect(PresentationStore.choice(forLocation: "/b.mp4", in: defaults) != nil)
    }

    @Test func aLabelSaysHowFarAPictureReaches() {
        #expect(PresentationNames.reach(of: .flat) == nil)
        #expect(PresentationNames.reach(of: .equirectangular180) == "180°")
        #expect(PresentationNames.reach(of: .equirectangular360) == "360°")
        #expect(PresentationNames.reach(of: .fisheye(fieldOfView: 200)) == "180°")
        #expect(PresentationNames.reach(of: .cubemap(.standard, inset: 0)) == "360°")
    }

    /// Beside a picture all around, or a flat one, there is no opening to look through.
    @Test func onlyAPartOfTheSphereLeavesTheRoomOpen() {
        #expect(Projection.equirectangular180.isPartlyOpen)
        #expect(Projection.fisheye(fieldOfView: 200).isPartlyOpen)
        #expect(!Projection.equirectangular360.isPartlyOpen)
        #expect(!Projection.cubemap(.standard, inset: 0).isPartlyOpen)
        #expect(!Projection.flat.isPartlyOpen)
    }

    /// The browser says of a file what the player will do with it.
    @MainActor @Test func aFormatIsKnownWithoutPlaying() throws {
        let defaults = try #require(UserDefaults(suiteName: "PresentationTests.\(UUID().uuidString)"))
        let formats = KnownFormats(defaults: defaults)
        func projection(_ name: String, _ evidence: PictureEvidence? = nil) -> Projection {
            formats.presentation(ofFileNamed: name, at: "/" + name, evidence: evidence).projection
        }
        #expect(projection("Trip_180_SBS.mp4") == .equirectangular180)
        #expect(projection("Trip.mp4") == .flat)
        // The file's word comes before its name, and the user's before both.
        let declared = PictureEvidence(declaration: PictureDeclaration(projection: "equirectangular"), frameWidth: 3840, frameHeight: 1920)
        #expect(projection("Trip.mp4", declared) == .equirectangular360)
        formats.save(.init(presentation: Presentation(), parts: [.projection]), forLocation: "/Trip.mp4")
        #expect(projection("Trip.mp4", declared) == .flat)
        #expect(KnownFormats(defaults: defaults).count == 1)
        formats.forgetAll()
        #expect(projection("Trip.mp4", declared) == .equirectangular360)
        #expect(KnownFormats(defaults: defaults).count == 0)
    }

    @Test func eachPartSaysWhatItRestsOn() {
        // The file's word for the surface, the name's for the eyes.
        let mixed = Presentation.reading(ofFileNamed: "Trip_LR.mp4", declaration: PictureDeclaration(projection: "fisheye", horizontalFieldOfView: 190))
        #expect(mixed.projectionSource == .declaration)
        #expect(mixed.layoutSource == .name)
        let named = Presentation.reading(ofFileNamed: "Trip_180_SBS.mp4")
        #expect(named.projectionSource == .name)
        #expect(named.layoutSource == .name)
        // Nothing said and nothing to see: an ordinary picture, resting on nothing.
        let plain = Presentation.reading(ofFileNamed: "Film.mkv", frameWidth: 1920, frameHeight: 1080)
        #expect(plain.presentation == Presentation())
        #expect(plain.projectionSource == .nothing)
        #expect(plain.layoutSource == .nothing)
        // By its proportions alone.
        let shaped = Presentation.reading(ofFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: "sbs2l"), frameWidth: 8192, frameHeight: 4096)
        #expect(shaped.presentation.projection == .equirectangular180)
        #expect(shaped.projectionSource == .picture)
        #expect(shaped.layoutSource == .declaration)
    }

    @Test func aChosenPartStandsWhileTheOtherFollowsTheFile() {
        let read = Presentation(projection: .fisheye(fieldOfView: 190), layout: .sideBySide, packing: .half)
        var shown = read
        shown.projection = .fisheye(fieldOfView: 195)
        #expect(shown.parts(differingFrom: read) == [.projection])
        #expect(read.parts(differingFrom: read).isEmpty)
        // The file turns out to be over and under: the eyes follow, the surface stays.
        let later = Presentation(projection: .equirectangular180, layout: .overUnder)
        let merged = later.taking([.projection], from: shown)
        #expect(merged.projection == .fisheye(fieldOfView: 195))
        #expect(merged.layout == .overUnder)
        #expect(merged.packing == .full)
    }

    @Test func mpvIsToldTheLayout() {
        #expect(Presentation().stereoTag == nil)
        #expect(Presentation(layout: .sideBySide).stereoTag == "sbs2l")
        #expect(Presentation(layout: .overUnder, swapsEyes: true).stereoTag == "ab2r")
    }
}

struct DroppedFrameWatchTests {
    @Test func aSteadyTrickleIsNotFallingBehind() {
        var watch = DroppedFrameWatch()
        watch.reset(at: 0)
        // One frame a second.
        for second in 3..<60 {
            let tripped = watch.record(total: second, at: Double(second))
            #expect(!tripped)
        }
    }

    @Test func manyDropsInARowTripOnce() {
        var watch = DroppedFrameWatch()
        watch.reset(at: 0)
        var tripped = 0
        // Five frames a second.
        for step in 0..<40 {
            if watch.record(total: step * 5, at: 3 + Double(step)) { tripped += 1 }
        }
        #expect(tripped == 1 && watch.hasTripped)
    }

    @Test func dropsRightAfterASeekDoNotCount() {
        var watch = DroppedFrameWatch()
        watch.reset(at: 0)
        do {
            let tripped = watch.record(total: 0, at: 3)
            #expect(!tripped)
        }
        watch.settle(at: 10)
        do {
            let tripped = watch.record(total: 40, at: 10.5)
            #expect(!tripped)
        }
        do {
            let tripped = watch.record(total: 60, at: 11.5)
            #expect(!tripped)
        }
        // Held against what was counted when the quiet time ended.
        do {
            let tripped = watch.record(total: 62, at: 13)
            #expect(!tripped)
        }
        do {
            let tripped = watch.record(total: 64, at: 15)
            #expect(!tripped)
        }
    }

    @Test func anotherFileIsJudgedAfresh() {
        var watch = DroppedFrameWatch()
        watch.reset(at: 0)
        _ = watch.record(total: 0, at: 3)
        do {
            let tripped = watch.record(total: 30, at: 4)
            #expect(tripped)
        }
        watch.reset(at: 20)
        #expect(!watch.hasTripped)
        do {
            let tripped = watch.record(total: 31, at: 23)
            #expect(!tripped)
        }
    }
}

struct HandPoseTests {
    // A head at eye height looking along -z, and a right hand held up half a meter ahead.
    private let head: simd_float4x4 = {
        var transform = matrix_identity_float4x4
        transform.columns.3 = [0, 1.6, 0, 1]
        return transform
    }()
    private let wrist: SIMD3<Float> = [0.2, 1.4, -0.5]

    /// A hand whose fingers point along `direction` from the wrist, each tip `extent`
    /// knuckle lengths from the wrist.
    private func hand(pointing direction: SIMD3<Float>, extents: [Float]) -> HandShape {
        let knuckle = wrist + direction * 0.09
        return HandShape(wrist: wrist, fingers: extents.map { extent in
            HandShape.Finger(knuckle: knuckle, tip: wrist + direction * 0.09 * extent)
        })
    }

    @Test func aRaisedHandIsReadByItsFingers() {
        #expect(hand(pointing: [0, 1, 0], extents: [2, 2, 2, 1.9]).pose(head: head) == .openPalm)
        #expect(hand(pointing: [0, 1, 0], extents: [0.9, 0.8, 0.8, 0.8]).pose(head: head) == .fist)
        // A pinch: the index finger out to the thumb, the others curled.
        #expect(hand(pointing: [0, 1, 0], extents: [1.4, 0.9, 0.8, 0.8]).pose(head: head) == nil)
        // Pointing: one finger straight.
        #expect(hand(pointing: [0, 1, 0], extents: [2, 0.8, 0.8, 0.8]).pose(head: head) == nil)
    }

    @Test func aHandAtRestSaysNothing() {
        // Lying forward, as on an armrest.
        #expect(hand(pointing: [0, 0, -1], extents: [0.8, 0.8, 0.8, 0.8]).pose(head: head) == nil)
        #expect(hand(pointing: [0, -1, 0], extents: [2, 2, 2, 2]).pose(head: head) == nil)
    }

    @Test func upIsWhereTheHeadPoints() {
        // Lying on the back: the top of the head points along -z, the face up.
        var lying = matrix_identity_float4x4
        lying.columns.1 = [0, 0, -1, 0]
        lying.columns.2 = [0, -1, 0, 0]
        lying.columns.3 = [0, 0.5, 0, 1]
        let above: SIMD3<Float> = [0.1, 1.0, 0.2]
        let shape = HandShape(wrist: above, fingers: (0..<4).map { _ in
            HandShape.Finger(knuckle: above + [0, 0, -0.09], tip: above + [0, 0, -0.18])
        })
        #expect(shape.pose(head: lying) == .openPalm)
        #expect(shape.pose(head: head) == nil)
    }

    @Test func aPoseCountsOnceAfterBeingHeld() {
        var watch = HandPoseWatch()
        var fired: [HandPose] = []
        for step in 0..<20 {
            if let pose = watch.record(.fist, at: Double(step) * 0.1) { fired.append(pose) }
        }
        #expect(fired == [.fist])
        // Let go and made again, it counts again.
        _ = watch.record(nil, at: 2.0)
        _ = watch.record(.fist, at: 2.1)
        let again = watch.record(.fist, at: 2.6)
        #expect(again == .fist)
    }

    @Test func aPassingPoseDoesNotCount() {
        var watch = HandPoseWatch()
        _ = watch.record(.fist, at: 0)
        let early = watch.record(.fist, at: 0.2)
        _ = watch.record(.openPalm, at: 0.3)
        let changed = watch.record(.openPalm, at: 0.5)
        #expect(early == nil && changed == nil)
    }
}

struct PresentationGuessTests {
    /// A frame of rows of steps, each `period` values long and shifted by the row.
    private static func pattern(period: Int) -> (Int, Int) -> UInt8 {
        { x, y in UInt8((x * 7 + y * 13) / period % 2 == 0 ? 40 : 200) }
    }

    private static func sample(_ value: (Int, Int) -> UInt8) -> FrameSample {
        let side = FrameSample.side
        return FrameSample(luma: (0..<side * side).map { value($0 % side, $0 / side) })
    }

    // The same picture in both halves.
    private static let sideBySide = sample { x, y in pattern(period: 5)(x % (FrameSample.side / 2), y) }
    private static let overUnder = sample { x, y in pattern(period: 5)(x, y % (FrameSample.side / 2)) }
    // One picture across the frame, nothing repeated.
    private static let single = sample { x, y in UInt8((x * x * 3 + y * y * 5 + x * y) % 251) }

    @Test func halvesThatShowTheSameAreFound() {
        #expect(Self.sideBySide.likeness(of: .sideBySide) > 0.9)
        #expect(Self.overUnder.likeness(of: .overUnder) > 0.9)
        #expect(Self.single.likeness(of: .sideBySide) < 0.4)
        #expect(Self.single.likeness(of: .overUnder) < 0.4)
        // Nothing to compare in a frame of one brightness.
        #expect(Self.sample { _, _ in 16 }.likeness(of: .sideBySide) == 0)
    }

    @Test func brightAboveAndDarkBelowIsNotStereo() {
        // What most pictures share between left and right: rows of one brightness each.
        let horizon = Self.sample { _, y in UInt8(y * 7) }
        #expect(horizon.likeness(of: .sideBySide) == 0)
    }

    @Test func uprightBarsAreNotStereo() {
        // A test card: the bars of the left half happen to rise and fall as the right's.
        let bars = Self.sample { x, _ in UInt8([200, 150, 90, 30][x % 16 / 4]) }
        #expect(bars.likeness(of: .sideBySide) > 0.9)
        #expect(bars.likenessOfDetail(of: .sideBySide) == 0)
        #expect(Self.sideBySide.likenessOfDetail(of: .sideBySide) > 0.9)
        let guess = Presentation.suggested(forFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: nil), frameWidth: 1920, frameHeight: 1080, sample: bars)
        #expect(guess == Presentation())
    }

    @Test(arguments: [
        (8192, 4096, Projection.equirectangular180, Packing.full),
        (3840, 1080, Projection.flat, Packing.full),
        (1920, 1080, Projection.flat, Packing.half),
        (7680, 1920, Projection.equirectangular360, Packing.full),
    ])
    func sideBySideFramesAreShownByTheirShape(width: Int, height: Int, projection: Projection, packing: Packing) {
        let guess = Presentation.suggested(forFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: nil), frameWidth: width, frameHeight: height, sample: Self.sideBySide)
        #expect(guess == Presentation(projection: projection, layout: .sideBySide, packing: packing))
    }

    @Test(arguments: [
        (5760, 5760, Projection.equirectangular360, Packing.full),
        (4096, 8192, Projection.equirectangular180, Packing.full),
        (1920, 2160, Projection.flat, Packing.full),
        (1920, 1080, Projection.flat, Packing.half),
    ])
    func overUnderFramesAreShownByTheirShape(width: Int, height: Int, projection: Projection, packing: Packing) {
        let guess = Presentation.suggested(forFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: nil), frameWidth: width, frameHeight: height, sample: Self.overUnder)
        #expect(guess == Presentation(projection: projection, layout: .overUnder, packing: packing))
    }

    @Test func whatTheFileDeclaresNeedsNoFrame() {
        let guess = Presentation.suggested(forFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: "sbs2r"), frameWidth: 3840, frameHeight: 1080, sample: nil)
        #expect(guess == Presentation(layout: .sideBySide, swapsEyes: true))
        // And is believed over the look of a frame.
        let declared = Presentation.suggested(forFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: "ab2l"), frameWidth: 1920, frameHeight: 2160, sample: Self.single)
        #expect(declared == Presentation(layout: .overUnder))
    }

    @Test func anOrdinaryPictureStaysOne() {
        #expect(Presentation.suggested(forFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: "mono"), frameWidth: 1920, frameHeight: 1080, sample: Self.single) == Presentation())
        #expect(Presentation.suggested(forFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: nil), frameWidth: 1920, frameHeight: 1080, sample: nil) == Presentation())
        // Twice as wide as high, but with no poles: a phone's film.
        #expect(Presentation.suggested(forFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: nil), frameWidth: 2160, frameHeight: 1080, sample: Self.single) == Presentation())
    }

    @Test func aPictureWithPolesIsAllAround() {
        let side = FrameSample.side
        let sphere = Self.sample { x, y in y == 0 ? 90 : y == side - 1 ? 30 : UInt8((x * x * 3 + y * y * 5 + x * y) % 251) }
        #expect(sphere.hasPoles)
        #expect(!Self.single.hasPoles)
        let guess = Presentation.suggested(forFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: nil), frameWidth: 7680, frameHeight: 3840, sample: sphere)
        #expect(guess == Presentation(projection: .equirectangular360))
        // Not at other proportions.
        #expect(Presentation.suggested(forFileNamed: "a.mp4", declaration: PictureDeclaration(stereoMode: nil), frameWidth: 1920, frameHeight: 1080, sample: sphere) == Presentation())
    }
}