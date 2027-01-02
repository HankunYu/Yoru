# Yoru design notes

> Decisions, what was verified on the device, and why things are the way they are. The
> first sections describe the plan of 2026-11-11 and its spike; later sections were added
> as features were built, and say so where they replace an earlier one.

## Purpose

Put the simple, powerful mpv of Linux on an iPhone. Not a media library app: mpv's own
configuration (`mpv.conf`, `input.conf`, `watch_later`, Lua scripts) is the center, and
the app only picks files, renders, and turns touches into mpv input.

- On the App Store for free, GPLv3. (Planned at first as a self-signed app for personal
  use only.)
- Sources: local files, SMB, WebDAV.
- Needed: HDR, background playback.
- Not needed: danmaku, PiP, AirPlay, media library scraping.
- iOS 18 at least (the target device is the iPhone Duo). What only newer systems have
  sits behind one entry each: the fold and occluded regions in `DisplayRegionSource`,
  glass in `surface(in:)`; see "Older systems".

## Stack

| Layer | Choice |
|---|---|
| Core | Our own MPVKit fork (GPL variant), with LuaJIT turned on for iOS (interpreter mode) |
| Rendering | `vo=gpu-next` + `gpu-api=vulkan` + `gpu-context=moltenvk`; `wid` is a `CAMetalLayer` subclass, and mpv owns the swapchain |
| Decoding | `hwdec=videotoolbox` |
| UI | SwiftUI (browser, settings) + a UIKit player view + a minimal native control layer |
| Project | XcodeGen (`project.yml`); device builds and installs through xcodebuild + devicectl |

## Modules

```
App/
├─ MPVCore/   # Thin Swift wrapper over libmpv (concrete, no engine abstraction):
│             # MPVPlayer (create/destroy, commands, properties), events, stream protocols
├─ Library/   # MediaSource (local, SMB, WebDAV), sibling subtitles, folder playback
├─ Network/   # SMB (libsmb2) and WebDAV clients and their streams
├─ Player/    # PlayerSession (one playback, no view), the model, gestures → virtual
│             # keys, controls, panels
├─ Platform/  # What one platform alone has: iOS/ (the view controller on a Metal
│             # layer, brightness, volume, posture), visionOS/ (see Docs/VisionOS.md)
├─ Browser/   # Files and servers
├─ Media/     # Thumbnails and resume files
├─ Config/    # Readers and writers of the config files
└─ Settings/
```

- `PlayerSession` owns mpv, the file and its folder, the model, Now Playing and the
  saved position, and knows no view. What shows the picture starts it on an output: the
  iOS view controller on its Metal layer, the visionOS coordinator on textures.
- `MediaSource` lists a directory and says how an item is played; subtitle matching and
  folder playback are done by `Library` on the listing, the same way for all three
  sources (local files do not rely on `sub-auto` either, which mpv does not apply to
  URLs).
- Logins never go into URLs (`watch_later` is keyed by URL). SMB and WebDAV files are
  served to mpv by the app (see "Streams served to mpv"), which logs in itself; logins
  are kept in the Keychain.

## mpv configuration

- `Documents/mpv/` is the `config-dir`, with `config=yes` set before `mpv_initialize`;
  `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace` make it visible in the
  Files app.
- It holds `mpv.conf`, `input.conf`, `scripts/`, `script-opts/`, `fonts/` and
  `watch_later/`.
- "Reload configuration" destroys the mpv instance and makes a new one (`vo`, `gpu-api`
  and the HDR options cannot change at runtime).
- Gestures are virtual key names (such as `GESTURE_DOUBLE_TAP_LEFT`) sent to mpv with
  `keypress`; the bindings are in the real `input.conf`, with a default set built in.
  By default: tap toggles the controls, double tap on either side skips back or forward,
  a horizontal drag seeks, a vertical drag on the left is brightness and on the right
  volume, a pinch switches between fit and fill, a hold plays faster.
- On-screen display: the native control layer has the seek bar and buttons; mpv's OSD
  (`show-text`, the OSD bar, the stats and console scripts) has the feedback text.

## Audio and lifecycle

- The volume gesture sets the **system volume** (changed by the user on 2026-11-12; it
  was mpv's `volume` before), through the slider inside a hidden `MPVolumeView`, which
  relies on an undocumented view structure. The default binding is
  `script-message yoru volume <delta>`; bind `add volume` instead for mpv's own volume.
  The system's volume HUD is suppressed and the player's OSD shows the level, for the
  hardware buttons too.
- Background playback: `UIBackgroundModes: audio`; `vid=no` when entering the
  background so sound goes on, `vid=auto` when returning; `MPNowPlayingInfoCenter` and
  `MPRemoteCommandCenter` for the lock screen.
- The screen stays on while a file plays (`PlayerModel.isPlaying`: open, not paused, not
  at its end; buffering and reconnecting count as playing). The player view controller
  mirrors it into `isIdleTimerDisabled` and clears it when the player closes; mpv's
  rendering is not user activity, so the system would otherwise dim and lock. Contributed
  in PR #4 (2026-12-23).
- The app handles audio session interruptions (a call) and route changes (headphones
  unplugged → pause). The audio output is audiounit.
- `write-watch-later-config` is sent when entering the background or pausing (iOS has
  no ordinary quit).
- `mpv_terminate_destroy` is called on a background thread.

## HDR

- `target-colorspace-hint=yes` is set explicitly, with `target-peak` and the like given
  by hand (the moltenvk context does not report the display's parameters).
- Before initializing, `UIScreen.potentialEDRHeadroom` decides between HDR output and
  tone mapping; no automatic fallback is relied on.
- The `CAMetalLayer` subclass sets `wantsExtendedDynamicRangeContent` on the main
  thread and works around the 1x1 `drawableSize` problem; Metal API Validation is off
  when debugging (MoltenVK #2226).
- See "HDR output on iOS" for what was built.

## iPhone Duo (foldable)

The device (Apple's specifications): inner display 7.6" 1878×2670 at 430 ppi, outer
display 5.4" 1398×2034 at 460 ppi, both 120 Hz ProMotion. The outer display in portrait
is compact width; the inner one is regular/regular, and on it **the system ignores
orientation lock**. Sizes always come from the scene or the container view, never from
`UIScreen.main`.

System API involved (iOS 27.1+, checked against the iOS 27.2 SDK headers):

| API | Use |
|---|---|
| `UIHingeInteraction` → `UIHinge.status` / `angle` | Hinge state and angle; meant for interaction and effects, not as a basis for layout |
| `UIView.reservedRegions(kind: .division)` | The crease (`frame` in view coordinates + `margins` + `isActive`); active only when half-folded |
| `UIView.reservedRegions(kind: .occlusion)` | Regions covered by the camera and the like |

- **Switching displays does not interrupt playback**: unfolding and closing are trait
  and size changes, not a scene disconnecting, and the process keeps running. The
  `CAMetalLayer` follows the resize and the mpv instance is kept. Playback goes on when
  the device is closed (pausing on close is an option).
- **Half-folded tabletop mode** (built, see "Half-folded layout"): entered when there is
  an active division region that is a horizontal band. The video goes above the crease
  and the controls below, split at the region's actual `frame` (with margins), **not
  assumed to be the middle**. The video is pushed up with mpv's own
  `video-margin-ratio-bottom` (same surface, no new swapchain). A vertical band (book
  posture) is treated as unfolded. The regions are asked for again in the hinge callback
  and on every layout pass, never cached.
- **Occluded regions**: full-screen video does not avoid them, but the controls and OSD
  buttons do.
- **Layout adapts to size class and container size**, not to the model. On the nearly
  square inner display portrait is a usable way to watch too; the pinch between fit and
  fill (`panscan`) helps with the bars.
- The state is in `PostureMonitor` (in the Player module): its input is
  `DisplayRegionSource` (hinge state + division region), its output
  `flat / tabletop(foldRect) / closed`. The player view only reads the posture and never
  touches `UIHinge` or the reserved regions.

## Spike (M0) checklist

A record of the first spike; some of it was replaced later, as noted.

1. The fork of MPVKit with LuaJIT builds for iOS and runs the built-in scripts (stats,
   console, auto_profiles).
2. Vulkan + `wid` draws on the device, VideoToolbox decodes; the size is right after
   rotating.
3. HDR material triggers EDR.
4. libass shows Chinese ASS without missing glyphs (CoreText provider or fonts in
   `fonts/`).
5. Throughput and seeking of libsmbclient on high-bitrate SMB material.
6. Whether the `watch_later` key of a local file survives an app update or reinstall,
   to decide how paths are handled.
7. iPhone Duo: resizing on unfold and close without a black frame or a rebuild; where
   the division region actually is when half-folded, and when it becomes active.

### Spike results (2026-11-11, iPhone Duo / iOS 27.3)

| Item | Result |
|---|---|
| 1 Lua | ✅ The stats panel opens (MPVKit with `-Dlua=luajit` on all platforms) |
| 2 Picture / decoding | ✅ gpu-next + moltenvk, `hwdec=videotoolbox` (H.264 nv12 / HEVC p010) |
| 2 Rotation / fold resize | ✅ Patch `0004-moltenvk-surface-size` adds the mpv option `moltenvk-surface-size` (like upstream's `android-surface-size`); the app reports the pixel size after every layout, and a paused picture is redrawn correctly too. Observing `drawableSize` with KVO never fires and cannot be used |
| 3 HDR | ✅ An HDR10 4K 40 Mbit/s sample triggers EDR |
| 4 Chinese subtitles | ✅ A bundled font is needed: in the sandbox libass cannot open the system fonts, and retrying every frame stalls badly. Noto Sans CJK SC is bundled in `fonts/` and set as `sub-font` |
| 5 SMB | ✅ (through the Files app) A file opened in place arrives as a system mount path, `/private/var/mobile/Library/LiveFiles/com.apple.filesystems.smbclientd/<mount ID>/…`, read on demand, opening at once and seekable, not downloaded whole. mpv's own `smb://` (libsmbclient) was not tested |
| 6 watch_later | ✅ Resuming works; path stability after a reinstall was not tested |
| 7 Duo fold | ✅ The picture is right on unfold and close; in portrait on the inner display the division region is `(0,455,669,41)`, inactive when flat. Tabletop mode was still to be tested |

Constraints found on the way:

- **mpv is never called synchronously from the main thread**: the render thread does a
  `DispatchQueue.main.sync` to turn on EDR, and a synchronous call would deadlock.
  `MPVPlayer` offers only asynchronous commands and property writes; properties are
  read by observing them.
- MPVKit needs an explicit `-Dx11=disabled` (Homebrew's libX11 gets in through
  pkg-config).
- Device builds needed `-destination id=<Duo>` + `-allowProvisioningDeviceRegistration`.

### Changes to the plan after the spike (2026-11-11, confirmed by the user)

- **The render resolution uses `UIScreen.nativeScale`**, not UIKit's displayScale, to
  render in physical pixels and avoid a second scaling by the system (MPVKit's own demo
  uses nativeScale too). **Not verified**: the inner display's actual nativeScale has
  not been read on the device. The aliasing the user once reported turned out to be the
  material and had nothing to do with this.
- **SMB both ways**:
  - A, the system's mount: the folder picker grants access once to an SMB folder
    connected in the Files app (security-scoped bookmark), which is then browsed like a
    local folder. Shares its implementation with `LocalSource`, only the root differs.
    The mount ID changes on reconnecting, so the resume key needs handling.
  - B, the app's own SMB (built, see "SMB browsing"): lists and plays without the Files
    app, logins in the Keychain. Built on libsmbclient at first and since moved to
    libsmb2.
- **Opening files**: declares `public.movie` / `public.audio` and 21 container types
  iOS does not declare (mkv, webm, rmvb, ape and others), opened in place without
  copying. `iso` (Blu-ray / DVD images) would need `bd://` and is not done.

- **Seek bar precision** (planned then, built since): keyframe seeks while dragging and
  an exact one on release by default; `seekbar-keyframes=no` in `yoru.conf` seeks
  exactly while dragging too (osc's `seekbarkeyframes`).

## Milestones

- **M0** the spike (table above).
- **M1** project skeleton, local playback, gestures + OSD, `mpv.conf` / `input.conf`,
  background playback, switching displays.
- **M2** SMB + WebDAV browsing and playback, server management (Keychain), same-folder
  subtitles.
- **M3** HDR tuning, audio / subtitle / speed menus, resuming, folder playback,
  tabletop mode.

## Browser: grid, list and thumbnails

The browser shows a directory as a grid (default) or a list, sorted by name, date or size;
both choices are app UI state in UserDefaults. One `UICollectionView` serves both layouts.

- **Thumbnails** come from libmpv itself, since AVFoundation cannot read mkv: `ThumbnailRenderer`
  runs a short-lived offscreen instance (`vo=libmpv`, software render API, software decoding,
  `start=10%`) and reads duration, resolution and transfer function in the same pass.
- **One drawing, two uses**: the frame is drawn whole, in its own proportions and large
  enough to cover 640×360 (`coveringSize`: 720×360 for a 2:1 frame), and the thumbnail
  is cut from its middle. The same whole frame, squeezed to 32×32 brightness values
  (`FrameSample`), is kept in the file's facts (`MediaInfo.sample`): it is what the
  visionOS player tells a stereo or 180° layout by, so a file that has a thumbnail
  need not be decoded again to be played (see VisionOS.md). Drawing the frame a
  second time with `panscan` and `keepaspect` changed was tried and dropped: now and
  then the renderer drew before it had taken the change in, and a wrong sample was
  kept (halves 0.37 alike in place of 0.77 for the same frame).
- **HDR**: the software renderer leaves pixels in the video's transfer function. They are
  tagged as BT.2100 PQ or HLG and drawn into sRGB with Core Graphics' ITU-R tone mapping
  (`.ituRecommended`, iOS 18), which matches the system's own SDR pictures of the same
  video (AVFoundation) to within a few levels. Drawn plainly, PQ clips; a hand-written
  mapping with HLG's diffuse white at SDR white came out over a stop brighter than the
  system's.
- **180° and 360° have a label** beside HDR's (user, 2027-01-01), for what the player will
  do with the file and by the same rules: the user's choice, then what the file declares,
  its name, and the look of a frame. `KnownFormats` tells it without playing, from the
  facts kept with the thumbnail, and has the browser follow when a format is chosen or
  found out by playing. A fisheye's 190° to 220° are called 180°. A file on a server with
  remote thumbnails off is judged by its name alone. No label for flat 3D yet. On
  visionOS both labels are white and a size up: the accent was hardly seen on the glass.
- **Placeholders**: files without a thumbnail show a symbol and color
  for their `MediaKind`, judged by extension, over the extension itself. Subtitles and
  unknown types are dimmed and do not open.
- **Cache**: `MediaPreviewStore` keeps a 640x360 JPEG and a JSON of the facts per file in
  `Library/Caches/Previews`, keyed by renderer version, container-relative path, size and
  modification date (the absolute container path changes on every reinstall). Generation is serial
  and suspended while the player is open.
- **Resume progress**: `WatchHistory` parses `watch_later`; the player sets
  `write-filename-in-watch-later-config` so each entry names its file.
- **Resume across reinstalls**: mpv names a resume file by the MD5 of the absolute path, and
  the app's container path changes on every reinstall. At launch `ResumePositions.rebase`
  rewrites entries that point into an old container (keeping the newest per file) and
  deletes mpv's redirect entries, which only serve directory playback.
- **Folders** show their first three files' thumbnails as a stack of cards.
- Files on servers get thumbnails too, see "Servers: WebDAV, editing and thumbnails".

## SMB browsing

Saved servers are listed on the root screen and browsed with the same grid and list as
local files.

- **One library**: libsmb2 lists shares and directories (`SMBConnection`) and reads files
  for playback (`SMBStream`). It replaced libsmbclient, which blocks in every call: a
  read on a connection that had died could not be interrupted, freeing such a connection
  waited for the server again, and all of it sat behind one process-wide lock, so that
  recovering from a change of network took about 30 s. libsmb2 hands out its sockets and
  is driven from `SMBConnection`, which waits only as long as it is told to and can be
  woken from another thread; a dead connection is dropped by closing its socket. Measured
  on the same file and Wi-Fi, both read at about 50 MiB/s, and libsmb2 recovers from a
  change of network in about 5 s.
- **No credentials in URLs**: items are addressed as `yoru-smb://<server id>/<share>/<path>`.
  mpv opens that scheme through libmpv's `stream_cb` (`MPVStreamProtocol`), and the app
  looks the login up when connecting. An `smb://user:pass@host` URL would have put the
  password into mpv's log and the `watch_later` files in Documents.
- **Storage**: `ServerStore` keeps name, host and username as JSON in Application Support;
  passwords are Keychain items (`AfterFirstUnlock`, so background playback can reconnect).
- **Connections**: a libsmb2 context is a connection to one share, used by one thread at a
  time. Browsing keeps one per share looked into, all of a server's on one serial queue
  (`SMBSession`); each playing file has its own. Contexts are independent but for a list
  of them that libsmb2 changes without a lock when one is made or destroyed, which
  `SMBConnection` guards.
- **Module**: `Vendor/CSMB2` is libsmb2 7.0.0 as a local Swift package, its sources
  unchanged but for the module map: the one it ships also lists the headers of libdcerpc,
  a separate library that is not built here. Listing shares needs none of it.
- **Guests**: a server saved without a username is first logged in to anonymously, which
  is how Samba knows a guest, and if that is refused as the account named `guest`, which
  is how Windows does.
- **Tests**: `Scripts/smb-test-server` runs three Samba servers in Docker (no
  requirements, signing required, SMB 3.1.1 with encryption required) holding known
  files, and `Tests/SMBServerTests.swift` logs in, lists and reads against them. They are
  skipped unless `YORU_SMB_TEST_HOST` says where the servers are; `run.sh` there has the
  commands. Signing and encryption need nothing set: libsmb2 does what the server asks.
- **Not supported**: SMB1, Kerberos and DFS. A login the server refuses arrives from
  libsmb2 as a refused connection; `SMBError` tells the two apart by the server's status.
- **Discovery**: Bonjour `_smb._tcp` via `NWBrowser`; the host name comes from
  `DNSServiceResolve`, since the service's display name is not an address.
  For `.local` names, `SMBAddress` asks Bonjour for IPv4 and IPv6 together and gives
  libsmb2 the first address returned within 500 ms. Bonjour manages the cache. The
  saved name stays intact. If no address arrives or TCP cannot connect within one
  second, libsmb2 tries the original name with its usual address selection. On a Mac
  connecting to a NAS that returned only IPv4, waiting for both families in `getaddrinfo` took
  about five seconds per connection. The first reply plus TCP took 5–10 ms in three
  trials. This measures connection setup only, before login or file reads.
- **Subtitles**: mpv scans for same-folder subtitles only for local files, so the browser
  passes matching siblings to the player, which attaches them with `sub-add`.
- **Limits**: items on a server cannot be deleted, renamed or moved
  (`MediaSource.supportsDeletion`).
- **Verified on a device** against a NAS: share list, browsing, playback, seeking,
  thumbnails, same-folder subtitles, downloads, a wrong password, and a change of
  network during playback. Not tried: Windows shares, a Mac's file sharing, domain
  accounts.

## Settings pages

Settings opens on a list of categories (Playback, Video, Audio, Subtitles, Gestures,
Shaders, Cache & Storage), then the configuration file editors, then About. Every option is still
one line of `mpv.conf` or `script-opts/yoru.conf`.

- **Gestures come from options**: the built-in touch bindings are generated by
  `TouchBindings` from `yoru.conf` (`double-tap-seek`, `brightness-gesture`,
  `volume-gesture`, `swap-gesture-sides`, `hold-speed`) instead of a bundled `touch.conf`.
  Bindings in the user's `input.conf` still win. On visionOS the same keys come from
  look-and-pinch on the picture, and two more (`GESTURE_FIST`, `GESTURE_OPEN_PALM`) from
  hand poses in the immersive space; see Docs/VisionOS.md.
- **At the end of a file**: `at-end` in `yoru.conf`, see "Folder playback, endings and
  first subtitles". The app sets `keep-open=yes`; `keep-open=no` in `mpv.conf` still
  makes the player close itself.
- **Skip Interval** sets the back and forward buttons in the player and on the lock screen.
  The Playback tab in Adjustments changes it immediately and saves the same setting
  as Playback in Settings. `skip-interval` in `yoru.conf` accepts 5, 10 (default), 15 or
  30 seconds. Double taps still use `double-tap-seek` independently.
- **Volume normalization**: `normalize-volume` in `yoru.conf`, see "Smaller things".
- **About** (`AboutSettings`) is one page for iOS and the headset (user, 2026-12-31):
  version and core, links to the source, the issues and the privacy policy, the
  contributors, the licenses, and the Diagnostics switch.
  - Contributors are GitHub logins alone, without what each did (user), and are written
    in the code, so the page asks nothing of the network: merging a pull request from
    someone new means adding a line to `Project.contributors`.
  - A license is the one the work has in this build, as an SPDX name: FFmpeg is GPL 3 or
    later, as the linked library itself reports, and mpv is its GPL build. The list has the
    works the README names; the smaller ones that come with MPVKit are not in it.

## Half-folded layout

Half-folded on the inner display (an active division region), the player asks for
portrait, either way up, so the fold lies across (`OrientationLock`, applied in the app
delegate because SwiftUI owns the presenting controllers).

- **Split**: with a horizontal fold the picture takes the upper half through mpv's
  `video-margin-ratio-*`, and `SplitControlPanel` takes the lower half: title, seek bar,
  transport, and subtitle / audio / speed tiles showing their current values. It does not
  auto-hide, and the picture gets no scrims.
- **Gestures**: on the picture as usual. The panel's empty space takes vertical drags only
  (brightness, volume), recognized in SwiftUI behind its controls, because the panel's
  hosting view swallows touches before they reach the player view.
- **Not pinned to a physical half**: the picture is always the upper half on screen.
- **Open**: using the outer display propped up like a tent; which display the system lights
  in that posture, and what the player should do, are undecided.

## Adjustments panel

A second-level panel (`AdjustmentPanel`) for what is tuned while watching, opened from the
quick panel; the track and speed menus stay one tap away beside it. Four tabs: subtitles
(delay, size, position, visibility, second subtitle), audio (delay, volume boost up to
`volume-max=200`), picture (aspect, rotation, equalizer, debanding, shaders and color
tables) and playback (fine speed, A-B loop).

- **Placement**: a trailing drawer on a wide view, a bottom sheet on a tall one, and the
  controls' half when half-folded. It replaces whichever controls would show, and a tap on
  the picture dismisses it. Playback continues, so changes are judged against the picture.
- **State**: `PlayerNumber` and `PlayerFlag` name the mpv properties behind the controls;
  `PlayerModel` mirrors them and writes back optimistically.
- **Persistence**: `watch-later-options` keeps the position, tracks, subtitle visibility
  and the two delays per file (`start` must be listed in this mpv version). Everything else
  lasts for the playback; subtitle size and position can be written to `mpv.conf` as the
  default from the panel.
- **Resume safety**: mpv deletes a resume file when the file is opened and rewrites it on
  quit, so the app also saves every 20 seconds and whenever it stops being active.

## Folder playback, endings and first subtitles

- **Queue**: a file opened from the browser carries a `PlaybackQueue`: the files of its
  kind in its folder, in the browser's order. Previous and next load into the running
  player; `reset-on-next-file` clears track choices, delays and loop points between files.
- **At the end**: `at-end` in `yoru.conf` is `next` (default), `stay` or `close`. mpv keeps
  the last frame (`keep-open`) and the app acts on `eof-reached`.
- **Finished files**: a position at the end or in the last stretch (5% of the duration,
  between 10 seconds and 3 minutes) is not saved, and an earlier resume file is deleted, so
  a finished file starts over.
- **First subtitle**: subtitles the app supplies carry no language, so mpv's `slang` cannot
  pick them. On a first viewing `SubtitleChooser` ranks them by the language tag in their
  file name against the preferred languages and switches when an external one fits better.
- **Loading**: from opening a file to its first frame the picture shows a spinner and the
  rate measured on app-served streams (`MPVStreamMeter`); mpv's `cache-speed` only starts
  once its cache does.
- **Adjustments panel**: slides in from the trailing edge or the bottom and can be dragged
  away. It keeps one margin to every display edge, ignores the safe area and steps aside
  only for an occlusion that overlaps it, and its outline is concentric with the display.

## Servers: WebDAV, editing and thumbnails

- **One server model**: `MediaServer` has a kind (`smb`, `webdav`), a name, an address
  (the host for SMB, the base URL for WebDAV) and a username; the password stays in the
  Keychain. Each kind has its own URL scheme, `yoru-smb` or `yoru-dav`, followed by the
  server's identifier, so browser URLs never hold an address or a login.
- **Playback is the source's business**: `MediaSource.playback(of:)` returns what mpv
  gets. SMB and WebDAV both hand over the browser URL, which the app serves (see
  "Streams served to mpv"); mpv is given no address and no login. WebDAV was at first
  played by mpv's own HTTP, with the real URL and an `Authorization` header.
- **WebDAV listing**: `WebDAVClient` sends PROPFIND with depth 1 and HTTP Basic up front.
  Plain HTTP is allowed (`NSAllowsArbitraryLoads`), as home servers often have no TLS.
- **Editing**: `ServerEditorView` adds or edits; an empty password field keeps the stored
  one, and the server is saved only after a listing with the entered values succeeds.
- **Remote thumbnails**: `ThumbnailRenderer` registers the app's stream protocols on
  its offscreen instance, so videos on servers get thumbnails too
  (`remote-thumbnails` in `yoru.conf`). A remote file that never opened is not cached as
  having no picture, since the network may have been the reason.

## Contents panel, subtitle look and system integration

- **Side panel**: the second-level panel holds either the adjustments or the contents
  (`SidePanelContent`). Contents is two lists, the folder's playlist and the file's
  chapters; chapter starts are also marked on the seek bar.
- **Subtitle look**: color, outline, shadow, bold and background box are plain mpv
  properties (`PlayerNumber`, `PlayerFlag`, `PlayerText`). Subtitles with their own styling
  ignore them unless `sub-ass-override=force`. "Use This Look as Default" writes the set
  to `mpv.conf`.
- **Now playing**: mpv's audio output mixes with other apps unless `audio-exclusive=yes`,
  and a mixing app never becomes the system's now-playing app, so that option is what makes
  the lock screen and Control Center work at all. Artwork is the browser's thumbnail.
- **Surface size before loading**: mpv's Vulkan context refuses to configure a surface of
  unknown size (`moltenvk-surface-size`), which fails the whole video chain. The player
  view is laid out before the player starts, so the size is sent ahead of `loadfile`; a
  small local file otherwise decodes its first frame first.
- **mpv saves on `loadfile` too**: with `save-position-on-quit`, loading a file over
  another writes the outgoing one's resume file. For a finished file the option is turned
  off across the load, or the entry just deleted would come back.
- **User scripts**: verified on the device that a Lua script in `mpv/scripts/` is loaded,
  receives events and reads properties.

## Library management, downloads and bookmarks

- **One transfer queue**: `FileTransfers` (app-wide) copies files into the library one at
  a time: imports from other apps and downloads from servers alike. Its progress bar,
  with a measured rate, sits over the whole browser, so a transfer outlives the screen
  that started it. Each source says how one of its files is fetched
  (`MediaSource.transfer(of:)`). Cancelling stops the running copy (a detached task does
  not inherit cancellation; it is passed on by hand) and any folder walk still feeding it.
- **Download plan**: servers cannot report a folder's size, so `DownloadPlan` walks the
  selection with one listing per folder, counting while the destination sheet is open and
  queuing as it goes once a destination is chosen. Folders merge into existing ones and a
  file already present with the same size is skipped, so a cancelled download resumes at
  file granularity; a size mismatch is replaced.
- **Local files**: new folder, rename, move (`FolderPicker`), and a selection mode for
  batch move, delete and download. Items offer their actions through `BrowserAction`.
- **Bookmarks**: `BookmarkStore` keeps shortcuts to folders, local (stored relative to
  Documents) or on a server; they appear on the root screen and go when their server does.
- **Telling files apart**: images carry a symbol where videos show their duration, and a
  filter hides everything but video and audio. Which formats count as images follows
  what the fork's FFmpeg decodes, see "Tests, file info and the fork's FFmpeg".

## iPad, keyboards and narrow or notched displays

- **iPad**: enabled for both idioms and tested in the simulator only (launch, browser,
  playback, control layout). The foldable APIs need iOS 27.1, hence a 27.2 simulator runtime.
- **Keyboard**: presses reach mpv as `keydown` / `keyup` under mpv's own key names
  (`KeyboardInput`), so default bindings and input.conf apply; mpv quitting closes the player.
- **Occlusions come in three shapes**: a block in a corner (the outer display's camera) is
  stepped around by the rows it overlaps; a strip down a whole side (the Dynamic Island in
  landscape) insets both sides alike, keeping rows centered; a strip across the full width
  (an iPad's status bar) is ignored, as nothing fits beside it.
- **Narrow bottom bar**: where the seek capsule and the quick panel do not fit side by
  side, the quick panel moves to a row above the seek bar (`ViewThatFits`).
- **Playback controls** default to the center of the picture (`controls-layout=centered`
  in `yoru.conf`). Choosing Bottom Bar in Settings → Playback → Playback Controls
  (`controls-layout=bottom`) moves them to the left of the seek bar the next time a
  video opens. On narrow displays they share a row with the quick panel or sit above
  it if the two groups do not fit together.
  The choice is for iOS only: the bar on visionOS has these buttons in one place.
- **Split panel gestures**: the controls' half of a half-folded display takes the picture's
  gestures on its empty space, all but the single tap, through the same bindings.

## Tests, file info and the fork's FFmpeg

- **Unit tests**: the `YoruTests` target covers logic that needs no device: config file
  editing, subtitle choice, resume file re-keying, download planning, media kinds, sorting,
  server addresses, bookmarks, WebDAV parsing, touch bindings, HDR tone mapping and typed
  times, the retry layer and the speed test (both with fake sources and a fake clock).
  They run in a simulator in under a second. What involves a live mpv or the transfer
  queue's background work is not covered. The SMB tests against real servers are apart,
  see "SMB browsing".
- **File info**: `InfoPanel` shows container, codecs and formats in a readable form, from
  properties observed as strings. mpv's statistics overlay stays for diagnosing playback;
  its menu item mirrors the on/off state itself, since mpv's script does not report it.
- **Diagnostics** (layer, display, fold state) is a troubleshooting aid, offered in the
  menu only when `diagnostics=yes` in `yoru.conf`. For an app-served stream it also shows
  the rate mpv reads at and the state of the connection (connected, reconnecting, lost);
  both are `-` for anything mpv reads itself.
- **Jump to time**: seconds, `m:ss` or `h:mm:ss`, seeking exactly.
- **FFmpeg from the fork**: the fork now builds FFmpeg too (release `yoru-0.41.0-2`),
  adding the PNG, APNG, WebP, GIF, BMP and TIFF decoders, GIF and APNG demuxers, and the
  dynaudnorm, loudnorm, acompressor, cropdetect and crop filters. Images follow that list;
  HEIC, JPEG XL and AVIF are not decoded. `dynaudnorm` is what volume normalization
  uses.

## Streams served to mpv

- **Every `smb://` goes through the app.** Pasted links are registered as a stream
  protocol too, ahead of mpv's own handler, which would read them through the
  libsmbclient its FFmpeg is built with, without the app's retries and notices. A link
  must name a file; servers and shares are browsed by
  adding the server.
- **`BlockCachedStream`** wraps every app-served stream: 1 MB blocks, the 8 most recently
  used kept. A seek only moves a position. Needed for files whose audio and video are
  not interleaved: FFmpeg seeks between the two regions for nearly every packet and,
  for non-local input, refills a buffer of up to 16 MB after each seek.
- **WebDAV is served by the app too** (`WebDAVStream`): one range request per read on a
  kept-alive connection, behind the same block cache. FFmpeg's own HTTP reconnects on
  every seek. The server must honor `Range`. Files are identified as
  `yoru-dav://<server id>/<path>`, like SMB, so no login is handed to mpv.
- **Streams can be cancelled** (`MPVStreamSource.cancel`, libmpv's `cancel_fn`), so
  closing the player does not wait for a stalled request.
- **A failed read is retried, not passed on** (`RetryingStream`, issue #3). mpv takes a
  failed read for the end of the file: it plays out its buffer and stops, and nothing
  reads again when the network is back. The layers are source (`SMBStream`,
  `WebDAVStream`) → `RetryingStream` → `BlockCachedStream` → mpv, so a retry starts from
  the byte where the read stopped and the cache never holds half a block. Waits start at
  0.5 s and double up to 4 s, for 60 s in all; time the app spent suspended does not
  count. After giving up, reads fail at once for 1 s, as mpv's demuxer asks a few more
  times before it calls it the end.
- **Which failures are retried**: `MPVStreamError` is `interrupted` (connection dropped,
  or no answer within the timeout), `unanswered` or `unavailable` (login refused, file
  gone, file replaced, server cannot serve ranges). Only the first two are retried.
  `SMBStream` reopens the file on a new connection and compares its ID and size with the
  ones it had, so a file replaced meanwhile is not read as the old one.
- **`unanswered` is a source giving up early to try again**: the first read after a seek
  waits 4 s instead of the 10 s timeout, because on a connection that died silently
  (a change of network under a tunnel) nothing arrives until the timeout. It says
  nothing is known to be wrong, so no notice follows it. 2 s was too short for a server
  reached over cellular, which can take that long to start answering.
- **Notices say only what is known** (`PlayerNotice`, one card for all of them).
  "Reconnecting" shows when a read has failed, the picture is waiting, and 1 s has
  passed; a slow read alone never shows it, since a slow network is not a lost one.
  "The connection was lost" shows when retrying was given up, with the reason and a
  Try Again button. A file that fails to open uses the same card, with mpv's first
  logged error as the reason.
- **A lost connection is not the end of the file.** mpv reports `eof-reached` either
  way. When the stream was lost, the resume position is kept, the next file of the
  folder is not started, and the seek bar stays where playback was, or at the target of
  a seek that was under way. Try Again seeks to that position, which makes mpv read
  again, and unpauses; under `keep-open=no` mpv has let go of the file, so it is opened
  again.
- **The browser does not reload under the player.** It reloaded whenever the app became
  active. On a server whose connection had just dropped, that listing held the SMB
  session until it timed out, and the player could not reconnect meanwhile. It reloads
  once when the player closes instead; the listing stays in place until the new one
  arrives. A search through the subfolders is not run again
  by such a reload, only after files were added, renamed or moved (`filesChanged()`): its
  results would empty and the folders be walked again each time the player closed.
- **Speed test** (`SpeedTest`, long press on a server file of 32 MiB or more): the time
  to open, the read speed (up to 10 s or 512 MiB) and the median wait of five reads at
  0.9, 0.1, 0.7, 0.3 and 0.5 of the file. It reads through the source's own stream, not
  through the retry layer or the cache, so the numbers are the server's and the
  network's. On a metered path it asks first, naming the most it may use.
- **Images are recognized by content** (fork release `yoru-0.41.0-3` adds FFmpeg's image
  pipe demuxers); before, mpv chose the decoder from the file extension alone.
- **Remembered thumbnail failures expire** when `MediaPreviewStore.decoderGeneration`
  changes; bump it whenever the fork's FFmpeg gains formats.

## Releases

- **TestFlight before the App Store.** Each build is added to the external group
  `Public`, whose link is in the README, and submitted for beta review along with the
  App Store submission. A fix can then reach testers without waiting for the full
  review.

## Seek bar and thumbnail cache

- **Dragging the seek bar is relative**: the position moves from where it is by the
  finger's travel, a full bar being the whole duration. Position and bar width are taken
  when the drag starts. A touch that does not move does nothing.
- **The bar keeps its length**: the position label reserves the duration label's width.
  Fills and chapter marks are clipped to the track's capsule.
- **The thumbnail cache is capped** at 400 MB, least recently shown first, trimmed to a
  margin below the cap at launch and every 64 writes.
- **Home** in the browser: local subfolders go back to the root, server folders to the
  server's top. Open Location is offered at the root only.

## HDR output on iOS

- **The layer asks for HDR itself.** MoltenVK only gives `MetalLayer` the color space of
  the surface mpv chose; mpv's code that turns EDR on exists for macOS alone. `MetalLayer`
  watches its `colorspace` and, for an HDR one, sets `wantsExtendedDynamicRangeContent`,
  `preferredDynamicRange = .high` and `contentsHeadroom` (the request since iOS 26; before
  that the flag alone, which has not been checked on a device running iOS 18).
  Without it the picture is clipped at SDR white unless another app has the display in HDR.
- **The system fits the highlights.** The layer carries `CAEDRMetadata` (HDR10 with a peak
  of 1000 nits and white at 100, or HLG), so the system maps to what the display can show
  at its current brightness. mpv renders to the same peak (`target-peak`, set while the
  output is HDR): left on auto it takes PQ output to reach 10 000 nits and scales HLG up
  to that. A file's own mastering peak is not used; it is often a placeholder.
- **Subtitles** are drawn at 100 nits in HDR output (`sub-hdr-peak`,
  `image-subs-hdr-peak`), the white of the interface.
- **HLG goes out as HLG.** When the picture after the filters is HLG
  (`video-out-params/gamma`) and the output is HDR, `PlayerModel` sets `target-trc=hlg`
  and `target-prim=bt.2020`; the surface is then HLG and the layer says so, and the system
  shows it as Photos does. Left to choose, libplacebo took a PQ surface for HLG too and put
  diffuse white at 203 nits (BT.2408), against white at 100 in the layer's description:
  every HLG video, iPhone recordings among them, came out a stop too bright.
  `video-params` cannot be used to decide: it is read before the filters, where Dolby
  Vision is already PQ.
- **Dolby Vision**: profiles 5 and 7 keep the processing; profile 8 plays by its base
  layer (`vf format=dolbyvision=no`), HDR10 or HLG in what iPhones record.
  - Profile 5 has no picture without the processing (its base layer is IPT).
  - Profile 7 is rebuilt from both layers (FEL), which mpv does from 0.42 (fork release
    `yoru-0.42.0-1`, with libplacebo 7.387). The result is PQ, described as for HDR10.
  - Profile 8.4 processed is PQ (the RPU of a sample maps HLG 75 % to 169 nits) and,
    next to Photos and the camera, tinted cold. libplacebo uses none of the RPU's trims,
    so the processing adds nothing that would make up for it; the HLG base layer, sent
    out as HLG, takes the path Photos takes. mpv reports only the profile and level
    before decoding, so 8.1 (HDR10 base) cannot be told from 8.4 in time; the whole
    profile plays by its base layer.

## Thumbnails and large video

- The software renderer draws frames as decoded, so thumbnails set `video-rotate=no` and
  are turned in the app; it applies no Dolby Vision either, so they use the base layer
  and read the color description after the filters (`video-out-params`).
- Profile 5 Dolby Vision has no base layer to show (it is IPT, teal when read as YUV), so
  its thumbnail goes through FFmpeg's libplacebo filter instead (`vf=lavfi=[libplacebo]`),
  which applies the metadata on the GPU and returns an SDR picture at thumbnail size:
  about 0.7 s more on an iPhone, most of it making a Vulkan device. In the simulator
  libplacebo reading the picture back ends the app (MTLSimDevice shared memory), so there
  profile 5 gets the placeholder.
- A hook (`on_preloaded`) learns the picture's size before anything is decoded. Up to 4K:
  software. Beyond, H.264 and HEVC: the hardware decoder only, one video at a time. Other
  codecs beyond 4K: no thumbnail. Stills are always decoded.
- Starting the player abandons thumbnails in progress; they are made again afterwards.
- `PlaybackMemory`: playing holds about 36 frames. A video whose frames would take more
  than 80 % of the app's memory limit (about 3.4 GB on an iPhone) is stopped with a
  message instead of letting the system end the app.
- Streams: a stream's cookie stays valid until its registration goes, because mpv may
  call `cancel_fn` while and after closing the stream.

## Smaller things

- Volume normalization (`normalize-volume` in `yoru.conf`, a labeled `dynaudnorm` filter).
- A pinch switches between fit and fill; it no longer zooms.
- Settings is in the toolbar of every folder.

## Search

- Each folder has a search bar. Typing filters the folder shown; the scope "Subfolders"
  walks everything below it (`FolderSearch`, breadth first, one listing at a time,
  cancelled when the text or scope changes, at most 3000 folders).
- A query is its words, all of which must be in the name; case, width and accents aside.
- Results from below carry their path (`BrowserItem.context`), shown in the detail line.
- Previous and next lead through the results. Each result's subtitles are still looked
  for in its own folder: the walk keeps every listing it made (`PlaybackQueue.listings`).
- At the root, "Subfolders" covers local files only; a server is searched from inside it.

## Blu-ray folders (BDMV)

- **The app reads the disc.** mpv's `bd://` takes a local path only. A folder holding
  `BDMV` is shown as its titles (`DiscView`): the playlists in `BDMV/PLAYLIST` are read
  through the folder's own source (`MediaSource.data(of:)`) and parsed
  (`BlurayPlaylist`), and a title is played as an inline EDL of its clips, each with its
  start and length in the clip's own timestamps. So a disc on a server plays like a
  local one. No menus, no encrypted discs, no ISO images.
- **Per-file options for a title**: `load-unsafe-playlists=yes`, since mpv keeps an EDL
  from opening app-served streams (it reports that as "no protocol handler");
  `demuxer-lavf-probesize` of 24 MB, since some discs carry stream tables with wrong
  checksums, which FFmpeg accepts only after a dozen sightings and until then guesses,
  losing PCM audio; `force-media-title`.
- **Chapters** come from the playlist's marks and are written to mpv's `chapter-list`
  once the file is loaded (`MPVPlayer.setProperty(_:node:)`); the EDL has `!no_chapters`.
- **What is offered**: playlists of a minute or more, without those that replay their
  clips (decoys) and duplicates. Titles at least ten minutes long and 60 % of the longest
  are features, the rest extras, each in the disc's own order.
- **Names**: `BDMV/META/DL/bdmt_*.xml` may name the disc and its titles by title number;
  `BlurayIndex` follows `index.bdmv` and `MovieObject.bdmv` from a number to its
  playlist where the program plays one outright. Most discs name nothing, and titles are
  then "Main Feature", "Feature n", "Extra n".
- **Streams**: the playlist's stream table gives video format, audio codecs and the
  languages the clips leave out. The row shows them; in the player they are given to
  mpv's tracks by order, and on a first viewing the language preferences pick among them.
- **Subtitles**: files beside `BDMV` named after the disc folder (`Film/Film.chs.ass`),
  loaded for features only.
- **Frames**: each title is pictured by its longest clip, made as its row comes into view.

## Shaders

- **What they are**: `.glsl` files in mpv's hook format, `.cube` color tables, and `.group` files, text listing shader names, so several are switched as one (an Anime4K mode is half a dozen files). `ShaderLibrary` is the one place that knows where they are.
- **Two sources**: `Documents/mpv/shaders` holds the user's; `App/Resources/Shaders` ships built-in ones in the app bundle, read-only and replaced by updates. A file in the user's folder stands in for a built-in shader of the same name: editing a built-in one writes that file, and "Restore Original" removes it. Built-in ones are not copied to Documents on first launch, as the default config is, because then an update could not improve them.
- **Built-in shaders** are creative looks, written for the app: CRT television, VHS tape, handheld console. Their titles are translated (keys added by hand, `extractionState: manual`); the user's shaders show their file names. They hook `OUTPUT` and size their features in screen pixels or as counts down the picture, never in source pixels: on a dense phone screen a scanline a few pixels high cannot be seen. They are tuned for SDR.
- **In the player** (Adjustments > Picture): groups as exclusive switches, single shaders in the order they were switched on, a color table picker. The selection is kept in `yoru.conf` (`shaders`, `shader-group`, `color-table`). A group that is on is read again at each attach, so editing it changes what plays.
- **In Settings > Shaders**: groups (reorder, rename, duplicate), built-in and imported shaders, import. A shader's page lists its `#define NAME number // comment` lines as editable values (`ShaderSource`), edits the source, and runs `ShaderCheck`: a second of bundled video through an off-screen gpu-next with only that shader on, showing what the renderer objected to, since mpv otherwise drops a broken shader silently.
- **Tests** check every built-in shader compiles (`ShaderCheckTests`).

## Older systems

The app runs from iOS 18. What only newer systems have is behind one entry point each, so
no view or controller checks a version itself:

- **Display regions** (`DisplayRegionSource`): from iOS 27.1 the hinge and the view's
  reserved regions. Before that there is no folding device, so there is no fold, and the
  safe area's side insets stand in for the occlusions: a strip down the whole side, and
  with a phone on its side only at the end that is its top when upright, where the camera
  is. This matches what iOS 27.1 reports for a Dynamic Island turned sideways.
- **Surfaces** (`surface(in:)`, `surfaceButtonStyle()`): Liquid Glass from iOS 26, a dark
  thin material with a hairline edge before. The side panel's outline is concentric with
  the display from iOS 26 and a fixed 22 pt rounded rectangle before.
- **HDR**: see "HDR output on iOS".
- Checked in the iOS 18.6 simulator only, on an iPhone and an iPad: browser, selection,
  settings, a WebDAV server and a download from it, a disc folder, playback, controls and
  the side panels. Not yet on a device running iOS 18 to 26, and HDR output cannot be
  checked in a simulator: it reports no EDR headroom, so the layer stays in SDR.

## HTTPS from mpv

- Addresses opened directly (the "Open URL" entry, HLS and DASH) are fetched by FFmpeg,
  whose TLS is GnuTLS. In the sandbox GnuTLS finds no trust store, so MPVKit makes
  `tls-verify` default to off (its patch `0004-default-tls-verify-off`, kept as it is).
- The app turns it back on (`tls-verify=yes`) against Mozilla's CA list, bundled as
  `App/Resources/cacert.pem` (`tls-ca-file`). `Scripts/update-ca-bundle.sh` refreshes it
  from curl's copy, checksum checked; run it before a release.
- mpv.conf is read after the app's options, so `tls-verify=no` there opens a server whose
  certificate is its own. WebDAV is not affected: it goes through URLSession and the
  system's trust store.
- `ytdl=no`: its hook runs youtube-dl, and iOS lets an app start no other process, so
  all it added was errors and a delay to an address that fails to open.
- HLS takes the playlist's connection options for its segments
  (`ffio_copy_url_options`), the TLS ones among them.

## Files handed over by other apps

- A file opened in place (from the Files app) plays where it is. A copy handed over (share
  sheet, AirDrop, "Copy to YORU") is put by the system into `Documents/Inbox`, a folder the
  app can take files out of but cannot remove.
- `Inbox` moves such a file into the library's root before it plays, and at launch moves
  out whatever is waiting there. A name already taken keeps both files (`Film 2.mkv`).
  The folder itself is left out of every listing.


## 180° and 360° pictures on iOS

A picture made to surround the viewer is looked at as through a window: one eye of it,
drawn on the projection's surface by a small Metal renderer, turned by a drag and widened
by a pinch. Drags along the edges still seek and set brightness and volume. The device's
own turning is not followed (it was wrong on the Duo). The measurements, the decisions and
what is built are in [MagicWindow.md](MagicWindow.md).

- **Two outputs, chosen with the player**: a flat picture goes straight to the layer
  (HDR as before); a surrounding one into textures the app owns (`SurfaceOutput`). Going
  from one to the other starts the player again at the same position.
- **Shared with visionOS**: `FrameTarget` (the textures mpv draws into), `FilePresentation`
  (what a file's picture is taken for, and the user's say in it), `PictureFrame`,
  `PresentationNames`, the projections and `SurfaceMesh`.
- **The panel's Picture page** carries the format on iOS; on visionOS the page of the
  space does.
- **Subtitles on a surface are the app's**: plain text over the picture
  (`PlayerModel.hostsSubtitles`). Their styling is lost and picture subtitles cannot be
  shown, which the panel says.
