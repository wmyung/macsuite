# Permissions Guide

MacSuite requests macOS permissions only for the specific modules you enable in **Settings › Features**. Unused modules are never instantiated and request zero permissions.

| Permission | Used By | Required? |
|---|---|---|
| **None** | Apple Music Blocker (Always Block), Menu Bar Organizer (Normal mode), Display Mode (HiDPI / Refresh Rate), Tailscale Quick Panel | No |
| **Accessibility** | TailIME (fast switching & app auto-switch), Menu Bar Organizer (Enhanced floating bar), Window Layout/Switcher, Scroll/Mouse tweaks, Super Key | Only when those modules are on |
| **Bluetooth** | Bluetooth Audio Quick Connect & Peripheral Battery | Only when Bluetooth modules are on |
| **Background Items (`SMAppService`)** | Battery Charge Limit (`com.wmyung.macsuite.battery-limit`), Fan Control (`com.wmyung.macsuite.fan-control`) | Only when SMC helpers are enabled |
| **Screen Recording** | Screenshot, Screen Recorder, Screen OCR, Window Switcher live thumbnails | Only when capture/thumbnail modules are on |
| **Local Network** | TailIME Tailscale UDP remote IME sync | Only when remote sync is active |
