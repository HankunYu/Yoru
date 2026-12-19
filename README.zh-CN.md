<p align="center">
  <img src="Docs/images/icon.png" alt="YORU 图标" width="128" height="128">
</p>

<h1 align="center">YORU</h1>

<p align="center">
  基于 <a href="https://mpv.io">mpv</a> 的 iPhone / iPad 视频播放器。<br>免费，基于 GPLv3 协议开源。
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6834421053"><img src="Docs/images/app-store-badge-zh.svg" alt="在 App Store 下载" height="48"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-18%2B-black?logo=apple" alt="iOS 18+">
  <img src="https://img.shields.io/badge/license-GPLv3-blue" alt="协议：GPLv3">
  <a href="README.md"><img src="https://img.shields.io/badge/README-English-lightgrey" alt="English README"></a>
</p>

---

YORU 是 iOS 上的 mpv 播放器，思路和 IINA 一样：打开文件就播放，底层是 mpv 的格式支持、选项和脚本，上层是原生界面。可以在 [App Store](https://apps.apple.com/app/id6834421053) 免费下载，也可以用这个仓库自己编译。

新版本会先发到 [TestFlight](https://testflight.apple.com/join/2aYWyeST)，再上 App Store。

## 功能

- mpv 能播的都能播：mkv、mp4、webm、rmvb 等，HEVC / AV1 硬件解码，HDR 输出，ASS 字幕。
- 本地文件（导入，或在"文件" App 里原地打开）、SMB 和 WebDAV 服务器，以及 http / https / ftp / rtsp / rtmp 地址。
- 触控手势就是普通的 mpv 按键绑定（`input.conf` 里的 `GESTURE_*`）；另有一个面板调字幕、音频、画面和播放。
- mpv hook 格式的 GLSL 画面着色器：自带 CRT、VHS 和掌机三种效果，也可以自己加（Anime4K、FSRCNNX 之类），以及 `.cube` 色彩查找表。
- 支持 iPhone 和 iPad；折叠屏设备半折时切换为分屏布局。
- `mpv.conf`、`input.conf`、字体和 Lua 脚本放在"文件" App 里本应用文件夹下的 `mpv/` 中，结构与 `~/.config/mpv` 相同。设置界面改的也是这些文件。
- 按文件记住播放进度、文件夹内连续播放、缩略图、后台音频。

## 编译

需要：带 iOS 27.1 SDK 的 Xcode（应用本身支持 iOS 18 及以上）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)，以及一台真机（项目没有配置模拟器运行）。

```sh
xcodegen generate
xcodebuild -project Yoru.xcodeproj -scheme Yoru -configuration Debug \
  -destination generic/platform=iOS -allowProvisioningUpdates build
```

编译前先在 `project.yml` 里改成你自己的 `DEVELOPMENT_TEAM` 和 bundle identifier。

单元测试覆盖不需要真机的逻辑（配置文件读写、字幕选择、进度文件、WebDAV 解析、下载规划），在模拟器里运行：

```sh
xcodebuild test -project Yoru.xcodeproj -scheme Yoru \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)'
```

libmpv 来自 [MPVKit 的一个 fork](https://github.com/HankunYu/MPVKit/tree/yoru)：在 iOS 上启用了 LuaJIT，并带两个小的 libmpv 补丁（一个由宿主控制尺寸的 surface-size 选项，以及 `GESTURE_*` 按键名）。使用的是 GPL 构建。

## 目录结构

- `App/` — 应用本体。`MPVCore` 封装 libmpv，`Player` 是播放界面，`Browser` 是文件和服务器浏览，`Network` 是 SMB 和 WebDAV，`Media` 是缩略图和进度文件，`Config` 负责读写配置文件，`Settings` 是设置界面。
- `Docs/Design.md` — 设计笔记：做过的决定、在真机上验证过什么，以及为什么这样做。
- `Screenshots/` — 拍 App Store 截图用的 UI 测试。
- `Vendor/CSMB2` — libsmb2，作为本地 Swift 包。
- `Design/` — 图标草稿。

## 协议

YORU 是自由软件，以 GNU 通用公共许可证第 3 版或（由你选择）任何更新版本授权，见 [LICENSE](LICENSE)。它链接的库（GPL 构建的 mpv 和 FFmpeg，以及 GPLv3 或更新版本的 libsmbclient）使任何编译出来的应用同样是 GPLv3 作品。`Vendor/CSMB2` 里的 libsmb2 以 LGPL 2.1 授权。

隐私政策见 [PRIVACY.md](PRIVACY.md)。

## 第三方

mpv、FFmpeg 和 libsmbclient（通过 MPVKit），libsmb2，libass、libplacebo、MoltenVK 和 LuaJIT。内置字幕字体为 Noto Sans CJK SC（SIL Open Font License）。
