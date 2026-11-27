# MacSuite

**All-in-one modular macOS Apple Silicon menu bar suite — built-in zero-lag Korean/English IME, SMC battery charge limit, Apple Music blocker, notch-aware menu bar organizer, HiDPI/Hz switcher, universal Bluetooth earphones & mic lock, Tailscale quick panel & temporary file sharing, YouTube downloader, PDF & file converter, and 88 install-only-what-you-use modules. Zero telemetry. No subscriptions.**

**English** | [한국어 (Korean Guide)](README.ko.md)

[![Platform](https://img.shields.io/badge/macOS%2014%2B-Apple%20Silicon%20arm64-black)](https://github.com/wmyung/macsuite/releases/latest)
[![Runtime](https://img.shields.io/badge/runtime-native%20Swift%20%2F%20AppKit-orange)](#build-from-source)
[![Modules](https://img.shields.io/badge/modular%20hub-88%20tools-blue)](#key-modules)
[![Privacy](https://img.shields.io/badge/telemetry-zero-brightgreen)](docs/PRIVACY.md)
[![License: GPL v3+](https://img.shields.io/badge/License-GPLv3%2B-yellow.svg)](./LICENSE)
[![Download](https://img.shields.io/badge/Release-v1.1.2-0071e3)](https://github.com/wmyung/macsuite/releases/tag/v1.1.2)

---

Setting up a Mac usually means installing six to ten separate menu bar apps — a battery limiter, a menu bar hider, an Apple Music blocker, a HiDPI/refresh-rate switcher, a Bluetooth audio helper, a Korean/English IME fixer, a clipboard manager, a window snapper, and a Tailscale helper. Each adds another menu bar icon, background daemon, permission prompt, or paid subscription.

**MacSuite** puts all of them into **one native Apple Silicon Swift app** with **one menu bar icon** and a modular **Settings › Features** catalog. Enable only the modules you want — uninstalled modules load zero background services and zero memory.

---

## Direct Download (`v1.1.2`)

Apple Silicon (`arm64`) · macOS 14 Sonoma or newer · 15 languages supported

| Package | Direct Download | Size | SHA-256 |
|---|---|---|---|
| **Disk Image (Recommended)** | **[MacSuite-1.1.2.dmg](https://github.com/wmyung/macsuite/releases/download/v1.1.2/MacSuite-1.1.2.dmg)** | 24.0 MB | `179d6fc5dfd296dbc730ab94e1143f1dac736348279d7d7adcd6a744afdf5dc3` |
| **Portable Archive** | **[MacSuite-1.1.2-arm64.zip](https://github.com/wmyung/macsuite/releases/download/v1.1.2/MacSuite-1.1.2-arm64.zip)** | 24.0 MB | `da9903dd1cc3f5c1a0d5697ab3bc4a47105b98be632b2b634e2b930f0dac568e` |
| **Checksums** | **[SHA256SUMS.txt](https://github.com/wmyung/macsuite/releases/download/v1.1.2/SHA256SUMS.txt)** | 176 B | [Release v1.1.2 Notes](https://github.com/wmyung/macsuite/releases/tag/v1.1.2) |

### 3-Step Install
1. Download **[MacSuite-1.1.2.dmg](https://github.com/wmyung/macsuite/releases/download/v1.1.2/MacSuite-1.1.2.dmg)**, open it, and drag **`MacSuite.app`** into **`/Applications`**.
2. Open **MacSuite** from Applications (runs in the menu bar — no Dock clutter).
3. From `v1.1.2` onward, use the built-in **Update** button in the Menu Panel footer to update in place while preserving your settings, Keychain identity, and macOS permissions.

> **Note on locally signed open-source builds:**
> Release binaries are signed with a local open-source certificate (`MacSuite Local Signing`) and are not Apple-notarized yet. If macOS Gatekeeper warns on first launch, right-click **`MacSuite.app` → Open** or remove the quarantine attribute once:
> ```bash
> xattr -dr com.apple.quarantine /Applications/MacSuite.app
> ```
> Prefer to compile yourself? See [Build from Source](#build-from-source) — no full Xcode.app required.

---

## Why One Modular Suite?

| Pillar | What It Replaces | How MacSuite Runs It |
|---|---|---|
| **Built-in TailIME** | Standalone IME switchers (`gksdud`, `TailIME.app`) | Runs natively inside MacSuite by default — no second app or extra menu bar icon; controlled right from MacSuite's Menu Panel quick strip |
| **SMC Battery Charge Limit** | `battery` CLI, `AlDente` | Privileged `SMAppService` LaunchDaemon (`com.wmyung.macsuite.battery-limit`) with 50–95% cap, MagSafe LED sync, heat protection, daily 100% Top-Up, and 4-stage calibration |
| **Menu Bar Organizer** | `Bartender`, `Ice`, `Hidden Bar` | Normal mode (zero permissions) + Enhanced floating popup bar (`AXExtrasMenuBar`) + notch icon spacing presets + display-topology auto-rules |
| **Music App Blocker** | `noTunes` | Always-block mode terminates Apple Music / iTunes launches (auto-launches on earphone connect/media keys as well as manual launches while enabled; toggle off anytime) — zero Accessibility permission needed |
| **Display HiDPI & Hz** | `BetterDisplay` (resolution/Hz basics) | Instant HiDPI/native resolution & refresh rate switching with `.forSession` trial + 15-second auto-revert safety guard |
| **Bluetooth Earphones & Mic Lock** | `AirBuddy`, `ToothFairy` | Supports **AirPods and standard Bluetooth audio (`Major Class 0x04`) earphones/headphones** (Sony, Bose, Galaxy Buds, Beats, Sennheiser, etc.) + automatic Mic Lock to help prevent SCO audio quality drops |
| **Tailscale Quick Panel & Temp File Share** | Manual `tailscale status` / `funnel` | Peer status, 1-click IP copy, `ssh://` (IPv4/IPv6), Screen Sharing (`vnc://`), quick ping, Exit Node switcher, plus **expiring HTTPS temporary file sharing** (Public Funnel or Tailnet Serve, 1-time download, QR code) |
| **YouTube Downloader & PDF / File Converter** | Web converters, `yt-dlp` CLI, PDF tools | Save YouTube video (MP4) & audio (M4A/MP3/WAV) with 1-click `yt-dlp_macos` installer; native `PDFKit` merge/split/extract/delete/rotate/PDF↔Images; local batch conversion across images, DOCX/RTF/HTML/MD/PDF, CSV/JSON/TSV/PLIST, and `ffmpeg` media |
| **Modular Utilities Hub** | 60+ scattered utilities | 88 modular tools (Volume Mixer, Fan Control, Window Switcher & Snap, Clipboard, Snippets, Shelf, Screenshot/Recorder, Command Bar, Radial Menu, Cleaner, Uninstaller, Homebrew, Dynamic Island) — disabled modules load zero resources |

---

## Comparison with Running Separate Apps

| Capability | **MacSuite** | Separate Paid / OSS Apps (6–10 apps) |
|---|---|---|
| **Price & license** | **Free, GPL-3.0-or-later** | Multiple paid licenses / subscriptions |
| **Menu bar icons** | **1 icon** (unified panel + quick strip) | 6–10 icons fighting for notch space |
| **Unused module overhead** | **Zero** (install/uninstall per module) | Every app runs its own process |
| **Zero-lag Korean/English IME + per-app auto-switch + caret `가`/`A`** | ✅ Built-in by default | ❌ Separate app required |
| **Tailscale remote Korean/English sync (Mac ↔ Mac / Windows)** | ✅ Built-in (`Curve25519` + `HMAC-SHA256`) | ❌ Separate app required |
| **SMC battery cap + heat protection + scheduled 100% + calibration** | ✅ Built-in Apple Silicon SMC daemon | 💰 Paid Pro tier in most tools |
| **Notch icon spacing + Enhanced floating bar + display rules** | ✅ Built-in | 💰 Separate paid menu bar manager |
| **Display HiDPI/Hz with 15s auto-revert safety** | ✅ Built-in | 💰 Separate display tool |
| **AirPods + Sony/Bose/Galaxy Buds quick connect & Mic Lock** | ✅ Standard Bluetooth Audio/Video (`0x04`) devices | ⚠️ Often AirPods-only or paid |
| **Apple Music launch block (`noTunes`)** | ✅ Built-in (zero permissions, toggleable) | Separate background app |
| **Tailscale peers / SSH / VNC / Exit Node panel** | ✅ Built-in | Separate CLI / menu tool |
| **Telemetry / account / cloud lock-in** | ❌ **None (local-first, zero telemetry)** | Varies per vendor |

---

## Key Modules

### 1. Built-in TailIME (Korean/English Fast Switch, Per-App Auto-Switch & Tailscale Sync)
- Runs natively inside MacSuite out of the box (no separate `TailIME.app` needed; 1-click handoff button if standalone `TailIME.app` is currently running).
- Dual `CGEventTap` + FIFO `HoldGate` for zero-lag `keyDown` switching and macOS 26+ `TextInputSwitcher` warm-up without touching Karabiner or macOS shortcut files.
- **Per-app auto-switch & memory**: automatically switch to English in terminals/IDEs and Korean in messengers, or remember each app's last input language.
- **Caret `가`/`A` mini-indicator**: subtle 0.6s translucent badge near the active text caret on switch.
- **Tailscale remote sync**: authenticated UDP packets (`Curve25519` key agreement + `HMAC-SHA256`, 6-digit SAS pairing) sent over your WireGuard-encrypted Tailscale tunnel to macOS and Windows peers, with non-destructive Keychain identity import and bundled `tailime-ctl` CLI.

### 2. Battery Charge Limit (Apple Silicon SMC)
- Privileged `SMAppService` LaunchDaemon (`com.wmyung.macsuite.battery-limit`) with dynamic XPC code-signing validation.
- **50–95% charge cap**, configurable hysteresis, and **MagSafe LED sync (`ACLC`)**.
- **Heat Protection**: monitors Apple Silicon SMC battery temperature sensors (`TB0T`/`TB1T`/`TB2T`), pauses charging at or above your threshold, resumes after 2°C hysteresis cooldown, and latches the pause fail-safe if temperature readings become unavailable while already paused for heat.
- **Scheduled daily 100% Top-Up** & **4-stage Calibration** (charge to 100% first → discharge to 15% safety floor → charge to 100% → hold 1h → restore limit) with pre-sleep safety guards and third-party conflict detection.

### 3. Menu Bar Organizer (Normal & Enhanced Modes)
- **Normal mode (zero permissions)**: collapsible divider, Always-Hidden section, auto-hide timer, and global toggle shortcut.
- **Enhanced mode**: floating popup bar under the menu bar via `AXExtrasMenuBar`.
- **Notch-ready controls**: `NSStatusItemSpacing` / selection padding presets (Default / Compact / Tight) and display-topology auto-rules (e.g., auto-collapse on built-in notch display, auto-expand when an external monitor connects).

### 4. Display Resolution, HiDPI & Refresh Rate
- Switch HiDPI and native resolutions plus refresh rates (Hz) for built-in and external displays from the menu panel or Settings.
- Changes apply temporarily (`.forSession`) first with a **15-second automatic revert safety guard** and are persisted (`.permanently`) only when you click Keep.

### 5. Universal Bluetooth Earphones & Mic Lock
- Supports **AirPods and standard third-party Bluetooth earphones/headphones** (Sony WH/WF, Bose, Galaxy Buds, Beats, Sennheiser, Marshall, etc.) discovered via `IOBluetooth` Audio/Video class (`0x04`) and audio profiles, while filtering out keyboards and mice.
- One-click connect/disconnect and audio output switching directly from the Menu Panel quick strip.
- **Automatic Mic Lock**: keeps macOS default input pinned to the Mac built-in (or your preferred non-Bluetooth) microphone to help prevent playback from dropping into low-bitrate SCO/HFP headset mode when Bluetooth earphones connect.

### 6. Tailscale Quick Panel, Temporary File Share & Apple Music Blocker
- **Tailscale Temporary File Share**: drop any file or folder to generate a 128-bit random expiring HTTPS URL via **Tailscale Funnel** (public internet) or **Tailscale Serve** (tailnet-only), with 15m/1h/6h/24h expiry, strict one-time download, QR code display, link-preview bot blocking, and fail-closed non-destructive port isolation.
- **Tailscale Quick Panel**: inspect Tailnet peers, copy IPs in one click, launch `ssh://` (IPv4 & bracketed IPv6) or Screen Sharing (`vnc://`), run quick pings, and toggle Exit Nodes with allowlisted CLI execution (zero shell invocation).
- **Music App Blocker (`noTunes` Always-Block)**: while enabled, immediately terminates Apple Music / iTunes launches without Accessibility permission.

### 7. YouTube Downloader & PDF / Universal File Converter
- **YouTube Downloader**: paste any YouTube URL to download MP4 video (Best / 4K / 1080p / 720p / 480p) or audio (M4A / MP3 / WAV) with a one-click SHA-256-verified standalone `yt-dlp_macos` installer and zero-shell execution.
- **PDF Page Toolkit & File Converter**: native `PDFKit` merge, split every N pages, extract/delete/rotate pages, PDF ↔ PNG/JPEG, plus batch conversion for images (PNG/JPEG/HEIC/TIFF/BMP/PDF), documents (DOCX/RTF/HTML/Markdown/TXT ↔ PDF), structured data (CSV/TSV/JSON/PLIST), and optional `ffmpeg` media.

### 8. Modular Utilities Hub (88 Modules Total) & Clean Recovery
- Per-app Volume Mixer, System Monitor, SMC Fan Control, Window Switcher & Layout Snapping, Dock Previews, Clipboard History, Text Snippets, File Shelf, Screenshot & Screen Recorder, Command Bar, Radial Menu, Cleaner, App Uninstaller, Homebrew Manager, Keep Awake, Dynamic Island, and more — all independently toggleable in **Settings › Features**.
- **Clean Crash & Uninstall Recovery**: kernel-pipe HID guards and a live bundle-deletion watchdog automatically restore recorded TailIME/SuperKey keyboard mappings, Tailscale share mounts, menu bar spacing, battery/fan SMC state, login items, and Keychain identity if MacSuite is quit, force-killed, dragged to the Trash, or uninstalled.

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

Targeted test suites for MacSuite's integrated modules:

```bash
./build.sh --test-suite=battery-limit --test-suite=menubar-organizer --test-suite=tailime --test-suite=display-mode --test-suite=bluetooth-audio --test-suite=tailscale-quick --test-suite=features --test-suite=settings --test-suite=localization --test-suite=repository
```

---

## Permissions, Privacy & Uninstall

- **Privacy**: Local-first with zero telemetry, no accounts, and no analytics (only optional user-facing features such as app update checks, lyrics lookup, or Homebrew queries make outbound network requests). See [docs/PRIVACY.md](docs/PRIVACY.md) and [docs/PERMISSIONS.md](docs/PERMISSIONS.md) for privacy details and the per-feature permission matrix.
- **Troubleshooting**: See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).
- **Clean Uninstall**: Use **Settings › Advanced › Uninstall** inside MacSuite, or run `./Tools/uninstall.sh`. This restores normal battery charging and fan control, unregisters privileged `SMAppService` LaunchDaemons, resets TCC grants for `com.wmyung.macsuite`, and cleans preferences.

---

## Related Projects

- **[wmyung/tailime](https://github.com/wmyung/tailime)** — Standalone cross-platform Korean/English switcher for macOS & Windows (MIT). MacSuite embeds TailIME natively for macOS; install standalone `TailIME` on Windows peers for Mac ↔ Windows Tailscale IME sync.
- **[wmyung/memento](https://github.com/wmyung/memento)** — Lightweight local-first AI agent memory system (SQLite fact store + Git/Markdown wiki + keyword bridge).

---

## License, Copyright & Trademarks

MacSuite is free software licensed under **[GNU GPL v3 or later](LICENSE)** and comes with **ABSOLUTELY NO WARRANTY**.

See [NOTICE](NOTICE) and [TRADEMARKS.md](TRADEMARKS.md) for complete copyright notices, third-party attributions (`vorssaint/vorssaint-utils` GPL-3.0-or-later, `wmyung/tailime` MIT, `cgif` MIT), and independent brand separation details. MacSuite is an independent fork and is not affiliated with or endorsed by Vorssaint, Apple, or Tailscale.
