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

Not checked: the feel of dragging, pinching and following the device (needs a hand);
going to the background and back (one run lost its decoder session after ten seconds,
most likely for that, not looked into); a real HDR file and how bright it comes out;
colors against the direct output (the test file's matrix is not declared, so its
values prove nothing); heat over minutes; an older phone and iOS 18; an iPad.
