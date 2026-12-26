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
        ("CityLights_180_SBS_8K.mp4", Projection.dome180, StereoLayout.sideBySide, Packing.full),
        ("PersonLook_5760_360_TB.mp4", .sphere360, .overUnder, .full),
        ("DissolveRedWave_NoDof_8192x4096_180_LR.mp4", .dome180, .sideBySide, .full),
        ("Some.Film.2019.1080p.HSBS.mkv", .flat, .sideBySide, .half),
        ("Some.Film.3D.H-OU.mkv", .flat, .overUnder, .full),
        ("Apollo 13 360p.mp4", .flat, .mono, .full),
        ("The 180 Degree Rule.mkv", .flat, .mono, .full),
        ("clip.vr180.mp4", .dome180, .mono, .full),
    ])
    func namesSuggestAPresentation(name: String, projection: Projection, layout: StereoLayout, packing: Packing) {
        let suggestion = Presentation.suggested(forFileNamed: name)
        #expect(suggestion.projection == projection)
        #expect(suggestion.layout == layout)
        #expect(suggestion.packing == packing)
    }

    @Test func aChoiceIsKeptForItsFile() throws {
        let defaults = try #require(UserDefaults(suiteName: "PresentationTests.\(UUID().uuidString)"))
        var choice = Presentation(projection: .dome180, layout: .sideBySide)
        PresentationStore.save(choice, forLocation: "/a.mp4", in: defaults)
        PresentationStore.save(Presentation(), forLocation: "/b.mp4", in: defaults)
        choice.swapsEyes = true
        PresentationStore.save(choice, forLocation: "/a.mp4", in: defaults)
        #expect(PresentationStore.presentation(forLocation: "/a.mp4", in: defaults) == choice)
        #expect(PresentationStore.presentation(forLocation: "/c.mp4", in: defaults) == nil)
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
