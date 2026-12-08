# MacSuite

**All-in-one modular macOS Apple Silicon menu bar suite — built-in zero-lag Korean/English IME (TailIME, works even without Karabiner), standalone AI Token & Quota Bar (Claude/Codex/Cursor/OpenCode/Copilot), keyword-driven AI YouTube Playlist Player (Apple On-Device AI / Codex / Claude / Ollama / YouTube), MacAmp classic Winamp-homage MP3/FLAC player with 20-band FFT spectrum & 10-band EQ, RaiDrive-style multi-account Google Drive local mount (`rclone nfsmount`, zero macFUSE), built-in Archive Manager & Finder right-click compression/extraction (Bandizip/Keka replacement with Korean CP949 ZIP repair), wireless Tailscale Extended Secondary Monitor (iPad/iPhone/Mac/Windows Sidecar), offline 3D Sky Observatory Live Wallpaper & Screen Saver, hybrid global keyboard shortcuts & Karabiner-Elements companion toggle rules, simplified standard mouse button & side-wheel mapper (coexists cleanly with Logi Options+), 18-action Rectangle-compatible window manager, interactive visual PDF page editor & universal file converter (including pure-Swift HWP/HWPX), interactive 3D Worldwide Radio Globe, per-monitor Display HiDPI/Hz/Rotation & Headless Virtual Display, Cloudflare Quick Tunnel & Tailscale temporary file sharing with chunked resumable downloads, offline QR Code Generator, full-playlist YouTube downloader, SMC battery charge limit, Apple Music blocker, notch-aware menu bar organizer, universal Bluetooth earphones & mic lock, and 97 install-only-what-you-use modules. Zero telemetry. No subscriptions.**

**English** | [한국어 (Korean Guide)](README.ko.md)

[![Platform](https://img.shields.io/badge/macOS%2014%2B-Apple%20Silicon%20arm64-black)](https://github.com/wmyung/macsuite/releases/latest)
[![Runtime](https://img.shields.io/badge/runtime-native%20Swift%20%2F%20AppKit-orange)](#build-from-source)
[![Modules](https://img.shields.io/badge/modular%20hub-97%20tools-blue)](#key-modules-in-detail)
[![Privacy](https://img.shields.io/badge/telemetry-zero-brightgreen)](docs/PRIVACY.md)
[![License: GPL v3+](https://img.shields.io/badge/License-GPLv3%2B-yellow.svg)](./LICENSE)
[![Download](https://img.shields.io/badge/Release-v1.10.0-0071e3)](https://github.com/wmyung/macsuite/releases/tag/v1.10.0)

---

Setting up a productive Mac usually means installing 10 to 15 separate menu bar apps — `Rectangle`, `CodexBar`, `AlDente`, `Bartender`/`Ice`, `BetterDisplay`, `AirBuddy`, `noTunes`, `AltTab`, `Maccy`, `Dropover`, `Stats`, `AppCleaner`, `TailIME`, a PDF page tool, and a YouTube downloader — while staying cleanly out of the way of driver-level tools like `Karabiner-Elements` and `Logi Options+`.

**MacSuite** consolidates all of them into **one native Apple Silicon Swift/AppKit app** with a modular **Settings › Features** catalog. Enable only the modules you want — uninstalled modules load zero background services and zero memory, feature descriptions note approximate active RAM usage where relevant, and idle AI voice workers & thumbnail caches automatically release RAM when unused, on sleep, or under memory pressure.

---

## Direct Download (`v1.10.0`)

Apple Silicon (`arm64`) · macOS 14 Sonoma or newer · 15 languages supported

| Package | Direct Download | Size | SHA-256 |
|---|---|---|---|
| **Disk Image (Recommended)** | **[MacSuite-1.10.0.dmg](https://github.com/wmyung/macsuite/releases/download/v1.10.0/MacSuite-1.10.0.dmg)** | `33.3 MB` | `3882a4fe1e52c5ed3e9f17c8b907c568cd3cc614e155a00dff6637c20f0cff30` |
| **Portable Archive** | **[MacSuite-1.10.0-arm64.zip](https://github.com/wmyung/macsuite/releases/download/v1.10.0/MacSuite-1.10.0-arm64.zip)** | `33.2 MB` | `ebb74c68d491e0dd54134370e7aab8fad6b0bca3db99376e578926c01ad4cf15` |
| **Checksums** | **[SHA256SUMS.txt](https://github.com/wmyung/macsuite/releases/download/v1.10.0/SHA256SUMS.txt)** | `178 B` | [Release v1.10.0 Notes](https://github.com/wmyung/macsuite/releases/tag/v1.10.0) |

### 3-Step Install & In-Place Updates
1. Download **[MacSuite-1.10.0.dmg](https://github.com/wmyung/macsuite/releases/download/v1.10.0/MacSuite-1.10.0.dmg)**, open it, and drag **`MacSuite.app`** into **`/Applications`**.
2. Open **MacSuite** from Applications (runs cleanly in the menu bar with zero Dock clutter).
3. Use the built-in **Update** button in the Menu Panel footer to update in place while preserving your settings, TailIME identity, and macOS permissions.

> **Note on locally signed open-source builds:**
> Release binaries are signed with a local open-source certificate (`MacSuite Local Signing`) and are not Apple-notarized yet. If macOS Gatekeeper warns on first launch, right-click **`MacSuite.app` → Open** or remove the quarantine attribute once:
> ```bash
> xattr -dr com.apple.quarantine /Applications/MacSuite.app
> ```
> Prefer to compile yourself? See [Build from Source](#build-from-source) — no full Xcode.app required.

---

## What Apps Can MacSuite Replace?

| Capability Pillar | Apps It Replaces | How MacSuite Runs It (and Honest Scope) |
|---|---|---|
| **Menu Bar AI Token & Quota Bar** | `CodexBar`, `ClaudeBar` | **Standalone without Dynamic Island**: live Claude + default/profile Codex polling, dual session (5h) & weekly (7d) color gauge bars with percentages, Light/Dark auto-contrast, and diagnostic dropdown popover |
| **AI YouTube Playlist DJ (Dual-Engine Voice)** | Web AI radio / music playlist makers | Keyword-driven YouTube music player & optional on-device Voice DJ (**Supertonic-3** CPU engine with **30 curated radio/storytelling/taste voice styles + standalone `.json` export** / **OmniVoice 0.6B** MLX instant local voice cloning, **custom DJ hosting style prompt + 6 example chips**, neutral `DJ 1`/`DJ 2` slots, and listener story postcards) using **Codex CLI / Claude Code CLI / Apple On-Device AI / Ollama / keyless InnerTube search** |
| **Keyboard Shortcuts, Toggles & Karabiner Companion** | Global shortcut launchers *(+ complements `Karabiner-Elements`)* | Hybrid Carbon `RegisterEventHotKey` + background `CGEventTap` shortcuts with per-rule conflict detection, immediate 1-click toggles (Home/End, Korean `₩→\``, `Shift+Backspace→⌦`), **standalone Korean/English key switching without Karabiner (`Right ⌘`, `Caps Lock`, `Right ⌥`)**, plus clean **Karabiner-Elements Companion** popular toggle rule export (`macsuite-popular-toggles.json` + native `karabiner://` import, never editing `karabiner.json`) |
| **Simplified Mouse Button & Side-Wheel Mapper** | Standard button utilities *(coexists cleanly with `Logi Options+`)* | Unified 2-step UI for Middle Click, Back/Forward/extra buttons, and side wheel → **18-action Window Layout**, **hold-button drag Window Move/Resize**, **Spaces drag**, **continuous thumb-wheel document/web zoom**, and optional per-app picker — never fighting `Logi Options+` over vendor firmware |
| **18-Action Window Manager** | `Rectangle`, `Magnet`, `Moom` | All 18 Rectangle actions (`Maximize Height`, `Make Smaller`, `Make Larger`, `Almost Maximize`, `Restore`, halves/quarters/thirds/sixths/displays), 1-click Rectangle preset, read-only `com.knollsoft.Rectangle.plist` importer, and edge drag-snapping |
| **Visual PDF Page Editor & Universal File Converter (+ HWP/HWPX)** | `PDFgear`, `Smallpdf`, `iLovePDF`, `Permute`, HWP viewers | **Interactive thumbnail grid** with drag-and-drop reorder, rotate, duplicate, delete, multi-PDF insertion, and 40-step Undo/Redo; plus merge/split/PDF↔images and local batch conversion across **HWP v5 / HWPX** (pure Swift → PDF/DOCX/RTF/HTML/TXT/MD, plus LibreOffice fallback for legacy HWP97), images, DOCX/RTF/HTML/MD/PDF, CSV/JSON/TSV/PLIST, and `ffmpeg` media |
| **3D Sky Observatory & NASA Space Photo Wallpaper / Screen Saver** | Live wallpaper / planetarium / NASA photo apps | Offline 3D WebGL astronomy engine (**Ground Sky**, **Celestial Sphere**, **Live Earth**, **Auto Cycle**) with **persisted 3D camera & zoom sync** across preview, wallpaper, screen saver, and static snapshots + **68 curated NASA / James Webb / Hubble random space photos** (native AppKit crossfade & Ken Burns slideshow, bounded 150 MB cache, offline fallback) |
| **Worldwide 3D Radio Globe** | `Radio Garden`, web radio apps | Horizon-clamped Natural Earth 3D globe with atmospheric glow, smooth `0.75x–40x` scroll/pinch/double-click zoom, momentum drag, **non-destructive spin** (browse without interrupting music), Korean/English search, favorites, sleep timer |
| **Temporary File Share (Cloudflare · Tailscale · LAN) & Resumable Downloader** | `browser-file-delivery`, file-drop sites, download managers, QR web tools | Dedicated **Settings › Files › Temporary File Share (Cloudflare · Tailscale)** (public **Cloudflare Quick Tunnel** with ZERO Tailscale required, local **Wi-Fi/LAN HTTP**, Tailscale Funnel/Serve up to **Unlimited**) + strong `ETag`/`If-Range` **multi-connection chunked resumable downloads** (both zero-install browser File System Access API & native MacSuite downloader) + 100% offline **QR Code Generator** |
| **Cloud Drive Mount (Multi-Account Google Drive)** | `RaiDrive`, `Mountain Duck`, `CloudMounter` | Mount multiple Google Drive accounts as native local folders in Finder (`~/CloudDrives`) via macOS native NFS (`rclone nfsmount`, zero macFUSE kext, zero `sudo`) with Keychain-encrypted `0600` config, VFS cache modes, read-only/Shared Drive options, and live quota bars |
| **MacAmp Classic MP3 Player (Winamp Homage)** | `Winamp`, `Audacious`, local MP3/FLAC players | Retro brushed-metal desktop MP3/FLAC/M4A/WAV player with live 20-band Accelerate `vDSP` FFT spectrum visualizer + peak hold, working 10-band graphic EQ + 12 presets, M3U/M3U8 playlists, Now Playing integration, and a detachable always-on-top floating window with Windowshade mode |
| **Archive Manager & Finder Right-Click Compression** | `Bandizip`, `Keka`, `The Unarchiver` | Finder right-click Smart Extract, Extract Here, Preview, Quick ZIP, Password-Protected Compress, plus built-in Archive Manager supporting ZIP/7Z/TAR.GZ/XZ/ZST/BZ2, Windows Korean **CP949** ZIP filename repair, isolated PTY password handling, and Zip-Slip/zip-bomb protection |
| **Tailscale Extended Secondary Monitor** | `Duet Display`, `Luna Display`, `Sidecar` (cross-platform) | Turns any Tailscale-connected iPad, iPhone, MacBook, or Windows PC into a real macOS extended secondary monitor with zero client install (browser/PWA + QR code + ScreenCaptureKit + Auto-Fit) |
| **YouTube Downloader (Full Playlists + Progress)** | `Downie`, `yt-dlp` GUI wrappers | Save MP4 video (Best/4K/1080p/720p/480p), audio (M4A/MP3/WAV), and **full YouTube playlists** into numbered subfolders with real-time `%`, speed, ETA, and overall playlist progress bars |
| **Built-in TailIME & Remote Mac Action Bridge** | `TailIME.app`, `gksdud`, `Input Source Pro` | Runs natively inside MacSuite by default — zero-lag direct TSM `keyDown` switch, per-app auto-switch & memory, `가`/`A` caret indicator, encrypted Tailscale Mac ↔ Mac/Windows remote IME sync, and **Tailscale Remote Mac Action Bridge** (forward Logi Options+ shortcuts like `⌃⌘←`/`⌃⌘→` or extra mouse buttons directly to snap/control windows on a remote Mac while focused in RustDesk / Screen Sharing / Jump Desktop) |
| **SMC Battery Charge Limit** | `AlDente Pro`, `battery` CLI | Privileged `SMAppService` LaunchDaemon with 50–95% cap, MagSafe LED sync, SMC **Heat Protection**, daily scheduled 100% Top-Up, and 4-stage calibration |
| **Menu Bar Organizer** | `Bartender`, `Ice`, `Hidden Bar` | Normal mode (zero permissions) + Enhanced floating popup bar + notch icon spacing presets + display-topology auto-rules |
| **Display HiDPI, Hz, Rotation & Headless Virtual Display** | `BetterDisplay` *(resolution/Hz/rotation/virtual screen)* | Instant HiDPI/native resolution, Hz, **per-monitor 0°/90°/180°/270° rotation + shortcuts**, and **built-in Headless Virtual Display (no HDMI dummy plug)** for RustDesk / Screen Sharing with 21:9/32:9 ultrawide, MacBook 16:10, 4K, HiDPI, and custom resolutions — all guarded by a floating **15-second auto-revert** HUD |
| **Bluetooth Earphones & Mic Lock** | `AirBuddy`, `ToothFairy` | Supports AirPods and standard Bluetooth audio (`Major Class 0x04`) earphones/headphones (Sony, Bose, Galaxy Buds, Beats, etc.) + automatic Mic Lock |
| **Apple Music Blocker** | `noTunes` | Always-Block mode terminates Apple Music / iTunes launches without Accessibility permission |
| **Window Switcher, Dock, Clipboard & Shelf** | `AltTab`, `DockDoor`, `Maccy`, `Dropover` | Thumbnail window switcher, Dock window previews, clipboard history & paste plain, text snippets, drag-and-drop file shelf |
| **Volume Mixer, Monitor, Fan, Cleaner & More** | `SoundSource`, `iStat Menus`/`Stats`, `Macs Fan Control`, `AppCleaner`, `Amphetamine`, `CleanShot X` *(basics)*, `Raycast` *(launcher + window tiling)*, `GlideNote`, `LinearMouse`, `Boring.Notch` | Per-app volume mixer, menu bar monitors, SMC fan curves, screenshot/OCR/screen recorder/GIF, **`⌥Space` Command Bar (apps + bilingual window tiling)**, **Notch Scratchpad with live checklist progress, quick-add to-dos & auto-sort**, **LinearMouse-style trackpad-natural + mouse-only wheel split**, **Tailscale + RustDesk Privacy Mode helper & safe `--restore-display`**, Cleaner, App Uninstaller, Homebrew, Keep Awake, Dynamic Island |

---

## Comparison with Running 10–15 Separate Apps

| Metric | **MacSuite (`v1.10.0`)** | Separate Paid / OSS Apps |
|---|---|---|
| **Price & license** | **Free, GNU GPL-3.0-or-later** | Multiple licenses & subscriptions |
| **Menu bar footprint** | **Unified panel + optional AI Token Bar** | 10+ icons hidden behind the notch |
| **Unused & idle RAM overhead** | **Zero when uninstalled + auto-reclaims idle AI workers & image/thumbnail caches** | Separate always-resident processes & caches |
| **Keyboard ↔ Mouse ↔ Window integration** | **Shared native action engine** (buttons invoke window layouts & drags directly) | Fragile 3-app shortcut chains |
| **Crash & uninstall cleanup** | **Kernel-pipe HID guards + exclusive `flock` + bundle-deletion watchdog** | Orphaned key remaps or lingering mounts |
| **Telemetry / account lock-in** | **None (local-first, zero telemetry)** | Varies by vendor |

---

## Key Modules in Detail

### 1. Menu Bar AI Token & Quota Bar (`Settings › Tools › AI Token Bar`) — *Upgraded in v1.3.0*
- Standalone `CodexBar` / `ClaudeBar`-inspired menu bar indicator that works **completely independently without Dynamic Island**.
- Tracks **Claude, Codex (default `~/.codex` + multi-profile), Cursor, OpenCode, and GitHub Copilot** from local session logs and live account quota windows.
- **4 menu bar display styles**: dual session (5h) + weekly (7d) color-coded gauge bars with percentages (`bars`), percentage summary (`percent`), daily tokens & estimated API cost (`tokens`), and highest-usage provider with reset countdown (`compact`), with dynamic Light/Dark contrast and auth diagnostics.
- Clicking the menu bar item opens a live popover with **Today / 7d / 30d** breakdowns, per-provider session & weekly bars, Codex profiles, top models, and active session indicators.

### 2. Visual Page-by-Page PDF Editor & Universal File Converter (+ HWP/HWPX) (`Settings › Tools › PDF & File Converter`) — *Expanded in v1.3.0*
- **Interactive Visual Page Editor (default tab)**: asynchronous thumbnail grid supporting drag-and-drop page reordering, left/right nudge, clockwise/counter-clockwise 90° rotation, duplicate, delete, reverse order, multi-select batch operations, multi-PDF page insertion, **40-step Undo/Redo**, and non-destructive export.
- **PDF Toolkit & Local File Converter (with live per-page/per-file progress)**: merge PDFs, split every N pages, extract/delete/rotate page ranges, PDF ↔ PNG/JPEG, **pure-Swift HWP v5 / HWPX → PDF, DOCX, RTF, HTML, TXT, Markdown (`.md`)** (plus LibreOffice fallback for legacy HWP 97), images (PNG/JPEG/HEIC/TIFF/BMP/PDF), documents (DOCX/RTF/HTML/Markdown/TXT ↔ PDF), structured data (CSV/TSV/JSON/PLIST), and optional `ffmpeg` media.

### 3. Temporary File Share Under Files (`Settings › Files › Temporary File Share`) — *Expanded in v1.3.0*
- Dedicated page directly under **Settings › Files** (and accessible from Tailscale Quick Panel). Drop any file or folder to generate a 128-bit random download link:
  - **Public via Cloudflare Quick Tunnel (Default, zero Tailscale required)**: anyone with a browser can download immediately over HTTPS (`trycloudflare.com`), with automatic `cloudflared` process cleanup and QUIC → HTTP/2 fallback.
  - **Local Wi-Fi / LAN HTTP**: direct transfer over the same network with zero external tunnel.
  - **Tailscale Funnel / Serve**: public or tailnet-only HTTPS with up to **Unlimited** duration, automatic Funnel enablement link detection, and 1-click Cloudflare fallback.
- **Extended duration presets**: `15m`, `1h`, `6h`, `24h`, **`3 days`, `7 days`, `30 days`, and `Unlimited (until manually stopped)`**, plus one-time download, local QR code (Copy / Save PNG), link-preview bot blocking, and clean teardown on quit/uninstall.

### 4. Worldwide 3D Radio Player (`Settings › Tools › World Radio`) — *Upgraded in v1.3.0*
- Interactive **3D Natural Earth orthographic globe** (`radio-geo-v1.json`) with horizon-clamped landmass fills, atmospheric glow, smooth `0.75x–40x` scroll/pinch/double-click zoom, momentum inertia, and **non-destructive spinning** (browse and preview cities under the reticle without interrupting the currently playing station).
- Search by Korean/English country names, cities, or genres; save favorites; jump to weighted random cities; set a **sleep timer (15/30/60 min)**; stream in the background via `AVPlayer` with live track metadata (coordinated with AI Playlist Player so audio never overlaps); and control playback directly from the **Menu Panel quick strip**.

### 5. Keyboard Shortcuts, 1-Click Toggles, Per-Keyboard HID Remapper & `.zip` Importer (`Settings › Tools › Keyboard Shortcuts & Remap`) — *Upgraded in v1.3.0*
- **Hybrid Carbon + Background `CGEventTap` Action Shortcuts**: bind apps (open/activate or toggle hide), folders, 18 window layouts, new Terminal/editor/Finder windows, media controls, or Korean/English switching with modifier-specificity ordering (`⌃⇧⌘W` before `⇧⌘W`), `optional: any` matching, wake/watchdog re-arm, and clean auto-repeat/`keyUp` suppression.
- **Popular 1-Click Karabiner Toggles & Built-in Recommended Preset**: toggle **Home / End (+ Shift)** line navigation (terminals auto-excluded), **Korean `₩ → backtick`**, **`Shift + Backspace → ⌦`**, **`\ → ⌦`**, **`Fn ↔ Left ⌘`**, **`Right ⌘ → Korean/English`**, and **Caps Lock quick role** (`Default / Escape / Control / Korean/English`), or apply the built-in productivity preset in one click.
- **Per-Keyboard Physical HID Remapping**: Global defaults + per-keyboard overrides (including identity rules to cancel a global remap on a specific keyboard) for `Fn / Globe (0xFF00000003)`, L/R Command/Option/Control/Shift, Caps Lock, `\ → ⌦`, and F13–F20 — with hotplug/sleep-wake re-apply, automatic pause when Karabiner-Elements runs, transactional undo persistence, cross-process `flock` serialization, and kernel-pipe crash/uninstall restoration. *(Note: `Fn / Globe` HID behavior can vary by physical keyboard hardware and macOS version; verify on your target keyboard with Karabiner stopped.)*
- **Read-Only `karabiner.json` & `.zip` Backup Importer**: imports rules directly from `.json` or Karabiner `.zip` backups in memory (zero disk writes, zero shell execution, never edits your original file).

### 6. Universal Mouse & Bluetooth Controller Mapper (`Settings › Windows & Controls › Mouse`) — *Expanded in v1.2.0*
- **Any Mouse or Bluetooth Controller**: map Middle Click (button 2), buttons 3–31, side/thumb wheel, generic Bluetooth/USB HID controllers/remotes/gamepads (all buttons 1–32 + Consumer controls), and **user-space Logitech HID++ 2.0 (`0x1B04`)** controls (e.g., MX Master 3S Top `0x00C4` and Thumb `0x00C3`) over Logi Bolt/Unifying/USB receivers (with BLE `0x11` long-report support, sleep/wake & `0x41` reconnect re-diversion, automatic pause when Logi Options+ runs, and synchronous restore on quit/uninstall). *(Note: macOS restricts user-space `0xFF00` HID++ access on some direct Bluetooth connections; standard buttons 2/3/4 and thumb-wheel zoom still work over Bluetooth.)*
- **Direct Window Control from Mouse Buttons**: assign any of the 18 Window Layouts directly (no keyboard shortcut workaround), or bind **Hold + Drag Move / Resize Window** (under pointer or frontmost, with edge snapping and `Esc` cancel).
- **Continuous Thumb-Wheel / Horizontal-Wheel Document & Web Zoom**: smooth per-app zoom (native macOS pinch magnification for Preview/Photos/Maps/Figma/Freeform; `⌘+`/`⌘-` for browsers, Office, editors, and terminals) with direction invert, sensitivity, and rate cap.

### 7. Complete 18-Action Rectangle-Compatible Window Management (`Settings › Windows & Controls › Window Layout`) — *Expanded in v1.2.0*
- Adds **`Maximize Height`**, **`Make Smaller`**, and **`Make Larger`** alongside halves, quarters, thirds, sixths, Maximize, Almost Maximize, Center, Restore, and multi-display moves.
- Includes configurable resize step points & Almost-Maximize margin, a **1-click Rectangle 18-action preset**, and a **read-only `com.knollsoft.Rectangle.plist` / JSON preview importer** merging `alternateDefaultShortcuts`, user overrides, explicit `{}` unassigned actions, and Backspace vs Forward Delete keyCodes.

### 8. AI YouTube Playlist DJ (`Settings › Tools › AI YouTube Playlist DJ`) — *Upgraded in v1.5.6*
- Type any mood, genre, or activity keyword (or click a mood chip) for 2-stage parallel curation (`10 / 15 / 20 / 30 / 50` tracks + **"Add 10 more"** continuation) and direct keyless YouTube InnerTube precision matching (match-gated scoring, Topic/Official ranking, fallback video IDs, resolve cache, and recent-play history).
- **Optional Dual-Engine Local Voice DJ (1-click isolated Install / Remove)**: turn on **Supertonic-3** (~400 MB ONNX Runtime, CPU-fast, **30 categorized voice styles** across Radio DJ / Storytelling & Healing / Listener Favorites / Originals `F1`–`M5`, 6 one-click two-host duo pairings, **standalone 30-style `.json` exporter**, and custom style JSON import) or **OmniVoice 0.6B** (Apple Silicon native MLX GPU, instant cloning from user-supplied local 5–30s `.wav`/`.m4a`/`.mp3` samples with per-asset consent attestation and 1-click deletion) for neutral `DJ 1` / `DJ 2` opening intros, track-to-track commentary, and **Listener Story Postcards** (with immediate `109` / `988` crisis safety bypass).
- **Selectable curation engine**: **Auto**, **Codex CLI**, **Claude Code CLI**, **weak-linked macOS 26 Apple On-Device AI (`FoundationModels`)**, **local Ollama (`127.0.0.1:11434`)**, or **keyless YouTube search** — coordinated cleanly with World Radio so audio never overlaps.

### 9. Offline QR Code Generator (`Settings › Files › QR Code Generator`) & Per-Monitor Display Rotation — *New in v1.3.0*
- **Offline QR Code Generator**: converts any link or text into a crisp `512 / 1024 / 2048 px` QR code locally via `CoreImage` (`L/M/Q/H` error correction, optional bottom label, Copy Image, Save PNG, recent history).
- **Per-Monitor Display Rotation (`0°/90°/180°/270°`) & Per-Monitor Global Shortcuts**: rotate any supported monitor via `MonitorPanel.framework` verified by `CGDisplayRotation`, bind per-monitor Carbon global shortcuts, with a floating confirmation HUD centered on the rotated screen, 15-second auto-revert, and launch crash recovery.

### 10. Built-in TailIME, SMC Battery Limit, Menu Bar Organizer, Bluetooth Earphones, Music Blocker, YouTube Full-Playlist Downloader & 94-Module Hub
- **TailIME**: built-in zero-lag Korean/English switching, per-app auto-switch & memory, `가`/`A` caret indicator, and encrypted Tailscale remote IME sync (`Curve25519` + `HMAC-SHA256`, 6-digit SAS pairing).
- **SMC Battery Charge Limit**: privileged `SMAppService` daemon with 50–95% cap, hysteresis, MagSafe LED sync, SMC Heat Protection, daily 100% Top-Up, and 4-stage calibration.
- **Menu Bar Organizer**: Normal mode (zero permissions), Enhanced floating popup bar, notch icon spacing presets, and display-topology auto-rules.
- **Universal Bluetooth Earphones & Mic Lock**: AirPods + Sony/Bose/Galaxy Buds/Beats quick connect/disconnect and automatic Mic Lock.
- **Apple Music Blocker (`noTunes`)**: Always-Block without Accessibility permission.
- **YouTube Downloader**: MP4 video, M4A/MP3/WAV audio, and **full YouTube playlists** into numbered subfolders with real-time `%`, speed, ETA, and overall playlist progress bars, backed by SHA-256-verified `yt-dlp_macos`.
- **94-Module Hub & Clean Recovery**: Volume Mixer, System Monitor, SMC Fan Control, Window Switcher, Dock Previews, Clipboard History, Text Snippets, File Shelf, Screenshot/OCR/Screen Recorder, Command Bar, Radial Menu, Cleaner, App Uninstaller, Homebrew, Keep Awake, Dynamic Island — all independently toggleable, with airtight crash/deletion/uninstall restoration.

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

- **Privacy**: Local-first with zero telemetry, no accounts, and no analytics (only optional user-facing features such as app update checks, World Radio directory/streams, lyrics lookup, or Homebrew queries make outbound network requests). See [docs/PRIVACY.md](docs/PRIVACY.md), [docs/PERMISSIONS.md](docs/PERMISSIONS.md), and [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).
- **Clean Uninstall**: Use **Settings › Advanced › Uninstall** inside MacSuite, or run `./Tools/uninstall.sh`. This restores battery charging, fan control, keyboard HID remappings, Logitech HID++ diversion, Tailscale share mounts, and menu bar spacing, unregisters `SMAppService` LaunchDaemons, resets TCC grants, and cleans preferences.

---

## Related Projects

- **[wmyung/tailime](https://github.com/wmyung/tailime)** — Standalone cross-platform Korean/English switcher for macOS & Windows (MIT). MacSuite embeds TailIME natively for macOS; install standalone `TailIME` on Windows peers for Mac ↔ Windows Tailscale IME sync.
- **[wmyung/memento](https://github.com/wmyung/memento)** — Lightweight local-first AI agent memory system (SQLite fact store + Git/Markdown wiki + keyword bridge).

---

## License, Copyright & Trademarks

MacSuite is free software licensed under **[GNU GPL v3 or later](LICENSE)** and comes with **NO WARRANTY**.

See [NOTICE](NOTICE) and [TRADEMARKS.md](TRADEMARKS.md) for full attribution (`vorssaint/vorssaint-utils` GPL-3.0-or-later, `wmyung/tailime` MIT, `cgif` MIT, `world-atlas` / Natural Earth ISC) and trademark independence. MacSuite is an independent fork not affiliated with or endorsed by Vorssaint, Apple, Tailscale, Logitech, Karabiner, or Rectangle.
