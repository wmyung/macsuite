<h1 align="center">MacSuite</h1>

<p align="center">
  All-in-one modular macOS Apple Silicon menu bar utility.<br>
  Install only what you use — zero telemetry, no subscriptions, GPL-3.0-or-later.
</p>

MacSuite unifies everyday macOS Apple Silicon utilities into a single native Swift/AppKit/SwiftUI application with one menu bar icon and modular **Settings › Features**:

1. **Modular Utilities Hub (86 modules)** — Volume mixer, system monitor, fan control, window switcher & layout snapping, Dock previews, clipboard history, text snippets, shelf, screenshot & screen recorder, Command Bar, Radial Menu, Cleaner, Uninstaller, Homebrew manager, Dynamic Island, and more. Every module can be independently installed or uninstalled so unused modules load zero resources.
2. **Built-in TailIME (Korean/English Fast Switch, Per-App Auto-Switch & Tailscale Sync)** — Runs natively inside MacSuite (no separate app or extra menu bar icon required): dual `CGEventTap` + FIFO `HoldGate`, per-app auto language switch (e.g., Terminal/IDE → English, KakaoTalk → Korean) + per-app memory, translucent `가`/`A` caret mini-indicator, Karabiner/HID support, encrypted Curve25519 + HMAC-SHA256 Tailscale UDP remote sync (macOS & Windows), non-destructive Keychain identity import, and bundled `tailime-ctl` CLI.
3. **Battery Charge Limit (Apple Silicon SMC)** — Built-in privileged `SMAppService` LaunchDaemon (`com.wmyung.macsuite.battery-limit`): 50–95% charge cap, hysteresis, MagSafe LED sync (`ACLC`), Heat Protection (auto-pause when battery temperature exceeds threshold with 2°C hysteresis), daily scheduled 100% Top-Up, 4-stage Calibration mode, Force Discharge with sleep & 15% safety floor, and third-party conflict detection.
4. **Menu Bar Organizer (Normal & Enhanced Modes)** — Collapsible divider + Always-Hidden section + auto-hide + global shortcut (Normal mode, zero permissions), floating popup bar via `AXExtrasMenuBar` (Enhanced mode), notch-friendly icon spacing presets (`NSStatusItemSpacing`), and display-topology auto-collapse/expand rules.
5. **Music App Blocker (noTunes Always-Block)** — Blocks Apple Music (`com.apple.Music`) and iTunes (`com.apple.iTunes`) from auto-launching on Bluetooth earphone connect or media keys without requiring Accessibility permission.
6. **Display Resolution, HiDPI & Refresh Rate** — Fast HiDPI scaling, resolution, and refresh rate (Hz) switching for external and built-in displays with a 15-second automatic revert safety guard.
7. **Universal Bluetooth Earphones & Mic Lock** — One-click connect/disconnect for AirPods **and all standard Bluetooth earphones/headphones** (Sony, Bose, Galaxy Buds, Beats, Sennheiser, etc.), automatically locking system input to the Mac built-in (or preferred non-Bluetooth) microphone to prevent low-bitrate SCO/HFP audio drops.
8. **Tailscale Quick Panel** — View Tailnet peers, copy IPs in one click, open SSH or Screen Sharing (`vnc://`), run quick pings, and switch Exit Nodes.

## Requirements

- Mac with Apple Silicon (`arm64`)
- macOS 14 Sonoma or newer
- Xcode Command Line Tools (`swiftc`, `xcrun clang`) — no full Xcode.app required

## Build & Install

```sh
./build.sh --install          # Build release, sign, and install to /Applications/MacSuite.app
./Tools/make-dmg.sh           # Package styled DMG installer into dist/
./build.sh --dev --install    # Build isolated MacSuite (Developer).app (com.wmyung.macsuite.dev)
./build.sh --test             # Run full automated test suite
```

Targeted test suites for MacSuite's integrated modules:

```sh
./build.sh --test-suite=battery-limit --test-suite=menubar-organizer --test-suite=tailime --test-suite=display-mode --test-suite=bluetooth-audio --test-suite=tailscale-quick --test-suite=features --test-suite=settings --test-suite=localization --test-suite=repository
```

## Uninstall

Use **Settings › Advanced › Uninstall** inside MacSuite, or run `./Tools/uninstall.sh`. This restores normal battery charging and fan control, unregisters privileged `SMAppService` LaunchDaemons, resets TCC grants for `com.wmyung.macsuite`, and cleans preferences.

## License, Copyright & Trademarks

MacSuite is free software licensed under [GNU GPL v3 or later](LICENSE) and comes with **ABSOLUTELY NO WARRANTY**. See [NOTICE](NOTICE) and [TRADEMARKS.md](TRADEMARKS.md) for complete copyright notices, third-party attributions (`vorssaint/vorssaint-utils` GPL-3.0-or-later, `wmyung/tailime` MIT, `cgif` MIT), and brand separation details.
