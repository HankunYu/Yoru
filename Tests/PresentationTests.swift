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
