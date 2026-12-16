# MacSuite

**All-in-one modular macOS Apple Silicon menu bar suite — built-in zero-lag Korean/English IME (TailIME), standalone Menu Bar AI Token & Quota Bar, keyword-driven AI Playlist DJ with optional local voice engines, Classic Audio Deck local MP3/FLAC player with 20-band FFT spectrum & 10-band EQ, multi-protocol Cloud & Network Drive Mount (SMB, SFTP, WebDAV, S3/R2, Google Drive), built-in Archive Manager & Finder right-click menu (with Korean CP949 ZIP repair), wireless Tailscale Extended Secondary Monitor, offline 3D Sky Observatory Live Wallpaper & Screen Saver, hybrid global keyboard shortcuts & companion rules, mouse button & side-wheel mapper, 18-action Window Manager, interactive visual PDF Page Editor, Chapter Split & layout-preserving Document Converter (HWP/HWPX, Office, PDF, Markdown), 3D Worldwide Radio Globe, per-monitor Display HiDPI/Hz/Rotation & Headless Virtual Display, Temporary File Share with chunked resumable downloads, offline QR Code Generator, Touch ID / Password App Lock, On-Device Voice Dictation, Presentation Tools, SMC Battery Charge Limit, Apple Music Blocker, notch-aware Menu Bar Organizer, Bluetooth Audio & Mic Lock, and Notch Bar — all in one install-only-what-you-use modular hub. Zero telemetry. No subscriptions.**

**English** | [한국어 (Korean Guide)](README.ko.md)

[![Platform](https://img.shields.io/badge/macOS%2014%2B-Apple%20Silicon%20arm64-black)](https://github.com/wmyung/macsuite/releases/latest)
[![Runtime](https://img.shields.io/badge/runtime-native%20Swift%20%2F%20AppKit-orange)](#build-from-source)
[![Privacy](https://img.shields.io/badge/telemetry-zero-brightgreen)](docs/PRIVACY.md)
[![License: GPL v3+](https://img.shields.io/badge/License-GPLv3%2B-yellow.svg)](./LICENSE)
[![Latest Release](https://img.shields.io/badge/Release-Latest-0071e3)](https://github.com/wmyung/macsuite/releases/latest)

---

Setting up a productive Mac often means juggling a dozen separate menu bar utilities — each adding its own icon, background daemon, permission prompts, and memory footprint.

**MacSuite** consolidates those everyday workflows into **one native Apple Silicon Swift/AppKit app** with a modular **Settings › Features** catalog. Enable only the modules you want — disabled modules load zero background services and zero memory, feature cards note approximate active RAM usage where relevant, and idle AI voice workers & thumbnail caches automatically release RAM when unused, on sleep, or under memory pressure.

---

## Direct Download

Apple Silicon (`arm64`) · macOS 14 Sonoma or newer · 15 languages supported

Download the latest `.dmg` installer, portable `.zip`, and `SHA256SUMS.txt` from **[GitHub Releases (Latest)](https://github.com/wmyung/macsuite/releases/latest)**.

### 3-Step Install & In-Place Updates
1. Download the latest `MacSuite-*.dmg` from [Releases](https://github.com/wmyung/macsuite/releases/latest), open it, and drag **`MacSuite.app`** into **`/Applications`**.
2. Open **MacSuite** from Applications (runs cleanly in the menu bar with zero Dock clutter).
3. Use the built-in **Update** button in the Menu Panel footer to update in place while preserving your settings, TailIME identity, and macOS permissions.

> **Note on locally signed open-source builds:**
> Release binaries are signed with a local open-source certificate (`MacSuite Local Signing`) and are not Apple-notarized. If macOS Gatekeeper warns on first launch, right-click **`MacSuite.app` → Open** or remove the quarantine attribute once:
> ```bash
> xattr -dr com.apple.quarantine /Applications/MacSuite.app
> ```
> Prefer to compile yourself? See [Build from Source](#build-from-source) — no full Xcode.app required.

---

## Modular Capabilities Overview

| Capability Pillar | How MacSuite Runs It |
|---|---|
| **Menu Bar AI Token & Quota Bar** | **Standalone (works with or without Notch Bar)**: live session (5h) & weekly (7d) quota gauge bars with percentages, Light/Dark auto-contrast, multi-profile tracking, and diagnostic dropdown popover |
| **Visual PDF Editor, Chapter Split & Layout-Preserving Converter** | **Interactive thumbnail grid** (drag reorder, rotate, duplicate, delete, multi-PDF & document drag-drop insertion, 40-step Undo/Redo), **TOC/bookmark Chapter Split**, merge/split/PDF↔images, and print-exact document conversion across **HWP/HWPX, DOCX/PPTX/XLSX/ODT, PDF, RTF, HTML, Markdown, CSV/JSON/PLIST** using optional on-demand local engines (`rhwp`, `LibreOffice`, `Pandoc`, `pdf2docx`) |
| **Archive Manager & Finder Right-Click Menu** | Finder right-click Smart Extract, Extract Here, Preview, Quick ZIP, Password-Protected Compress, Copy Absolute Path, Temporary File Share, Quick Convert, and optional top-level menu flattening — supporting ZIP/7Z/TAR.GZ/XZ/ZST/BZ2 with Korean **CP949** ZIP filename repair and Zip-Slip/zip-bomb protection |
| **Cloud & Network Drive Mount** | Mount **SMB**, **SFTP**, **WebDAV**, **S3 / Cloudflare R2**, and **Google Drive** as native local folders in Finder via macOS native NFS / SMB (`rclone nfsmount`, zero kernel extensions, zero `sudo`) with Keychain-protected config and VFS cache options |
| **Temporary File Share & Resumable Downloader** | Drop any file or folder to share via **Cloudflare Quick Tunnel**, **Local Wi-Fi/LAN HTTP**, or **Tailscale Funnel/Serve** (15m to Unlimited), with strong `ETag`/`If-Range` multi-connection chunked resumable downloads + offline **QR Code Generator** |
| **Built-in TailIME & Remote Mac Action Bridge** | Zero-lag native Korean/English switching (`Right ⌘`, `Caps Lock`, `Right ⌥`, custom triggers), per-app auto-switch & memory, `가`/`A` caret indicator, encrypted Tailscale Mac ↔ Mac/Windows remote IME sync, and Remote Mac Action Bridge |
| **Keyboard Shortcuts, Toggles & Companion Rules** | Hybrid Carbon + background `CGEventTap` shortcuts with conflict detection, 1-click toggles (Home/End, Korean `₩→\``, `Shift+Backspace→⌦`), per-keyboard HID remapping, and read-only companion rule import/export (coexists cleanly with `Karabiner-Elements`) |
| **Mouse Button & Side-Wheel Mapper** | Unified 2-step UI for Middle Click, extra buttons, and side wheel → 18-action Window Layout, hold-drag Window Move/Resize, Spaces drag, continuous thumb-wheel zoom, and split trackpad/mouse scroll direction (coexists cleanly with `Logi Options+`) |
| **18-Action Window Manager** | Halves, quarters, thirds, sixths, Maximize, Maximize Height, Almost Maximize, Make Smaller/Larger, Center, Restore, multi-display moves, edge drag-snapping, 1-click standard preset, and read-only `.plist`/`.json` external shortcut import |
| **Display HiDPI, Hz, Rotation, Virtual Display & HiDPI Mirroring** | Per-monitor HiDPI/native resolution, refresh rate, `0°/90°/180°/270°` rotation + shortcuts, **Headless Virtual Display** (no hardware dummy plug), **1-click External Monitor HiDPI Mirroring** (2× HiDPI scaling for 1080p/QHD/ultrawide monitors with 100%–50% scale chips & Sleep/Wake safe disconnect-reconnect), and **Tailscale Extended Secondary Monitor** for iPad/iPhone/Mac/Windows via browser/PWA — all guarded by a **15-second auto-revert** HUD |
| **SMC Battery Charge Limit** | Privileged `SMAppService` LaunchDaemon with 50–95% cap, MagSafe LED sync, hysteresis, SMC Heat Protection, daily scheduled 100% Top-Up, and 4-stage calibration |
| **Menu Bar Organizer** | Normal mode (zero permissions) + Enhanced floating popup bar + notch icon spacing presets + display-topology auto-rules |
| **3D Sky Observatory & Space Photo Wallpaper / Screen Saver** | Offline 3D WebGL astronomy engine (Ground Sky, Celestial Sphere, Live Earth, Auto Cycle) with synced camera/zoom across preview, wallpaper, lock/screen saver + curated public-domain/open-license NASA & ESA space photos |
| **Classic Audio Deck & 3D World Radio Globe** | Brushed-metal local MP3/FLAC/M4A/WAV deck with 20-band `vDSP` FFT spectrum, 10-band graphic EQ + 12 presets, M3U/M3U8 playlists, floating Windowshade mode, plus an orthographic Natural Earth 3D globe querying the public Radio Browser directory |
| **AI Playlist DJ & Media Downloader** | Keyword-driven local playlist curation with optional on-device Voice DJ (`Supertonic` / `OmniVoice`) and optional `yt-dlp` CLI wrapper for user-authorized video/audio/playlist saving (see [Compliance Notice](#third-party-licenses-optional-engines--service-compliance)) |
| **App Lock, Voice Dictation & Presentation Tools** | **Touch ID / Password App Lock** with instant blur shield, **On-Device Voice Dictation** with optional local polishing, and **Presentation Tools** (live screen drawing, cursor spotlight, inactive window focus dim) |
| **Bluetooth Audio & Mic Lock, Music Blocker & Daily Utilities** | Universal Bluetooth earphones/headphones quick connect & automatic Mac Mic Lock, Always-Block Apple Music/iTunes launch guard, Per-App Volume Mixer, System Monitors, SMC Fan Control, Window Switcher, Dock Previews, Clipboard History, Text Snippets, File Shelf, Screenshot/OCR/Screen Recorder/GIF, Command Bar, Radial Menu, Scratchpad, Cleaner, App Uninstaller, Homebrew, Keep Awake, and **Notch Bar** |

---

## Comparison with Running Many Separate Utilities

| Metric | **MacSuite** | Running 10–15 Separate Utilities |
|---|---|---|
| **Price & license** | **Free, GNU GPL-3.0-or-later** | Multiple separate licenses & subscriptions |
| **Menu bar footprint** | **Unified panel + optional AI Token Bar** | Many icons crowded behind the display notch |
| **Unused & idle RAM overhead** | **Zero when disabled + auto-reclaims idle workers & caches** | Multiple always-resident background processes |
| **Keyboard ↔ Mouse ↔ Window integration** | **Shared native action engine** | Fragile multi-app shortcut chains |
| **Crash & uninstall cleanup** | **Kernel-pipe HID guards + `flock` + bundle-deletion watchdog** | Orphaned key remaps or lingering background daemons |
| **Telemetry / account lock-in** | **None (local-first, zero telemetry)** | Varies by vendor |

---

## Build from Source

Requires an Apple Silicon (`arm64`) Mac running macOS 14+ and **Xcode Command Line Tools** (`xcode-select --install`) — no full Xcode.app needed.

```bash
git clone https://github.com/wmyung/macsuite.git
cd macsuite

./build.sh --install          # Build release, sign locally, and install to /Applications/MacSuite.app
./Tools/make-dmg.sh           # Package styled DMG installer into dist/
./build.sh --dev --install    # Build isolated MacSuite (Developer).app (com.wmyung.macsuite.dev)
./build.sh --test             # Run full automated test suite
```

---

## Permissions, Privacy & Uninstall

- **Privacy**: Local-first with zero telemetry, no accounts, and no analytics. Only optional user-initiated features (such as release update checks, World Radio directory/streams, optional media/AI queries, or Homebrew checks) make outbound network requests. See [docs/PRIVACY.md](docs/PRIVACY.md), [docs/PERMISSIONS.md](docs/PERMISSIONS.md), and [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).
- **Clean Uninstall**: Use **Settings › Advanced › Uninstall** inside MacSuite, or run `./Tools/uninstall.sh`. This restores battery charging, fan control, keyboard HID remappings, mouse HID++ diversion, temporary share/mount states, and menu bar spacing, unregisters `SMAppService` LaunchDaemons, resets TCC grants, and cleans preferences.

---

## Related Projects

- **[wmyung/tailime](https://github.com/wmyung/tailime)** — Standalone cross-platform Korean/English switcher for macOS & Windows (MIT). MacSuite embeds TailIME natively for macOS; install standalone `TailIME` on Windows peers for Mac ↔ Windows Tailscale IME sync.
- **[wmyung/memento](https://github.com/wmyung/memento)** — Lightweight local-first AI agent memory system (SQLite fact store + Git/Markdown wiki + keyword bridge).

---

## Third-Party Licenses, Optional Engines & Service Compliance

MacSuite is free software licensed under **[GNU GPL v3 or later](LICENSE)** and comes with **NO WARRANTY**.

- **Bundled Third-Party Code & Open Datasets**: See [NOTICE](NOTICE) and [Resources/SkyObservatory/ATTRIBUTION.txt](Resources/SkyObservatory/ATTRIBUTION.txt) for complete attribution (`vorssaint/vorssaint-utils` GPL-3.0-or-later, `wmyung/tailime` MIT, `cgif` MIT, `world-atlas` / Natural Earth ISC, `Three.js` MIT, Yale BSC/IAU, Stellarium, GeoNames CC BY 4.0, NASA Public Domain & ESA CC BY 4.0 / CC BY-SA 3.0 IGO).
- **Optional User-Installed External Engines (Not Bundled)**: External command-line tools and local AI models (`rhwp` MIT, `LibreOffice` MPL-2.0, `Pandoc` GPL-2.0+, `pdf2docx` MIT / `PyMuPDF` AGPL-3.0, `rclone` MIT, `yt-dlp` The Unlicense, `FFmpeg`, `cloudflared` Apache-2.0, `Supertonic` BigScience Open RAIL-M, `OmniVoice` Apache-2.0 / `mlx-audio` MIT) are NOT bundled or redistributed by MacSuite. If installed by the user, they are downloaded directly from upstream and executed as separate local processes under their own licenses.
- **Trademarks & Non-Affiliation**: See [TRADEMARKS.md](TRADEMARKS.md). MacSuite is an independent open-source project and is not affiliated with or endorsed by any third-party vendor or upstream project mentioned for factual technical interoperability.
- **Copyright & Platform Terms Responsibility**: Media playback, download, recording, transcription, and voice synthesis features are general-purpose local tools intended only for public-domain material or content you own or have permission to access or save. Users are solely responsible for complying with applicable copyright laws, consent requirements, and third-party platform terms of service.
