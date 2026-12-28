# 180° and 360° pictures on iOS

A phone has no space to stand in, so a picture that surrounds the viewer is seen as
through a window: the screen shows the part straight ahead, and a drag or the device's
own turning brings the rest into view. Asked for by the user on 2026-12-28; not in the
app yet.

## Decided

- **mpv draws into textures, the app draws the view** (Codex, 2026-12-28; the user chose
  Metal). mpv decodes and handles color at the video's pace into textures of the app's
  own (`gpu-context=moltenvk-texture`, the fork's frame target interface, as on
  visionOS); a small Metal renderer draws one eye of the last finished frame on the
  projection's surface (`SurfaceMesh`) at the display's pace, with the newest attitude.
  A flat file goes on as it does today, straight to the layer.
- **Not chosen:** RealityKit (what it keeps of textures and when is not the app's to
  say; `RealityRenderer` does offer EDR output, so it was not ruled out for HDR); a
  user shader in mpv remapping the picture (every turn of the view has to go through
  mpv's redraw, and it is a second set of projections to keep); FFmpeg's `v360` (not
  built into the iOS library, and it follows the video's frames, not the display's).
- **The output is chosen before a file starts**: a running player cannot go from the
  layer to textures. What a file is has to be known by then (the kept evidence, the
  name, what the file declares, the user's choice).

## Device check, step 1 (2026-12-28)

`Spikes/MagicWindow`: an app of its own with mpv, two plain Metal textures
(`FrameTextures`) and the renderer (`WindowRenderer`), using the app's `SurfaceMesh`,
`Presentation` and `PictureGeometry`. Run from the Mac with launch arguments; it
copies a drawn frame out as a PNG, so the pictures below were looked at on the Mac.
On an iPhone (iPhone19,4, 1878×2669 screen), nothing touched by hand.

- **The fork's frame target works on iOS** as built: `mpv_set_frame_target` 0, hardware
  decoding (`videotoolbox`), no failed frame.
- **Directions are right** for 360° (mono, over-under), 180° side by side, fisheye and
  equi-angular cube: FRONT ahead and upright, readable, LEFT after a quarter turn to
  the left, the left eye shown. A texture's rows run down from the top, so the eye's
  coordinate is flipped after the eye's part is taken.
- **The view turns at the display's pace whatever the video does**: 120 frames a second
  with gaps of 8.3 ms while a 24 or 30 fps file plays and while it is paused, 0.5 to
  1.2 ms of GPU time a frame (4.5 ms with 8K float textures).
- **Two textures are enough.** mpv holds one for the whole frame interval, the display
  reads the other; the one shown before is read a few milliseconds longer, and
  `acquire` waits up to 12 ms for it. Without the wait 1 to 7 frames a second found
  nothing to draw to; with it none.
- **8192×4096 plays at its own size**: 25 of 25 and 30 of 30 frames a second, 8-bit
  textures 256 MiB, the app at 1.5 to 1.9 GiB with 1.5 GiB left; float textures
  512 MiB, about the same in all.
- Reading mpv's properties on the main thread once a second made gaps of 30 ms and
  more; they are read elsewhere now.

## Device check, steps 2 and 3 (2026-12-28)

- **The feel is right** (the user, by hand): dragging, pinching and following the
  device.
- **An SDR picture comes out as it is in the file** through the 8-bit texture: patches
  of a file declared BT.709 read 64, 128, 191, 255 for grey and 255/0/0, 0/255/0,
  0/0/255 for the primaries, to within one step. That is what the direct output gives.
  (`-probeAfter` prints the values of the texture mpv wrote.)
- **An SDR file does not belong in the float texture**: there mpv lifts black to 0.008
  and half grey comes out at 0.256, not 0.214. So the float texture is for HDR files
  only, the 8-bit one for the rest.
- **An HDR10 file in the float texture is tone mapped by mpv to the headroom given**
  (8 here): grey of 50, 100, 203, 400, 1000 and 4000 nits in a file whose peak is 4000
  reads 0.22, 0.37, 0.70, 1.29, 2.53, 5.37 with 1 as white. Not the direct output's way,
  where the system fits a PQ picture to the display; how the two compare to the eye is
  not known.
- **Colors outside BT.709 are cut off in the float texture**: BT.2020 red at 203 nits
  reads 1.00/0.008/0.008. The frame target has no word for the primaries and mpv takes
  BT.709; the direct output keeps them. Open: a primaries field in the fork's interface
  (Display P3), which visionOS would use as well.
- **From iOS 26 a layer has to state the range it prefers** (`preferredDynamicRange`,
  `contentsHeadroom`, as the app's `MetalLayer` does). With it and without it the
  screen's current headroom read 1.00 during these runs at a brightness of 0.25 to
  0.30, with values up to 5.4 drawn: whether the screen showed them brighter than
  white is not known, nobody looked.
- **In the background the video has to be off**, as in the app (`vid=no`, back to
  `auto` on return). Without it the system takes the decoder's session
  (`invalid session, -12903`), mpv goes on in software, an 8K file reaches 3 GiB and
  the app is killed. That was the lost session of step 1. With it, twice to the
  background and back: 25 of 25 frames a second with the hardware decoder again about
  three seconds after returning, and the new video output takes the frame target by
  itself.

Not checked: heat over minutes (the run for it was cut short after 50 seconds, at
thermal state 0, when the app went to the background); whether an HDR picture is shown brighter than white, and how it compares
with the direct output (needs eyes on the screen); an older phone and iOS 18; an iPad.
