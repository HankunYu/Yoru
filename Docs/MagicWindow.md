# 180° and 360° pictures on iOS

A phone has no space to stand in, so a picture that surrounds the viewer is seen as
through a window: the screen shows the part straight ahead, and a drag brings the rest
into view. Asked for by the user on 2026-12-28; not in the
app yet.

## Decided

- **mpv draws into textures, the app draws the view** (Codex, 2026-12-28; the user chose
  Metal). mpv decodes and handles color at the video's pace into textures of the app's
  own (`gpu-context=moltenvk-texture`, the fork's frame target interface, as on
  visionOS); a small Metal renderer draws one eye of the last finished frame on the
  projection's surface (`SurfaceMesh`) at the display's pace, with the newest view.
  A flat file goes on as it does today, straight to the layer.
- **Not chosen:** RealityKit (what it keeps of textures and when is not the app's to
  say; `RealityRenderer` does offer EDR output, so it was not ruled out for HDR); a
  user shader in mpv remapping the picture (every turn of the view has to go through
  mpv's redraw, and it is a second set of projections to keep); FFmpeg's `v360` (not
  built into the iOS library, and it follows the video's frames, not the display's).
- **The view does not follow the device** (the user, 2026-12-28): following by the
  device's attitude came out wrong on the folding iPhone the checks ran on, and was
  taken out of the spike. A drag turns and tilts the view, a pinch widens it.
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

- **Dragging and pinching feel right** (the user, by hand).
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
  0.30, with values up to 5.4 drawn, so that reading says nothing; the user saw the
  brightest patch of the HDR10 file brighter than the interface's white.
- **In the background the video has to be off**, as in the app (`vid=no`, back to
  `auto` on return). Without it the system takes the decoder's session
  (`invalid session, -12903`), mpv goes on in software, an 8K file reaches 3 GiB and
  the app is killed. That was the lost session of step 1. With it, twice to the
  background and back: 25 of 25 frames a second with the hardware decoder again about
  three seconds after returning, and the new video output takes the frame target by
  itself.

## Device check, after Codex's review (2026-12-28)

Codex read the code and the notes (`codex-ios360-2`); what was taken from it is in
"For the app" below. Tried in the spike first:

- **Display P3 as the target keeps what BT.709 cuts off**, with what mpv has already:
  `target-colorspace-hint=no`, `target-prim=display-p3`, the layer in
  `extendedLinearDisplayP3`. A file of patches given in linear P3 (a green and a red
  outside BT.709 and inside P3, greys, a skin tone inside BT.709): with P3 the small
  parts of the green read 0.084 like the grey of the same level, with BT.709 0.019 and
  0.059; grey and skin agree between the two. The frame target still says BT.709, so a
  field for the primaries in the fork's interface is the real change.
- **How bright an HDR picture comes out depends on mpv's tone mapping, not only on the
  file.** White of 203 nits in a file whose peak is 203 reads 1.44 (grey of half that
  0.77); with `tone-mapping=clip` 1.00 and 0.50; with `target-contrast=inf` 0.97 and
  0.48; with `hdr-compute-peak=no` 1.24. The 4000 nit file with `target-contrast=inf`:
  203 nits reads 0.42 (0.70 without). Which of these looks like the direct output is
  open, and has to be settled with eyes on both.
- **`target-contrast=inf` takes the lifted black away**: an SDR file in the float
  texture reads 0 for black and 0.19 for half grey (2.4 as the exponent) with it.
- **No decoding in software** (`vd-lavc-software-fallback=no`) for a picture that only
  fits with the hardware decoder.
- A frame taken for drawing is taken only once nothing can fail before the command
  buffer is committed; a player that was overtaken is stopped off the main thread
  (three starts in a row hung the spike); textures stay when the frame's parameters
  change without its size (a file changed them every frame).

## In the app (2026-12-28)

Built as decided above; what is in the code:

- **Output chosen with the player.** `PlayerViewController` holds a `FilePresentation`
  (shared with visionOS). A flat picture goes straight to the layer as before
  (`gpu-context=moltenvk`). A surrounding one goes into `SurfaceOutput`: `FrameTextures`
  (two textures, a `FrameTarget` like the headset's keeper) and `SurfaceRenderer`, which
  draws one eye on `SurfaceMesh` in a `SurfaceView` over the player's view, at the
  display's pace and only when a frame or the view changed. mpv runs with
  `gpu-context=moltenvk-texture` and `target-colorspace-hint=no`.
- **From one to the other the player starts again** at the same position, in the same
  session (`restartPlayer`): when the user chooses another projection in the panel,
  when a file of the folder needs the other output, and when a file on a server turns
  out to declare a surrounding picture.
- **What a file is taken for before it plays**: what is kept of it, else its name; a
  file on the device with neither is looked into first (the probe has its own time
  limit). A file on a server is not opened twice for that: it starts by its name, and
  what its container declares is read from the running player's `track-list`. If that
  makes it a surrounding picture the player starts again on a surface, at once and
  without asking (the decision above said "offered"; at that moment the file is at its
  start, and nothing is lost by it).
- **Formats**: an HDR picture on a screen with headroom goes into float textures, with
  `target-prim=display-p3` and the layer in `extendedLinearDisplayP3`; everything else
  into 8-bit sRGB ones. mpv's tone mapping is left as it is by default: which setting
  matches the direct output is still open.
- **The view**: a drag turns and tilts, a pinch widens or narrows (30° to 120° across
  the longer side). Taps, the double tap and the hold are as on a flat picture; fill by
  gesture is not there. "Look Straight Ahead" is in the panel.
  The device's own turning is not followed.
- **The edges keep the video's own gestures** (the user, 2026-12-31, with Codex: with
  every drag turning the view, seeking, brightness and volume were out of reach). Where
  the finger comes down and the way it goes first settle the whole drag (`SurroundZones`):
  across the upper and lower band it seeks, up and down the sides it is brightness and
  volume through the same bindings, the corners have both, and everything else turns the
  view. Codex would have every edge do all a flat picture does; a side does not seek here,
  since a thumb coming in from the edge to turn the view would jump in the file. An edge
  is 12 % of the picture, 44 to 80 pt wide, next to the 28 pt at the top and bottom of the
  display left to the system. Half-folded they are those of the picture's half.
  `SurroundHint` shows them once, over the first such picture, for 4 s or until a touch,
  when no controls lie over it.
- **The panel's Picture page** has the format on iOS: projection, field of view of a
  fisheye, stereo layout, swapped eyes, where each comes from, and the way back to
  automatic. Aspect and rotation are not offered for a surrounding picture.
- **Subtitles** are the app's on a surface (`PlayerModel.hostsSubtitles`,
  `HostedSubtitles`): plain text from `sub-text` at the foot of the picture, the second
  subtitle at its head. mpv has `sub-visibility=no` from the start and for each file,
  and `sub-visibility` is left out of what is saved with a file there; the switch in the
  panel is the app's own and lasts as long as the player. Styling is lost, and a
  subtitle made of pictures (PGS, VobSub, DVB) cannot be shown: the panel says so. An
  option in the fork by which the output leaves subtitles to the host would be the
  clean way, and is not made.
- **Memory**: `PlaybackMemory.Plan.surface` (16 frames held, two textures) decides
  whether a file is refused; the textures are sized down to what is left
  (`targetPixelLimit`), old ones are given back before new ones are made. A picture
  beyond 4K is not decoded in software (`vd-lavc-software-fallback=no`).
- **Background**: the video track goes off as for the layer, and the display link stops.
- **Only the eye shown is drawn by mpv**: once a file's frame is known, `SurfaceOutput`
  sets `video-crop` to the half that holds the eye on the screen, and the textures are
  that half. Nothing is made for the whole frame at a file's start. Measured on the Duo
  with the spike (8192×4096 side by side, 8 bit): textures 256 MiB to 128 MiB, the
  app's memory 1868 MiB to 1622 MiB, the frame rate the same (25 of 25). A turned frame
  is drawn whole. The estimate that refuses a file still counts whole textures.
- **A file that drops frames** is played with the cheaper `yoru-fast` settings, as on
  the headset (`PaceKeeper`, shared), and with `framedrop=decoder`.
- **What the phone's decoder does** (Duo, HEVC 10 bit, untimed): 145 frames a second at
  4096×2048, 79 at 5760×2880, 42 at 8192×4096, which is 1.2 to 1.4 thousand million
  pixels a second whatever the size. Drawing the 8K file at 8 megapixels changed
  nothing (41), and a frame is drawn in 10 ms: the limit is the decoder, not the
  renderer. 8192×4096 at 60 needs 2.0 thousand million. Behind, mpv's default
  (`framedrop=vo`) showed 8 to 19 frames a second and warned of lost sync;
  `framedrop=decoder` showed 39 with the sound kept, on a file with three B frames
  between reference frames; `vd-lavc-skipframe=nonref` a steady 15; `decoder+vo` 10. A
  file of reference frames only (IPPP) gains nothing from any of these.
  In the app, on the 8192×4096 59.94 video from the server that had stuttered, the user
  found it better and without a fault (2026-12-28); no figures were taken.
- Shared with visionOS: `FrameTarget` and its C bridge, `FilePresentation`,
  `PictureFrame`, `PresentationNames`. The two keepers of textures stay apart. visionOS
  stays with BT.709.

Seen in the simulator: a 180° side-by-side and a 360° top-bottom chart, named so, come
up on their surfaces, one eye, upright, straight ahead in the middle; a flat file plays
as before. Not seen yet: anything on a phone (the gestures, the panel, the change of
output while playing, HDR, a file on a server, subtitles, a file that drops frames).
8-bit values with `target-colorspace-hint=no` were probed in the spike on the Duo and
are as exact as without it (64, 128, 191, 255).

Not checked: heat over minutes (the run for it was cut short after 50 seconds, at
thermal state 0, when the app went to the background); how an HDR picture compares with the direct output to the eye; an older phone and iOS 18; an iPad.
