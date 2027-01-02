# Yoru on visionOS

> Plan of 2026-12-24, agreed with the user after a review by a second model. Nothing here
> is built yet except where a result is recorded. `Docs/Design.md` describes the iOS app.

## Goal

A native visionOS version of Yoru that goes as far as immersive playback: 3D
(side-by-side, over-under) on a screen in an immersive space, VR180 and 360, later MV-HEVC
spatial video. mpv stays the playback core: its configuration, scripts, subtitles, shaders
and the streams the app serves (SMB, WebDAV) must work as on iOS.

## Decisions

- Same app and bundle id with visionOS added as a platform; not a separate app.
- visionOS 26 at least.
- Projection is not mpv's job. VR180 and 360 are a hemisphere or sphere mesh; which part of
  the frame each eye samples is a ShaderGraph material switching on the camera index.
- AVPlayer is not the player. It may still be the path for MV-HEVC if two views cannot be
  brought through FFmpeg and mpv; that is decided after the investigation in M0.
- Performance: 4K60 held steady is the first bar. 8K60 is a capability to measure and
  grade, not a promise.

## The problem: mpv's picture as a RealityKit texture

mpv renders with `vo=gpu-next`, `gpu-api=vulkan`, `gpu-context=moltenvk` into a
`CAMetalLayer` passed as `wid`. An immersive space needs each frame as a texture on a
mesh. libmpv's render API offers OpenGL and software only.

`vo_gpu_next.c` takes its target from a `pl_swapchain` and submits to it
(`pl_swapchain_start_frame`, `pl_swapchain_submit_frame`), so a new gpu-context alone has
no point at which to hand a finished frame out. The fork has to give gpu-next a small
interface for "get a target, say its colorspace, submit", with the swapchain as the
default implementation. `vo_gpu_next.c` is not to be copied into a second VO.

Routes, in the order they are tried:

1. **Render straight into RealityKit's texture.** `TextureResource.DrawableQueue` hands
   out Metal textures; libplacebo imports one as its target with `PL_HANDLE_MTL_TEX`, the
   handle `hwdec_vt_pl.m` already uses for decoder output. No copy of the frame. Not known:
   whether an imported texture can be a render target (the existing use is as a source),
   and how writing is synchronized with RealityKit reading.
2. **Render to a texture of our own and copy.** A fixed ring of textures the app owns,
   imported once each, copied into the RealityKit texture when a frame is done. One full
   copy a frame: about 127 MiB at 8K in 8 bits, 253 MiB in 16-bit float.
3. Rejected: a headless surface with a real swapchain, reading the image after present.
   An image that has been presented is no longer the application's to read.

`LowLevelTexture.replace(using:)` is bound to the main actor, and mpv's render thread
must never wait on the main thread while the main thread waits on mpv
(`MPVPlayer`), which is one more reason for the drawable queue.

## Subtitles and the OSD

- A side-by-side file with no stereo metadata gets its subtitles drawn once across the
  whole frame, half a line to each eye. mpv can lay overlays out for stereo
  (`mp_get_3d_side_by_side` in `update_overlays`); a layout the user chose by hand has to
  reach that code.
- In VR, subtitles drawn into the sphere are distorted and may be behind the viewer. They
  are to be rendered to a transparent texture of their own, shown on a plane, with libass
  still doing the layout: `pl_render_image` with no image draws only the target's overlays.
  A choice between "with the picture" and "on a plane" stays, for signs and positioned
  lines.

## What differs from iOS

- No screen brightness, orientation lock or `MPVolumeView`: these are offered by
  capability, not given empty implementations. Display regions already have
  `DisplayRegionSource`.
- `UIWindowScene.screen` does not exist, so the EDR headroom and `nativeScale` need
  another source.
- Input is designed anew for eyes and pinches; the app's virtual keys and `input.conf`
  stay the layer below.
- A window closing does not mean playback ended: the immersive space may still be showing
  the picture. The player's lifetime is separated from the view that shows it.

## Stages

| Stage | What | Done when |
|---|---|---|
| M0a | The eight GPL packages (libmpv and seven FFmpeg libraries) built for visionOS; windowed playback in the fork's visionOS demo | Hardware decoding, sound, Lua, subtitles and a shader work on the device |
| M0b | RealityKit alone, with synthetic textures: per-eye sampling, sphere, HDR | Projection and the color path are known to work, or known not to |
| M0c | mpv into the drawable queue, against the copy route | Synchronization, cost and memory are known |
| M0d | A real side-by-side file: subtitles, seeking, entering and leaving the space | The player survives it and tears down cleanly |
| M1 | Native windowed Yoru; player lifetime and output target separated | Local files, SMB, WebDAV and the existing configuration work |
| M2 | Stereo screen in an immersive space | SBS and over-under, full and half, eyes swapped, subtitles, controls |
| M3 | VR180 and 360 | Equirectangular first; fisheye later, it needs lens models |
| M4 | MV-HEVC | Investigated in M0, built last |

M0 also has to answer: whether one mpv instance can move between the window and the
immersive output or has to be rebuilt (Lua state, playlist and `watch_later` depend on
it); frame pacing without a swapchain (24 to 60 fps, pause, seek, `video-sync`); and the
output size, which no longer follows a window.

## Results

### M0b, simulator only (2026-12-24, visionOS 27.3 simulator)

`Spikes/TextureProbe` draws a test pattern with Metal into a `DrawableQueue` and shows it
through a ShaderGraph material written by hand as `.usda` (no Reality Composer Pro
project).

- The material loads from a plain `.usda` in the bundle with
  `ShaderGraphMaterial(named:from:in:)`. Node ids come from the SDK's
  `ShaderGraph.framework/.../apple_nodedefs`: `ND_realitykit_geometry_switch_cameraindex_vector2`
  picks the texture coordinate for each eye, `ND_image_color3` samples, and
  `ND_realitykit_unlit_surfaceshader` has `applyPostProcessToneMap` as a uniform, so tone
  mapping on and off are two materials.
- A queue of 3840 × 2160 `bgra8Unorm_srgb` is created, written and shown. With texture
  coordinates running from the bottom left, the top of the drawable comes out on top: no
  vertical flip is needed.
- The simulator shows one eye. Per-eye sampling, the sphere, HDR and the cost at 8K are
  still to be seen on the device.

### M0a, build and simulator (2026-12-24)

- `make build enable-gpl platform=ios,xros` in the fork builds all eight GPL packages
  with four slices each (iOS, iOS simulator, visionOS, visionOS simulator) with no change
  to the build scripts or patches. The visionOS simulator slice is arm64 only, so a
  simulator build needs `ARCHS=arm64`.
- For now the fork's `Package.swift` on branch `yoru-visionos` points the eight targets
  at `dist/release/xcframework/` (not committed); a release with the new slices is still
  to be made.
- The fork's `Demo/Demo-visionOS` links against them and runs. In the simulator mpv
  starts, loads its Lua scripts, opens a 4K HDR10 file, starts audio and picks
  VideoToolbox, then fails with "Could not initialize video chain" when the output is
  configured for `videotoolbox[p010]`. Not looked into: the simulator's GPU is not the
  device's, and iOS simulator runs of Yoru use `hwdec=no` for the same kind of reason.
- That failure, and the same one the user saw on the device (sound, no picture), was the
  demo and not visionOS: the fork's `0005-moltenvk-surface-size` patch makes
  `moltenvk_reconfig` fail unless the host gives a surface size or the layer has a
  drawable size, and the upstream demo gives neither. With `drawableSize` and
  `moltenvk-surface-size` set in the demo's `viewDidLayoutSubviews`, the simulator plays
  4K HEVC HDR10 and Dolby Vision profile 5 and profile 8 with VideoToolbox, colors right.
  The demo change is local to the fork's `yoru-visionos` branch, not committed.
- The Dolby Vision test files have no audio track, which is why they seemed not to load
  at all while there was no picture.
- On the device the fixed demo is installed (`com.hankunyu.MPVDemoVisionOS`); the user has
  yet to see it. Launching from the Mac hangs while nobody wears the headset.

### HDR on visionOS: what is documented (looked up 2026-12-24)

- Apple states one path and one number: with Compositor Services, "xrOS supports an EDR
  headroom of 2.0", rendering in extended linear Display P3 into `rgba16Float`, which has
  to be asked for in the layer configuration (WWDC23 session 10089). Twice SDR white is
  one stop, against the several an iPhone or iPad has.
- There is no API for the headroom: `UIScreen` does not exist. Godot hard-codes 100 and
  200 nits for visionOS for that reason.
- For a `CAMetalLayer` in a window nothing was found either way. The SDK has
  `preferredDynamicRange` and `contentsHeadroom` from visionOS 26 and does not mark
  `wantsExtendedDynamicRangeContent` unavailable. The fork's demo, given the requests
  Yoru's layer makes on iOS (mpv then picks a 10-bit PQ surface), looked the same to the
  user with HDR output on and off; whether the layer's extended range was honored is not
  established.
- For RealityKit nothing from Apple was read directly. A forum thread (756298, not
  loadable at the time) is reported to say a `RealityView` takes no EDR metadata or color
  space. `Spikes/TextureProbe` with `RGBA16F` and the luminance blocks is the check.
- Consequence for the plan: HDR must not decide the architecture. At best it is one stop,
  and the documented way to it is Compositor Services, which means drawing the screen or
  sphere ourselves with Metal instead of RealityKit. SDR output with mpv's tone mapping is
  the baseline; HDR is added where a path turns out to honor it.

### M0c: libplacebo drawing into the drawable (simulator, 2026-12-24)

`Spikes/TextureProbe` gained a second writer ("Written by: libplacebo"): libplacebo on
MoltenVK from the fork's visionOS build, set up as gpu-next sets it up but with no
swapchain. Each drawable's `MTLTexture` is imported with `PL_HANDLE_MTL_TEX` as a
renderable texture, `pl_render_image` draws a checkerboard into it, `pl_gpu_finish`
waits, and the drawable is presented.

- Route 1 works in the simulator: `gpu->import_caps.tex` lists both Metal textures and
  IOSurfaces, the import succeeds as a render target, and RealityKit shows what
  libplacebo drew. 3840 × 2160, no failed frames, with `BGRA8`, `BGRA8 sRGB` (imported
  as libplacebo's `bgra8`, which has no sRGB variant) and `RGBA16F` (`rgba16hf`).
- `RGB10A2` is not a format the drawable queue takes, so a 10-bit PQ target is out; a
  target above 8 bits means `RGBA16F`.
- The texture is imported and destroyed once per frame. Nothing was assumed about the
  queue handing the same textures out again; caching by texture is a later saving.
- Not yet known: the cost on the device (the simulator's 44 to 56 frames a second at 4K
  say nothing), whether `pl_gpu_finish` per frame is affordable at 8K, and the same
  through mpv, which needs gpu-next to take a target that is not a swapchain.
- On the Vision Pro (user, 2026-12-24): the libplacebo writer shows the checkerboard and
  it moves smoothly. At 120 frames a second: 120 presented, no timeouts, 0.02 ms to get
  a drawable, 3.25 ms to render and finish, no failed frames. The size this was read at
  was not reported.

### M0b on the Vision Pro (user, 2026-12-24)

- Side by side: each eye sees its own half.
- 180° and 360°: the grid is not distorted. The user wants further tests of these with
  something other than a grid before calling them done.
- Luminance blocks: the block furthest right (linear 8.0) is brighter than the strip of
  reference white under it. So a RealityKit material does put out more than SDR white,
  which the forum report in the HDR section above said it would not. Not yet reported:
  the format and tone-mapping setting this was seen with, and whether the 2.0 and 4.0
  blocks are brighter than white and differ from each other; that is what tells the
  headroom and whether values are clipped or compressed.

### M0c: mpv drawing into the drawable (simulator, 2026-12-25)

Three patches in the fork (`~/GitHub/MPVKit`, branch `yoru-visionos`, in
`Sources/BuildScripts/patch/libmpv`), after a review of the design by Codex:

- `0008-gpu-next-frame-target`: `vo_gpu_next.c` no longer calls the `pl_swapchain`
  itself. Its three uses (start a frame, submit it, color space hint) go through
  `gpu_ctx_start_frame`, `gpu_ctx_submit_frame` and `gpu_ctx_colorspace_hint`, which
  use the swapchain or, when the context has one, a `gpu_frame_target`. Nothing changes
  for a window.
- `0009-frame-target-registration`: `mpv/frame_target.h`, with `mpv_set_frame_target` and
  `mpv_frame_target_changed`. The host registers callbacks on the player: `describe`
  (size, format, transfer, headroom, generation; answered before any texture exists,
  because mpv lays the picture out before the first frame), `acquire` (a texture and a
  token, or unavailable, reconfigure, failed), `complete` (exactly once for each texture
  handed out, drawn or not) and `release`. Callbacks, not an option carrying a pointer:
  options can come from the user's mpv.conf and scripts. The registration is counted, so
  the host's object lives until the video output using it is gone.
- `0010-moltenvk-texture-context`: `--gpu-context=moltenvk-texture`. The Vulkan helpers
  keep their one function table (mpv finds its Vulkan state by that table's address) and
  gain `ra_vk_ctx_init_frame_target`, which stops before the surface and the swapchain.
  Each frame's texture is imported with `PL_HANDLE_MTL_TEX`, and on submit the GPU is
  waited for, the import dropped and the host told. Only by name, never by probing.

What the first version leaves out, on purpose: display sync (no refresh rate is
reported, so `video-sync` stays `audio`), interpolation, any cache of imported textures.

`Spikes/TextureProbe` has a third writer, "mpv", which is a player with
`vo=gpu-next`, `gpu-context=moltenvk-texture`, `hwdec=videotoolbox` and a
`FrameTargetHost` over the drawable queue. In the simulator:

- The 4K HDR10 test file plays to the screen in the space at its 24 frames a second
  with VideoToolbox decoding: no dropped frames, no timeouts, no failed frames, and
  the tone-mapped steps are distinct.
- `BGRA8 sRGB` as an sRGB target, and `RGBA16F` as a linear one with a headroom of 2
  (`video-target-params` then reads linear with a peak of 2).
- Stopping and starting the player every 7 seconds, 7 times: each stop released its
  target and the app stayed up.
- The window path (`gpu-context=moltenvk`, the fork's demo) still plays with the same
  library.
- All ten patches apply to a clean mpv 0.42.0 and give the tree that was built.

Not done: the device; an sRGB drawable written through a plain `bgra8` import is not
checked for being encoded once and not twice; stereo files, subtitles in them, seeking
and pausing (M0d); the iOS build of the fork with these patches, and with it Yoru's own
tests. The libraries the probe links were rebuilt in place (ninja in the fork's build
tree, the result copied into `dist/release/xcframework`), not by the fork's build
script; a release has to come from the script.
- On the Vision Pro (user, 2026-12-25): the HDR10 test file plays through mpv, the same
  in both eyes with the layout set to mono. Smoothness, sound, the float target with
  its headroom settings and the other sample files are not reported yet.
- On the Vision Pro through mpv (user looking, settings changed from the Mac through the
  probe's control file, 2026-12-25), HDR10 test file, mono, 3840 × 2160:
  - `BGRA8 sRGB` as an sRGB target: smooth, gray steps distinct, not washed out. 24
    frames a second presented, VideoToolbox, no timeouts, failures or drops.
  - `RGBA16F` linear, headroom 2: the bright patches are brighter than the white text of
    the panel, gray steps distinct.
  - Headroom 4: no brighter than 2, and in every row only the first patches can be told
    apart; the rest are one level. So the display takes values up to about twice SDR
    white and cuts off what is above: 2 is the headroom to describe to mpv, and its tone
    mapping has to bring the picture under it. That matches the 2.0 Apple gives for
    Compositor Services.
- A run before that lost its decoder after about 20 seconds: VideoToolbox reported an
  invalid session (-12903), mpv fell back to software decoding at 12 frames a second,
  and the app stopped logging. The headset had come off or lost its connection; the
  user put it back and the next runs were clean. The app has to rebuild hardware
  decoding when it comes back to the front (Yoru on iOS has the same need).
- The same run, float target at headroom 2: Dolby Vision profile 5 and profile 8 play
  smoothly (colors not judged by eye there), and the PGS subtitle file shows its
  subtitles in place, sharp and not over-bright, picture in proportion, sound in step.
- A 7680 × 3840 float target, the 4K file scaled up into it: 24 frames a second for the
  20 seconds it ran, no timeouts, failures or drops. A file of that size at 60 frames a
  second is not tested.
- Taking the headset off (confirmed by the user for this run) takes the GPU away from
  the app: VideoToolbox fails (-12911, or -12903 in the earlier run) and Vulkan reports
  `VK_ERROR_DEVICE_LOST`. mpv falls back to software decoding and stays there, and the
  Vulkan device is gone for good. So the app has to stop the video output when the
  scene leaves the foreground and build it again, with hardware decoding, when it
  returns. Not handled in the probe.

### M0d in the simulator (2026-12-25)

The probe plays files from its Documents folder, takes mpv commands and settings through
its control file, and stops its source when the scene leaves the foreground and builds
it again on return (not yet seen on the device).

- A generated 3840 × 1080 side-by-side file with sound and a text subtitle track: plays
  at its 30 frames a second; a seek, a pause (no frames presented while paused) and a
  resume all work through the frame target.
- Subtitles in a stereo frame: with no stereo metadata mpv draws one line across the
  whole frame, so each eye gets half a sentence. With `vf=format=stereo-in=sbs2l` it
  draws the line once in each half and an eye reads all of it. So the app has to tell
  mpv the layout it applies in the material. The glyphs are as wide as the half they
  are drawn in is stretched on the surface: right for a full-width pair, twice too wide
  for a half-width one. Subtitles on a layer of their own would not have this.
- Proportions: the probe showed the file squashed, because its target (3840 × 2160), the
  aspect mpv kept inside it, and its fixed 16:9 screen each went their own way.
  `keepaspect=no` made that case come out right and is not the rule. The rule for the
  app: the target has the size of the video, so mpv draws one to one; the layout only
  says which part an eye samples; the proportions of one eye's picture (full or half
  width) are decided in one place, the shape of the screen mesh.
- Real files from the user (HEVC, VideoToolbox, no drops, no failures): a 180°
  side-by-side one of 8192 × 4096 at 25 frames a second on the dome, and a 360°
  top-bottom one of 5760 × 5760 at 30 on the sphere. Both show upright and in
  proportion in the one eye the simulator renders.
- Dolby Vision profile 5 and 8 through the texture path: skin and wood look natural, no
  green or purple cast.
- mpv's own screenshot command crashes the app in the simulator, inside the simulator's
  Metal driver on a buffer allocation. Not tried on the device.

### Picture geometry (2026-12-25, after a second review by Codex)

The rule written under "M0d in the simulator" was too absolute in two places and is
replaced by this:

- One eye's display aspect is computed once, from the frame as displayed (crop, pixel
  aspect and rotation applied: `video-out-params` `dw` and `dh`, swapped for a quarter
  turn), the layout and the packing: frame aspect, divided by the number of columns,
  multiplied by the number of rows, and for a half pair multiplied back along the axis
  it was halved on. The layout does take part: a 1920 × 1080 half side-by-side and a
  1920 × 1080 full one have the same pixels and the same sampling and need a 16:9 and an
  8:9 screen. Half or full cannot be read off the size; it is metadata, a file name or
  the user.
- The target, the part each eye samples and the shape of the flat screen are all made
  from that one result (`PictureGeometry` in the probe); the material only carries it
  out. Each eye is kept half a texel inside its part along the split.
- The target has the aspect of the whole frame as displayed and is scaled down to a
  budget (longest side for now), not simply the decoded size: non-square pixels and
  rotated video would otherwise be scaled and padded by mpv, and an 8192 × 8192 float
  texture is 512 MB apiece. mpv keeps `keepaspect` at its default; `keepaspect=no` turns
  off its whole placement calculation and is not used.
- The app learns the frame from `video-out-params` (one node, not fields read at
  different moments). Until then its frame target describes itself as not ready
  (0 × 0), and afterwards it makes the queue and calls `mpv_frame_target_changed`. The
  first patch set failed here: a 0 × 0 description made the video output fail to
  initialize. Fixed in `0010` (a stand-in layout size, no frame started until ready),
  together with a race at startup between reading the description and installing the
  wakeup. The frames before the queue exists are skipped; starting paused would keep
  them.
- Still open, for the app and not the spike: budget tiers that survive stream
  switches, subtitles on a layer of their own for half pairs and for 180°/360° (in the
  frame they are stretched, warped, and lost when the head turns), reading stereo and
  projection metadata through mpv, user zoom and pan per eye, and rebuilding the whole
  video output after the device is lost.

In the simulator with the rebuilt probe: the 3840 × 1080 pair gets a 3840 × 1080 target
and a 16:9 screen with its squares square; the same file declared half gets a 32:9
screen, as it should; the 2D file a 3840 × 2160 target; the 180° pair an 8192 × 4096
one. All four started from a not-ready target.

### Stereo, 180° and 360° files on the device (2026-12-25)

Vision Pro (M2), float target with headroom 2 unless noted, the user looking.

| File | Target | Result |
|---|---|---|
| 3840 × 1080 side by side, HEVC, with subtitles | 3840 × 1080 | 30 fps, no drops. Squares square, each eye its own half, no line at the edges, subtitles whole and sharp in both eyes |
| 180° side by side, 8192 × 4096, 30 fps | 8192 × 4096 | 30 fps, no drops, 33 ms a frame. Depth, direction and edges right |
| 360° over-under, 5760 × 5760, 30 fps (two files, one a seam test) | 5760 × 5760 | 30 fps, 33 ms a frame. No seam behind, poles clean, eyes right |
| 360° over-under, 8192 × 8192, 25 fps | 8192 × 8192 float | The app was killed (signal 9) as playback started, with no error before it. Three such textures are about 1.5 GB; memory is the likely reason, not confirmed from a system record |
| same | 8192 × 8192 BGRA8 | Plays at 20–23 fps, 42 ms a frame: too slow |
| same | 5760 × 5760 float, default scaling | 13 fps, 60 ms a frame: scaling down with the default scaler costs more than it saves |
| same | 5760 × 5760 float, `profile=fast` | 22–25 fps, 37–40 ms a frame: at the edge for a 25 fps file |

What follows from it:

- About 33 million pixels of video (8192 × 4096, 5760 × 5760) play at full rate into a
  float target. 67 million (8192 × 8192) do not, whatever the target: the cost is in
  handling the source, so a smaller target alone does not rescue it. The budget has to
  cover memory (the float queue at that size gets the app killed) and the scaler used
  when a frame is reduced.
- Taking the headset off and putting it back on now works: the app stops the player
  when it leaves the foreground and builds it again on return, with hardware decoding
  and no lost device. Two things had to be added. The system closes the immersive space,
  so the app opens it again when it comes back. And it stops ARKit's session; a stopped
  world tracking provider does not run again, a new one is started.
- A dome or sphere is placed at the head's position and turned to the head's heading
  only, about the vertical axis. Placed by the full head pose (a head anchor), the whole
  picture was tilted whenever the user was not looking level when playback started;
  the top of a 180° or 360° picture must stay straight up.
- Playback starts over after the headset comes back; the app should keep the position.
- The 8192 × 8192 file reduced to 4096 × 4096 with `profile=fast` plays at its 25 fps
  with no drops, and the user found it smooth and sharp enough. So such a file is
  playable, at a quarter of its pixels.
- Reducing costs sharpness that is plain to see: the detailed 180° pair (8192 × 4096)
  shown at 4096 × 2048, 2048 a side for each eye, was clearly blurred next to the full
  size. Full size is the default wherever it runs at full rate; a smaller target is for
  files that cannot.
- Correction to the table above: 8192 × 8192 does play at full size, into a BGRA8
  target with `profile=fast`: 25 fps for the 25 fps file, no drops (a dip to about 21
  in one second out of four, taken to be the short file looping; not checked on its
  own). What does not work at that size is the float target (app killed) and mpv's
  default quality settings (20–23 fps). Not tried: 60 fps at this size.

### Choosing the target size when a file is too much (decided 2026-12-25)

A file that cannot be played as it is gets the largest target that can, not a fixed
small tier. "Cannot" has two causes that are handled differently.

- **Memory.** Known before playback: a texture is width × height × bytes per pixel
  (4 for BGRA8, 8 for the float format) and the queue holds several. From the memory the
  process may still use (`os_proc_available_memory`) the largest size that fits is
  computed, and the frame is reduced in proportion to exactly that, even sides. A file
  that fits is never reduced.
- **Time.** Seen only while playing, as dropped frames. Reducing the target does not buy
  time here: the 8192 × 8192 file ran at 20–23 fps at full size and at 13 fps reduced to
  5760 with the same default settings, and at full rate both ways with `profile=fast`.
  The cost is in handling the source, and reducing adds a scaling pass. So the first
  step down is the quality of processing, and size only if measurement shows it helps,
  and then only as far as needed.
- The choice is made once near the start and kept for the file, so the picture does not
  keep changing during playback.

Measured on the Vision Pro for this rule (free memory is `os_proc_available_memory`,
read once a second):

| Case | Free before the queue | Free while playing | Result |
|---|---|---|---|
| App idle, nothing playing | about 5040 MB | | |
| Float queue 5760 × 5760, written by Metal, no mpv | 5044 MB | 4238 MB | The queue takes about 800 MB: three textures of 265 MB |
| Float queue 8192 × 8192, written by Metal, no mpv | | 3429 MB | Alive: the queue alone (about 1.6 GB) is not what kills |
| mpv, 8-bit 8192 × 8192 file, float 5760 × 5760, fast | 2163 MB | 2009 MB | 30 fps |
| same, float 6656 × 6656 | | 1839 MB | 30 fps |
| same, float 7424 × 7424 | | 1491 MB | 30 fps |
| same, float 8192 × 8192 | 2438 MB | 1220 MB | 30 fps, alive |
| same, float 8192 × 8192, default settings | 3705 MB | 1066 MB | Alive, 20–26 fps for a 30 fps file |
| mpv, 10-bit 8192 × 8192 file, float 8192 × 8192, fast | 1709 MB | | Killed (signal 9) on making the queue |

- The earlier kill is explained and it is memory: the 10-bit file decodes to P010,
  whose frames are twice the size, and leaves 1.7 GB where the queue needs 1.6 GB. The
  8-bit file at the same size plays into the full-size float target at 30 fps. So there
  is no fixed size limit for the float format; what is left after the decoder decides.
- The process has about 5 GB. An 8192 × 8192 source takes roughly 1.3 to 2.6 GB of it
  before any target exists (8-bit) and over 3 GB when 10-bit, and the "before the queue"
  reading moves by more than 1 GB between runs of the same file, depending on how far
  decoding has got. The size must be computed from a reading taken once decoding has
  filled its buffers, with a margin, not from the first one.
- Still unmeasured: where the system's limit really is (how low the free figure may go),
  and 10-bit 8192 × 8192 into a smaller float target.

**Correction (same day).** The explanation above is wrong: the 10-bit file was not the
cause of the kills, and neither format has a size it cannot reach. Every kill happened
after a switch or a return from the background, never on a fresh launch: the probe
still held the previous queue, and two full-size float queues with a decoder do not
fit. From a fresh launch each time, with the 10-bit 8192 × 8192 file and
`profile=fast`:

| Float target | Free while playing | Result |
|---|---|---|
| 5760 × 5760 | 1406 MB | 25 fps |
| 6400 × 6400 | 1218 MB | 25 fps |
| 6912 × 6912 | 1054 MB | 25 fps |
| 7424 × 7424 | 877 MB | 25 fps |
| 7936 × 7936 | 690 MB | 25 fps |
| 8192 × 8192 | 591 MB | 25 fps, alive |

The slope is 24 bytes a pixel: three float textures. Free memory before the queue was
3358 MB each time (5044 idle, so about 1.7 GB for the player and the 10-bit decoder).

What it takes to give the memory back, each step measured:

- The player must be gone before the next one starts. `quit` only asks; the probe now
  waits for `mpv_terminate_destroy` to return. That returns about 2.2 GB at once.
- RealityKit does not let go of a queue when the texture is given an image again: four
  seconds later the 1.5 GB were still taken. It does when another queue takes its
  place, within 50 ms. So on stopping, the probe puts a 16 × 16 queue on the texture.
  This is observed behaviour, not something found in Apple's documentation.
- With both, switching between the 8-bit and the 10-bit file at full-size float three
  times in a row and returning from the background (headset off and on) at the tightest
  case all survive, with free memory back to where a fresh launch has it.

The app has to do the same on every change of video, of target and on return to the
foreground, and still should compute the size from memory: 591 MB is not much room, and
the limit itself is not known.

### The fork built by its own script (2026-12-25)

Until now the patched libmpv had only been rebuilt in place. `make build enable-gpl
platform=ios,xros` in the fork, from an empty `dist/`: all ten libmpv patches apply,
FFmpeg and libmpv are compiled for iOS, the iOS simulator, visionOS and its simulator,
and the script's own checks pass. The other libraries come prebuilt from MPVKit's
releases, as before.

- Yoru's tests with this build (the package pointed at the local checkout, not
  committed): 147 tests in 37 suites pass on the iPad simulator. The app links the new
  Libmpv, which has `mpv_set_frame_target`; the window path iOS uses is unchanged in
  behaviour as far as the tests see. Not run: the app on a phone with this build.
- The probe builds against it for the device and the simulator and plays the
  side-by-side file in the simulator (mpv "built on Dec 25 2026 14:20").
- Nothing is released: the fork's `Package.swift` still points at local paths
  (uncommitted) and `yoru-visionos` is not pushed. A release needs the `-GPL` zips, the
  checksums and a tag, as written down for the last upgrade.

### The app (2026-12-25)

M1 to M3 are built into the one `Yoru` target, which has iOS and visionOS as
destinations. The two verifications Codex asked for first (one texture handed between
the window and the space on the device; the script-built library on the device) were
skipped at the user's word, so everything below is checked in the simulator only, and
the list at the end is what the headset still has to show.

**Structure**

- `App/Platform/iOS` and `App/Platform/visionOS` hold what one platform alone has (the
  XcodeGen `destinationFilters` keep each out of the other's build); everything else is
  shared. Nothing absent on the headset has an empty stand-in there: brightness,
  system volume, orientation lock and posture are iOS files.
- `PlayerSession` (shared) is one playback: mpv, the file and its folder, the model
  the controls read, Now Playing and the saved position. It knows no view. The iOS view
  controller starts it on its Metal layer; the visionOS coordinator on a
  `FrameTargetHost`. `MPVVideoOutput` names the two outputs.
- `PlaybackCoordinator` (visionOS) owns the session above the views. The window and the
  immersive space both show it and either can go away.
- `TextureOutput` owns the one `TextureResource`, its drawable queue and the material;
  `PictureGeometry` (shared, tested) gives the size, the per-eye rectangles and the
  screen shape. Only the texture route exists on visionOS: the window shows the same
  texture on a screen in its own plane (a `RealityView`), so moving between window and
  space replaces neither mpv nor the textures, only the mesh the material is on. One
  of the two shows it at a time.
- `SpaceStage` is the immersive scene: a pivot placed at the head, turned about the
  vertical axis only, with the screen, dome or sphere under it. A cinema's room would
  go under its `root` beside the pivot.

**What is decided**

- A file's presentation (`Presentation`: flat, 180°, 360°; mono, side by side, over
  and under; full or half; eyes swapped) is the user's choice, kept for the file in
  `PresentationStore` and first guessed from the file's name (`_180_SBS`, `HSBS`, `TB`
  and the like; a number alone means nothing), or for a name that says nothing from the
  file itself (see "Found on the headset" below). Where the picture is shown, window or
  space, is a separate state and is not stored. A 180° or 360° picture goes to the
  space by itself; a flat one goes there when asked ("Show Around Me", later "Watch in the Space"), in
  the dark or one of the app's surroundings.
- With the picture in the space the window is the controls and nothing else: no
  attachment floats in the space. It is the model's "controls have their own area"
  state, the same one the half-folded phone uses, so the controls stay up. Closing the
  space with the crown brings the picture back to the window.
- The window takes the picture's proportions and keeps them while resized; the side
  panel is an ornament beside it.
- Touches on the picture go through `TouchInput` and the same virtual keys and
  `input.conf` section as on iOS (the two vertical drags are bound to nothing). Hand
  gestures later only have to send keys.
- Out of the foreground mpv is taken down, and built again on the way back, at the
  position, speed and tracks it had (`PlaybackSnapshot`, given as options of the one
  `loadfile`; mpv applies them after the saved position, so they also work with
  resuming turned off). It comes back paused: whoever puts the headset on needs a
  moment. The next mpv waits for the last to be gone and for its textures to be given
  back, as measured above.
- Sizing follows the rule above: `PlaybackMemory.targetPixelLimit` gives the most
  pixels that fit what is left when the first frame is out (six more decoder frames
  and 400 MB are set aside; three textures a queue), and a file that fits is not drawn
  smaller. A file that drops frames (`DroppedFrameWatch`: twelve within four seconds,
  not counting the two seconds after a seek) gets the `yoru-fast` profile once, taken
  back when the next file starts.
- `PlaybackMemory.framesHeld` is 16 on visionOS (36 on iOS): the headset was measured
  to hold about 14 frames of an 8192×8192 video, and the iOS figure refused files that
  play.
- An HDR picture (PQ or HLG) gets float textures with linear values, made for a
  headroom of 2; anything else 8 bit with sRGB's curve. The primaries are Display P3's in both, see
  "HDR in the headset".
- A frame that finds no texture to draw to is asked for again a tenth of a second
  later. Without that a file that starts paused stays black: its first frame comes
  before anything shows the new textures, and nothing draws a second one.
- The Info.plist for visionOS is the iOS one with multiple scenes allowed, made by a
  build script: an immersive space needs that, and an iPad must not have it.
- Subtitles are drawn by mpv into the frame, once for each eye (the `stereo-in` tag).
  That is right for full side by side and over and under on a screen. For half-packed
  files they are squeezed, and on a dome they bend with the projection; the separate
  subtitle layer (patch 0011) is still to be built.

**Checked in the simulator**

- A side-by-side file in the window: one eye's picture, the window in its shape, the
  controls over it, the side panel beside it.
- The same file started paused: the first frame shows.
- An 8192×4096 180° file by its name: the space opens in full immersion, the picture
  is on the dome, the window turns into the controls.
- Another file opened while immersed: the first mpv goes, the second plays.
- Leaving and returning to the foreground (called by hand, the simulator cannot be
  backgrounded from outside): back paused at the same position with its frame shown.
- A flat picture moved into the space in mixed immersion.
- iOS: builds, 163 tests pass.

**Not checked, needs the headset**

- Everything about looking: the two eyes in the window and in the space, the screen's
  size and distance (5.2 m wide at 4 m), the controls' size at a distance (they are
  the iOS sizes).
- The window to space handover on real hardware, and the crown closing the space.
- Taking the headset off and on with the real app, including the memory after it.
- Whether mpv's dropped-frame counters rise in the case measured before (8192×8192 at
  default settings) so that the fast profile is applied; and what it does at 60 fps.
- HDR files end to end in the app.
- Pinches as touches: tap, double tap, drag to scrub, hold.
- Closing the window while the space is open is meant to end the playback (the
  window's scene goes to the background while the app stays in front). The simulator
  offers no way to close a window from outside, so this has never run.

**Before this can be merged or released**

- `project.yml` points at `../MPVKit`: the fork's `yoru-visionos` branch is neither
  pushed nor released. It has to go back to the fork's URL with a release that has the
  visionOS libraries and the frame target patches.
- A visionOS app icon (the layered kind) is missing; the iOS icon is used.
- No App Store Connect setup for the visionOS platform has been done.

### Gestures in the space (2026-12-26)

Asked for by the user and decided with them: both kinds, and seeking by a pinch moved
sideways.

- **Look and pinch on the picture.** With the picture in the space it takes the same
  gestures as in the window, through the same keys: a pinch is `GESTURE_TAP`, two are a
  double tap by the third of the picture looked at (for 180° and 360°, the third of
  its span by direction), a pinch held is `GESTURE_HOLD`, a pinch moved sideways scrubs.
  `PictureSpace` recognizes them with SwiftUI's gestures on the stage's entity. A flat
  screen is hit on its own surface; with the picture all around, on six walls 8 m out
  on every side, each a box seen from outside (a ray from within one hollow shape is
  not sure to hit it).
- **Scrubbing goes by the hand's own travel**, read from the gesture's device pose and
  measured along the viewer's right: what a drag covers on the picture depends on how
  far away that is. A meter of the hand counts as 2000 points of a touch drag.
- **Which of the two a pinch does** was settled by its first 20 points, split at 45°. The
  two got mixed up on the headset (user, 2027-01-01): closing the fingers moves the hand
  by itself. `PinchDrag` now goes by the hand's own travel since the pinch began: 2 cm
  more sideways than not seeks; 6 cm within 25° of straight up or down tips; anything else
  waits. It counts from there, so that nothing jumps, and holds until the fingers part.
  The numbers are first guesses. Should they still get mixed up, tipping is to get a
  handle of its own under the picture.
- **A pinch moved up or down tips the picture** about the viewer (decided with the
  user, who asked how a 180° picture is to be turned; lying back, its middle is
  otherwise on the horizon). The same hand travel, along the top of the head, 3 rad a
  meter, at most 90° either way, and within 3° of level it is level. It applies to
  every projection, stays through recentering, which still only turns the heading, and
  from file to file while the app runs; it is not saved. Offered and turned down:
  recentering onto where the viewer looks, pitch included.
- **Hand poses.** A fist held up pauses (`GESTURE_FIST`), an open hand held up plays
  (`GESTURE_OPEN_PALM`); the two keys are new in the fork's patch 0006, and bound in
  `TouchBindings`, so input.conf can give them other commands. `HandShape` reads the
  pose from the wrist, knuckles and tips of four fingers: each tip's distance from the
  wrist in lengths of wrist to knuckle, over 1.6 for all is open, under 1.15 for all
  is a fist. Only a hand held up counts: pointing the way the top of the head points
  (so it holds lying down) and in front of the face. `HandPoseWatch` wants the pose
  held 0.4 s and counts it once until the hand leaves it. Either hand.
- Hands are only given to an app with an immersive space open, and after the user
  allows it (`NSHandsTrackingUsageDescription`, put into the visionOS Info.plist by
  the build script). "Hand Gestures" in the picture menu turns the poses off; then
  hand tracking is not run. `HeadsetTracking` owns the one ARKit session, for the head
  pose the stage places the picture by and for the hands.
- Checked: the pose rules and the watch by unit tests; the app builds and still plays
  the 180° file in the simulator with the new library, which knows the new keys.
  **Nothing of this has been tried on the headset**: whether a pinch lands on the
  walls, how the SwiftUI gestures get along (tap against double tap, hold against
  drag), the feel of 2000 points a meter, and above all how often the poses fire by
  mistake or fail to fire. The thresholds are first guesses.
- Not done: gestures in the window by hand pose (the system does not allow it), a
  two-hand pinch in the space, any feedback when a pose is taken.

### The interface made for the headset (2026-12-26)

Until now the iOS controls lay over the picture as they do on a phone. Agreed with the
user, then reviewed by Codex (its points taken are marked):

- **One bar of glass, `PlayerBar`**, visionOS only, 880 points wide: the title, the
  seek bar with the times, and a row of close, picture menu, transport, subtitles,
  audio, speed, list, adjustments, more. The iOS bars are not used on visionOS; both
  sit on `PlayerModel`. Buttons are 44 points and 16 apart; they were the system's
  borderless ones with its hover highlight, and now show the app's own (below). The
  accent color is left to the
  seek bar and to a speed other than 1.
- **In the window** the bar is an ornament under it, clear of the picture, shown and
  hidden with the controls (a tap on the picture, 3.5 s). Nothing lies over the
  picture but the passing messages, waiting and a notice; the scrims are gone.
- **With the picture in the space** the window is the bar itself (920 × 200). It can
  not be hidden or placed by the app, so while nothing is done with it only a small
  handle stays: play or pause, the passing message, and a button that brings the bar
  back, as a tap on the picture does (Codex: do not promise that looking at a spot that
  is gone brings anything back). The window keeps its size meanwhile. The bar then also
  says what the picture says in the window: notices, messages, waiting; diagnostics
  go on an ornament above it. The model no longer treats the space as a control area
  of its own that never hides.
- A menu's opening kept the bar for 20 s: nothing tells when a system menu closes, and
  a bar that leaves takes the menu's anchor with it. On the headset that closed menus
  under the user's hands (the 20 s ran out, a submenu did not renew them, and a change
  of the playback state cut them back to 3.5 s). Since 2026-12-26, agreed with the user
  after Codex's review: the bar's menus are popovers it presents itself (`BarMenuButton`,
  one open at a time, rows with the app's highlight), and `PlayerModel` keeps the
  controls up while something holds them (`ControlsHold`: an open menu, the panel
  beside the picture) on top of what it knew already (paused, scrubbing). The timer
  runs again when the last hold ends. The pinch that closes a menu by landing beside
  it is not taken as a tap on the picture. iOS keeps the system's menus; both read
  the same tracks, speeds and actions from the model. Not seen on the headset yet:
  where a popover opens from an ornament.
- **Window size** (Codex): coming back from the controls' size, the picture's window
  was sized from the height of the controls. The last height around a picture is now
  kept and used.
- Choosing Flat for a picture that was around the viewer now brings it back to the
  window (Codex).
- **Browser**: the window's glass instead of the night sky, tiles at least 250 points
  wide with text a size up, a hover highlight on each tile. The list is hidden under a
  disc's titles, which the opaque background did before.
- Checked in the simulator by screenshots: browser, window with the bar under it, the
  bar as the window in the space. Not checked, as nothing can be pressed there: hover,
  the handle, menus opening from an ornament, dragging the seek bar in one, the size
  coming back from the space, whether the empty part of the controls' window takes
  pinches meant for the picture.
- Left as it was: the seek bar still moves from where it is by the drag's length and
  does not jump to the pinch (Codex would have it jump); the browser's toolbar; the
  side panel's inner sizes; a control that follows the viewer in the space (an
  attachment), which Codex names as the next step if the window proves hard to find.

### Found on the headset: the first run of the app (user, 2026-12-26)

Three things the user met on the first run, each changed the same day. None of the
changes has been seen on the headset yet.

- **The bar in the window could not be brought back** once it had hidden itself. Pinches
  on the picture went to a clear UIKit view over it (the iOS `TouchInput`), which the
  simulator could never press; why they did not arrive was not found out. Now the
  window's screen is an entity with a collision shape and an input target, and takes
  the same SwiftUI gestures as the picture in the space: one modifier,
  `PictureGestures`, over a `PictureSurface` (the space's `SpaceStage`, the window's
  `WindowScreen`, which cannot be tipped). For a day the bar also left a handle behind
  when it hid, in the window as in the space, so that something to look at always
  brought it back. The user wants nothing left while watching, in either: the handle
  is gone. In the window the ornament hides; in the space the window that is only the
  controls shows nothing (a passing message for a moment, where a gesture did
  something) and asks the system to hide its own bar too
  (`persistentSystemOverlays(.hidden)`). A pinch on the picture brings the bar back.
  That window can no longer be resized (`UIWindowScene.ResizingRestrictions.none`,
  spelled out: a bare `.none` is the optional's). Not seen on the headset: whether the
  empty window still takes pinches meant for the picture, and whether the system's bar
  stays away. If it does not come out clean, the bar moves into the space as an
  attachment and the window goes (Codex's second route).
- **The app's own highlight** in place of the system's glow, asked for by the user. The
  app is never told where the eyes are; it can only say what changes when the system
  finds a view looked at (a custom hover effect: opacity, scale). `GazeHighlight`: a
  lit plate with a bright rim comes in behind the view, which grows a little (4% for a
  tile, 12% for a bar button). The user liked this over a layered look Codex drew up
  (the thumbnail alone growing, a gradient, a top edge), and asked for movement and
  for something that answers to where the eyes are. So the plate comes first (100 ms),
  the rim 45 ms after it, the growing settles with a slight spring, and all of it
  leaves 45 ms late so that passing eyes do not make it flicker; with Reduce Motion
  only the light changes. The spot looked at is known to the system's own highlight
  alone (and to RealityKit's hover effects on entities, which tiles are not): on the
  tiles its glow is laid over the plate in the same group. A button is too small for
  a glow to wander over; its plate opens from 88% instead. Not seen on the headset
  yet, the glow over the plate in particular. On the bar's buttons (`GazeButtonStyle`) and the
  browser's tiles; the browser's rows, its toolbar, the side panel and the menus keep
  the system's.
- **What a file is, is found out** when neither the user nor its name says: before mpv
  starts, `PresentationProbe` opens the file with the thumbnail renderer's mpv and
  takes one frame, whole, pulled into a square.
  - The layout is what the file declares (mpv's `stereo-in`: Matroska's StereoMode,
    MP4's `st3d`), or else found by looking: the frame's two halves show the same
    thing. Measured on 32 × 32 brightness values with each line taken about its own
    mean, so that sky above and ground below count for nothing: stereo frames of the
    test files came to 0.62 to 0.99, ordinary frames (24 from six films, and single
    eyes cut from the stereo files) to 0.38 at most. The line is drawn at 0.55, with a
    lead of 0.25 over the other pair of halves.
  - That took test cards and gradients for stereo (2026-12-29): upright bars are alike
    in both halves. So the detail has to be alike as well, with what all lines have in
    common taken out (`likenessOfDetail`, 0.3 or more). Measured again: 216 frames of
    nine flat files gave 48 wrong ones before (all of two test cards) and none now; all
    84 pairs cut from flat films with 1 to 3.5% between the eyes were still found, and
    the stereo test files as before. Left: a slanted gradient still passed in one frame
    of six.
  - The projection is read from the proportions: an eye that is square is 180°, one
    twice as wide as high 360°; a single picture twice as wide as high is 360° only
    when its top and bottom rows are each of one brightness (the poles). Half packing
    is an eye narrower than 1.2 or wider than 2.8.
  - mpv does not pass on a file's spherical metadata; reading that would take a patch
    in the fork. Not done.
  - A guess is not remembered, only the user's choice is. A name with tags is believed
    without looking. Limits: a dark frame says nothing (the city lights test file at
    every point tried), and the wait is cut off after 5 s. When the next file of a
    folder starts, mpv is already playing: the answer then changes the picture a
    moment in, and a picture beyond 4K is not decoded a second time beside the player.
  - Cost: one more opening of the file before playing, for files with no tags and no
    remembered choice.

### Two windows, and a bar after IINA (user, 2026-12-26)

Decided with the user after the first run on the headset, where the bar's row of up to
thirteen buttons was too crowded and its close button stood beside the system's own.

- **The browser and the player are windows of their own**, one at a time. Until now one
  window was the browser, then the picture, then the controls alone, and its close
  button could not mean "back to the browser". Every window on the headset carries the
  system's bar and close button; the app now lets them mean what they say. Picking a
  file opens the player's window and the browser's leaves (the user's choice: not kept
  beside the picture); closing the player's window ends the playback and the browser
  comes back, at the folder it was in (`LibraryState`, kept above the window).
- `PlaybackCoordinator` arranges the scenes. Views hand it what opens and closes them
  (`SceneReport`) and tell it when their window is shown and when not; it opens the
  window that belongs to what the app is doing and dismisses the other, and opens and
  closes the immersive space (what `WindowArrangement` did from a view that is no
  longer always there). A window leaves the screen the same way whether it was closed
  or the headset taken off, so the coordinator waits a second and looks whether the app
  is still in the foreground. The player's window is the app's last while something
  plays: when it leaves, the browser is opened at once, so that the app is not left
  without a window, and dismissed again if it turns out the app was only on its way out.
- Files opened from another app come to whichever window is there.
- **The bar** (the second of three drawn for the user, after IINA's bar along the
  bottom): one row, 900 points, a capsule of glass. Back 10 s, play, forward 10 s; the
  times and the seek bar; subtitles and audio (one popover), the list, the settings.
  No close button, no title, no previous and next (they are in the list). With the
  picture in the space a line over the bar says what the picture would: a notice, a
  passing message, waiting.
- **Settings are the panel beside the picture**, as IINA's are a sidebar: its pages are
  Space (what the frames are and where the picture stands; only here), Subtitles, Audio,
  Picture, Playback. File info, statistics and diagnostics, a menu of the top bar on
  iOS, are rows of the Playback page here. The popovers for speed, the picture and
  "more" made earlier the same day are gone again.
- The player window's shape (`PlayerWindowShape`): the picture's proportions, or the
  controls' size while the picture is in the space, not resizable then.
- Checked in the simulator: the browser on the system's glass; a file opens the player's
  window and the browser leaves; a second file opened from outside replaces the first
  and goes to the space; the bar under the window and as the window in the space. iOS
  tests pass (175). Not checked, since nothing can be pressed there: closing the
  player's window and the browser coming back (the step most in doubt: whether the app
  may open a window while its last one is closing); where the browser reappears; taking
  the headset off and on with two scenes; the popover and the panel from the ornament.
- Open: with a 180° or 360° picture and the bar hidden there is no close button to be
  seen. The ways out are the crown, or a pinch for the bar and then its window's close
  button. If that is not enough on the headset, the bar gets a way out in the space.

### Met on the headset with two windows (user, 2026-12-26), open

Noted as the user reported them; to be taken one at a time.

1. **Recentering**: the picture does not come back to the middle, only the panel does.
   The crown's recentering is not listened for, and the app's own button samples the
   head while it faces the panel (see Codex's review; a fix was proposed and not yet
   agreed).
2. **A second player window**: watching in the space, the crown pressed to go to the
   home view, the app opened again: one more player window than before.
3. **Panels are misplaced and too far**: the settings panel, and every other panel that
   opens, should sit on the player's window, at its upper right, not out beside it.

Run through in the simulator afterwards, by pointer (Device Hub's compact window):

- Closing the player's window with the system's button, in the space: the playback
  ends and the browser comes back where it was. Passes.
- Home pressed while a picture is in the space, app opened again: **two player
  windows**, one bar under the other. Problem 2 reproduced.
- The settings panel hangs off the right end of the bar's window, small and far.
  Problem 3 confirmed. The subtitle popover opens straight above its button, which is
  where the user wants every panel: above the bar's upper edge, at its right end.
- In the space the system's close button shows beside the window's grabber once it is
  looked at; it works. With the picture in the window the bar lies over the place of
  the grabber and no close button could be found there: to look into.

Done about it the same day (problems 2 to 4; recentering still waits for the user):

- **One window of each kind**: the browser and the player are `Window` scenes, not
  groups, so asking for one that is there, or on its way back with the app, cannot make
  a second. In the simulator: home out of the space and back, and the app asked for
  again while in front, leave one player window.
- **Panels over the bar's upper edge, at its right end** (the user's choice), where the
  bar's popover already opened: settings and the list are one ornament at the window's
  lower edge, set by an alignment guide (an offset is cut off at the ornament's bounds).
  With the picture in the window the panel lies over its lower right corner.
- **One surface for the panel**: it had its own material inside the system's glass, with
  another corner radius, and the glass showed as a second rim. On visionOS the panel is
  now the system's glass alone.
- The bar and the system's window bar: the system moves its bar to under a bottom
  ornament, so the two do not cover each other. The simulator shows the close button
  beside the system's bar only now and then (once in the space, never on the browser's
  window either), so where it is with the picture in the window is left to the headset.
- The coordinator logs each window's coming and going (`Window player shown ...`).
- A file that ends goes on to the next in the folder, as on iOS, also from a flat one
  into the space. Left as it is until the user says otherwise.

Later the same day:

- **Leaving the space ends a surrounding picture** (the user's choice of three). The
  crown pressed once closes the space and leaves the app in front; the picture then
  went to the window, where a 180° or 360° frame lay flat as a warped square. Now that
  ends the playback and the browser comes back; the place in the file is kept as at
  any end. A flat picture shown around the viewer still returns to the window
  (`spaceWasLost`). Turned down: pausing with a card to go back in, and a flat view
  cut from the sphere.
- **Each window opens in the other's place** (`defaultWindowPlacement`, `.replacing`).
  Without it the browser, opened while the player's window was still there, came up
  above and to the right of it. In the simulator it now returns where it was, a little
  smaller the first time and the same from then on.
- The panel over the bar is kept clear of it by padding. An alignment guide on an
  ornament's content does nothing (the panel lay on the bar: the user's screenshot),
  and an offset is cut off.

### Recentering (user, 2026-12-26)

Problem 1 above: the crown held brought only the panel ahead, and the app's own button
set the picture toward the panel. Agreed with the user after Codex's review of the code:

- **The crown is the way to recenter.** `PictureSpace` listens with `onWorldRecenter`
  (visionOS 26); a countdown of the app's own that is running is dropped: the crown
  wins. The system brings along whatever stood along the old origin, and rightly
  (user); when it is done the app only puts the picture on the new origin, facing
  along it, at the height it had (`SpaceStage.recenterOnNewWorld`), which matters for
  a picture the app's own button had put elsewhere. Two things were tried and dropped.
  Placing by the head's pose at that moment: the pose is still told in the old world,
  the picture stood off by as much as the viewer had turned and only a second
  recentering got it right. Looking at the pose again a second later: that moved the
  picture a second time. Open (user): the controls' window seems not to end up in the
  right place after the system recenters; a window's place is the system's.
- **The app's button is "Recenter in 2 Seconds"** (`recenterSoon`). The panel closes, a
  line says to face where the picture should be, and the head is read when the time is
  up: asking is done facing a panel, which is not where the picture is wanted.
- **The place is taken when the space opens** (`SpaceStage.enter`), not when the first
  frame comes, which may be while the viewer looks at something else. A picture that
  goes and comes back in the same space (a new file, another projection) stands where
  the last one stood.
- **Nothing jumps when the head cannot be seen.** A picture that has its place keeps it
  and the viewer is told to try again. Only with no place yet does it stand at the
  stand-in place (the simulator always), and it moves once the head is seen.
- **Only the heading and the position are taken**, as before: no pitch, no roll, and
  the tilt the viewer set stays. Looking straight up or down, the heading the picture
  already has is kept (lying back), but not after the system recentered.
- **"Level Picture"** sets the tilt back to level and keeps the heading: a thing of
  its own, not part of recentering.
- The head is read at once when tracking runs, not after waiting on the hands'
  authorization.
- Not done: turning the picture's heading by a drag (sideways is the scrub).
- Checked: builds, the iOS tests (175), and in the simulator that the picture stands
  in the space as before. The simulator has no head pose and no crown: the crown, the
  countdown and the failure line are for the headset.

### The space left closed under a picture (user, 2026-12-26)

Found on the headset: a 180° file closed with the system's button, another opened,
and the app hung with at most the sound playing. `arrangeSpace` cancelled its task and
started a new one at every change of the picture's place; the new one, asked to open
while the last close was still under way, saw the space as open, did nothing, and
nobody asked again. Now it is one loop that makes one change at a time and looks again
until the space is what is wanted, and a close of the app's own doing is not taken for
the user leaving. In the simulator a 180° file, a flat one and a 180° one opened within
half a second and within a second end with the picture in the space. The user's own
steps (close, then pick in the browser) are not confirmed on the headset yet.

### Scenes kept by playback (user, 2026-12-27)

The fix above did not help on the headset: a 180° file closed with the system's button,
the next one picked, and no picture ever came, with sound now and then. Read with Codex
(not reproduced, no log from the headset yet), the likeliest path is in the windows.
The player's window is the app's only one when it is closed, so the app goes inactive
and comes back; coming back, the coordinator noted the player's window as asked for
without asking. The next file then waited for a window nobody had asked for and after
five seconds was ended as "window closed". mpv's log from the headset fits (a playback
ended by the app four seconds in) but holds one playback only.

What changed in `PlaybackCoordinator`:

- Playbacks are counted. The window is asked for when this playback has not been shown
  in one (twice at most, three seconds apart, then the playback ends with an error in
  the log); its going away ends the playback only when this playback had been shown in
  it. Coming back to the foreground has its own grace of three seconds.
- A timer left by one playback (the space lost, the space not opened) does not end
  the next.
- The space: `isSpaceUp` is what the system was asked and answered, `mountedSpace` the
  view that is there (each `PictureSpace` has an id). A view that disappears after the
  next has appeared takes nothing with it. A refused open waits a second for the view
  before the picture is given up.
- `Log.scene` writes each step, printed too in debug builds, where
  `devicectl --console` shows it; three seconds into the space it says what the picture
  stands on.

In the simulator 180° → flat → 180° → 180° by URL goes through with the expected lines.

### The system's home screen hung by a window's placement (2026-12-27)

The headset's own log of the steps (`scene.log`, which debug builds write beside
mpv's log, since `devicectl --console` delivers the app's output in blocks long after)
showed what the reading above had not: the app was never inactive. The second file
played, the space opened and its view appeared, the player's window was asked for
three times and never came, and no line followed the last request to close the space.
The user: the whole system was frozen. The headset holds five `SurfBoard` watchdog
reports of that evening (main thread busy, no check-in for 60 s), each at the time of
one such try; the app's own threads were idle. The frames are not symbolicated (the
symbols on this Mac are of an older build).

Taken as the cause, not proven: `defaultWindowPlacement` put the browser `.replacing`
the player's window the user had just closed, which the system still lists, and then
the player `.replacing` that browser. Now a window only takes the place of one the
coordinator knows as shown; otherwise the system places it. The cost: after the
player's window is closed by the system's button the browser comes where the system
puts it, not where the player stood. Not yet confirmed on the headset.

### Nothing plays on behind the browser (user, 2026-12-27)

With the placement above the headset no longer hangs (user). Closing the player's
window ends the playback a second later, the time it takes to know the window was
closed and the headset not taken off; for that second the 180° picture played on
behind the browser. Now the playback is paused and the picture taken out of the space
the moment the window goes (`holdPicture`), and both are given back if the window
returns under the same playback. Not yet confirmed on the headset.

### The settings panel on the headset (user, 2026-12-27)

The user: the panel needs more room on the headset; in English the five pages' names
did not fit the segmented row (about 72 pt each in 440). Discussed with Codex, two
layouts drawn, the user chose the first:

- 600 × 560 with the picture in the space, 600 × 500 over a picture in the window
  (`AdjustmentPanel.floatingSize`); the playlist and the file's information keep
  440 × 520. Still over the bar's upper edge at its right end. Over a window of the
  default size it covers about 44 % of the picture (34 % before).
- The pages are five targets side by side, a symbol over the name, the close button
  apart at the end. The chosen page keeps a plate; being looked at is the app's
  highlight on top of it.
- Measures by platform (`PanelMetrics`): on visionOS rows of 60 pt, chips 60 pt high,
  the subtitle colors 30 pt dots in 60 pt targets with a checkmark on the chosen one,
  the rotation's segments 300 pt wide. iOS keeps what it had.
- The panel opens on the page it was left on, and at first on its first page (the
  headset's own, Space); it used to open on Subtitles, as on iOS where that is first.
- Seen in the simulator in English, in the space and in the window (a debug build
  launched with `-opensSettings YES` shows the panel with every file: the simulator's
  pointer could not be made to press the bar's button). Not seen on the headset, nor
  in Japanese or with larger type; should a name not fit, the answer is the second
  layout (a column of pages at the left), not a cut or shrunk name.
- Left as they are: the rows of the Space page (48 pt, shared with the bar's popover),
  toggles and menus (the system's own sizes).

### Odds and ends from the headset (user, 2026-12-27)

- **Where the sound comes from.** Left to itself the system has an app's sound come
  from one of its windows; with the picture in the space that is the controls, and
  moving them moved the sound. While the space's view is there the audio session is
  told a head-tracked experience anchored to the space's scene
  (`PlaybackCoordinator.anchorSound`), otherwise what the system picks. Where in the
  space the sound then stands is not documented and is to be heard on the headset;
  should it be wrong, the other anchor is the user's "front", which follows a
  recentering.
- **A way out on the bar.** A button at the bar's start ends the playback and
  returns to the browser, as the window's own close button does; the user wanted
  both, which takes back "no way out on the bar" from the design above.
- **The browser where it was left.** The browser's window is made anew after a
  playback and showed its folder from the top. `BrowserScrollMemory` keeps each
  folder's scroll position while the app runs; a list goes back to it once, when its
  first items are there. On iOS too, where lists are rarely made anew.
- **The seek bar looked at.** The track grows as thick as while it is dragged and a
  lighter track comes in behind it (hover effects in `SeekBar`, the whole 44 pt area
  counting as the track).
- **The playlist's rows.** They were plain buttons, lit by the system in a box that
  was not the row's outline. They take the app's own highlight in the row's shape
  (`GazeRowStyle`, which the bar's menu rows use too).

None of these is confirmed on the headset. In the simulator the bar shows the new
button and the log says the sound was anchored to the space.

### Where the app's own highlight goes (user, with Codex, 2026-12-27)

The rule (user): the app's highlight where the system's does not match a target's own
outline; the system's controls that are fine stay the system's. Codex went through
every target by the code, not on the headset. Changed:

- The panel's chips (`PanelButtonStyle`: the delay's steps, Reset, saving a look, the
  A/B points and the rest) are lit in the chip's own outline, one shape for the face
  and the light (`PanelChip.shape`); a disabled chip does not answer
  (`GazeHighlight.isOn`, which the bar's buttons use now too).
- The subtitle colors are lit as a circle of 48 pt about the dot, in their 60 pt room.
- A disc's titles (`DiscView`) take `GazeRowStyle` in the row's outline, as the
  playlist's rows do.
- The round close buttons: the settings' own is lit on its 44 pt face (the style used
  to sit on the bare symbol), and `GlassCircleButtonStyle` (the playlist's and the
  file information's) as its circle.

Left to the system: sliders, toggles, menus and segmented choices, the retry buttons
on a notice, and the browser's list rows, toolbar, forms and sheets; the grid's cards
already draw their own. To look at on the headset, changed only if wrong: the second
subtitle's menu (two faces over each other?) and the row that unfolds the single
shaders. None of this is seen on the headset yet.

### Projections beyond the equirectangular, and the file's own word (user, with Codex, 2026-12-27)

Asked for by the user: fisheye and the other 180° and 360° formats, the usual names for
them, and the file's metadata read before its name is believed.

**What is drawn** (`Projection`, `SurfaceMesh`, all at one radius about the viewer):

- `equirectangular(SphereRegion)`: any part of the sphere, by how much of the whole is
  missing at each edge. All around and the front half are two regions of it (still
  stored as `sphere360` and `dome180`).
- `fisheye(fieldOfView:)`: one circle for each eye, the angle from the axis growing
  evenly to the rim (equidistant), the circle in the middle of the eye's picture
  touching its nearer edges. 180, 190, 200 and 220 degrees are offered; a file's own
  value is kept.
- `cubemap(CubeFaces, inset:)`, three faces across and two down: `standard` (right,
  left, up / down, front, back: layout 0 of Google's metadata), `turned` (the same with
  the top and bottom faces half around, as FFmpeg's `c3x2` writes them) and
  `equiAngular` (left, front, right / down, back, up with the lower row on its side and
  the faces spaced by angle: YouTube's EAC). The three tables were checked point by
  point against FFmpeg 9.1's `v360` output, as was the fisheye.
- A declared pose (yaw, pitch, roll) turns the surface under the user's own
  recentering and tilt.

**What a file is taken for** (`Presentation.suggested`), each part from the best that
speaks of it: the user's choice (by part since the Space page was redone, see below);
then what the file declares; then the tags in its name; then the look of a frame and its proportions.

- The declaration comes from the fork's patch 0011, which passes on what the container
  says as properties of the video track: `demux-stereo-mode`, `demux-projection` (with
  yaw, pitch, roll, the four bounds, a cubemap's layout and padding) and
  `demux-horizontal-fov`. From libavformat's side data for MP4 (Google's `st3d` and
  `sv3d`, Apple's `vexu`) and from Matroska's own `ProjectionType` and
  `ProjectionPrivate`. A sphere's roll is no longer made a turn of the flat picture.
- Every file not chosen for by the user is looked into now, also one whose name says
  everything: then only its head is read and nothing is decoded
  (`ThumbnailRenderer.Framing.none`). A film that calls itself flat stays flat whatever
  its name says; "one picture" loses to a name that says two.
- The older marks (Google's first metadata) cannot say that only the front half is
  there: a declared equirectangular picture whose eye is square is taken for that half.
- New name tags: `F180`, `180F`, `FISHEYE190`, `RF52` (190), `MKX200`, `MKX220` and
  `MKX22`, `VRCA220` (lens tags mean side by side, as the players that brought them up
  take them), `EAC360`, `RL` and `BT` for the right eye first. `EAC`, `CUBE`, `BT` and
  `FISHEYE` alone are other things too and count only beside a layout tag, "vr" or a
  number.
- Declared and not drawn: `mesh` (Google's VR180 camera files), `parametric-immersive`
  (Apple's lens model, whose numbers libavformat does not pass on), a cubemap of
  another layout. The file is then shown by its name and proportions, and the picture
  menu says which projection it declares.
- One stored choice that cannot be read no longer loses all the others.

**Names** (user: the usual ones): the menu has Flat, 180° and 360° Equirectangular,
Fisheye with its field of view, 360° Cubemap, 360° Equi-Angular Cubemap (EAC); Mono
(2D), Side by Side (SBS), Top-Bottom (TB); Half Width or Half Height by the layout;
Swap Eyes.

**Checked**: unit tests for the surfaces, the names, the merge and the store. In the
simulator eleven clips made from a labelled chart, with each kind of metadata written
into MP4 and Matroska, were each taken for what they are and show the chart's front
upright ahead, a yaw of 90 degrees bringing the left of the picture ahead.

**Not done, and not checked**:

- Nothing of this is seen on the headset; no file from a real fisheye or a real lens
  was played. The lens tags are drawn as ideal equidistant fisheyes of their field of
  view, which the real lenses are not quite: the edges will be a little off.
- No inset for EAC's two unused pixels at the frame's edges, and none against a
  neighbouring face being filtered in at the seam between the two rows.
- Subtitles are still drawn by mpv into the picture: bent in a fisheye, and in a
  cubemap wherever the face under them happens to be. A layer of their own is the
  answer and is not begun.
- Not supported: two fisheyes for front and back, Google's meshes, Apple's lens model,
  MV-HEVC, other cube arrangements (6×1, cross).
- The fork's libraries were rebuilt in place again; patch 0011 is in the fork's tree
  and has not gone through the build script.

### The Space page redone, and choices kept by part (user, with Codex, 2026-12-27)

The page was one list of some seventeen rows under a fisheye file, two screens long:
six projections, what the file's frames are (found out by itself, seldom changed) and
what is done while watching (recentering, levelling: used often) in one column, the
often used at its end. The user chose, of three drawn, the one that shows the format
as a summary and puts choosing a page further in; Codex agreed and asked for drawings
in the choosing pages. The bar gets no button for it.

- **Its first face** (`SpacePage`): "Viewing" with what there is to do, then "Video
  Format" as two rows, each a line drawing of what it is, its name with what it rests
  on, the value large, and the way in. A surrounding picture: hand gestures as a
  switch. A flat picture in the window: only "Watch in the Space" (it was "Show Around
  Me", which sounded like the film being bent around the viewer). A flat one in the
  space: that switch, the surroundings, hand gestures.
- **No recentering and no levelling of the app's own** (the user, on seeing the page:
  not wanted). The two buttons went, and with them the wait of two seconds and its
  notices. The picture is recentered by the system's own way, the crown held, and set
  level by the gesture that tilts it, which snaps to level.
- **Further in**: the six projections as tiles in two rows that never move, with what
  the chosen one is set to under them (a fisheye's fields of view, the plain cubemap's
  turned faces); the three layouts as tiles, then each eye whole or half as a choice
  of two, then the eyes' order as a switch that says which eye is where. Choosing
  shows at once and the page stays, to try one after another.
- **Nothing told by color** (the user is color-weak): the one chosen has a brighter
  plate, a rim, a tick in its corner and heavier writing, all four, and being looked
  at is the app's own highlight, which is none of those. A switch says its state in
  words before it. Something to do has a symbol and a verb and no tick; a way in has
  a chevron.
- **What each part rests on** (`PresentationReading`): the projection and the stereo
  layout each say "From the File", "From the File Name", "From the Picture", "Default"
  (nothing spoke of it) or "Adjusted" (the user's), and "Reading…" while the file is
  still looked into.
- **Choices by part** (`PresentationPart`): what the user changes is theirs from then
  on, the surface (with its settings and its turn) and the eyes' packing (layout,
  half or whole, order) each by itself; the other part goes on following the file. So
  a file is now looked into even with a choice remembered, unless both parts are
  chosen. What an earlier version remembered counts as both. This is what Codex asked
  for with the projections and was left out then.
- **"Restore Automatic"** shows only where something is chosen, and lets go of all of
  it for the file; a file whose every part was chosen is looked into then.
- Two faults of the list went with it: choosing the projection already chosen set a
  fisheye back to 180°, and the file's own field of view left the choices once another
  was picked. The kind the file is taken for now comes back with the file's settings,
  and its field of view stays among the choices, named beside them.

- **The Picture page by what plays** (the user): "Aspect" and "Rotation" show only for
  a flat picture. One around the viewer has its shape from its projection, so they are
  not offered, and what a flat file before it was set to is taken back when such a
  picture comes (`leaveFrameAsItIs`): neither is reset between files otherwise. Not
  looked at in the simulator, where the page cannot be reached without a pinch.
- **The rotation did nothing** (the user, on the headset): the model sent mpv every
  number with a fraction, and `video-rotate` takes "90", not "90.0", so the change was
  refused without a word, on iOS as well. Whole numbers go without the fraction now.
  Seen in the simulator: set while playing, the frame's size comes anew and the
  picture stands turned. A picture of two eyes turned is split along the wrong side;
  nothing is done about that.

- **Room between the panel's page targets** (the user, on the headset): they stood
  edge to edge, and the one looked at, which grows by a part in twenty-five, reached
  onto the plate of the chosen one beside it. Eight points between them now.

Checked in the simulator by pictures of each face (fisheye file: first face, both
pages further in, adjusted with the restore button, restored; flat file in the window)
and by the tests of the reading and the store. Not seen on the headset; the pages
further in were opened by a temporary switch, not by a pinch, and nothing in them was
pinched there. The flat picture in the space was not looked at.

### One highlight, and the app's own controls (user, with Codex, 2026-12-27)

The user: the highlight is to be one, and the app's own everywhere. It had grown four
sets of numbers (a round button grew by 12%, a row by 2% with the system's glow laid
over it, a page target by 4%, a chip by 3%), and switches, sliders, menus and
segmented controls were still the system's, lit the system's way.

- **One look in two sizes** (`GazeHighlight`, after Codex's numbers and its preview).
  A row, a tile, a chip or a page target keeps its place and its writing still: a
  plate comes in at once (white 9%, 85 ms) and a thin rim after it (white 32%, one
  point, 90 ms later), so that eyes passing over light the plate alone. A small round
  button has too little of either and grows by 8% as well. The one chosen among
  several has its own plate and rim that stay: looked at, it gets a little more light
  and no second rim. The system's glow is used nowhere. Two styles carry it:
  `GazeButtonStyle` (round) and `GazePlateStyle` (anything else, by its shape).
  Not agreed without a look on the headset (Claude): with nothing growing, chosen and
  looked-at differ by the rim's weight and the tick; if that does not tell them apart
  for the user, the looked-at plate gets brighter.
- **The app's own controls** (`GazeControls.swift`), for the headset only; iOS keeps
  the system's:
  - a toggle is still a `Toggle`, with `GazeToggleStyle`: one row to pinch with its
    label, "On" or "Off" in words, and a drawn switch. Set once for the whole
    settings panel;
  - a menu or a segmented control is `GazeChoice`: the values side by side, the
    chosen one marked as on the Space page (aspect, rotation). Where the values are
    the file's own and may be many (second subtitle, color table) they are rows with
    a tick, in the page;
  - a slider is `GazeSlider`: a pinch anywhere on it moves the value from where it
    is by the hand's travel, as the seek bar does, since a pinch is not aimed at a
    spot. It has the look of the system's slider here (a sunken track of 30 points
    with marks, a white pill): the first one drawn was a thin line with a round knob,
    and the user found it worse than what it replaced. Looked at, the track lightens
    and the pill grows.
  Each says what it is to accessibility (a toggle, a slider, the chosen one).
- **What stays the system's**: alerts and their text fields, the keyboard, a context
  menu (deleting a shader group), the window's own bar. The app cannot draw those.
  The browser's bars are still the system's.

**The seek bar** (the user: looked at and held it was wrong; the spec is Codex's).
It was stretched along its height when looked at, after being cut to a capsule, so its
ends became ellipses; held it was 10 points and stretched on top of that, 25, and fell
back when the eyes left.

- The track is one band 10 points high of which a capsule about its middle is seen: 4
  at rest, 8 looked at, 10 held, one at a time and the hold before the eyes. The
  system cuts it (`clipShape` in the hover effect); nothing is stretched.
- Held, moved or not, a white handle of 16 points stands at the playhead (it says the
  playhead is held, so it does not show for being looked at), the base is brighter,
  and the time at the left stands out. No plate and no rim about the bar: it only
  gets thicker and brighter. No bubble with the time; the number at the left is
  already where the pinch is taking the film.
- The hold is a gesture state, so it ends however the gesture does; the scrub still
  begins only after a point of travel and ends once. While held the bar stays
  (`ControlsHold.seek`): before, a hold that had not moved let it leave.
- 60 points of room to look at, in a row that stays 44 high.

Checked in the simulator by pictures of the Subtitles, Picture and Playback pages
with the new controls, and by the tests. Nothing that answers to the eyes can be seen
there: the highlight, the bar's three thicknesses and the handle wait for the headset.
What Codex asks to be looked at there: the ends stay round, held is one thickness
wherever the eyes go, letting go while looking returns to 8 and otherwise to 4.

### The app's settings for the headset (user, 2026-12-27)

The user: the settings page was iOS's carried over, and has to be made for the
headset; the configuration file editor stays.

- **Two columns** (`SettingsColumns`): the pages' list at the left, the page chosen
  beside it. Going from one page to another is one pinch and nothing is pushed. The
  list has the categories, the three configuration files and About, which on iOS are
  sections of the root form. iOS keeps its form and its navigation. The About page itself
  is the same on both (`AboutSettings`, see Docs/Design.md).
- **All of it is the system's (user, 2026-12-29).** The first version drew its own list,
  switches, sliders, and choices side by side; on the headset the user found many
  problems with it and asked for the system's way. Now it is a `NavigationSplitView`, and
  the pages are the same forms, toggles, menus and sliders as on iOS, without the app's
  dark ground (`settingsBackground`). The player's side panel followed (next section).
  What asks before it deletes or restores is an alert with a Cancel of its own, on iOS
  too: a `confirmationDialog` shown as a popover leaves it out (the user missed it).
- **Space & Gestures** takes the place of Gestures on the headset:
  - what the headset alone has: Hand Gestures, and Restore Automatic Formats, which
    forgets the format chosen for every video, with their number and a confirmation;
  - what it shares with iOS and does read (Codex's correction of Claude, who had said
    the page did nothing here): the double tap's step, the hold's speed, the swipe's
    sensitivity;
  - left out: the brightness and volume drags and their sides, which the headset has
    no use for. Their options stay in the file and are simply not offered.
  - Fast Seek Bar is on the Playback page here, there being no touch-gesture page
    for it to be on.

Checked in the simulator by pictures of every page (zh-Hant, 2026-12-29). Not checked: pinching
anything, the confirmation, other languages, the headset.

### The player's panel from the system's parts (user, 2026-12-29)

After the settings, the panel, the playlist and the tracks went the same way. This
takes back the app's own controls and highlight described in earlier sections.

- **The panel** is a `Form` in sections (`PanelSection`), with the system's toggles,
  sliders, menus and stepper; its five pages are a segmented picker, which has the room
  at 640 points. It is 680 high, 600 over a picture. iOS keeps its rows: the shared rows
  (`SliderRow`, `PanelPicker`, `DelayRow`, `Row`) differ by platform inside.
- **Space, the format on one page** (the user, with Codex, 2026-12-29): setting 180° and
  side by side took two pages and the way back between them. Now "Video Format" is one
  line and one page further in (`FormatChoices`): the six projections as the drawn tiles
  the user picked, the stereo layout under them as the system's segments, both always in
  their place; under both, what only some of them can be set to, then "Restore
  Automatic". What each part rests on stands at the right of its heading, no longer on
  the first face. Choosing 180° does not choose side by side with it: 180° comes in one
  picture and top-bottom too, and it would be kept as the user's choice over what the
  file is read as. The panel is 600 high with the picture away too (it was 680): going
  from flat to 180° moved the layout's buttons 115 points up, now 34, which is the bar's
  own move. Run in the simulator from code, not by pinching.
- **Playlist, chapters, file info**: the system's list and form.
- **Tracks**: still a popover the bar presents (`TrackChoices`), with the system's list
  in it: the system's menu does not tell when it is open, and the bar would leave with
  it. Track names say the language and the format in words (中文 · SRT), on iOS too.
- **Quiet buttons** (`quietButton`): a bordered button takes the app's accent as its
  fill, white on pale yellow; these are given a faint white instead.
- **A panel each for the list and the settings** (the user, on the headset): they were
  one panel of two sizes, and its glass jumped from one to the other. Now each is an
  ornament of its own (`PanelOrnament`), 480 × 560 and 640 × 600,
  made when it is opened and faded both ways; file info is part of the settings'. They
  stand in the same place, so one is open at a time, and so with the tracks' popover. A
  second pinch on the gear or the list button closes what it opened (`togglePanel`).
- **The panels' scrolling fades out** (the user: rows were cut hard at the edge):
  `sidePanelScrollFade`, 44 points at the top and the bottom, each only as far as there
  is more beyond it, so the first and the last row stand clear at the ends. The settings,
  the list, file info and the tracks' popover have it; the iPhone's panels share it, which
  had a fixed one at the bottom only.
- `GazeControls` and `GazePlateStyle` are deleted. The bar's round buttons kept
  `GazeHighlight` until the bar was redone, next.

Checked in the simulator by pictures of every page (zh-Hant), and the iPhone's panel
looked at after the change. Not checked: pinching anything, the highlight, the shader
rows with many shaders, a fisheye file's page, other languages, the headset.

### The bar gone over (user, with Codex, 2026-12-29)

It stays one row, as the user picked it from three drawings. Two rows were considered for
a longer seek bar and turned down: at 700 points a point is still 10 s of a two-hour
film, and fine positioning is there already, by a pinch on the picture moved sideways
(`swipe-seek-rate`, 0.15 s a point). The seek bar is for the large jumps.

- 960 × 72 points (was 900 × 68); the seek bar is about 375 long (was 300).
- **The system's highlight and styles** (the user): borderless round buttons.
  `GazeHighlight` and `GazeButtonStyle` are deleted, so nothing of the app's own lights
  up any more but the seek bar's thickness.
- **What is open is seen on the bar**: the tracks, the list and the settings are the
  system's `Toggle` as a button, a white disc with a dark symbol while open. No color is
  needed to tell, and VoiceOver says it.
- **Sliders in place of the gear** for the adjustments, with iOS's name for them: the gear
  is the app's settings in the browser. Speed stays without a button of its own, in the
  panel's Playback page; the bar is not to be crowded.
- **Play is larger**, 28 points. It was meant to be 26 and was 20 like the rest: the
  label style's own font, set further in, won over the one set on the button.
- **The times are white.** In the system's secondary style they took the color of a
  picture around the viewer and could hardly be read on blue. (That the time stood out
  while the bar was held never worked, for the same reason as play's size; it is gone.)
- **The glass is darkened** by 30% black. Measured in the simulator, white on the bar over
  a picture all white: 2.5 to 1 with 18%, 3.4 with 30%; over all yellow 3.2 and 4.3.
- **The seek bar**: 6 points at rest (was 4), and the white handle always there, 12
  points at rest and 16 held, so that the place does not depend on telling the played
  part's color from the rest.
- **Taken away while held, the seek bar now ends the scrub** (`SeekBar.onDisappear`).
  A scrub holds the film paused, and a view that is gone is not told that its gesture is
  over. Found by reading (Codex); not seen to happen.
- Put off until the user has tried it on the headset: a drag that slows as the hand moves
  down, and the time over the handle while dragging.

Checked in the simulator by pictures: over the room, over white, yellow, blue and black,
with each of the three open. Not checked: the highlight, dragging, a second pinch on the
tracks' button with its popover open.

### Leaving the space, and where the two windows stand then (user, 2026-12-27)

- **A surrounding picture seen flat in the window for a moment on the way out.** A
  playback that ends is in the window at once by its place, while mpv and its last
  frames are let go of a moment later; the player's window drew the picture for as
  long as that took, a 180° frame whole and flat, still running. The window now
  draws the picture only while something plays, and is not resized for a playback
  that is over.
- **The controls stood too high in the space, and moved down they took the browser
  with them.** The player's window took the browser's place and shrank to the bar,
  which so stood at the middle of where the browser had been, at eye height; and the
  browser came back to the player's place, wherever the hands had left the controls.
  - Tried first: with the picture in the space, the player's window placed as the
    system's utility panel and the browser brought back to the system's own place.
    On the headset the controls were too low, and the browser came back somewhere
    else than it had been (the user). An app is not told where its windows are, so a
    window can only return to a place by taking it from the window that holds it.
  - Considered: the controls placed under the browser and the browser over the
    controls. Codex: the system promises neither the gap nor the plane, the player's
    window is placed at one size and shrinks after, so the way back need not end
    where it began, and a dragged bar still carries the browser by as much.
  - Now: the two take each other's place in every case, and with the picture in the
    space the player's window stays as tall as the browser (`PlayerWindowShape
    .spaceSize`, 720 pt), empty but for the bar along its lower edge. The bar stands
    half that height under the middle the two windows share; the number is the
    app's to change. Left alone, the browser returns to where it was; with the bar
    dragged it moves by as much, and stays over the bar, not down at it. The probe
    view that reaches the window takes no input, so that a pinch meant for the
    picture goes through the empty window; whether it does is for the headset.
  - Not handled: `.replacing` is marked deprecated in the visionOS 27 SDK in favor of
    pushing a window (Codex); the bar free of the browser altogether would need it as
    an attachment in the space, with its own dragging.

### A file picked from the list while another plays (user, 2026-12-27)

- **Seen:** a 180° file picked from the list during another's playback was shown
  flat. The headset's scene log: opened from the browser the same kind of file was
  read as 180° side by side "from the picture"; picked from the list it was read as
  flat, mono, "from nothing".
- **Cause:** the session loaded the new file into the running player and the file was
  looked into beside it. A picture beyond 4K is not decoded beside a player, for
  want of memory, so no frame was looked at; with a name and a header that say
  nothing, nothing was known.
- **Tried first:** the outgoing file stopped in the running player, the new one looked
  into with large pictures decoded, then loaded. Codex's review turned it down: the
  stop is only queued, so the decoder and the target textures (up to 1.5 GB) are
  still held while the second decoder works; events of the outgoing file (its end
  among them) reach the new one; and a change overtaken by another, by closing or by
  the headset coming off was guarded only at its last step.
- **Now:** on the headset the session does not load another file of the folder into
  its own player. It hands the request over (`PlayerSession.onTargetRequest`), and
  the coordinator ends the session and starts another with the file
  (`PlaybackCoordinator.change`): mpv gone, textures given back, the file looked
  into, mpv started, the order every playback starts in. The windows, the space and
  the playback's number stay. The speed is carried over; what else was set in the
  player for the one playback (an open panel, adjustments not kept in the options)
  starts anew. Playing on to the next file at a file's end goes the same way. On iOS
  nothing is set and the file is loaded into the running player as before.
- **Checked in the simulator:** from a 3D film to an 8192×4096 file without name
  marks or metadata: read from the picture as 180° side by side 0.7 s after the
  change, the space opened, the picture shown.
- **Not checked:** how long the change takes on the headset, and the changes Codex
  listed (two in quick succession, closing or taking the headset off during one, a
  change at the very end of a file).
- **Without a player of its own where the picture is known** (the user asked why
  the player has to be made anew; Codex: it need not, only the second decoder is the
  trouble, and it can be done without):
  - What looking into a file gives (`PictureEvidence`: its declaration, the frame's
    size, a `FrameSample`) is kept per file version (`MediaPreviewStore.evidence`):
    written when a file is looked into for playing (`<key>.evidence`), and already
    part of the facts a thumbnail's decoding leaves (`<key>.json`, see Design.md).
    Only for files picked in the browser, whose size and date tell versions apart.
  - `PlaybackCoordinator.probe` takes what is kept before it looks into a file, so
    the first file of a playback skips the look too.
  - A file picked from the list whose picture is known this way, or chosen by the
    user in every part, is loaded into the running player
    (`PlayerSession.onTargetRequest` answers false); only one that has to be looked
    into gets a player of its own.
  - The steps are timed in the scene log: the last player gone, the picture known or
    looked into, the file playing, each in ms since the file was asked for.
  - Seen in the simulator: with thumbnails made, from a 3D film to the unmarked
    8192×4096 file in the running player, read from the picture as 180° side by
    side, playing 272 ms after it was asked for (1.3 to 1.8 s for a first file).
  - Not known: whether the last file's target textures, the new file's decoder and
    its textures fit together on the headset for the largest pictures (Codex); the
    events of the outgoing file reaching the new one, as before today.
- **Later, for files with nothing kept:** the player's own frame sampled for the
  reading (`screenshot-raw scaled` on a small target, Codex), with no second
  decoder. The first frame may be black or a title where the frame at 10% is not.

### What is said over a flat picture (user, 2026-12-27)

- **Seen:** the mark of a held speed and of a scrub came up over a flat picture in
  the window and was gone at once; over a picture in the space it stayed.
- **Cause:** in the window the messages (the passing mark, the sign of waiting, a
  notice) were a view laid over the `RealityView` and moved forward. In the
  simulator a message held for half a minute was seen for under a second while the
  model had it all along: once it had appeared it lay behind the picture, moved
  forward by 12 pt or by 60 pt alike.
- **Now:** they are an attachment of the picture's scene, 8 mm in front of the
  screen, as large as the window. Seen in the simulator: the message stays.
- **Not checked:** the notice's buttons as an attachment, and the look on the headset.
- **One capsule (user, 2026-12-29).** Over a flat picture the passing message did not
  look as it does with a picture all around: its plate was a material, which shows on
  visionOS only on glass, so that over the picture there was next to nothing behind the
  white text. The message is now `OSDPill` in all three places (in the window, in the
  space, over the bar), on the system's glass through `floatingSurface`, which the
  notice over the picture takes too. `surface` stays for what lies on a window's own
  glass. Seen in the simulator over a flat and a 180° picture.

### The browser's buttons on a rail (user, 2026-12-29)

- **Asked for:** a browser that looks at home on the headset, after the Photos app, with
  the buttons on the right. Of three drawn candidates the user picked B: actions on a
  rail outside the window's right edge, the search field kept at the window's top.
- **`SideRail`** is an ornament at the scene's trailing edge, with the buttons the iPhone
  Duo has at its right edge when unfolded (user): Settings on a capsule of its own, under
  it More, Add Server and Open Location (Home below the top folder) and Import. They are
  one list for both platforms, `BrowserView.browsingButtons`. While picking, the second
  capsule has Done alone. A button is its symbol. Opening to its name was tried and
  turned down by the user: the system does that for its tabs, not for buttons that act.
  Another sorting, by View, Select and Add, was built first and turned down too.
- **The system's effects on this page, to be judged (user, 2026-12-29):** the rail's
  buttons are the system's borderless style, the tiles have the system's hover style in
  their outline and no longer shrink when pinched, a disc's titles are plain buttons.
  `GazeHighlight` is gone from the browser, the settings and the player's panel, and
  since the bar was gone over from there too.
- Each page of the stack has its own rail and only the one on top shows it.
- The title is in the middle, by `.toolbarRole(.navigationStack)`: left alone, visionOS puts it at the
  left, a `.principal` item too.
- Seen in the simulator: the top folder and one below it. **Not
  checked:** the highlight, the menus opening from the ornament, picking.

### Where a folder's list stands when it is made anew (user, 2026-12-27)

- **Seen:** back from the player the browser stood at its top first, then moved to
  where it had been left; a folder left for the one above it and entered again
  waited and then moved to the remembered place too. Neither is wanted.
- **Cause:** a list made anew read its folder first (a wait on a server) and went to
  the remembered place only once the items were shown; and the place was remembered
  for every folder, however it was come to.
- **Now** (`BrowserMemory`): what each folder showed is kept beside how far it was
  scrolled. A list made anew for a folder that was not left (the window closed for a
  playback) shows the kept items at once and is put at its place in the list's own
  layout, before anything is seen, and held there through the layouts that follow
  until it is scrolled by hand; the folder is read again behind it. A folder entered
  from the one above it forgets what is kept and starts from its top.
- **Checked in the simulator** (a recording, a folder of ninety files, the place set
  to 900 pt): the browser's first frame after a playback is at the place, with no
  wait and no frame at the top.
- **A better way, not taken now:** the browser's window hidden by the system instead
  of closed (pushing the player's window), so that its views live on and nothing has
  to be put back. It changes how the two windows open and close, where the hangs
  were; to be weighed on its own.

### Sizing by gaze or head direction (looked into by Codex, 2026-12-26)

The user asked whether 180°/360° playback could change resolution by where the eyes
look, to ease memory. Codex's report (not kept in the repository) found, from Apple's
documentation and the sources:

- No public way gives an app the gaze on visionOS 26, enterprise APIs included. The
  head pose is free to use in an immersive space.
- The system's foveated rendering already applies to the final picture RealityKit
  draws; it does nothing to the textures mpv fills. Moving to Compositor Services to
  switch it on would save nothing of those.
- A plain HEVC file is decoded whole whatever is looked at, so only the target
  textures can follow the head: about 1.5 GB for three 8192×8192 float targets. An
  atlas of a half-size whole picture plus a full-detail region following the head
  would halve that for 360°; for 180° (8192×4096) it saves little. It needs changes
  to the fork's target interface and a way to pair each frame with the region it was
  drawn for, and detail lags the head by a frame or more.
- Its advice, cheaper things first: measure the peak when the next file starts in a
  running player (old and new targets may overlap, up to a whole set); compare plain
  smaller targets (7168², 6144²) by eye; only then try the atlas, for 360° only.

Nothing decided.

### HDR in the headset (2026-12-30)

The first round of what is asked for under "Future work" below: files of patches with
known light and color, played by mpv into a texture whose values were read
(`DisplayP3TexturesTests` keeps the outcome), and the simulator's screen next to colors the
system drew itself. 1 is the white of the interface; mpv puts 203 nits there.

| Light in the file | Before | Now | In proportion |
|---|---|---|---|
| 0 nits | 0.0020 | 0 | 0 |
| 1 | 0.0105 | 0.0048 | 0.0049 |
| 18 | 0.092 | 0.089 | 0.089 |
| 100 | 0.40 | 0.49 | 0.49 |
| 203 | 0.68 | 0.99 | 1.00 |
| 1000 (the file's peak) | 1.97 | 1.99 | the display ends at 2 |
| 100, in a file with a peak of 4000 | 0.25 | 0.44 | 0.49 |

- **RealityKit takes a texture's values for Display P3** and has no way to say otherwise
  for a `DrawableQueue` (`TextureResource.Format.ColorSpace` knows only `displayP3`).
  mpv wrote BT.709, so **every video was too saturated, SDR too**: sRGB 200/50/50 was shown
  as that in P3, where the system shows 184/63/57. mpv now writes Display P3
  (`target-prim`), and eight colors agree with the system's to within one step of 255. It
  also keeps what HDR files have beyond BT.709. A matrix in the material was tried first
  and cannot do that: the material cuts values below zero.
- **Black was lifted** to 0.4 nits, since mpv supposes a contrast of 1000:1 for a linear
  target: `target-contrast=inf`, for HDR pictures only.
- **Ordinary things were too dark**, up to a stop in files with a high peak: mpv's own
  curve (spline) starts to press at a few nits. `tone-mapping=bt.2390` leaves the light as
  it is up to about white in a file of 1000 nits, 100 in one of 4000, and presses the
  highlights only. BT.2446a and ST 2094-40 were darker than the spline or like it, clipping
  loses the highlights. `hdr-compute-peak=no`: by the file's peak and not each scene's,
  so that a scene's light does not depend on what else is in it.
- **HDR Output in the settings did nothing here**; off now means 8-bit textures and mpv
  bringing the picture down to white, from the next time the player is opened. Black stays
  black; the darkest greys come out a little lighter than in the file (1 nit as 22 of 255
  where 13 would be exact), since mpv writes 8 bits with a gamma of 2.2.
- The lamps of Screen Lighting read the same textures and take them for Display P3 now.
- `DisplayP3Textures` holds the settings. They come before `mpv.conf`, which can change
  them, but for the ones set for each picture (below).

**White at 100 nits (user, 2026-12-30).** The table above has 203 nits for white, after
BT.2408. That left the ordinary things in an HDR picture at half of what they are in SDR,
which is made with its white at 100. The aim now: as bright as in SDR, and HDR adds what is
brighter. The system's player is not the measure (user): its HDR is not what the user
wants, except in Apple's Immersive titles. iOS has had 100 all along
(`MetalLayer.whiteNits`), and both use that one now.

| Light in the file, white being 1 | White 203 | White 140 | White 100 |
|---|---|---|---|
| 18 nits | 0.09 | 0.13 | 0.18 |
| 100 | 0.49 | 0.70 | 0.86 |
| 203 | 0.99 | 1.20 | 1.33 |
| 406 | 1.59 | 1.70 | 1.75 |
| 1000 (the file's peak) | 1.99 | 1.99 | 2.00 |

- The price is in the highlights: from 400 to 1000 nits there is less between them.
- mpv is given the peak (`target-peak=200`) and the material multiplies by 2.03 (`Gain`),
  since 1 in mpv's linear texture is always 203 nits. The lamps go by the same gain.
  Text subtitles stay at the interface's white (`sub-hdr-peak`).
- **HLG** (what iPhones record) is right with it, the same as PQ to within 3 %. libplacebo
  fits HLG to the peak of an HDR display, which made it half as bright; a peak of up to 203
  nits it does not count as one. With a white above 101 nits HLG would be dark again.
- `target-contrast`, `target-peak` and the two subtitle peaks are set for each picture, so
  `mpv.conf` cannot change them here.
- On visionOS white is back at 203 since 2026-12-31, see "The values" in the next section.

Open:

- **The 203 and 406 nits are mpv's scale, not what reaches the eye** (looked up
  2026-12-30). Apple publishes no figure in nits. The workflows for Apple Immersive Video
  take 108 nits for the headset's peak, and Karl Guttag
  [works out about 100](https://kguttag.com/2024/04/30/apple-vision-pro-discussion-video-by-karl-guttag-and-jason-mcdowall/)
  from the panel and the optics; no measurement was found. With a headroom of 2, white
  would be near 54 nits, if both figures hold for a RealityKit material.
- Everything on the headset itself: that it takes the values as the simulator does, both
  eyes, and what it looks like.
- iOS's surrounding pictures still have the lifted black and the spline.

### HDR over the room is overexposed (2026-12-31)

On the headset the highlights run together at every white, 203 too, over passthrough; in
one of Apple's environments it looks more normal (user). The likely reason: the display's
peak is fixed, a bright room raises the interface's white, and what is above the headroom
that leaves is cut off. Apple describes that for its displays
([WWDC21](https://developer.apple.com/videos/play/wwdc2021/10161/),
[WWDC22](https://developer.apple.com/videos/play/wwdc2022/10113/)) and not for the headset
by name. An app cannot read the headroom there. **The 2 in `DisplayP3Textures.headroom` was
judged in an immersive space and never over the room.** No other app was found that has
measured it.

The aim (user): dark surroundings, the picture lower as a whole, and its brightest just at
what the display can show.

Debug builds had switches for white (300 to 100), the limit (2 to 1), the curve, a dimmed
room and marking the window's layers for the high dynamic range. They are out again. The
window's layers in the simulator are plain `CALayer`s with no Metal layer among them, so
marking them may do nothing for a picture of RealityKit's.

**Setting it by hand is stopped (user, 2026-12-31).** Over the room, in the dimmed room and
in an environment each needed other values, so no fixed ones are right. Next is whether
the system does it when it is given the PQ picture and what the file says of its peak.
A comparison, not kept in the repository, showed one frame four ways in the same place: Yoru's
texture, `VideoMaterial`, `VideoPlayerComponent` and `AVSampleBufferDisplayLayer`, the last
three fed the untouched 10 bit frame with its mastering and light level data. In the simulator the
layer looks much like Yoru's texture, while the two of RealityKit's come out grey, as if
the PQ values were shown as they are; whether the headset does that too is open.

**What came of it (user, 2026-12-31).** The system's three ways are not right either: over
the room HDR cannot be shown properly by any of them, and it takes an immersive
environment. Apple's own are no help: an app can only ask for its space to stay beside
one, docking and the list of environments belong to `AVPlayerViewController`, and no
interface was found that tells an app that one is on. So Yoru makes its own (below).

**The values (user, 2026-12-31).** White is 203 nits (BT.2408) everywhere. In the window HDR
goes up to white and no further (`roomHeadroom`, 1); in the immersive space, surrounding
pictures included, up to twice white (`headroom`, 2). The limit follows
`PlaybackCoordinator.place`: only mpv's `target-peak` changes, the textures stay, and a
paused picture is drawn anew. Read from the textures, white being 1:

| Light in the file | Window | Space |
|---|---|---|
| 18 nits | 0.09 | 0.09 |
| 100 | 0.43 | 0.49 |
| 203 | 0.66 | 0.99 |
| 1000 (the file's peak) | 1.00 | 1.99 |

- Ordinary things keep nearly the same light on the way into the space; the highlights
  gain. They are about half as bright as in SDR, which is what leaves room for that.
- **HLG** is the same as PQ in the window. In the space libplacebo fits it to the peak of
  406 nits, as HLG is meant to be: 100 nits come out at 0.27 and its white at 0.50, so an
  iPhone recording gets darker on the way in while its highlights reach 2. It does so for
  every target above 203 nits, whatever peak the file or a filter states.
- Not yet judged on the headset: the window with its limit of 1.

**The room is no longer offered in the space, and HDR in the window says so (user,
2026-12-31).** "Room" is gone from "Surroundings", and with it mixed immersion and "Dim
Room"; a flat picture has the room around it in the window. Who had "Room", or never
chose, gets the gallery. As an HDR video starts in the window a card over it (`HDRTip`)
recommends the immersive space for the right contrast (the wording is the user's), with a button that goes there and one that
ends the card for good (`hidesHDRTip`). It leaves after 10 s and on the way into the
space, and comes once for each time something is opened, not for every file of the folder.
Not with an SDR video, a surrounding picture, or HDR switched off in the settings.

### The bar stays while its window is moved (user, 2027-01-01)

Carried by the system's bar, the controls hid themselves after 3.5 s in the middle of it.
The system says nothing of its bar being held. It does say where the window is in the room,
in the shared space too (`worldReference`, visionOS 26), so `WindowMoves` starts the timer
again with every 5 mm (`PlayerModel.controlsMoved`); controls that are away stay away. A
window held quite still for 3.5 s cannot be told from one let go. In the simulator the
place is in meters, does not waver at rest, and the controls hide as before.

On the headset they hid all the same, with a 180° picture in the space (the user, same day).
Why is not known yet, so there are more signs now and a record of them
(`PlaybackCoordinator.CarrySign`): the window is also asked for its place four times a second
while the controls are there, since a window carried about need not be laid out; and in the
space a hand that pinches and moves counts (`PinchingHand`), one at rest in the lap does not.
Each time the controls leave, debug builds write to `scene.log` how often each sign came and
where the window was. What turns out never to come should be taken out again.

### The real room beside a 180° picture (user, 2027-01-01)

What a 180° picture leaves open was always black. The bar now has the scene button there too,
with two places: **Black**, as before and still the default, and **Real Room**; under them the
room's brightness, 10 to 100 %.

- It is for every picture around the viewer that leaves a part open
  (`Projection.isPartlyOpen`): 180°, fisheye, a declared part of the sphere. A full sphere
  has no button.
- The choice (`PlaybackCoordinator.showsRoom`) is kept apart from the flat picture's scene.
- The space changes between full and mixed immersion while it is open; the picture stays an
  opaque hemisphere, its edge a plain line, not faded.
- The room is darkened by a veil of the app's own behind the picture (`SpaceStage.dimRoom`).
  The system's way (`preferredSurroundingsEffect`) was tried first: back beside black, the
  film itself stayed dark (simulator, `colorMultiply` at 30 %).
- HDR goes up to white and no further while the room is in sight, as in the window and for the
  same reason (`followRoom`); beside black it keeps its 2×.
- The popover stays open when one is chosen: the bar stays where it is, and the brightness is
  what one sets next. The slider is there but dimmed beside black, so that nothing moves.

### Choosing the scene, and the Space page gone (user, with Codex, 2026-12-31)

The scene could only be chosen once the picture was in the space: the panel, its Space
page, the switch "Watch in the Space", then a menu of three words. Two drawings were made,
a button on the bar and a page of the panel; the button was taken, since the panel covers
most of the picture and opens on the page last looked at.

- **A scene button on the bar** (`mountain.2`, before the tracks) opens a row of pictures
  (`SceneChoices`): the window, black, the gallery, the desert. One pinch goes there and
  closes the row; the window is the way back. In place of the switch and the menu there is
  one choice (`PlaybackCoordinator.watchedIn`, `watch(in:)`). What was chosen last is where
  the HDR card's button leads.
- The bar is 1000 points wide (was 960). A picture all around the viewer has no scene, so
  the button is not there and the seek bar takes its room.
- **Screen Lighting** stands under the row while the picture is in the window (visionOS
  27): it is what is around the picture there. One line with its name, strength in percent
  and switch; the slider is dimmed while it is off, so that nothing moves.
- The pictures of the gallery and the desert are rendered by the sceneries themselves, lit
  by a white picture, lightened, and the screen darkened (`Scenes.xcassets`, 640 × 400). A
  new scenery needs one, and `Surroundings.picture`. From the fifth place on the row
  scrolls, with half of one showing.
- What is chosen has a rim, a tick and heavier writing (`choiceMark`), as the projections.
- **The Space page is gone**, and the panel has the iPhone's four pages. "Video Format" is
  the first line of Picture (`FormatSection`, `FormatChoices`). "Hand Gestures" is at the
  end of Playback while the picture is in the space, and in the app's settings. The
  surroundings are out of the app's settings: they said the same as the player's choice.

Seen in the simulator: from the window to the gallery and back through the row, by a
temporary switch and not by pinching; the row over a bright picture; the Picture page with
a flat and a 180° film. Still to do: the panel covers the picture and its small writing is
faint; the second subtitle belongs with the tracks.

### The gallery (user, with Codex, 2026-12-31)

The first surroundings of the app's own: a dark hall of cast concrete built for one large
picture. Chosen over a lake at night, the moon, a valley and a dome, since an empty hall
lacks nothing, while a cinema or a living room looks cheap without much detail. "Dark
Surroundings" became a choice, "Surroundings" (`Surroundings`).

- **Built** in `GalleryPlan` from rectangles. The platform under the viewer is at the
  height of the real floor, so the feet are where they seem to be. Beyond its edge the
  floor is 3.6 m lower, and the walls step in by one large block a side. Evenly spaced
  piers were dropped: they look like a car park (Codex).
- **The picture hangs 9 m away** there, not 4, as large to the eye. At 4 m the walls it
  lights are more than 58° off to the side and never seen. With 3D the larger picture
  parts the eyes' images further in meters, which has to be looked at on the headset.
- **Light** (`Gallery.metal`): the picture is read as 12 × 7 tiles, each taken for a flat
  lamp, and every place on the surfaces lit by all of them by slant and distance, with
  the shadows of the step and the platform, into one small map with a cell of 64² for
  each rectangle. Highlights count as white. The light follows with a time constant of
  0.12 s and rests when it is there. No lights of RealityKit's.
- **It stays upright** when the picture is tipped, and no longer fades then (2027-01-01,
  see "Room to tip the picture" below). It comes out of the dark in 0.8 s, once the light
  of the first picture is drawn.

Seen on the headset the same day: broadly right, wants more detail (user). Everything had
looked made of one material, with edges as thin as paper. So:

- **Three materials**, drawn on the GPU at the start (`drawMaterial`; no picture or model
  files): cast concrete with tie holes, streaks and faint joints for the walls, polished
  stone for the lower floor, dark matte stone for the platform. Told apart by grain and
  by how light they are, never by hue. The concrete also has a slope, by which it takes
  the light from the picture's side.
- **A curb** 10 cm high along the platform's edge. A thicker slab was the first idea, but
  its face looks away from the viewer and cannot be seen from behind the edge.
- **One upright slot** in each lit wall, and the edges taken off.
- **Turned down**: a bench (whose is it, and why not sit on it), beams, a second wall far
  off, room sound (the film's own is not to be touched), more light while paused (a
  picture is paused to be looked at).
- **Left for later**: a reflection in the floor. Painted into the map it would stick to
  the floor as the head moves; it needs the view's direction in the material, and the
  platform hides most of where it would be from a seated viewer.
The user passed this version on the headset the same day.

**Room to tip the picture (user, 2027-01-01).** Found on the headset: tipped down, the
picture went under the floor, where it could neither be seen nor pinched, and nothing
brought it back. Upwards it went behind the ceiling, from about 40°; the hall had faded by
60°, but a black ceiling still covers what is behind it. The user wanted the hall itself
changed for the way up.

- **Up**: the hall is 14.4 m high over the viewer (was 10) and 10 m beyond the step, where
  the picture hangs, with a wall over the way through. The corners of the picture swing
  9.6 m about the eyes. The hall no longer fades, and lights the walls from wherever the
  picture is; `Scenery.visibility` is gone. The new wall shades the high ceiling, and the
  curb shades the platform only from a picture that is beyond it.
- **Down**: the picture stops with its lower edge 15 cm over the lower floor
  (`Surroundings.ground`, `SpaceStage.lowestAngle`): about 9° down for a seated viewer, 12°
  standing. What the viewer chose is kept, and shown as far as there is room, so that
  coming from another place, or sitting down, does not put it in the floor either. The
  lake bed makes room by itself, and the black has nothing in the way.
- The side walls by the picture are three rectangles high, each with a cell of the light
  map: the light of a tipped picture ends on them in a slanting line, which was jagged.
- Checked by numbers for eyes from 0.2 to 2.0 m and four shapes of picture, over the whole
  way: at least 0.15 m to the floor, 2.8 m to the ceiling, 1.4 m beyond the step.

### The lake bed (user, with Codex, 2026-12-31)

A second place, open outdoors as the user asked: a dry lake bed at night, `Desert`, "荒原"
in the app. Chosen over dunes (their shape needs shadows of its own), still water (looks
false first) and snow (a white picture would light all of it).

- **What the two places share** is `SceneryStage`: it reads the picture, follows it, brings
  the place out of the dark and rests when nothing changes. A place is a `Scenery`: what
  it is built of and how it takes the light. `Surroundings` makes them; another one needs nothing else changed.
- **Ground** (`DesertPlan`, `Desert.metal`): a low shore at the height of the real floor
  under the viewer, falling off ahead to the bed 1.1 m lower, which gives the picture the
  room it takes below the eyes. Not flat, so every texel of its light map has a place and
  a slant of its own, close together near the picture and far apart towards the horizon.
  Broad patches fade out with distance: seen that flat they were stripes, as on water.
- **Drawings** (`DesertDrawings.metal`), redone after the headset ("too coarse", user). A
  texel had been 3 mm, and a pixel at one's feet is under 1: the mud is now 1.5 mm to a
  texel, with a layer of sand and dust of 0.8 over it. Each is drawn as heights, from which
  slopes and the dark of what lies deep are worked out. The light map also tells how much
  more light a slope gets at each place (`Toward`), so the relief is lit from where the
  picture is, not from one fixed side. The mud's drawing takes about 85 MB with its
  smaller sizes. All of it is made when the place is first shown, in about 2 s in the
  simulator.
- **The picture** hangs 5 m away without a stand (one makes it a drive-in cinema). The
  ground lies lower where the picture would cut into it, tipped down or for low eyes.
- **A giant screen (user, 2027-01-01).** Here both hands pinching the picture and moved
  apart or together make it larger or smaller (`PictureGestures.resize`), from 4 to 40 m
  wide (24 at first, more by the user's wish); the usual 6.5 m is taken when close to it. `ScreenFit` says what a width means:
  - growing, it goes away from 5 to 22 m, so that it only looks a little wider, 66° to
    85°: what makes it large is the distance, the height and the ground it lights;
  - its lower edge stays half a meter over the lake bed and the rest grows upwards, 22 m
    at the most. Growing about its middle it would go into the ground, which would give
    way, and the viewer would hang in the air;
  - it stands upright, and turns to face the viewer again as they tip it up, lying back.
  - The width is said in the passing message and kept for the next time. What one hand had
    begun, a seek, a tip or the hold's speed, ends as both take the picture, and does not
    begin again before the fingers part.
  - Only here: the hall has no room (`Surroundings.isOpen`). How a 3D picture of that size
    feels is left open until the user has one to try.
- **Sky**: nearly black above, a little lighter at the horizon, so that land and sky can be
  told apart with a black picture (2 and 6 of 255 in the simulator). Fine noise hides the
  steps of the gradient. It stays when the picture is tipped up, unlike the hall.
- **Stars**: up to 2800 soft dots 0.26° across, faint ones left out near the horizon, never
  single pixels, which would flicker as the head turns. No Milky Way, moon or clouds.
- **Hills**: three low ridges, open ahead; nothing on the ground but half-sunk stones to
  either side, for scale. No plants, tents, fires or footprints.
- **To be seen on the headset**: whether the stars flicker, bands in the sky, the cost
  beside an 8K file, and whether the ground under the feet feels right.

### Future work — HDR in the headset (user, 2026-12-28)

The user wants faithful HDR playback that preserves the source's contrast
advantage within the headset's display range. Preserve the intended exposure,
near-black separation, midtone contrast, highlight detail and color. Keep
this separate from the Native Video Material memory probe.

First establish what each playback path does to a known signal. Check video
range, transfer function, primaries, reference white and every tone-mapping
stage. Compare the same shots against a trusted HDR reference. Where the
display cannot reproduce the full range, assess how much compression is
needed to retain detail without flattening the picture or darkening ordinary
objects. Keep both eyes consistent and check stability across head motion,
scene cuts and changes in playback quality. Leave diffuse white and the
mapping curve open until these checks identify a specific problem.

Apple describes [2× headroom for Compositor Services](https://developer.apple.com/videos/play/wwdc2023/10089/).
Blackmagic's [immersive workflow, pp. 28–31](https://documents.blackmagicdesign.com/SupportNotes/DaVinci_Resolve_Immersive_Workflow_Guide.pdf#page=28)
uses 108 nits for Vision Pro monitoring and delivery. Neither establishes
54 nits as the white level of Yoru's RealityKit output. Keep the experiment
in relative units until the actual viewing path is measured.

### Future work — viewing surroundings (user, 2026-12-28)

Let viewers choose whether the room remains visible around a 180° picture.
Explore dimming passthrough for HDR playback and a virtual cinema for flat
and stereoscopic screens. Keep viewing preferences separate from the file's
projection, eye layout and HDR mapping. These are design notes.

- A window can request [semiDark](https://developer.apple.com/documentation/swiftui/surroundingseffect/semidark)
  or [dark](https://developer.apple.com/documentation/swiftui/surroundingseffect/dark)
  in Shared Space. Try an optional automatic preference during HDR playback.
  Clear the request when leaving playback. No need to open an immersive
  space just to dim the room.
- (Done 2027-01-01, see "The real room beside a 180° picture".)
  For 180°, keep the opaque hemisphere. Offer the room, a dimmed room
  (mixed immersion with [custom dimming](https://developer.apple.com/documentation/swiftui/surroundingseffect/dim%28intensity%3A%29))
  or the existing black surround (full immersion). Remember this choice
  separately from the flat screen. Check that gestures miss the uncovered
  room, including after tilting or recentering. A complete 360° sphere has
  no uncovered area. Provide a separate way to look outside.
- Enter a virtual cinema by explicit choice. Start with a dark theater and
  an adjustable screen in the existing space. Compare it with a plain black
  surround and [system environments](https://developer.apple.com/videos/play/wwdc2025/290/).
  Keep the screen's video signal unchanged during lighting transitions.
  Check playback, pause, seeking, end of file and dismissal for abrupt
  brightness changes and stale dimming requests.
- Explore subtle light from the screen while the room remains visible.
  In Shared Space, try a soft glow within the player bounds. In mixed
  immersion, compare a glow behind the screen with a translucent patch
  aligned to a [detected wall or floor](https://developer.apple.com/documentation/visionos/placing-content-on-detected-planes).
  Fade it out when placement is uncertain. The system's
  [passthrough tint](https://developer.apple.com/documentation/swiftui/surroundingseffect/colormultiply%28_%3A%29)
  affects the whole view. Apple's [video reflections](https://developer.apple.com/documentation/visionos/enabling-video-reflections-in-an-immersive-environment)
  use materials in a virtual environment. Test the effect separately from
  HDR mapping, with a fixed video signal, subtle temporal smoothing and
  an off switch.

### Wanted after the basics (user, 2026-12-25)

Beyond the viewing features the app should have anyway, the user wants two things on
the Vision Pro. Both are to be discussed once the basic features are done, and are not
part of M1 to M3:

- Control by hand gestures: pause, play, seek and so on (the examples given: a fist
  pauses, an open palm plays). Built on 2026-12-26, see above.
- A virtual cinema.

Until then the basics only have to leave room for them: input reaches the player
through the same virtual keys whatever produces it, and the immersive scene is built so
that something can stand around the screen.


### Screen lighting (2026-12-28)

On visionOS 27 the picture in the window can light the real surfaces near it, by
[physical space lighting](https://developer.apple.com/videos/play/wwdc2026/279/?time=433).
The user wants the picture to look like a screen that gives off light: brightest at the
screen, gone within some tens of centimeters. Screen Lighting is under the bar's scene button while
the picture is in the window, off by default. How it is done now is under "Yoru window
trial with 40 point lights" below.

- **Only in the window (user, 2026-12-28).** The first version was tied to the space,
  where the user cannot move the picture. Two spotlights there, one projector behind or
  in the window's plane, and the test menu with red lights and patterns were taken out
  again: the beams reached too far and did not look like light from a screen.
- **FrameTargetHost** hands a frame to the sampler at most 15 times per second after mpv
  has drawn it. That frame is presented once the read has finished, later frames wait
  behind it, and mpv's thread never waits. The extra delay under load is not measured.
- At serious thermal pressure eight lamps are left, at critical none.
- **Dim Room** is gone, with the room itself, from the space (2026-12-31).

### Native passthrough comparison (2026-12-28)

The user found the B2 beam too long. Spikes/LightProbe is an isolated
visionOS 27 window (Yoru Light). Run xcodegen generate in that directory.
The supplied silent SDR chart can be rebuilt with sh make-reference.sh.
Compare the same screen at the same distance in four modes.

- Original disables VideoPlayerComponent.isPassthroughTintingEnabled.
- Native enables it on AVPlayer, as in [WWDC23](https://developer.apple.com/videos/play/wwdc2023/10081/?time=605).
- Samples enables it on AVSampleBufferVideoRenderer, feeding decoded BGRA
  images from AVPlayerItemVideoOutput. No mpv bridge or HDR conversion is
  under test here.
- Yoru disables tinting and uses the B2 lamp, default strength and production
  Metal kernels. It omits temporal smoothing for the static comparison.

Cycle full-screen warm red and blue, split colors, reversed halves, gray and
black by default. The chart button holds the orange/blue plateau with playback
running. The moon requests semiDark independently. The first device test
showed no obvious native tint and unresponsive controls. A simulator sample
found repeated layout and scaling. RealityView now only records the pending
size, and playback applies scale changes once outside that callback. The
LightProbeUITests simulator test tapped all modes, chart and moon successfully.
Native playback now detaches the pixel-buffer output when unused. Look for local
spill on nearby surfaces versus tint across the room. Debug launch argument
--cycle switches modes every four seconds. Both device and simulator builds
passed. The simulator logged frames in both custom paths. The probe was
installed separately. Actual tint, spatial falloff and sample-renderer parity
still need a headset comparison.

### Earlier local spill trials (Yoru Light)

The staggered and regular point arrays had inconsistent visible output
and did not produce the intended directional edge spill. The subsequent
mixed-space trial overlaid reconstructed plane polygons. The user rejected
the headset appearance. Both trials were removed, including world sensing.

### Inset edge spotlights (Yoru Light)

The earlier projector comparison uses 底边白. 四边白 adds the other edges.
底边色 and 四边色 use the same geometry with smoothed 8 × 5 video samples
at up to 15 Hz. 原画 is off and 单灯 retains the original B2 comparison.
The first symmetric mask left a dark gap between the spill and the screen.

EdgeLights now splits each edge into equal segments, targeting a pitch
of at most twice the effective inset, capped at six lamps per edge.
The axes tilt 25 degrees toward the viewer. EdgeFan computes a signed
0–50 degree rolloff strongest at the screen plane and intersects each ray
with the plane through the corresponding edge, perpendicular to the screen.
Adjacent segments have complementary fades before incidence compensation.
The radius slider sets a minimum, extended when necessary for overlap.
The inset (16 cm default) moves the video sample strip and the lamps.
Alignment assumes contact with the screen edge. Gaps and intersections
can change the footprint because shared space provides no table coordinates.

The device build was installed. Mac Metal tests at 82 × 46 cm found a
center-column mask peak at 0.79 degrees, equal contributions at a seam
and zero beyond the edge. Verify the projector V convention with 翻转,
uniformity, left/right video mapping, and thermals on the headset.
No production player changes.

### Fixed white point strip B (Yoru Light)

The original 16-emitter, 3 cm inset, 18 cm radius strip was barely
visible on the simulator's virtual floor. The revised 底灯带 uses eight
white PointLightComponent.SurroundingsLight emitters across the window
width, 10 cm inset, 30 cm radius, exponent 2 and 1000 lm/m at 1×. Changing
the count redistributes flux. 四边灯带 keeps an inset perimeter. Counts
are requested lights, not proof that every lamp affects a receiver.

### Virtual receiver test (Yoru Light, visionOS 27.3 simulator)

虚拟地面 defaults off. When enabled it fits a smaller screen, floor and
rear wall into the window. The matte gray SimpleMaterial receivers move
with the screen. Height is relative to the lower edge, −10 to +15 cm.
红灯 is an independent 1000 lm point 12 cm above the lower edge. It also
works as a control with the virtual receivers disabled.

After installing the Debug build, keep the simulator viewpoint fixed with
the bottom edge visible. From Spikes/LightProbe run
`sh capture-bench.sh <simulator-UDID> <output-directory>`. The --bench
file reader is compiled only for simulator debug builds. Each height gets
its own lights-off reference. The script relaunches the simulator probe.

- Red and projected white spotlights both lit the virtual floor. The latter
  produced two lobes. At 16 and 24 lights the visible strip was incomplete.
  Eight gave better coverage in this simulation.
- With the new defaults and floor flush, the central 860-pixel band of a
  3840 × 2160 capture gained about 33 red-channel codes at the edge and
  18, 9 and 3 at 60, 100 and 150 pixels forward. These are screenshot
  differences. They do not measure luminance or physical room lighting.
- At +6 cm slight scalloping appeared. At +9 cm individual spots were
  obvious. At +10 and +12 cm the top surface lost the strip near the
  intersection. The light positions remain fixed during the sweep.
- Test hardware separately with 虚拟地面 off. Compare 原画, 红灯 and 底灯带.
  Room brightness, light limits, hotspots and frame pacing remain unverified.

### Video-driven point strips (Yoru Light)

The probe now starts with 双色 and 跟随画面. Tap 跟随画面 to switch to
固定白光 for the same strip. Both strips read the 8 × 5 linear RGB grid
at up to 30 Hz. Each lamp bilinearly samples its own position in the video
after a 55 ms exponential filter. Peak channel scales the lamp intensity,
and normalized RGB is sRGB-encoded for UIColor. Near-black samples disable
their lamps. Switching modes or charts discards pending samples.

The four-edge count now means total lights, split into pairs by aspect
ratio. Eight total restored both colors on the simulated floor, where
eight per horizontal edge plus side lamps had lost most of the right side.
The bottom-only count remains independent. The capture script includes
split, fixed-white and black references. In the simulator the left side
gained mostly red and the right mostly blue. The black floor sample matched
lights off. Verify actual color, latency and brightness on hardware. This
probe uses AVPlayer's SDR output and leaves the production player unchanged.

### Yoru window trial with 40 point lights

On visionOS 27 enable Screen Lighting in Viewing and leave Watch in the
Space off. RoomLighting takes the colors, PointStrip holds the lamps. LightProbe has
its own older copies of the strip and the kernels, with the sliders and the grid.
The window uses twelve lights each on top and bottom and eight on each side.
Flux per meter stays constant as the spacing changes.
The window uses the existing strength slider, zero lamp inset and a 30 cm
radius. The falloff exponent is back to 2 after testing 1.
Serious thermal pressure reduces the budget to eight and critical
disables lighting.

The colors come from 48 places along each edge of the left eye, up to 15 times per
second, smoothed over 55 ms in linear RGB. The i/48 grid includes every lamp center in
both the 40-light and eight-light layouts. A paused resize reuses the samples.

**How a lamp's color and brightness are made (user, 2026-12-29).** Before, the single
pixel at the edge gave both, and the lamp was as bright as the pixel in linear light:
dark scenes gave next to nothing, and a dot could make one lamp flare up.

- The hue is that of the single pixel, as the user asked: neighbors do not blend. Only
  where the pixel is far darker than what is around it the hue around it is taken.
- The brightness is the mean of a tenth of the edge by a tenth of the picture's depth.
- `PointStrip.curve` raises it to the power of 0.7, so that 10 % gray gives 4 % light in
  place of 1 %, and white stays as it was. HyperHDR's defaults come to about the same
  (averages in linear light, then sRGB raised to 1.5). Philips' patents warn of the other
  side: lamps that stand out in dark scenes (US7894000). It fades out just above black,
  and black gives no light at all. The user tried it on the headset and kept 0.7.
- Red and blue still get up to 30 % more: min(1.30, Y^(-0.12)) with Rec. 709 weights on
  the hue at unit peak.

**Black bars in the file** left the upper and lower lamps dark. `findBlackBars` goes in
from each side along four lines, `BlackBars` decides. The least depth of both sides
counts, so that a dark part of the picture does not pass for a bar. The lines from above
and below keep clear of the middle for the subtitles. The first size is taken at once,
another one after it has been seen for two seconds, a black picture changes nothing.
The lamps stay on the edge of the window and take the color of the picture's own edge.
A subtitle reaching the outer fifths for over two seconds counts as picture until it is
gone for as long. Hyperion does it in much the same way.

Checked with synthetic pictures on the Mac's GPU (seams, bars, subtitles, single dots,
side by side and over under, HDR highlights) and by `BlackBarsTests`. Not yet judged on
the headset: evenness, thermal cost, and whether more than eight lamps reach
one surface, given the incomplete coverage in the simulator probe.

### Window strip gain comparison

The strip gives 3000 lm per meter of edge at slider setting 1, three times
the probe's 1×. The default 0.7 is the probe's gain 2.1. A temporary simulator-only matte floor and wall
were removed after testing. No virtual receivers shipped to the headset.

The 36 s SDR test clip cycled through dim brown, orange and blue halves,
swapped halves, a moving light patch, white and black. The app logged
24 lights, 55 cm screen width and gains 0.7 and 2.1 in the comparison
runs. Against matched lights-off screenshots, the mean largest channel
increase in a 1080 × 20 pixel floor strip rose from 5.5 to 15.4 for the
split chart, 8.0 to 21.8 for white and 0.7 to 1.6 for dim brown. Black
stayed at zero. The right side gained less than the left even on white.
Check uniformity and dark scenes separately on hardware.
