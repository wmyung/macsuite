# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- MacSuite v1.26.4:
  - **Display Resolution Switcher — Recent Resolution Favorites at Top (`DisplayModeSupport` / `DisplayModeService` / `DisplayModeSettings` / `MacSuiteQuickStrip`)**:
    - Automatically remembers confirmed resolutions per monitor (up to 6 MRU entries per display, plus a dedicated virtual display bucket) once confirmed via **Keep**, never saving reverted trial modes.
    - Displays 1-click **Recent Favorites** chips above the resolution selector on every connected display card and above the virtual display preset tabs, promotes recent favorites into a top **★ Recent Favorites** section inside the resolution Picker menu, and adds a top **★ Recent** section to the Menu Panel quick-switch dropdown (with 1-click removal on any favorite chip).

### Fixed
- MacSuite v1.26.3:
  - **AI Radio / Playlist DJ — Reliable Multi-Track Local Curation (Fixes 1-Song Curation Bug)**:
    - Fixed playlist curation stopping at 1 song when running strictly with local/on-device AI engines (Apple On-Device `FoundationModels` / local Ollama).
    - Upgraded local Ollama curation (`AIPlaylistLLMClient`) to use `/api/chat` with `"think": false`, adequate context/output budgets (`num_ctx: 8192`, `num_predict: 2560`), and smart capability-ranked model selection (`VoiceDictationLocalModelSelector.ranked` / `selectBest`) so capable local models (e.g. `gemma4:latest` 8B) are chosen over tiny thinking models (e.g. `qwen3:0.6b`) while still excluding `:cloud` and embedding models.
    - Updated `.auto` priority to prefer a capable (`>= 2B`) strictly-local Ollama model first before Apple On-Device AI, added a compact 4K-safe on-device prompt (`compactForOnDevice: true`) for Apple `FoundationModels`, filtered echoed schema placeholders, and enforced a minimum seed count (`>= min(3, requested)`) in `.auto` mode so degraded 1-track outputs automatically fall through.
    - Added automatic keyless YouTube Direct top-up in `AIPlaylistService` (for both initial generation and "Add more" continuation) whenever local LLM curation resolves fewer tracks than requested, and sanitized legacy engine/model Picker bindings in `AIPlaylistSettings`.

### Security & Compliance
- MacSuite v1.26.2:
  - **Conservative LLM Terms of Service Safety (100% Local-Only Usage & On-Device Curation)**:
    - **AI Radio / Playlist Curator**: Retired external consumer CLI engines (`Claude Code CLI` and `Codex CLI`) from music curation and DJ script generation so consumer OAuth subscriptions are never invoked from a third-party media feature. Automatically migrates any previously saved CLI choice to `.auto` (**Apple On-Device AI → local non-cloud Ollama on `127.0.0.1` → keyless YouTube Direct Search**), and blocks `:cloud` remote-proxied Ollama models and off-loopback redirects.
    - **AI Agent Usage & AI Token Menu Bar**: Disabled all automatic background headless `claude` CLI (`get_usage`) and multi-account `codex app-server` polling (`AgentUsageService.allowsLiveProviderCLIQueries = false`, `CodexProfileLimitsService.shared` local-only, `AgentCodexResetService.refreshIfStale` no-op). Usage and quota tracking now operates strictly offline from local session logs (`~/.claude/projects`, `~/.codex/sessions`, Cursor/OpenCode/Copilot local logs) and the official Claude Desktop app's local history file (`plan-usage-history.json`) with zero Keychain OAuth token access, zero browser cookie reads, and zero background LLM API polling.

### Fixed
- MacSuite v1.26.1:
  - **Dynamic Island — Always Show Now-Playing Song Title on Notched MacBook Displays**:
    - Fixed the collapsed Dynamic Island music strip on built-in notched MacBook displays showing only the album cover and equalizer bars without the song title.
    - Measured left and right menu-bar clearance independently around the physical camera notch so the song title (and artist) automatically appears beside the notch on the roomier side (preferring the right side next to the equalizer bars when app menus crowd the left, and falling back to the left side when the right is crowded) without overlapping menus or status icons.

### Added
- MacSuite v1.26.0:
  - **Auto Screen Lock & Delayed Lock-Screen Brightness Zeroing (Energy → Displays)**:
    - Added an optional **Auto-lock screen after inactivity** timer (`1m` to `2h`) that locks macOS automatically when idle (automatically paused during screen recording, Cleaning Mode, or inactive Fast User Switching sessions).
    - Added an optional **Dim screen brightness to 0% while locked** timer (`Immediately`, `10s`, `30s`, `1m` to `1h`) that works with both automatic and manual screen locks (`⌘⌃Q`) across built-in and connected displays, with crash-safe brightness recovery.
    - Added a selectable **Restore brightness** mode: **Auto restore on wake** (restores saved brightness immediately on mouse/keyboard activity, display wake, or unlock, and re-dims if left locked again) or **Manual** (keeps brightness at 0% until you turn it back up yourself, plus a 1-click **Restore Brightness Now** button in Settings).

### Fixed
- MacSuite v1.25.1:
  - **TailIME — Reliable Korean/English Switching Inside macOS Save & Open Dialogs**:
    - Fixed frequent Korean/English switching failures when saving or opening files in sandboxed macOS apps whose file dialogs run in a separate system panel process.
    - Improved active-panel focus detection with sheet/dialog corroboration so input-source switches target the active Save/Open dialog directly instead of only the background host window, without stealing focus from modal save sheets or disrupting normal app switching.
    - Added on-demand wake-up of the macOS input switcher service before fallback keyboard switching so idle termination on macOS 26+ no longer drops fallback switches.

### Added
- MacSuite v1.25.0:
  - **Zero-Install Tailscale Browser Remote Desktop — Hardware 60–120fps H.264, Audio, Keyboard, Trackpad, Clipboard, File Drop & Wake-on-LAN (`TailscaleRemoteSupport` / `TailscaleRemoteH264Encoder` / `TailscaleDisplaySupport` / `TailscaleDisplayService` / `TailscaleDisplayCardView` / `TailscaleQuickSettings`)**:
    - Upgraded MacSuite’s zero-install browser streaming engine into a full clean-room native macOS **Remote Desktop** host alongside Extended Secondary Monitor & Mirror modes, accessible from any phone, tablet, or desktop browser over Tailscale, local Wi-Fi, or Android USB ADB.
    - **Automatic Tailscale HTTPS (`*.ts.net`) & Hardware VideoToolbox H.264 (up to 120fps / 24 Mbps)**: Auto-provisions Tailscale MagicDNS TLS into an isolated per-session keychain (zero macOS Keychain prompts) so browsers enter a trusted `SecureContext`, enabling hardware **WebCodecs `VideoDecoder`** streaming (`MSFV` binary packets + ISO 14496-15 `avcC`) with automatic seamless JPEG fallback when TLS/WebCodecs is unavailable.
    - **Full Remote Input & Mobile Ergonomics**: Full physical keyboard (`KeyboardEvent.code` → `CGKeyCode`), Korean/IME Unicode text injection (16-UTF16-unit chunked `CGEvent`), collapsible mobile modifier/shortcut bar (`⌘⌃⌥⇧`, `Esc`, `Tab`, `한/영`, `⌘C`/`⌘V`/`⌘Space`), Virtual Trackpad mode (local cursor, 1-finger tap, 2-finger right-click & scroll, double-tap drag), automatic display wake on connect, and automatic held-key/mouse-button release on disconnect.
    - **Low-Latency System Audio, Bidirectional Clipboard, File Drop & Wake-on-LAN**: Streams macOS system audio (`ScreenCaptureKit` 24 kHz stereo Int16 PCM `MSFA` → WebAudio), live multi-display switcher HUD, bidirectional clipboard sync with strict password-manager `ConcealedType`/`TransientType` exclusion, authenticated drag-and-drop `POST /upload` to `~/Downloads` (50 MiB cap, path-traversal safe, per-response CSP script nonces), and saved **Wake-on-LAN** UDP Magic Packet launcher.
  - **Sky Observatory — Expanded Screen Saver Idle Timeout Range (`1 min` to `24 hours`) (`SkyObservatorySupport` / `SkyObservatoryStrings`)**:
    - Extended the screen saver activation timeout options beyond 30 minutes to cover `1m`, `3m`, `5m`, `10m`, `15m`, `30m`, `1h`, `2h`, `3h`, `6h`, `12h`, and `24h` with localized Korean and English hour labels.
- MacSuite v1.24.0:
  - **AI Playlist DJ — Live Listen-Together URL Sharing over Cloudflare Quick Tunnel (`AIDJListenTogetherSupport` / `AIDJListenTogetherService` / `AIDJListenTogetherCardView`)**:
    - Added 1-click **Live Listen Together (함께 듣기 · 라이브 URL 공유)** directly inside AI Playlist DJ: issues a temporary unguessable `https://<random>.trycloudflare.com/r/<token>` URL + QR code via MacSuite's SHA-256-verified `cloudflared` Quick Tunnel (with automatic QUIC → HTTP/2 fallback and Same Wi-Fi LAN option).
    - Friends open the link in any mobile or desktop browser (zero app install, zero login) to hear both **music tracks** (including YouTube chapter segments) and **AI DJ voice commentary** in real-time sub-second sync via RFC 7233 HTTP `206 Partial Content` streaming, live clock-offset drift correction, per-response CSP script nonces, unspoofable LAN peer-IP + room-wide rate limiting, live DJ subtitles, Up Next queue, live emoji reactions, and optional friend postcard/song requests forwarded into the host's AI DJ queue.
  - **AI Playlist DJ — Non-English Foreign Word & Multilingual Pronunciation Upgrade (`dj-voice-worker.py` / `AIDJVoiceSupport` / `AIPlaylistSupport` / `AIDJRadioCornerSupport`)**:
    - Fixed accented European words (`Édith Piaf`, `Gymnopédie`, `Für Elise`, `Bésame Mucho`, `Con Te Partirò`, `João Gilberto`, `Dvořák`) being shattered at diacritic boundaries or forced into English TTS.
    - Added full multilingual segmentation and native language routing across **Supertonic-3** (31 languages, signature- and character-validated) and **OmniVoice 0.6B** (`fr`, `es`, `pt`, `it`, `de`, `ja`, `zh`, `ru`, `el`, `en`, `ko`), curated Korean FM-radio phonetic forms for classical composers, Japanese Romaji names, and European music loanwords, generalized `isPrimarilyForeignScript` particle protection, updated LLM spoken-pronunciation prompts, and breath spacing for long Greek/Arabic constellation loanwords in Star News `spokenText`.
  - **AI Playlist DJ — Star News ("별그대소식") Tail Gibberish Fix (`dj-voice-worker.py` / `AIDJRadioCornerSupport` / `AIDJVoiceService`)**:
    - Fixed trailing gibberish/babbling at the end of Star News broadcasts across both **OmniVoice 0.6B** and **Supertonic-3**:
      - Switched Star News next-track handoff to `formatKoreanSpokenSongClause`, spaced `"별그대 소식"` for cleaner Korean prosody, and split solo Star News into 3 concise clips.
      - Eliminated standalone 1–2 syllable orphan Korean particles (`"의"`, `"예요."`) between/after English names that previously hit OmniVoice's `1.2s` minimum duration floor and caused trailing hallucination.
      - Tightened OmniVoice Korean duration calibration (`Hangul weight 1.68`, `15.6 wps`, speaker floor `14.0 wps`, proportional `0.65s` short floor, hard reference-token duration cap, `52`-char Korean chunks, and post-generation `>= 450ms` dead-silence tail hallucination trimmer) and lowered Supertonic-3 Korean `max_chunk_length` from `120` to `65` chars.
      - Bumped voice clip cache version (`ov3` / `st2`) so previously cached garbled Star News WAVs are regenerated immediately.
- MacSuite v1.23.0:
  - **Tablet & Secondary Monitor — Android USB Direct (ADB), Same Wi-Fi LAN, Mirror Mode & Portrait Orientation (`TailscaleDisplaySupport` / `TailscaleDisplayService` / `TailscaleDisplayCardView`)**:
    - Added 3 transport modes: **Tailscale Only**, **Same Wi-Fi (Local LAN)** (zero Tailscale required), and **USB Direct (Android ADB)** (`127.0.0.1` + automatic `adb reverse` port forwarding with zero Android APK installation, device list with unauthorized guidance, 1-click **Open on Tablet (USB)**, and optional USB auto-connect watcher).
    - Added **Extend Desktop** vs **Mirror Main Display** toggle, Android 16:10 tablet presets (`2944×1840`, `2560×1600`, `2208×1380`, `1920×1200`, `1472×920`), **Landscape / Portrait** orientation switching, Screen Wake Lock, S-Pen/Apple Pencil stylus input, and HUD quick Rotate & Quality controls.
  - **On-Device Voice Dictation — Full Pro-Grade Upgrade (`VoiceDictationSupport` / `VoiceDictationService` / `VoiceDictationSettings` / `AIPlaylistLLMClient`)**:
    - Upgraded speech recognition to **macOS 26 Apple `SpeechAnalyzer` + `SpeechTranscriber`** (unlimited duration, higher accuracy) with automatic `SFSpeechRecognizer` fallback.
    - Added **Push-to-Talk (Hold Right Option / Fn / Right Command)** + double-tap hands-free toggle, **Browser & Window-Title Context Classification** (auto-detects Gmail, Slack, Notion, Google Docs, GitHub, ChatGPT/Claude inside Chrome/Safari/Arc), **Preceding Cursor Context** (strictly read-only, skipping password fields), **Speak-to-Edit** selected text, **Voice Draft / Ask Anything** commands (`초안 써줘`, `Ask:`, `Draft:`), **Voice Snippets**, **Personal Dictionary Correction Learning** from history, **Bidirectional KO↔EN translation & Code Prompt polish**, **Media Auto-Ducking** while listening, **WPM & Time-Saved stats**, and **VRAM-aware local Ollama (`think: false`, `keep_alive`) + Apple Intelligence + loopback OpenAI-compatible** polishing.
  - **Telegram Cloud Storage Integrated into File Transfer (`TelegramStorageSupport` / `TelegramStorageService` / `TelegramStorageCardView` / `TailscaleFileShareSettings`)**:
    - Turns any private Telegram channel into a permanent chunked cloud vault (18 MiB streaming chunks safely under Bot API's 20 MiB `getFile` cap, SHA-256 per-chunk & full-file integrity verification, automatic `429 retry_after` backoff, optional zero-knowledge **AES-256-GCM** encryption with PBKDF2-HMAC-SHA256 210k rounds & chunk-index AAD, opaque encrypted chunk filenames, portable `.mstg.json` manifests for cross-Mac restore, machine-bound `0600` encrypted Bot Token storage with zero Keychain prompts, and 1-click auto-detect channel setup).
  - **AI Playlist DJ — Native Bilingual English Pronunciation (`dj-voice-worker.py` / `AIDJVoiceSupport` / `AIPlaylistSupport`)**:
    - Added automatic Korean/English bilingual segment synthesis in `dj-voice-worker.py` for both **Supertonic-3** and **OmniVoice 0.6B**: English artist names, song titles, and phrases inside Korean DJ commentary are synthesized in native `lang="en"` using the exact same speaker voice style / cloned reference tokens, with higher diffusion steps (`10` / `30`), calibrated English pacing (`0.96×`), and music abbreviation normalization (`ft.` → `featuring`, `Pt. II` → `Part Two`, `Vol.`, `No.`, `&` → `and`).
    - Updated Korean DJ script templates (single-track intros, multi-track recaps, listener postcards) and LLM curation prompts to keep genuine English titles/artists in clean native English clauses without gluing Korean particles (`의`/`예요`/`까지`) onto Latin text or forcing Konglish Hangul transliteration.
  - **Sky Observatory — Desktop Wallpaper Clock 1-Hour TimeZone Drift Fix (`SkyObservatorySupport` / `MeridianMetalRenderer` / `MeridianSettings` / `MeridianCanvasView` / `TonightBriefing`)**:
    - Fixed an issue where desktop wallpaper clocks ran 1 hour behind in Bundang/Seongnam and other Korean cities west of 127.5°E (whose `round(lon / 15)` solar meridian approximated UTC+8 instead of civil KST UTC+9 when `cityID` was `"seongnam"`, `"custom"`, or `"detected"`).
    - Added `SkyObservatoryTimeZoneResolver` mapping all 40 catalog cities and 24 Korean districts to exact IANA timezones, preserving `CLPlacemark.timeZone` from precision location detection, handling South Korea's civil UTC+9 zone and ±1.25h political/DST offsets cleanly across live Metal, Classic WebGL, NASA Photo, and Tonight Briefing surfaces.
- MacSuite v1.22.0:
  - **AI Playlist DJ — Single-Video Multi-Track Chapter & Timestamp Splitting (`AIPlaylistSupport` / `AIPlaylistService`)**:
    - Automatically splits single long YouTube album or compilation videos (via official YouTube `chapters` or description tracklist timestamps like `00:00` / `1. 춤 00:00`) into individual queue tracks while downloading the underlying audio file only once.
    - Plays full AI DJ commentary (recaps, song intros, Date/Weather, Star News) seamlessly between chapters, and supports hearting (`♥`) or filing individual chapters into custom classification folders.
  - **Wi-Fi Optimizer & Signal Guard (`WiFiOptimizerSupport` / `WiFiOptimizerService` / `WiFiOptimizerSettings` / `WiFiOptimizerStrings`)**:
    - Live native `CoreWLAN` signal quality dashboard (0–100 score, RSSI, Noise, SNR, 2.4/5/6 GHz band, channel/width, gateway ping latency, and Apple Captive Portal detection).
    - Opt-in Background Wi-Fi Guard with anti-flap weak-signal auto-roaming (switches to a stronger same-SSID mesh/enterprise AP or stronger known network with configurable RSSI threshold and dB hysteresis), 5/6 GHz preference, captive portal helper, and stalled-link auto-heal.
    - 1-click DNS latency benchmark & switcher (`Automatic/DHCP`, `Cloudflare`, `Google`, `Quad9`, `Cloudflare Malware Block`), DNS cache flush (`dscacheutil -flushcache`), nearby channel congestion scanner, and 1-click Connection Doctor (`Optimize & Heal Now`) using strictly native macOS APIs with zero kernel extensions.
  - **Sky Observatory — Airtight Lock Screen Single-Clock Fix (`SkyObservatoryService` / `observatory.js`)**:
    - Orders out live desktop wallpaper windows completely during screen lock, display sleep, system sleep, and console session resign (never re-ordering them on wake before unlock), hides `#hudClock` on Classic snapshots, tags clock-free Lock Screen snapshots as `sky-lock-noclock-*`, and automatically replaces legacy pre-v1.21.0 clock-baked Lock Screen wallpapers on launch.
- MacSuite v1.21.0:
  - **AI Playlist DJ — Liked Songs (`♥`) & Custom Classification Folders (`AIPlaylistSupport` / `AIPlaylistService` / `AIPlaylistSettings`)**:
    - Added 1-click Heart (`♥`) buttons on the Now Playing card and every queue row so liked tracks are saved persistently and playable anytime via **Play Liked** or **Shuffle Liked**.
    - Added custom **Classification Folders** (create, rename, delete, add/remove tracks via folder menu or quick "+ New Folder & Add" sheet) so users can organize songs by mood/topic and launch playback directly from any folder.
  - **Sky Observatory — Lock Screen Single-Clock Cleanliness (`SkyObservatorySupport` / `SkyObservatoryService` / `SkyObservatorySettings`)**:
    - Automatically suppresses the observatory clock on Lock Screen snapshots and hides desktop live clock overlays while the screen is locked so macOS’s native Lock Screen clock is never duplicated.
  - **Precision District Location Detection (`MacSuiteLocationSupport` / `MacSuiteLocationService`)**:
    - Added CoreLocation + dual-locale (`ko_KR` / `en_US`) reverse geocoding and a fine-grained Korean district gazetteer (`성남 분당`, `용인 수지`, `수원`, `고양 일산`, `화성 동탄`, `인천 송도`, etc.) with 1-click **Detect Current Location** synced across Sky Observatory, Meridian Engine, and AI Playlist DJ weather/Star News.
  - **Living Earth — Sunlit Parallax 3D Cloud Deck, Multi-Layer Rayleigh Atmosphere & Global Real-Time Telemetry (`GlobalEarthTelemetryService` / `MetalShaders` / `MeridianMetalRenderer` / `SkyAtlasProjector` / `observatory.js`)**:
    - Upgraded both 60fps Metal Living Earth and Classic 3D Earth with multi-layer Rayleigh/Mie atmospheric scattering limb glow and sunlit/terminator/night parallax 3D cloud decks (live NASA GIBS VIIRS + procedural relief + drop shadows).
    - Expanded 3D Earth with a 64-marker GPU telemetry buffer, Retina vector labels, live dashboard counters, per-layer toggles, and visual sensor filters (`Natural`, `Night Vision NVG`, `Thermal FLIR`, `Noir`) powered by keyless open feeds: **ADSB.lol / OpenSky** regional & military flights, **Digitraffic AIS** vessels & global maritime corridors, **UN GDACS / NASA EONET / USGS** earthquakes, wildfires, volcanoes, cyclones & floods, and geo-tagged **BBC World / Al Jazeera** global conflict/crisis alerts.
- MacSuite v1.20.0:
  - **Desk Hub — Zero-Install Browser Companion (`DeskHubSupport` / `DeskHubWebUI` / `DeskHubService` / `DeskHubSettings` / `DeskHubStrings`)**:
    - Connect any iPhone, iPad, Android, Windows, Linux, or Mac browser with zero client installation via QR code or 6-digit PIN (`Add to Home Screen` PWA ready) over local Wi-Fi or Tailscale.
    - **Bidirectional Real-Time Clipboard Sync**: Live SSE clipboard sync between Mac and paired browsers with automatic exclusion of password-manager `ConcealedType` / `TransientType` items and zero polling unless running with at least one connected device.
    - **Bidirectional File, Photo, Note & Link Drop Feed**: Send notes, links, photos, and streamed file uploads up to 200 MB directly to a configurable incoming folder on Mac, and share local Mac files to connected browsers via allowlisted per-file download IDs.
    - **Opt-In Remote Trackpad, Unicode Keyboard, Media/Volume/Brightness & Lock/Sleep**: Relative touch-surface trackpad, Korean/English/Emoji keyboard input, and quick shortcuts (`⌘C`/`⌘V`/`⌘Tab`/Spotlight) using synthetic `CGEvent` posting with zero global `CGEventTap` hooks so existing input, audio, and display features remain completely untouched; defaults to OFF with strict LAN/Tailscale-only peer IP filtering, single-use 5-minute QR tokens, brute-force lockout, `HttpOnly; SameSite=Strict` session cookies, and CSRF validation.
- MacSuite v1.19.1:
  - **Sky Observatory — Dual Engine (60fps Metal + Original Classic 3D / NASA Photos), Ultrawide Panorama Projection, Retina Real-Time Vector Clock & Independent Per-Surface Cadences (`SkyObservatorySupport` / `SkyObservatoryService` / `SkyObservatorySettings` / `MetalShaders` / `MeridianMetalRenderer` / `MeridianCanvasView` / `SkyAtlasProjector`)**:
    - **Both Engines Available**: Restored full access to the original Classic Sky Observatory modes (`Ground 3D`, `Earth 3D`, `Celestial Sphere 3D`, `Auto Cycle`, and the curated `60+ NASA Space Photos` gallery) alongside the native 60fps Metal Observatory, selectable independently per surface (Wallpaper, Screen Saver, Lock Screen) and in Settings Preview.
    - **Ultrawide & Multi-Resolution Distortion-Free Sky**: Upgraded Horizon Sky projection (`horizonSkyFragment`, `starVertex`, `lineVertex`, `SkyAtlasProjector`) to cylindrical-azimuthal panoramic projection with adjustable wide-angle FOV (`42°–105°`) so ultrawide monitors (`21:9`, `32:9`, `3008×846`) reveal more horizontal sky and continuous 55 km mountain horizon with zero edge stretching; added portrait aspect guards for Earth/Solar/Sun/CRT views and per-display native-aspect Retina snapshot rendering for Lock Screen / Static Wallpaper.
    - **Crisp Retina Vector Clock (Toggleable On/Off, Real-Time Independent of Refresh Cadence)**: Replaced the low-resolution stretched Metal bitmap clock with a native Retina SwiftUI/CoreGraphics vector clock (`SkyObservatoryVectorClockOverlay`) driven by its own 1-second timer so time always advances accurately even when background sky refresh is set to `5m`, `1h`, or `24h`. Added full typography controls (on/off per surface, Depth/Center/Top/Corner style, SF/Rounded/Serif/Mono design, weight, size, opacity, 12/24h, seconds, date/city) plus crisp Retina vector mountain occlusion in Depth mode.
    - **Independent Per-Surface Change Cadences & Rich Controls**: Wallpaper, Screen Saver, and Lock Screen each now have independent refresh cadence (`60/30/24/15 fps`, `1m/5m/10m/15m/30m/1h/6h/24h`), mode auto-cycle interval (`15s–24h`), and Lock Screen sync schedule (`Manual` or `1m–24h`), plus Star Brightness, Label Density, Light Pollution, and Time Machine controls. Cleaned up all informal Korean mode labels.
- MacSuite v1.19.0:
  - **Sky Observatory — Native 60fps Metal Powers-of-Ten Observatory Upgrade (`MeridianEngine` / `SkyObservatoryService` / `SkyObservatorySettings`)**:
    - Integrated the native 60fps Metal Sky Observatory engine (`MeridianObservatoryCoordinator`, `MeridianMetalHub`, `MeridianCanvasView`, `SkyShaders.metal`, `StarCatalog`, `SolarSystemEngine`, `RealTerrainHorizonEngine`, `LiveSpaceFeedService`, `LiveImageryService`, `CosmicSoundscapeEngine`) with all 8 Powers-of-Ten views unlocked (`Particle Pulse 10⁻¹⁵ m`, `Horizon Sky 10⁴ m` with real 55 km Copernicus DEM terrain & Depth Clock, `Living Earth 10⁷ m` with live VIIRS clouds / GOES-Himawari-EUMETSAT 24h timelapses / NOAA Ovation aurora / real-time ISS & USGS quakes, `Celestial Sphere 10⁸ m` with 9,096 BSC stars & 88 constellations & 110 Messier DSOs, `Live Sun 10⁹ m` with SDO/SUVI/CCOR-1 24h solar timelapses, `Solar System 10¹² m`, `Deep Universe 10²⁶ m` 4K Hubble/JWST gallery, and `CRT Atlas` retro terminal).
    - Added 1-click unified activation (`setUnifiedObservatoryEnabled`) so choosing Sky Observatory reflects across **Lock Screen, Live Desktop Wallpaper, Live Screen Saver, and every connected monitor (including extended/auxiliary displays)** simultaneously, with automatic offscreen Metal GPU snapshot sync for Lock Screen and Spaces.
  - **Self-Hosted Password-Protected Hub & Direct In-App Update Feed (`UpdateService` / `Scripts/publish_games_release.sh`)**:
    - Switched the in-app updater feed from GitHub Releases API to MacSuite's self-hosted signed DMG update feed (`https://games.snumood.com/api/macsuite-feed/latest.json`) with strict HTTPS host allowlist and HTTP 2xx validation so existing users keep receiving 1-click in-app updates even after the GitHub repository becomes private.
    - Added `Scripts/publish_games_release.sh` to automatically verify signed DMGs, archive clean source `.tar.gz`, generate `SHA256SUMS`, and publish both the login-protected release hub and the DMG-only update feed on every release.
- MacSuite v1.18.1:
  - **Sky Observatory — Universal Multi-Display Coverage (Including Extended Auxiliary Displays) & Rich Celestial Atlas UI (`SkyObservatorySupport` / `SkyObservatoryService` / `SkyObservatoryNASAGallery` / `SkyObservatorySettings` / `observatory.html` / `observatory.js`)**:
    - **Guaranteed All-Display Wallpaper & Screen Saver (Primary + External + Extended Virtual Displays)**: Enforced all-display coverage across live wallpaper, live screen saver, static snapshots, and lock-screen sync; overrode `constrainFrameRect` on both `SkyDesktopWallpaperWindow` and `SkyScreenSaverWindow` with explicit `screen:` initialization and `orderFrontRegardless()` ordering above the system WallpaperAgent layer (strictly below desktop icons). Added `CGDisplayRegisterReconfigurationCallback`, wake/hotplug coalesced reconciliation (`SkyObservatoryDisplayReconciler`), in-place screen-saver surface reconciliation on monitor hotplug, and per-display Quartz-coordinate fullscreen pause detection so a window on one monitor never stalls another. Removed `document.hidden` throttling in `observatory.js` so secondary/extended monitors never freeze.
    - **Rich, Non-Overlapping Celestial Atlas Typography Across Every Mode (`Ground`, `Earth`, `Celestial Sphere`, `Cycle`, `NASA Photos`)**: Enabled delicate constellation lines, planets, deep-sky objects (`DSO`: Messier/NGC nebulae, galaxies, star clusters with catalog tags & light-year distances), seasonal asterisms (`Big Dipper`, `Summer/Winter/Spring Triangle`, `Great Square`), lunar phase names + illumination %, and 333 named stars with real B-V spectral color dots, Bayer designations, magnitudes, and parallax-derived distances across **all** 3D modes (including `Earth` mode with exact ray-sphere Earth-disc occlusion so labels never clutter over Earth). Enriched `#hud` with a live visible-sky summary line and upgraded NASA Photo cards with catalog ID badges (`M31`, `NGC 3324`, etc.) and bilingual astronomical titles.
- MacSuite v1.18.0:
  - **External Monitor Crisp HiDPI Mirroring & Virtual Display Sleep/Wake Protection (`VirtualDisplaySupport` / `VirtualDisplayService` / `DisplayModeService` / `DisplayModeSettings`)**:
    - **1-Click External Monitor HiDPI Mirroring**: Mirror any physical non-HiDPI external monitor (1080p, QHD 1440p, 3440×1440 ultrawide, etc.) onto an aspect-ratio-matched 2× HiDPI virtual display (`CGConfigureDisplayMirrorOfDisplay`) with fractional scale chips (`100%`, `85%`, `75%`, `67%`, `50%`), automatic 15-second floating rollback HUD confirmation, and guaranteed unmirror-before-teardown safety.
    - **Sleep / Wake Safe Disconnect & Reconnect**: Observes `NSWorkspace.willSleepNotification` and `NSWorkspace.didWakeNotification` to cleanly unmirror and detach the virtual display before Mac sleep, then restore automatically after wake — preventing macOS sleep/wake black screens, broken mirror sets, and WindowServer freezes.
    - **Instant Pause / Reconnect Toggle**: Disconnect or reconnect the virtual display (and any active HiDPI mirror) in one click without losing saved resolution, activation mode, or mirror preferences.
- MacSuite v1.17.3:
  - **Repository-Wide Trademark & Legal Compliance Hygiene**:
    - Standardized Notch Bar naming (`Notch Bar` / `노치 바` / localized equivalents) across UI strings, all 15 localizations, search keywords, and documentation.
    - Removed third-party commercial utility trademarks and competitor comparison copy across Settings UI, search aliases, `README.md`, `README.ko.md`, `CHANGELOG.md`, `docs/`, and code comments while preserving 100% of app features, preferences, and runtime conflict-safety checks.
    - Updated `NOTICE` and `TRADEMARKS.md` with complete attributions for bundled libraries/datasets (`cgif`, `world-atlas`/Natural Earth, `Three.js`, Yale BSC/IAU, Stellarium, GeoNames, NASA, ESA) and clear non-bundling license disclosures for optional user-installed engines/models (`rhwp`, `LibreOffice`, `Pandoc`, `pdf2docx` MIT / `PyMuPDF` AGPL-3.0, `rclone`, `yt-dlp`, `FFmpeg`, `cloudflared`, `Supertonic`, `OmniVoice`).
    - Added clearer copyright and third-party platform terms compliance notices in YouTube Downloader, AI Playlist DJ, `PDFFileToolsSettings`, `README.md`, `README.ko.md`, and `TRADEMARKS.md`.
- MacSuite v1.14.0:
  - **AI YouTube Playlist DJ — Configurable X-Song Commentary Interval, Voice-Style Name Sync, Direct YouTube URL Background Player & Anti-YouTube-Clutter Speech Sanitizer (`AIPlaylistSupport` / `AIDJVoiceSupport` / `AIDJVoiceStyleCatalog` / `AIDJVoiceService` / `AIPlaylistService` / `AIPlaylistSettings` / `AIPlaylistStrings`)**:
    - **Configurable Commentary Interval (Every 1–10 Songs)**: Added `commentaryIntervalTracks` (`1...10`, default `1`) so users can have the DJ summarize recent tracks and introduce the next track every X songs instead of speaking before every single track.
    - **Automatic Host Name Sync on Voice Style Pick (Still User-Editable)**: Picking any of the 30 Supertonic-3 voice styles (or a duo preset) now automatically updates the host's display name to match the selected style (`태성`, `서연`, `다솜`, etc.), while keeping the name text field freely editable at any time.
    - **Direct YouTube URL Background Playback & Targeted Queue Import**: Added a dedicated **유튜브 주소 바로 재생 · 재생목록 추가** card (plus smart URL auto-detection in the main box) supporting `youtube.com/watch`, `youtu.be`, `music.youtube.com`, `shorts`, and `playlist?list=` URLs — play any URL immediately in the background even with no playlist, or add only that song / only that URL's playlist to the queue.
    - **Song-Centered DJ Speech (Zero YouTube Upload Clutter)**: Upgraded `cleanTrackDisplayMetadata`, `cleanSpokenTrackTitle`, `cleanSpokenArtistName`, `sanitizeForTTS`, `parseInnerTubePlaylistSongs`, and the LLM curation/postcard prompts to strip YouTube pipe promo tails (`| 구독과 좋아요…`, `| 4K`), `#hashtags`, `@mentions`, timestamps, emojis, `[MV]`/`(Lyrics)`/`[Eng Sub]`/`- 주제`/`Official` clutter, and duplicate artist prefixes so the DJ speaks strictly about the song, artist, and music.
  - **Reliable Battery Limit Helper Registration with Privileged LaunchDaemon Fallback (`BatteryLimitSupport` / `BatteryLimitService` / `EnergySettings` / `BatteryLimitStrings`)**:
    - Fixed cases where `SMAppService.daemon` failed or stalled on locally signed builds or wedged macOS Background Task Management (`BTM`) state by adding unstable-location detection (DMG / App Translocation), one-shot `SMAppService` reset retry, and automatic + 1-click **관리자 암호로 직접 등록** fallback installing the exact signed helper into `/Library/PrivilegedHelperTools` & `/Library/LaunchDaemons` while preserving strict mutual XPC code-signing verification and safe restore-before-unregister teardown.
  - **Universal Favorites — Register ANY Menu in Favorites (`QuickStripSupport` / `MacSuiteQuickStrip` / `SettingsView` / `PanelLayout` / `Defaults` / `SettingsBackupSupport`)**:
    - Lifted the previous 14-item Favorites limit: every `AppFeature` (all 97 modules), focused sub-menu (`SettingsSectionAnchor`), and core Settings page (`General`, `Features`, `Monitor`, `Shortcuts`, `Advanced`, `About`, `Release Notes`) can now be pinned, searched, reordered, and removed via the Menu Panel Favorites editor **and** by right-clicking any item in the Settings sidebar.
- MacSuite v1.13.0:
  - **High-Fidelity Multi-Engine Document Converter Overhaul (`DocumentConversionEngineSupport` / `PDFFileToolsService` / `PDFFileToolsSupport` / `HWPDocumentSupport` / `PDFFileToolsSettings`)**:
    - Replaced the lossy `textutil` + CoreText `CTFramesetter` document pipeline with an automatic multi-engine layout-preserving router routing across open-source local engines (`edwardkim/rhwp`, `LibreOffice`, `jgm/pandoc`, and `ArtifexSoftware/pdf2docx`).
    - **HWP / HWPX Layout-Preserving Conversion (`rhwp` v0.9.2 + `LibreOffice H2Orestart` + WebKit fallback)**: Supports 1-click SHA-256-verified installation of `edwardkim/rhwp` v0.9.2 (`macos-aarch64`, MIT) right inside **Settings › PDF · 파일 변환 › 파일 변환**, delivering full HWP 5.0 / HWPX typesetting fidelity (tables, merged cells, equations, images, headers/footers) for `HWP/HWPX → PDF`, `HWP ↔ HWPX`, `HWP/HWPX → Markdown` (preserving `_assets` images), multi-step `HWP/HWPX → DOCX`, and `PDF → editable HWPX/HWP`. Upgraded built-in `HWPDocumentSupport` fallback to preserve HWPX `colSpan`/`rowSpan` and render via WebKit A4 PDF instead of CoreText.
    - **DOC / DOCX / PPTX / XLSX / ODT / RTF / HTML / Markdown Layout Preservation**: Automatically routes Office documents through `LibreOffice` (`soffice --headless` with isolated temp profile) for full Word/Excel/PowerPoint tables, images, and styles; routes Markdown/DOCX/HTML/RTF structural conversions through `Pandoc` (`-t gfm --wrap=none`, never `textutil -convert txt`); and renders HTML/Markdown/Text to true paginated A4 PDFs via offline, JS-disabled, network-blocked macOS **WebKit (`WKWebView.printOperation`)** with full GFM pipe table support.
    - **PDF → Editable Documents (`DOCX` / `HWPX` / `HWP` / `HTML` / `MD` / `ODT` / `RTF` / `TXT`)**: Added PDF as a first-class converter input with automatic routing through `pdf2docx` (optional 1-click isolated venv install), `LibreOffice` (`writer_pdf_import`), `rhwp import-pdf`, `MarkItDown`, `pdftotext`, and a layout-aware built-in PDFKit structure extractor.
    - **Conversion Engines UI & Live Route Preview**: Added a **문서 서식 보존 변환 엔진 (오프라인)** status card and live per-conversion engine & fidelity badge showing exactly which engine runs and offering 1-click engine installs.
  - **Ergonomic Capture & Screen OCR Default Shortcuts (`GlobalShortcut` / `Defaults` / `ScreenshotSettings`)**:
    - Assigned conflict-free default shortcuts on the `⌥⌘` number layer (enabled by default, fully customizable by the user): **`⌥⌘3`** Full Screen Capture, **`⌥⌘4`** Area Selection Capture, **`⌥⌘6`** Copy Text from Screen (OCR), and **`⌥⌘7`** Scrolling Capture.
- MacSuite v1.12.0:
  - **Finder Right-Click Copy Absolute Path & Top-Level Direct Menu Options (`FinderContextMenuProtocol` / `MacSuiteFinderSync` / `FinderContextMenuService` / `CutPasteSettings` / `FinderContextMenuStrings`)**:
    - **Copy Absolute Path (`절대 경로 복사` / `Copy Absolute Path`)**: Added 1-click POSIX absolute path copy for single files/folders, multi-selections (newline-separated `\n`), and empty folder backgrounds (`현재 폴더 절대 경로 복사` / `Copy Folder Path` via `FIMenuKind.contextualMenuForContainer`). Preserves logical POSIX paths (including symlinks without rewriting `/tmp` to `/private/tmp`), runs immediately in the background without stealing focus from Finder, and shows a confirmation HUD toast.
    - **Direct Top-Level Right-Click Pinning (No Submenu Hover Needed)**: By default (`topLevelCopyPath = true`), `절대 경로 복사` appears directly at the top level of Finder's right-click menu (never duplicated inside `MacSuite >`) so you can click it immediately without entering a submenu tree.
    - **Optional Full Top-Level Flatten Mode (`flattenSubmenu`)**: Added a toggle (**모든 항목을 우클릭 최상위에 바로 표시 (하위 메뉴 없음)** / **Show all actions directly in right-click menu (no submenu)**) in **Settings › Finder 우클릭 메뉴** so users who prefer zero submenu nesting can place all enabled MacSuite actions directly in Finder's top-level right-click menu.
    - Updated Settings search indexing and bilingual discovery keywords (`절대경로`, `절대 경로 복사`, `경로 복사`, `최상위`, `Copy Path`) plus Settings Backup export for all 13 Finder context menu preferences.
- MacSuite v1.11.1:
  - **Fixed Infinite In-App Self-Update Loop & Enforced Signed Release DMG Packaging (`build.sh` / `UpdateInstallerSupport` / `UpdateService` / `MenuPanelView` / `SettingsView`)**:
    - Fixed the root cause where an unsigned `MacSuite-1.11.0.dmg` failed the in-app updater's strict leaf-certificate verification (`fail-dmg-verify`), silently relaunching the previous version and re-offering the same update indefinitely whenever notifications were muted.
    - Added `./build.sh --package` which always signs the release DMG with the exact same signing identity as `MacSuite.app`, cryptographically self-verifies `codesign -v --strict -R="certificate leaf = H\"<app-leaf-sha1>\""` against the staged bundle before outputting assets (hard-failing on any unsigned or mismatched DMG), and builds `SHA256SUMS.txt`.
    - Surfaced post-quit installer failure markers (`UpdateService.lastInstallFailureCode`) visibly inside both the Menu Panel `UpdateBanner` and Settings Update card with localized failure explanations (`UpdateInstallerSupport.failureReason`) and a direct **GitHub에서 직접 다운로드 / Download from GitHub** fallback button so users are never stuck in a silent retry loop.
    - Cleaned up `run_pluginkit` inside `UpdateInstallerSupport.installerScript()` to use explicit positional dispatch instead of `"$@"`, fixing the elevated installer script argument-reuse invariant (`UpdateFeatureTests` 100% pass).
- MacSuite v1.11.0:
  - **Settings Discoverability, Updated Feature Descriptions & Searchable Features Hub (`SettingsDiscoverySupport` / `SettingsSearchSupport` / `SettingsDirectory` / `SettingsView` / `FeatureHubSettings` / `CutPasteSettings`)**:
    - **Renamed `잘라내기 및 붙여넣기` to `Finder 우클릭 메뉴` (`Finder Right-Click Menu`) & Indexed All Right-Click Actions**: Renamed the sidebar & Features Hub entry from `잘라내기 및 붙여넣기` (`Cut & paste`) to **`Finder 우클릭 메뉴` / `Finder Right-Click Menu`** with a Finder menu icon (`filemenu.and.selection`), updated the combined page header to **`Finder 우클릭 · 단축키` / `Finder Menu & Shortcuts`**, added an overview header & explicit section headers on `CutPasteSettings`, and indexed all 9 Finder context-menu toggles (`압축 관리`, `임시 파일 전송`, `빠른 원클릭 변환`, `파일 변환기`, `PDF 도구`, `미디어 압축`, `이미지 OCR`, `앱 완전 제거`, `선반에 담기`) directly to the `.finderContextMenu` section anchor.
    - **Refreshed Feature Descriptions Across Settings & Quick Strip**: Updated `FeatureHubStrings` (`descFinderCutPaste`, `descMediaTools`), `PDFFileToolsStrings` (now highlights **PDF 챕터별 분할(목차·북마크)** alongside visual edit, HWP/file conversion & built-in archive management), `MenuBarOrganizerStrings` (now highlights ⌘-drag menu bar icon hiding), `CloudDriveMountStrings` (all 18 SMB/SFTP/WebDAV/S3/Official Google Drive form labels localized & indexed), and `MacSuiteQuickStrip` (`PDF 편집 · 변환 · 압축`).
    - **Smarter Bilingual Settings & Command Bar Search**: Added `FeatureDiscoverySupport` bilingual discovery keywords (`메뉴바 정리`, `압축`, `오디오 데크`, `챕터 분할`, `SMB`, `SFTP`, `WebDAV`, `Cloudflare R2`, `우클릭`, `임시 파일 전송`, etc.), Korean space-insensitive matching (`구글드라이브`, `우클릭메뉴`, `챕터분할`, `아이콘숨기기`), and multi-word AND matching (`pdf 챕터`, `우클릭 압축`).
    - **Disabled Features Stay Discoverable**: Searching for a feature that is currently turned off (e.g. `메뉴바 숨기기` when `메뉴바 아이콘 정리` is uninstalled) now surfaces it clearly under **기능 (Features)** with a subtle **`꺼짐` / `Off`** badge and routes directly to its row in the Features hub for 1-click installation, plus sidebar tooltips and a friendly empty search state.
    - **In-Page Features Hub Search & Filter (`설정 › 기능`)**: Added an instant search bar (matching titles, descriptions, and bilingual keywords) plus **`전체` / `설치됨` / `미설치 · 꺼짐`** filter pills right inside Settings › Features so users can easily discover every capability in MacSuite.
- MacSuite v1.10.1:
  - **Eliminated Duplicate `MacSuite >` Submenus in Finder Right-Click Menu (`FinderContextMenuProtocol` / `FinderContextMenuService` / `UpdateInstallerSupport` / `build.sh`)**:
    - Fixed an issue where updating or replacing `MacSuite.app` while `MacSuiteFinderSync.appex` was enabled caused macOS `pkd`/Finder to spawn multiple duplicate `MacSuiteFinderSync` XPC pairs (rendering `MacSuite >` 2–3 times in Finder's context menu).
    - `FinderContextMenuService` now automatically inspects `pluginkit -m -v -A -D` and running extension processes on startup (and on manual re-register), unregisters stale non-canonical paths, and runs a clean `pluginkit -e ignore` → terminate & wait → `pluginkit -a` → `pluginkit -e use` reset whenever duplicates are detected.
    - `UpdateInstallerSupport` and `build.sh` now pause FinderSync (`ignore` + terminate) before mounting/staging/swapping the bundle and re-enable it cleanly only after the DMG is detached and temporary `.update-new`/`.update-old` copies are removed.
- MacSuite v1.10.0:
  - **PDF Chapter Splitter — Embedded Bookmarks, Visual Page Split Picker, Text Heading Auto-Detection & Batch PDF/ZIP Export (`PDFChapterSplitSupport` / `PDFFileToolsService` / `PDFChapterSplitView` / `PDFFileToolsSettings`)**:
    - Added a dedicated **챕터별 분할 (Chapter Split)** workspace tab inside **PDF · 파일 변환 · 압축 관리** running 100% locally on macOS (zero uploads, lossless `PDFKit` page copy with per-chapter `autoreleasepool` for large textbooks, academic proceedings, and manuals).
    - **Automatic Embedded Bookmark (`PDFOutline`) Recognition**: Extracts embedded PDF Table of Contents with selectable outline depth (`Level 1` / `Level 2` / `Level 3` / `All`), automatic front-matter (`표지 및 앞부분`) inclusion toggle, and same-page deduplication preferring shallower headings.
    - **Bookmark-less Text Heading Auto-Detection & Even Split**: Scans page text off the main thread for standard Korean/English headings (`Chapter N`, `Part N`, `Appendix`, `제N장`, `부록`) while filtering out TOC dot-leader lines, plus quick even N-page splitting and manual page-number split entry.
    - **Interactive Visual Page Browser**: Paginated 12-page thumbnail strip + large page previewer with slider scrubbing and 1-click scissors (`✂`) chapter boundary toggles on any page, backed by a single-document cached thumbnail renderer on `thumbQueue`.
    - **Inline Chapter Editing & Flexible Export**: Rename chapters inline with live zero-padded sanitized filename previews (`01_...pdf`), check/uncheck specific chapters, merge with previous chapter, export a single chapter in 1 click, or batch export as **Individual PDFs Folder**, **Clean UTF-8 ZIP (`ditto --norsrc`, zero `__MACOSX` clutter)**, or **PDFs + ZIP**.
- MacSuite v1.9.0:
  - **Unified Cloud & Network Drive Hub — Official Google Drive Quick Hub, Native Tailscale SMB, SFTP, WebDAV & S3/Cloudflare R2 (`CloudDriveMountSupport` / `CloudDriveMountService` / `CloudDriveMountSettings` / `MacSuiteQuickStrip`)**:
    - **Official Google Drive for Desktop Hub (Recommended for <=4 Accounts)**: Automatically detects `/Applications/Google Drive.app` and every connected `~/Library/CloudStorage/GoogleDrive-*` account, surfacing 1-click **Open in Finder** actions right inside Settings and the Menu Bar **Favorites** Quick Bar (zero OAuth `403 rate_limit_exceeded` blocks, native Apple File Provider sleep/wake).
    - **Native macOS SMB (Tailscale Mac / NAS)**: Mounts SMB shares natively into `/Volumes/<share>` via Apple's `NetFS.framework` (`NetFSMountURLSync` + macOS Keychain, zero `rclone`) with a 1-click **Online Tailscale Peer Picker** and native Finder Sidebar Locations integration.
    - **SFTP (Mac Pro / VM / Linux Servers), WebDAV (Synology / Nextcloud / Koofr / pCloud), and S3 (Cloudflare R2 / AWS / MinIO / B2)**: Full non-interactive multi-protocol local mounting with SSH key picker, optional bucket/remote subpath targeting, Cloudflare R2 `region=auto` & `no_check_bucket` presets, `rclone obscure -` stdin-only password obscuring, and zero-argv Keychain secret injection (`RCLONE_CONFIG_<REMOTE>_PASS` / `ACCESS_KEY_ID` / `SECRET_ACCESS_KEY`).
    - **Reusable Personal Google OAuth Default**: Save your personal Google Cloud OAuth Client ID/Secret once in Keychain to automatically apply it to all `rclone` Google Drive accounts and permanently avoid `oauth@rclone.com` `403 rate_limit_exceeded` blocks.
- MacSuite v1.8.0:
  - **Classic Audio Deck — Classic Desktop Audio Player (`WinampPlayerSupport` / `WinampPlayerService` / `WinampDeckView` / `WinampPlayerSettings` / `WinampPlayerStrings`)**:
    - Added a full local MP3, FLAC, M4A, AAC, WAV, and AIFF classic desktop audio player, featuring a brushed dark metallic bezel, green LCD elapsed/remaining timer, scrolling marquee track readout, kbps/kHz badges, volume/balance sliders, real-time 20-band Accelerate `vDSP_DFT` FFT spectrum analyzer with peak-hold gravity (zero-allocation pre-allocated buffers, automatically gated when hidden or windowshaded), working 10-band graphic EQ (`AVAudioUnitEQ`, 60 Hz–16 kHz) with preamp and 12 presets, M3U/M3U8 playlist import/export, drag-and-drop files & folders, `MacSuiteAudioCoordinator` integration, macOS Now Playing & media-key support (`MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`), and a detachable always-on-top floating classic window with top-edge-anchored Windowshade mode.
  - **Cloud Drive Mount — Multi-Account Cloud & Network Drive Local Mount (`CloudDriveMountSupport` / `CloudDriveMountService` / `CloudDriveMountSettings` / `CloudDriveMountStrings`)**:
    - Added multi-account Google Drive mounting into Finder (`~/CloudDrives/<DriveName>`) powered by macOS native NFS (`rclone nfsmount`) with zero `sudo`, zero macFUSE kernel extension, and full Apple Silicon compatibility.
    - Supports per-account Display Name (NFC Unicode sanitized), Read-Only toggle, VFS Cache Mode (`full` / `writes` / `minimal`), Auto-Mount on launch, `Shared with me`, Shared Drive (Team Drive) ID, optional custom OAuth Client ID/Secret (passed strictly via environment variable, never `argv`), live Google Drive quota bars, Keychain-encrypted isolated `0600` `rclone.conf`, OAuth token/secret redaction in error diagnostics, `.metadata_never_index` Spotlight protection, and `getfsstat` stale NFS mount cleanup on startup.
  - **Temporary File Share Title Fix & Multi-Connection Chunked Resumable Large-File Downloads (`TailscaleFileShareSupport` / `TailscaleFileShareService` / `TailscaleFileShareStrings` / `TailscaleFileShareSettings` / `ResumableDownloadSupport` / `ResumableDownloadService`)**:
    - Corrected the misleading `"파일 임시 공유 (Tailscale)"` title and descriptions across all supported languages to `"파일 임시 공유 (Cloudflare · Tailscale)"` / `"Temporary File Share (Cloudflare · Tailscale)"` so they accurately reflect the default Cloudflare Quick Tunnel sharing path alongside Tailscale Funnel/Tailnet and LAN.
    - Upgraded the local share HTTP server with strong `ETag` (`stat` inode + size + mtime), RFC 9110 `If-Range` validation, `Content-Encoding: identity`, `Cache-Control: no-store, private, no-transform`, and an authenticated `?meta=1` transfer metadata endpoint.
    - Upgraded the zero-install browser download landing page with a File System Access API (`showSaveFilePicker`) 8 MiB × 4-worker parallel chunked auto-retrying resumable downloader (with pause/resume and copyable `curl -L -C -` fallback) and added a built-in native MacSuite multi-connection segmented resumable downloader (`ftruncate` + `pwrite` + `fsync` + atomic `.macsuite-resume.json` checkpoints + strict HTTP `206`/`Content-Range` verification + quarantine xattr + atomic `RENAME_EXCL` commit) right inside the Temporary File Share page.
- MacSuite v1.7.0:
  - **Built-in Archive Manager & Finder Right-Click Compression / Extraction (`ArchiveManagerSupport` / `ArchiveManagerService` / `ArchiveManagerView` / `FinderContextMenuProtocol` / `FinderContextMenuService` / `CSystemBridge`)**:
    - Added full Finder right-click (`MacSuite >`) archive actions for any file, folder, or archive: **스마트 압축 풀기 (Smart Extract)**, **여기에 바로 풀기 (Extract Here)**, **압축 파일 미리보기… (Preview Archive)**, **ZIP으로 빠르게 압축 (Quick Compress to ZIP)**, **압축 설정 · 암호 넣기… (Compress with Options & Password)**, and **각 항목을 개별 ZIP으로 압축 (Separate ZIP per Item)**.
    - Added a full **압축 관리 (Archive Manager)** tab inside `PDF · 파일 변환 · 압축 관리` (and replaced the legacy `.pickerStyle(.segmented)` tab bar with leak-free pill tabs) supporting ZIP, 7Z, TAR.GZ, TAR.XZ, TAR.ZST, TAR.BZ2, and TAR creation, compression levels, password protection with native `NSSecureTextField` modal on Finder extraction, 7Z filename header encryption & split volumes (auto-detected when `7zz` is installed), automatic `.DS_Store` / `__MACOSX` / `._*` AppleDouble exclusion for Windows compatibility, archive entry preview with search and selective extraction, integrity testing, and automatic Windows Korean **CP949** ZIP filename repair via pure-Swift ZIP Central Directory parsing (`UTF-8` → `0x7075` → `CP949`).
    - Hardened every archive operation: passwords are fed strictly over an isolated PTY (`macsuite_pty_run_with_password`) with `TCSAFLUSH`-safe timing, `ECHO` disabled, `memset_s` memory wiping, and zero passwords in `argv`/environment/logs; extraction runs inside a private `0700` staging directory with Zip-Slip, symlink-escape, device/FIFO/setuid stripping, 50k entry / 64 GiB / 200× zip-bomb guards, `com.apple.quarantine` propagation (`XATTR_NOFOLLOW`), and atomic `renamex_np(..., RENAME_EXCL)` commits.
  - **Tailscale Extended Secondary Monitor — Wireless iPad, iPhone, Mac & Windows Extended Display Over Tailscale (`TailscaleDisplaySupport` / `TailscaleDisplayService` / `TailscaleDisplayCardView` / `DisplayModeSettings` / `TailscaleQuickSettings` / `MacSuiteQuickStrip`)**:
    - Turns any Tailscale-connected device (iPad, iPhone, another MacBook, Windows PC, or Android) into a real macOS extended secondary monitor with **zero client app installation** via a built-in browser/PWA viewer and scannable QR code.
    - Creates a dedicated second `CGVirtualDisplay` with distinct hardware identity (`0x4D53`/`0x5645`, serial `0x4D53_0002`, `"MacSuite Extended Display"`, excluded from headless physical-display detection), arranges it flush to the Right / Left / Above / Below of the primary display, supports device-tailored presets (iPad Pro 13"/11", iPad mini, iPhone Landscape, MacBook 16:10, Windows FHD, QHD, 21:9) plus 1-click client viewport Auto-Fit, and streams via ScreenCaptureKit (`SCStream`) with idle-frame skipping, dedicated hardware ImageIO JPEG encoding, and sliding-window ACK backpressure.
    - Hardened strictly to Tailscale: both HTTP and native `NWProtocolWebSocket` listeners bind exclusively to the local Tailscale IPv4 (`100.64.0.0/10`), enforce CGNAT/ULA/loopback peer allowlists, DNS-rebinding `Host` checks, CSWSH `Origin` checks, 128-bit fragment-only (`#t=`) session tokens with constant-time compare + per-IP failure rate limiting, strict teardown order (`SCStream.stop` → listeners → `CGVirtualDisplay`), and opt-in remote touch/mouse input (default OFF, strictly clamped to the extended monitor's global bounds).
- MacSuite v1.6.9:
  - **Complete macOS Display Resolution Ladder for Headless Virtual Display (`VirtualDisplaySupport` / `DisplayModeSupport` / `DisplayModeSettings`)**:
    - Expanded `VirtualDisplayPresetCatalog` to cover the complete macOS System Settings ("Show all resolutions") scaling ladders across every aspect ratio:
      - **32:9 Super-Ultrawide (49" DQHD full ladder)**: `5120×1440`, `4608×1296`, `4096×1152`, `3840×1080`, `3360×946`, `3200×900`, `3008×846`, `2560×720`, `2304×648`, `2048×576`, `1920×540` (both HiDPI Retina and 1× low-res modes, plus 120 Hz options for primary modes).
      - **21:9 Ultrawide**: added intermediate scaled steps `4096×1728`, `3360×1440`, `3008×1260`, `2304×960` alongside `5120×2160`, `3840×1600`, `3440×1440`, `2560×1080`, `1920×800`, `1720×720`.
      - **16:9 / 16:10 / 4:3 / 5:4 / 3:2 / Portrait**: added `6016×3384`, `5120×2880`, `3360×1890`, `3008×1692`, `2304×1296`, `1440×810`, `960×540`, `3360×2100`, `2304×1440`, `2048×1280`, `1512×982`, `1470×956`, `1440×900`, `1280×800`, `840×525`, `1344×1008`, `1280×1024`, `1280×960`, `1152×864`, `1024×768`, `800×600`, and `1080×1920`.
    - Lowered the minimum desktop height threshold in `DisplayModeCatalog` and `VirtualDisplayCustomResolution` from `600` to `500` (still filtering legacy `640×480`) and allowed Apple scaled heights like `840×525` and `1710×1107` in custom resolutions so every standard macOS scaled mode within the active GPU pixel tier is selectable in MacSuite Settings, macOS System Settings, and RustDesk (with curated favorites in the Menu Panel Quick Strip).
- MacSuite v1.6.8:
  - **Built-in Headless Virtual Display — Ultrawide, MacBook 16:10, 4K, HiDPI & Custom Resolutions Without a Dummy Plug (`VirtualDisplayBridge` / `VirtualDisplaySupport` / `VirtualDisplayService` / `DisplayModeService` / `DisplayModeSettings` / `MacSuiteQuickStrip`)**:
    - Added a runtime-resolved, ARC-safe CoreGraphics `CGVirtualDisplay` engine (`Sources/CSystemBridge/VirtualDisplayBridge.m`) with fixed virtual hardware identity (`0x4D53`/`0x5644`), `@try/@catch` SPI protection, lock-free teardown ordering, and 4-tier Apple Silicon pixel-pipe fallback (`7680×4320 → 6016×3384 → 5120×2880 → 3840×2160`), enabling headless Macs accessed via RustDesk or Screen Sharing to run rich resolutions with zero HDMI dummy plug and zero powered-on monitor.
    - Supports 3 activation modes (`Off`, `Auto When Headless` with 3-second hysteresis + trailing suppression recheck + wake recovery, and `Always On` for HDMI monitors that keep EDID alive when powered off), 21:9 Ultrawide (`3440×1440`, `3840×1600`, `2560×1080`, `5120×2160`, `1920×800`/`1720×720` Retina), 32:9 Super-Ultrawide (`3840×1080`, `5120×1440`, `2560×720` Retina), 16:9 Standard (`1280×720`–`3840×2160`), 16:10 MacBook ratios (`1680×1050`, `1710×1107`, `1728×1117`, `1920×1200`, `2560×1600`, `2880×1800`), 3:2 / 4:3 / Portrait, HiDPI 2× & 60/120 Hz controls, and up to 16 validated custom even-pixel resolutions (`800×600`–`7680×4320`).
    - Protects every live virtual display resolution switch, custom-resolution recreate, unconfirmed first activation, and "Make Main Display" origin change with a 15-second automatic rollback countdown + centered floating confirmation HUD (`Enter` to keep, `Esc` to revert), automatic prior-display recovery if a custom recreate fails, `.forSession`-only CoreGraphics commits (preventing stale WindowServer prefs), bounded exponential-backoff recovery on unexpected terminations, and 1-click quick-switch presets right inside the Menu Panel Quick Strip.
    - Replaced the legacy `.pickerStyle(.segmented)` rotation control in `DisplayModeSettings` with a pure-SwiftUI `DisplaySegmentedChoice` pill selector to prevent macOS 26 `SystemSegmentedControl` `ObservationRegistrar` leaks.

### Fixed & Improved
- MacSuite v1.8.6:
  - **Eliminated Recurring macOS `"서버 연결이 중단되었습니다."` (`KernelEventAgent`) Alerts on Cloud Drive Mount (`CloudDriveMountSupport` / `CloudDriveMountService`)**:
    - Passed macOS-tuned `mount_nfs` `-o` options to `rclone nfsmount` (`soft`, `intr`, `locallocks`, `noquota`, `timeo=100`, `retrans=6`, `deadtimeout=30`, `mutejukebox`) so slow Google Drive API calls no longer trip XNU's 1-second hard-mount `VQ_NOTRESP` alarm, dead `lockd`/`rquotad` RPCs are eliminated, and any crashed mount auto-cleans in 30 seconds instead of wedging until reboot.
    - Cleanly unmounts active localhost NFS drives in ~15 ms on `NSWorkspace.willSleepNotification` BEFORE macOS freezes `rclone`, then silently remounts them on `didWakeNotification` (eliminating sleep/DarkWake disconnect popups on MacBooks).
    - Holds a `.userInitiatedAllowingIdleSystemSleep` `ProcessInfo` activity token strictly while mounts are active so macOS App Nap never throttles background `rclone` NFS responses while still allowing normal Mac sleep.
    - Automatically expires `EBUSY` path blocks after 60s (and on wake) once `getfsstat` confirms the primary folder is free, allowing drives to return cleanly from `<name> (2)` back to `<name>`.
- MacSuite v1.8.5:
  - **Independent First-Tab Customizable Favorites (`즐겨찾기`) & Cleaner Menu Panel Header (`PanelLayout` / `MenuPanelView` / `MacSuiteQuickStrip` / `QuickStripSupport`)**:
    - Promoted `MacSuiteQuickStrip` into its own independent first tab (`PanelSectionID.favorites`, `star.fill`) right before Keep Awake & Volume Mixer so the first screen shows only your pinned favorites, while Keep Awake / Volume Mixer / System tabs each get the full popover height cleanly.
    - Removed the decorative top BrandMark header icon (`MenuPanelHeader`) from the Menu Panel popover to reclaim ~48 pt of vertical space.
    - Added inline **편집 (Edit)** customization right inside the Favorites tab: check only frequently used tools to pin them in the 2-column grid, reorder them up/down, and access unchecked tools anytime from the compact **더보기 (N) / More (N)** dropdown menu right next to Edit.
  - **Zero-Click `EBUSY (exit status 16)` Auto-Recovery & Effortless Finder Access for Cloud Drive Mount (`CloudDriveMountService` / `CloudDriveMountSupport` / `CloudDriveMountSettings` / `MacSuiteQuickStrip`)**:
    - Automatically retries up to 2 sibling fallback folders (`<name> (2)`, `<name> (3)`) inside the same mount action whenever macOS NFS returns `EBUSY (exit status 16)` (plus a 150 ms kernel vnode settle after stale unmount), so users never need to click Mount twice.
    - Added **Auto-Open Finder on Connect** (enabled by default for manual connects/new accounts; quiet for background login/wake mounts), optional lifecycle-managed **Desktop Shortcuts** (`~/Desktop/<DriveName>` symlinks tagged with explicit MacSuite ownership xattr and verified strictly inside `~/CloudDrives/` before creation/removal), a 1-click **Reveal for Sidebar (`⌃⌘T`)** button, clickable mount paths + 1-click copy path, a direct **Open in Finder** action on the connected banner, and a 1-click **Cloud Drive Quick Bar** right inside the MacSuite Menu Bar panel to open or connect any drive immediately.
- MacSuite v1.8.4:
  - **Fixed macOS NFS `EBUSY (exit status 16)` Mount Failure & Busy-Unmount Hangs (`CloudDriveMountService` / `CloudDriveMountSupport`)**:
    - Reversed macOS NFS unmount order to run `/sbin/umount` → `/sbin/umount -f` **while `rclone` is still alive** (unmounting in ~15 ms even with open files in Finder/Classic Audio Deck) and removed `/usr/sbin/diskutil unmount force` (which hung indefinitely on busy macOS NFS mounts), then cleanly terminating `rclone` and any verified orphan `rclone nfsmount` processes.
    - Eliminated the false `"Mounted"` blue banner race caused by pre-existing stale mounts: `mountSync` now verifies the target path is unmounted before launching `rclone`, requires both the new `NFS Server running at` banner and kernel mount presence plus a settle check, clears stale `statusMessage` banners on error, and automatically falls back to a clean sibling folder (`<name> (2)`) if an older crash left the primary folder kernel-wedged (`EBUSY 16`).
- MacSuite v1.8.3:
  - **Major Reliability Overhaul for Cloud Drive Mount (`CloudDriveMountSupport` / `CloudDriveMountService` / `CloudDriveMountSettings`)**:
    - Replaced blocking `statfs(path)` checks with 100% non-blocking `getfsstat(..., MNT_NOWAIT)` + NFC/NFD Korean canonical path normalization so dead or stale localhost NFS mounts can never freeze the service or mis-detect mounted drives.
    - Upgraded `rclone nfsmount` flags for real-world macOS stability and streaming performance: disk-backed NFS handle cache (`--nfs-cache-type disk --nfs-cache-handle-limit 1000000`, preventing `ESTALE` stale handle errors in large drives), `--ask-password=false`, `--volname`, `--noappledouble --noapplexattr`, tuned chunked reads (`--vfs-read-chunk-size 16M --vfs-read-chunk-size-limit 128M --vfs-read-ahead 32M --buffer-size 16M`), 4 GiB VFS cache, 5-minute dir cache with 30s push polling, `--drive-chunk-size 32M`, and bounded HTTP timeouts/retries.
    - Eliminated serial queue deadlocks by separating `authQueue`, `quotaQueue`, and concurrent per-account serialized `mountQueue`; added `standardInput = .nullDevice` and guaranteed `/sbin:/usr/sbin` in `PATH` on every `rclone` invocation; eliminated the early-exit stderr race so real classified errors (expired OAuth token, Keychain mismatch, port 53682 conflict, non-empty folder, offline network) are always shown accurately instead of false timeouts.
    - Added macOS sleep/wake (`NSWorkspace.didWakeNotification`), network transition (`NWPathMonitor`), 15-second idle-gated health watchdog (detecting external Finder ejects), bounded exponential-backoff auto-reconnect (`3s -> 8s -> 20s`), safe `.DS_Store`-only mountpoint sweeping (never shadowing user files), and flush-first `SIGTERM -> umount -> diskutil unmount force` parallel shutdown.
    - Added in-place **Google Re-authentication** (`rclone config reconnect`), inline per-account settings editor (rename, read-only, auto-mount, cache mode, shared-with-me, clear cache, refresh quota), and a **1-click SHA-256-verified official `rclone` auto-installer** (zero Homebrew / zero sudo).
- MacSuite v1.8.2:
  - **Fixed App Crash (`EXC_BAD_ACCESS` in `objc_release`) When Closing Classic Audio Deck Floating Window (`WinampPlayerService`)**:
    - Set `isReleasedWhenClosed = false` and `isRestorable = false` on `WinampFloatingWindow` (`NSWindow` subclass) so AppKit no longer performs an unbalanced extra `objc_release` when closing the ARC-owned floating window.
    - Hardened `closeFloatingWindow()` and `NSWindow.willCloseNotification` cleanup (`handleExternalWindowWillClose` / `detachFloatingWindow`) to `orderOut(nil)` and detach observers immediately while deferring `win.close()` and `win.contentViewController = nil` to the next main-runloop turn so SwiftUI button actions and AppKit's event autorelease pool unwind safely.
- MacSuite v1.8.1:
  - **Fixed Silent MP3 Playback in Classic Audio Deck (`WinampPlayerService`)**:
    - Diagnosed and fixed CoreAudio `kAudioUnitErr_FormatNotSupported (-10868)` when playing mono (1-channel) MP3s (e.g. voice/lecture recordings) or non-48 kHz MP3s (44.1 kHz, 22.05 kHz, 24 kHz, 16 kHz) on 48 kHz macOS output devices: `AVAudioUnitEQ` requires matching input and output formats, whereas `eqNode -> mainMixerNode` previously passed `format: nil` (defaulting to stereo 48 kHz).
    - Unified audio graph reconnection (`reconnectAudioGraph`) to reset the engine, connect both `playerNode -> eqNode` and `eqNode -> mainMixerNode` with the track's `processingFormat` (letting `mainMixerNode` handle sample-rate conversion and mono-to-stereo upmixing, and bypassing EQ cleanly for >2-channel surround files), bypass EQ bands above Nyquist on low sample-rate tracks, and call `engine.prepare()` before start.
    - Optimized large folder imports (>20 files, such as cloud-mounted Google Drive libraries) to populate lightweight playlist items immediately without forcing upfront cloud downloads of hundreds of files.
- MacSuite v1.6.7:
  - **Eliminated macOS 26 100% Main-Thread CPU Stall & 670 MB+ Memory Leak Blocking Remote IME Switches (`AppDelegate` / `TailIMESettings` / `TailIMEService`)**:
    - Diagnosed the root cause of multi-hundred-millisecond remote RustDesk IME stalls (`tailime-ctl status` stalling up to 790ms with MacSuite pinned at 100.1% CPU and 676 MB footprint): `TailIMEService.runHealthCheck()` unconditionally wrote `secureInputAppName = nil` every 2s and `refreshPublishedState()` published `lastSeenAt` / `fetchedAt` diffs every 20–30s; `AppDelegate` kept the closed `SettingsWindow`'s `NSHostingController` mounted forever (`isReleasedWhenClosed = false`); and macOS 26 Tahoe's `SystemSegmentedControl` (`Picker(...).pickerStyle(.segmented)`) leaked `ObservationTracking` registrations inside `ObservationRegistrar.Context` on every SwiftUI body update, scaling linearly in RAM and quadratically in main-thread layout time.
    - Fixed all three layers: detached `settingsWindow.contentViewController` asynchronously after close (re-attaching a fresh `SettingsView` on reopen at the exact saved frame); replaced the segmented pickers in `TailIMESettings` with a zero-leak pure-SwiftUI `TailIMESegmentedChoice` pill control; diff-guarded `secureInputAppName`, HID/tap/UDP `@Published` properties, UI-visible `peerStates` fields, and `tailscaleSnapshot` content in `TailIMEService`; and coalesced overlapping 30s Tailscale refreshes.
  - **Eliminated 64-Thread Global Utility Pool Exhaustion & Pipe Leaks (`TailscaleDiscovery` / `TailscaleQuickService`)**:
    - Replaced abandoned `DispatchQueue.global(qos: .utility).async { ... proc.waitUntilExit() }` subprocess calls (which deadlocked all 64 `com.apple.root.utility-qos` worker threads and leaked 100+ pipes after transient CLI timeouts) with a thread-free, PID-reuse-safe `posix_spawn` + `DispatchSource.makeProcessSource` bounded runner (`TailscaleDiscovery.runCLISync`) with explicit pipe closing, 16 MiB truncation detection, and lock-serialized `SIGTERM` → `SIGKILL` escalation.
  - **Tailscale DERP High-Latency Remote IME Sync Hardening (`RemoteSwitchTimingPolicy` / `RemoteLanguageWatermark` / `RemoteStateSyncPolicy` / `RemoteCoordinator` / `HoldGate` / `EventTapController`)**:
    - Adapted remote `HoldGate` duration and two-stage `.set` retry delays to measured RTT across Direct (`~16ms`) vs relayed DERP (`~75ms+`) paths (`holdDuration` up to 140ms on DERP, post-RTT first & second retries, cancelling superseded retries when a newer `.set` is issued, and auto-resyncing via `.status` on timeout).
    - Hardened `RemoteStateSyncPolicy` with monotonic remote-generated `(bootSessionID, remoteSeq)` watermarks (`RemoteLanguageWatermark`) so delayed `.state`/`.pong` replies — even when `.set` and `.status` reorder in flight — can never overwrite a newer applied switch, while genuine local switches on the remote Mac immediately sync without loss.
    - Preserved active heal `HoldGate` timer duration and `discardOnAutoFlush` semantics across shorter re-arms in `EventTapController`.
- MacSuite v1.6.6:
  - **macOS 26 Solid-Blue Toggle Knob Fix (`MacSuiteSwitchControl` / `MacSuiteSwitchToggleStyle`)**:
    - Fixed an intermittent macOS 26 Tahoe Liquid Glass `NSSwitch` compositing issue where switch toggles inside `NSHostingView` rendered as a solid blue capsule without the white thumb knob right after installation or launch.
    - Introduced a Core Graphics-drawn `MacSuiteSwitchControl` (`NSControl`) + `MacSuiteSwitchToggleStyle` matching native macOS 26 pill-switch geometry, native `AXSwitch` VoiceOver semantics, keyboard Spacebar/focus-ring support, tinting, control sizes, light/dark & Increase Contrast appearances, and `.labelsHidden()` / grouped-`Form` layouts across all Settings pages, Menu Panel, Notch Bar, Quick Launcher, and Recorder surfaces.
  - **Music-Only Playback Without DJ (`AIPlaylistService` / `AIPlaylistSettings` / `AIPlaylistSupport` / `AIPlaylistStrings`)**:
    - Added a first-class **AI DJ hosting (`AI DJ 진행 사용`)** master toggle (default OFF for clean music-only playback; preserves ON for existing users who already configured Supertonic-3 or OmniVoice).
    - When OFF, hides Voice DJ configuration, DJ hosting prompt, listener postcard, and DJ subtitles/badges; skips all DJ speech synthesis and opening/transition scripts; and switches the LLM curation prompt to a compact pure-music schema focused purely on official song selection. Turning DJ OFF mid-speech seamlessly skips straight into the song.
  - **Official-Track Curation & YouTube Matching Parity with `games dj` (`AIPlaylistLLMClient` / `AIPlaylistSupport` / `AIPlaylistService`)**:
    - Fixed `Codex CLI` curation latency and `AGENTS.md` prompt contamination by passing `-c model_reasoning_effort="low"` and `-c project_doc_max_bytes=0` (plus explicit `--` separator), cutting 15-track curation from 39–60s+ timeouts down to ~8s, and hardened `Claude Code CLI` with clean `AgentClaudeServer.environment` + `--` separator.
    - Upgraded YouTube InnerTube matching to full `dj_mood.py` parity: recognizes Korean official Topic channels (`"- 주제"`) alongside `"- Topic"` and VEVO (`+4.0` bonus), enforces strict `75..600s` studio duration bounds, expands disqualified hard-rejects (`remix`/`리믹스`, `acoustic/piano ver`, `dance practice`/`안무`, `교차 편집`, `연속 듣기`, `ai cover`/`\bai\b`, `해석`/`번역`/`한국어 자막`, `lo-fi/jazz/house mix`, `lesson`), applies full Korean/English broadcast & live penalties across both video title and channel (`스케치북`, `뮤직뱅크`, `인기가요`, `엠카`, `KBS/MBC/SBS/Mnet`, `킬링보이스`, `딩고`, `YYMMDD`, etc.), normalizes `&` to `and`, tightens `outsideParenthesesOK`, removes the loose artist-less title-only fallback, oversamples seeds so strict rejection still fills the queue, adds keyless YouTube mood playlist grounding (`EgIQAw%3D%3D` + `/youtubei/v1/next`), bumps resolve cache to `resolve-cache-v3.json`, and strictly filters + cleans `"Artist - Title"` display metadata in `YouTube Direct` mode.

### Fixed
- MacSuite v1.6.5:
  - **TailIME macOS 26 "Zombie Korean" & Detached-KIM Decomposed-Jamo Self-Healing (`KoreanLayoutHealthPolicy` / `InputSourceBridge` / `TailIMEService`)**:
    - Diagnosed and fixed BOTH faces of the macOS 26 + Electron/Chromium/ViewBridge bug where `KIM_Extension` never ran `Activate Server` for the focused app:
      1. **Zombie Korean (`wlrma gksrmffh...`)**: `TISCopyCurrentKeyboardInputSource()` flipped to `com.apple.inputmethod.Korean.2SetKorean` while `TISCopyCurrentKeyboardLayoutInputSource()` stayed stuck on `com.apple.keylayout.ABC`, emitting raw English.
      2. **Detached `KIM_Extension` / Decomposed Jamo (`ㅇㅣ ㅊㅐㅌㅣㅇ...`)**: Another app left `AppleKeyboardLayoutOverridePasteboard` on `com.apple.keylayout.2SetHangul` while the newly focused Electron app never activated `KIM_Extension` (`changeCount` did not advance), causing `HIToolbox` to emit raw Compatibility Jamo without syllable composition.
    - Added microsecond health verification (`KoreanLayoutHealthPolicy.isZombieKorean` + `needsKoreanActivationHeal`, preserving Latin layouts for Romaja modes and avoiding redundant heals within the same verified PID) and automatic offscreen 1×1 invisible Cocoa `NSTextView` transient focus handoff (`~44ms`, suppressing `AppAutoSwitch` and `HoldGate` flushes while active, never firing during remote viewer sessions or Secure Input / lock screen), forcing `KIM_Extension` to execute `Activate Server` + `Overriding keyboard` (`com.apple.keylayout.2SetHangul`) and restoring fast 4–9ms direct TSM switching.
    - Exposed `localLayout` and `zombieKorean` fields in `tailime-ctl status` and propagated `zombie-korean-layout` failure codes cleanly in remote `.set` / `.expectSet` `.ack` responses.
  - **TailIME Settings Main-Thread Latency & CPU Fix (`TailIMESettings` / `TailIMEService` / `StatusBarController`)**:
    - Fixed a severe main-thread stall (60%+ CPU / 650–1,500ms language-switch lag while the TailIME Settings page was open) caused by auto-enabling per-keystroke `@Published diagnosticLog` updates on `onAppear`, unconditionally mutating 14 `@Published` properties in `refreshPublishedState()`, and calling `NSWorkspace.shared.runningApplications` inside `TailIMESettings.body` on every SwiftUI pass.
    - Made live key event diagnostics explicitly opt-in (default OFF, auto-OFF on disappear), cached the running-app menu list, diff-guarded all `@Published` & `StatusBarPresentation` updates, and moved Karabiner process detection off the main thread.
  - **Cross-Configuration Trigger & Remote State Resilience (`KarabinerConfigParser` / `TriggerResolver` / `RemoteCoordinator` / `SettingsStore`)**:
    - Prevented unsolicited remote `.state` packets from overwriting an optimistic language target while a newer `.set`/`.expectSet` is still in flight (`RemoteStateSyncPolicy`), and armed Direct UDP `HoldGate` across both Direct and DERP/CLI-less Tailscale paths.
    - Ignored disabled Karabiner complex rules/manipulators (`"enabled": false`), added automatic `.modifierTap` fallback for `Right ⌥` / `Right ⌘` / `Right ⌃` when physical HID remapping is bypassed by Karabiner/SuperKey without an imported rule, and live-refreshed macOS symbolic hotkeys & late-installed `~/.config/karabiner` directories in the background without requiring restart.

### Added
- MacSuite v1.6.4:
  - **Tailscale Remote Mac Action Bridge (`RemoteActionSupport` / `WireProtocol` / `EventTapController` / `RemoteCoordinator` / `TailIMESettings`)**:
    - Extended TailIME's encrypted Tailscale UDP channel (`WireCommand.execAction`, Curve25519 + HKDF-SHA256 HMAC, `utun*`-verified, at-most-once cached-ACK replay protection) to forward allowlisted remote Mac UI actions while controlling a paired Mac via RustDesk, Apple Screen Sharing, VNC, or Parsec.
    - Supports both **keyboard shortcut triggers** (works seamlessly with existing Logi Options+ app-specific profiles like `⌃⌘←` / `⌃⌘→` / `⇧⌘D` at both `.cghidEventTap` and `.cgSessionEventTap` levels without local hijack or RustDesk key drops) and **direct mouse button triggers** (Forward, Back, Wheel Click, extra buttons — coordinating cleanly with `MouseNavigationService` and `MouseButtonShortcutService` only while a paired remote Mac session is focused).
    - Receiver enforces explicit opt-in defaults (`allowIncomingRemoteActions` and `allowIncomingRemoteShortcuts` both OFF by default), a strict UI action allowlist (44 native `WindowLayoutAction` placements, remote Close Tab/Window `⌘W`/`⇧⌘W` without closing local RustDesk, remote Mission Control, Document Zoom, Media Control), fail-closed lock-screen / off-console rejection, per-peer rate limiting, ±15s freshness + persisted `0600` cross-restart replay protection (`ExecActionReplayStore`), and non-key HUD confirmation with RTT / failure diagnostics.
    - Added 1-click presets in `Settings → TailIME → 원격 Mac 액션 브리지` including **Logi Options+ Left/Right Half (`⌃⌘←` / `⌃⌘→`)**, **Window Suite (`⌃⌘←/→/↑/↓`)**, and **Direct Mouse Side Buttons**.

### Fixed
- MacSuite v1.6.3:
  - **TailIME Direct Per-Process TSM Switching (`InputSourceBridge` / `SwitchGenerationTracker` / `RemoteCoordinator`)**:
    - Switched `LocalSwitchEngine.switchTo` to prefer direct per-process TSM Mach IPC (`com.apple.tsm.portname`, message ID 7) over macOS `TextInputSwitcher` hotkey pulses (`F18` / `Ctrl+Space`), resolving persistent `target app and typing focus mismatch` failures on Electron/Chromium/ViewBridge apps (such as Antigravity, VS Code, Chrome) where global TIS flipped to Korean without activating `KIM_Extension` (`Activate Server` / `Overriding keyboard`), while cutting switching latency from ~25–35 ms to ~4–9 ms.
    - Enabled idempotent direct TSM resync for incoming remote Korean switches (`forceDirectWhenAtTarget`), fixed rapid double-tap alternation by respecting in-flight `pendingSwitchCompletion.targetLang` in `toggleKoreanEnglish`, skipped self-PID remote Mach IPC when MacSuite itself is focused, and retained `TISSelectInputSource` + optional hotkey pulse as an automatic fallback for non-TSM apps.
  - **Zero-Churn Non-Key Floating IME Indicator & HUD (`CursorIMEIndicator` / `HUDPanel`)**:
    - Replaced per-switch `NSHostingView` recreation in `CursorIMEIndicatorController` with a single persistent pure-AppKit non-key `NSPanel` (`canBecomeKey = false`, `canBecomeMain = false`) and added generation-guarded fade-out completion to both `CursorIMEIndicatorController` and `HUDPanelController`, eliminating WindowServer constraint errors, XPC/CoreSpotlight churn, and focus interference during rapid language switching.

### Added
- MacSuite v1.6.2:
  - **Exact 3D Camera & Zoom Persistence (`SkyObservatorySupport` / `SkyObservatoryWebView` / `observatory.js` / `SkyObservatorySettings`)**:
    - Dragging and zooming inside the Settings 3D preview (Ground Sky azimuth/altitude/FOV, Live Earth orbit zoom & longitude offset/tilt, and Celestial Sphere orbit zoom & angle) now persists automatically to `SkyObservatoryConfig` and syncs immediately to Live Desktop Wallpaper, Live Screen Saver, and 1-click Static Wallpaper captures.
    - Added preview Zoom `-`/`+`, live saved-view readout, and 1-click **Reset View** controls right below the 3D canvas, and paused automatic camera drift while composing a view in Settings preview.
  - **Curated NASA / James Webb / Hubble Random Space Photo Wallpaper & Screen Saver (`SkyObservatoryViewMode.nasaPhoto` / `SkyObservatoryNASAGallery` / `Resources/SkyObservatory/data/nasa-gallery.json`)**:
    - Added **68 live-verified official astronomy photographs** from NASA, James Webb Space Telescope (`cdn.esawebb.org`), Hubble Space Telescope (`science.nasa.gov`), Cassini, Apollo, Juno, and New Horizons with Korean/English titles, object descriptions, distances, and telescope credits.
    - Implemented a lightweight native AppKit/CoreAnimation slideshow engine (`SkyNASAPhotoCanvasView`, ~20–30 MB RAM) with smooth crossfade, optional Ken Burns slow zoom, configurable rotation intervals (`1 min`–`1 hr`), bounded 150 MB LRU local disk cache with HTTPS host-allowlist redirect guard, offline fallback, 1-click static wallpaper apply, and `⌥Space` Command Bar **Next Random NASA Space Photo** action.
  - **Reliability & Security Polish**:
    - Added strict `Content-Security-Policy` to `observatory.html`, preserved user pause state across WebGL context restore, cancelled pending auto-cycle fade timers on manual mode switches, added WebContent process crash auto-reload in `SkyObservatoryWebView`, bounded single-display static snapshots to the latest 12 files while protecting active screen wallpapers, and added `ESA/Gaia/DPAC` and NASA/ESA/CSA/STScI credits to `ATTRIBUTION.txt`.

- MacSuite v1.6.1:
  - **Sky Observatory Real-Time 3D Live Wallpaper & Screen Saver (`AppFeature.skyObservatory` / `SkyObservatoryService` / `SkyObservatorySettings` / `Resources/SkyObservatory`)**:
    - Built an offline 3D WebGL astronomical engine derived from the Observatory sky engine, bundled with open-license scientific datasets (9,096 Yale Bright Star Catalog stars, 88 IAU constellations, ESA Gaia Milky Way, NASA Blue Marble + NASA Black Marble real-time Earth night lights, NASA LRO Moon with live solar phases, and live planets) served strictly offline through a custom `WKURLSchemeHandler` (`macsuite-sky://observatory/...`) with zero external network requests.
    - Supports **Ground Sky (`땅에서 보는 하늘`)**, **Celestial Sphere (`천구`)**, **Live Earth (`지구`)**, and **Auto Cycle (`자동 순환`)** views, with interactive 3D drag/zoom preview inside Settings.
    - **Live Desktop Wallpaper**: Renders behind Finder desktop icons across one or all displays with configurable FPS (`15`/`24`/`30`/`60`), automatic pause on screen lock, sleep, screen saver, or behind fullscreen apps, zero RAM when off, plus 1-click **Capture & Apply Static Wallpaper** for zero-GPU static desktop use.
    - **Built-In Live Screen Saver**: Monitors HID idle time (`1`–`30 min` configurable) with optional clock/location HUD, instant dismissal on any keypress, click, or mouse movement (`≥ 12 pt`), automatic suppression during Cleaning Mode and active Screen Recording, and instant preview from Settings, Menu Panel, or `⌥Space` Command Bar.

- MacSuite v1.6.0:
  - **Safe RustDesk & Remote Privacy Helper (`TailscaleQuickService` / `TailscaleQuickSettings` / `main.swift`)**:
    - Auto-detects locally installed `/Applications/RustDesk.app` and version (`1.4+` built-in macOS Privacy Mode support), adding 1-click **`RustDesk`** Tailscale-IP quick-connect buttons per peer (`rustdesk://connection/new/<tailscale-ip>` with validated `--connect` fallback).
    - Added a safe **Remote Privacy Helper (`원격 프라이버시 도우미`)** card guiding users through RustDesk's built-in Privacy Mode and Apple Silicon High Performance Screen Sharing (`vnc://`), plus a non-destructive 1-click **`Restore Display Gamma` (`CGDisplayRestoreColorSyncSettings()`)** button and safe SSH CLI flag **`MacSuite --restore-display`** (zero local HID hijacking or lockout risk).
  - **Quick Launcher `⌥Space` & Window Tiling Enhancements (`CommandBarSettings` / `CommandBarCatalog` / `WindowLayoutSupport`)**:
    - Added bilingual Korean/English natural search keywords (`창 정리`, `화면 분할`, `왼쪽`, `최대화`, `left half`, `tile`, `maximize`, `center`, etc.) to all 45 window layout actions in `⌥Space` Command Bar.
    - Added a 1-click **`⌥Space App Launch & Window Tiling`** quick-enable strip and window-tiling example chip in Command Bar settings.
  - **Notch Notes & Checklist Upgrades (`ScratchpadSupport` / `ScratchpadService` / `NotchScratchpadView` / `ScratchpadView` / `QuickToolsSettings`)**:
    - Added live task progress pills (`completed/total`), inline **`+ Add to-do` (`+ 할 일 추가`)** quick-entry bar usable right inside checklist view, undoable **`Move completed tasks to bottom`** and **`Clear completed tasks`** actions, and an optional automatic sort-on-check preference (`scratchpadAutoSortCompletedTasks`).
    - Added a 1-click **`Set as Notch Home`** button in Scratchpad settings so clicking the notch opens notes & checklists directly.
  - **Split Scroll Direction Quick Controls (`ScrollWheelSupport` / `MouseSettings`)**:
    - Added a live macOS Natural Scrolling (`com.apple.swipescrolldirection`) indicator and 1-click **`Keep Trackpad Natural · Reverse Mouse Wheel Only`** setup card in Mouse & Trackpad settings, paired with quick toggles for discrete **`Linear Lines/Notch`** scrolling and **`Disable Mouse Acceleration`**.
  - **AI Playlist DJ Hosting Style Prompt & Example Chips (`AIPlaylistSupport` / `AIDJVoiceSupport` / `AIPlaylistLLMClient` / `AIPlaylistService` / `AIPlaylistSettings`)**:
    - Added a customizable **`DJ hosting style prompt` (`DJ 진행 방식 프롬프트`)** field with **6 curated example chips** (Late-night FM, Witty duo banter, Music critic notes, Short & minimal, Casual friend, Morning drive hype) safely delimited inside `<dj_hosting_style>` for playlist intros, track commentary, continuation sets, and listener postcards (bypassed cleanly during crisis safety handling).

### Changed
- MacSuite v1.5.9:
  - **Replaced `고부담`/`중부담` (`HIGH LOAD`/`MODERATE`) Badges with Inline Active RAM Descriptions (`FeatureMemoryProfile` / `FeatureHubSettings` / `OnboardingView`)**:
    - Removed heavy/moderate load capsule badges from Settings › Features and Onboarding since idle RAM reclamation handles background memory automatically.
    - Added concise active RAM usage notes directly below each relevant feature's description (for all 13 features that previously carried load badges: `AI YouTube Playlist DJ`, `Screen Recorder`, `Media Tools`, `Camera Preview`, `YouTube Downloader`, `Window Switcher`, `Dock Preview`, `Temporary File Share`, `Clipboard History`, `Screen Watch`, `Wallpaper`, `Audio Mixer`, `Live Equalizer`), matching VoiceOver labels, tooltips, and metadata popovers across both Korean and English.

### Added
- MacSuite v1.5.8:
  - **Automatic Idle RAM Reclamation (`IdleMemoryReclaimCoordinator` / `IdleMemoryReclaimPolicy`)**:
    - Added a lazy-registered, event-driven memory reclamation coordinator responding to idle sweeps (every 5 minutes with 60s timer tolerance), system sleep (`NSWorkspace.willSleepNotification`), and macOS memory pressure (`.warning` and `.critical`) without ever instantiating unused services.
    - **AI DJ Voice Worker (`AIDJVoiceService` / `AIPlaylistService`)**: Automatically unloads the persistent Python Supertonic-3 (~350–600 MB) or OmniVoice 0.6B (~1.5–2.5 GB) worker after 3 minutes of inactivity, 30 seconds after explicit playback stop, on system sleep, or under memory pressure; per-instance worker IDs and generation guards protect active synthesis during idle sweeps and warning pressure while immediately reclaiming on sleep or critical pressure.
    - **Window Switcher / Dock Preview Thumbnails (`WindowPreviewProvider`)**: Evicts untouched window thumbnails after 5 minutes idle, clears immediately on `.warning`/`.critical` memory pressure and sleep, and clears immediately when both Switcher and Dock Preview are uninstalled.
    - **Clipboard History Image/Icon Cache (`ClipboardImageStore` / `NotchClipboardView`)**: Clears decoded PNG thumbnails (up to 32 MB) and file icons 3 minutes after Quick Panel and Notch Clipboard surfaces close, on sleep/pressure, and on feature uninstall, with generation-guarded atomic inserts so in-flight decodes cannot repopulate a cleared cache.
    - **Wallpaper Gallery Thumbnail Cache (`WallpaperThumbnailCache`)**: Added a 24 MB `totalCostLimit` alongside the 400-item count cap and auto-clears thumbnails 90 seconds after closing the gallery, on sleep, or under memory pressure, with generation-guarded atomic inserts.
  - **Resource Impact Indicators in Feature Selection (`FeatureResourceImpact` / `FeatureHubSettings` / `OnboardingView`)**:
    - Marked the 5 high-load features (`AI YouTube Playlist DJ`, `Screen Recorder`, `Camera Preview`, `YouTube Downloader`, `Media Tools`) with a red **`고부담` / `HIGH LOAD`** badge and the 8 moderate-load features (`Audio Mixer`, `Live Equalizer`, `Screen Watch`, `Window Switcher`, `Dock Preview`, `Clipboard History`, `Wallpaper`, `Temporary File Share`) with an orange **`중부담` / `MODERATE`** badge in both Settings › Features and Onboarding.
    - Surfaced detailed RAM/CPU/disk estimates and idle RAM reclamation notes via tooltips, Feature Hub metadata popovers, VoiceOver accessibility labels, and selection footers.

### Added
- MacSuite v1.5.7:
  - **Distinct Default Host Names for All 30 Supertonic-3 Voice Styles (`AIDJVoiceStyleCatalog` / `AIDJVoiceService` / `AIPlaylistSettings`)**:
    - Assigned unique, non-celebrity Korean & English persona names to all 30 built-in Supertonic-3 voice styles (e.g. 태성/Arthur, 서연/Clara, 다솜/Hazel, 태호/Liam, 솔아/Nora, 하람/Noah, 세린/Elena, 정훈/Daniel, 소율/Lina, 도윤/Owen, 건우/Theo, 은서/Grace, 인호/Julian, 세아/Tessa, 지혜/Claire, 준영/Leo, 서영/Hannah, 다은/Maya, 상우/Miles, 하늘/Sora, plus 10 names for `F1`–`M5`).
    - Selecting a voice style or duo pairing automatically updates the host name when it is still a generic placeholder or another built-in style name, while preserving any custom name typed by the user; added a 1-click reset icon button to restore the active voice's default name anytime.
    - Included `default_name_ko` and `default_name_en` in exported `.json` metadata, `catalog-index.json`, and `catalogFingerprint`.

### Added
- MacSuite v1.5.6:
  - **Curated Supertonic-3 Voice Style Catalog (30 Styles) & Standalone `.json` Exporter (`AIDJVoiceStyleCatalog` / `dj-voice-worker.py` / `AIPlaylistSettings`)**:
    - Expanded Supertonic-3 from 10 raw base presets (`F1`–`F5`, `M1`–`M5`) to **30 categorized voice styles** selectable per DJ host (`DJ 1` / `DJ 2`): **8 Radio DJ Styles** (Midnight FM Baritone, Dawn Ballad Velvet, Morning Pop Sparkle, Drive-Time Witty Host, Indie Cafe Acoustic, Indie Stage Tenor, Chic Jazz Lounge, Evening Music Anchor), **5 Storytelling & Healing Voices** (Gentle Storybook Narrator, Warm Romantic Voice, Quiet Midnight Soother, Warm Empathetic Host, Calm Booktalk Essay), **7 Listener Favorites** (Bright Pop Star, Crisp Studio Announcer, Breezy Friendly Guy, Classic Cinema Alto, Energetic Workout MC, Retro Vinyl Crooner, Sunny Brunch Breeze), and all **10 Classic Supertonic Originals** (`F1`–`F5`, `M1`–`M5`).
    - Added **6 one-click two-host radio duo pairings** (Midnight FM Duo, Trendy Pop & Warm Duo, Cinema Talk Duo, Indie Cafe Duo, Morning Drive Duo, Storybook & Booktalk Duo) that configure paired styles and recommended speaking speeds automatically.
    - Synthesizes each blended voice style directly on-device via exact **per-token unit-hypersphere interpolation** over the user's locally installed Supertonic-3 `style_ttl` (`1×50×256`) and `style_dp` (`1×8×16`) tensors, keeping the GPL-3.0-or-later repository free of third-party model weights while automatically materializing real Supertonic-compatible `.json` files locally.
    - Added **Export 30 Style JSONs (`JSON 30종 내보내기…`)** and **Open Presets Folder (`프리셋 폴더 열기`)** buttons in Settings › Tools › AI YouTube Playlist DJ to generate all 30 standalone Supertonic-3 `.json` style files plus a `catalog-index.json` guide to any Finder folder.
    - Connected active curated voice archetypes' neutral speaking-style guidance to LLM curation and listener-postcard prompts so DJ commentary prose aligns with the selected radio persona, and tightened external custom style JSON import validation to verify required `style_ttl` and `style_dp` fields.

### Added
- MacSuite v1.5.5:
  - **Dual-Engine Local Voice DJ & Radio Curation Upgrade (`AIPlaylistDJ`)**:
    - Added optional on-device Voice DJ commentary supporting two user-installed, isolated local TTS engines under `~/Library/Application Support/com.wmyung.macsuite/dj-voice/` with 1-click Install / Remove and per-engine disk tracking: **Supertonic-3** (~400 MB ONNX Runtime, CPU-fast, 10 built-in presets `F1`–`F5` / `M1`–`M5` + custom Voice Builder JSON import) and **OmniVoice 0.6B** (Apple Silicon native MLX GPU, instant zero-shot cloning directly from user-supplied local 5–30s `.wav`/`.m4a`/`.mp3` samples via `/usr/bin/afconvert` with explicit consent attestation and 1-click deletion).
    - Designed with neutral user-owned DJ slots (`DJ 1` solo or `DJ 1` + `DJ 2` duo mode, custom host names, speed control, live subtitle banner, Skip Talk button, RMS loudness matching, and background pre-synthesis under one unified music/speech playback state machine).
    - Upgraded music curation and YouTube lookup with keyless direct Swift YouTube InnerTube search, match-gated precision scoring (word-boundary filtering, duration bounds, Topic/Official ranking, up to 3 fallback video IDs per track, persistent resolve cache & recent-play avoid list), 2-stage parallel curation (`10 / 15 / 20 / 30 / 50` tracks), and **"Add 10 more"** set continuation.
    - Added **Listener Story Postcard (`사연 엽서`)** for on-air story reading, empathetic DJ reactions, and requested/AI-recommended song handoffs, backed by an immediate self-harm/crisis safety bypass that suppresses banter/upbeat recommendations and shows persistent `109` / `988` helpline support.
  - **Temporary File Share Quick Guide (`TailscaleFileShareSettings`)**:
    - Added a concise pros, limits, and security summary below the Temporary File Share card clarifying direct Mac streaming (power/sleep dependency), file size/upload bandwidth behavior, and HTTPS/token/one-time/Tailnet security guidance.

### Fixed
- MacSuite v1.5.5:
  - **Fixed TailIME Activation Failure & Missing Menu Bar Badge (`TailIMEService` / `EventTapController` / `TailIMEStatusBarController`)**:
    - Fixed `EventTapController` partial-tap recovery deadlock where `.cgSessionEventTap` stayed alive while `.cghidEventTap` failed (e.g. during post-update TCC refresh or missing Input Monitoring), preventing `start()` from ever retrying HID tap attachment; added throttled `restartIfNeeded()` AND automatic session-tap fallback for local keyboard triggers so Korean/English switching works immediately whenever Accessibility is granted.
    - Healed `AppSettings.enabled` vs `DefaultsKey.tailIMEEnabled` split-brain when settings migrated from a disabled standalone `TailIME.app` left the internal engine flag `false` while MacSuite's toggle showed ON.
    - Cleared stale `NSStatusItem Visible` / `VisibleCC` hidden flags before creating `MacSuiteTailIMEBadge`, explicitly asserted `item.isVisible = true`, detected notch / collapsed Menu Bar Organizer occlusion, and added live engine status + 1-click **Restart Engine** and **Restore Badge** controls in Settings › TailIME.
  - **Fixed GitHub Actions CI (`macos-15`) Unit Test Build Failure**:
    - Broke the chained generic tuple expression in `WorldRadioSupport.nearbyPlaces(around:in:limit:)` into explicit typed steps so older Xcode 16 / Swift 6.0 type-checkers on `macos-15` runners compile cleanly without timing out, and added `--test-suite=ai-playlist` and `--test-suite=finder-context-menu` to `.github/workflows/ci.yml`.

### Added
- MacSuite v1.5.4:
  - **Finder Right-Click Submenu (`MacSuite >`)**:
    - Embedded a sandboxed Finder Sync Extension (`MacSuiteFinderSync.appex`) displaying a `MacSuite >` submenu in Finder and Desktop right-click menus filtered automatically to the selected file types.
    - Supports immediate background actions (Add to Shelf, Quick 1-click file conversion beside the source file without overwriting, and Image OCR to clipboard) alongside pre-loaded MacSuite windows (Temporary File Share with single- and multi-item auto-ZIP staging, File Converter, PDF Tools, Media Compress/GIF Maker, and App Uninstaller for non-system `.app` bundles).
    - Added Finder right-click menu settings in Settings › Finder with master toggle, live `pluginkit` status, one-click Enable & Re-register + System Settings link, Select All / Essentials Only presets, and per-action visibility toggles.

### Fixed
- MacSuite v1.5.3:
  - **Preserved Menu Bar Visibility & Arranged Position Across In-App Updates**:
    - Replaced two-step `mv` bundle swap in `UpdateInstallerSupport` with APFS atomic directory replacement (`NSFileManager.replaceItemAtURL`, with automatic `mv` fallback), per-user `lsregister -f` re-registration with a brief settle pause, and background relaunch (`/usr/bin/open -g`) so `/Applications/MacSuite.app` never vanishes mid-update and macOS 26 Control Center / LaunchServices preserve menu bar placement.
    - Captured a pre-update `PostUpdateMenuBarSnapshot` (live on-screen visibility + saved `Preferred Position` for both the main menu bar icon and AI Token Bar) right before terminating for an in-app update, restoring dropped positions and clearing ONLY stale `NSStatusItem Visible = 0` / `VisibleCC = 0` flags before `StatusItemController` binds `autosaveName`.
    - Deferred `MenuBarOrganizerService` initial auto-collapse (`1.2s`) and post-update What's New `.regular` activation (`1.5s`) so status items claim their menu bar slots cleanly as an `.accessory` app on notched MacBooks.
    - Added deterministic 3-stage post-in-app-update menu bar recovery (`PostUpdateMenuBarRecoveryPolicy`: settle wait → position-preserving soft recreate + releasing trapped own Menu Bar Organizer icons → placement identity / AI Token Bar rescue after checking macOS 26 `Allow in the Menu Bar` status).

- MacSuite v1.5.2:
  - **Fixed Sleep/Wake `EXC_BREAKPOINT` / `os_unfair_lock` Crash in `UnifiedHIDRemapManager` (`IOHIDEventSystemClient` Use-After-Free)**:
    - Replaced `enumeratePhysicalKeyboards()` (which returned `IOHIDServiceClient` handles after its local `IOHIDEventSystemClient` had already been deallocated by ARC, causing `_os_unfair_lock_unowned_abort` and `CFRelease(NULL)` crashes right after sleep/wake) with `withPhysicalKeyboards(_:)` that keeps the owning `IOHIDEventSystemClient` alive via both `PhysicalKeyboardService` retention and `withExtendedLifetime(client)` across every property read/write.
    - Stopped `UnifiedHIDRemapManager` from instantiating or subscribing to `NSWorkspace.didWakeNotification` when no undo records exist and live remapping is inactive, and removed the redundant `refreshConnectedKeyboards()` call on wake retries.
    - Added `withExtendedLifetime(client)` guards to sibling `IOHIDServiceClient` callers in `MouseAccelerationRecovery.swift` and `MouseAccelerationService.swift`, and set `F_SETNOSIGPIPE` on `UnifiedHIDCrashGuard`'s pipe write descriptor.
  - **Fixed "Launch at Login" (`로그인 시 실행`) Failing with `"Invalid argument"` (`SMAppService` Fallback)**:
    - Retries `SMAppService.mainApp` once after clearing stale BTM registration state, and when macOS still rejects `SMAppService.mainApp.register()` with `EINVAL` (`Invalid argument`) or similar registration errors (without user denial in System Settings), automatically installs a clean per-user LaunchAgent (`~/Library/LaunchAgents/com.wmyung.macsuite.login.plist`, `RunAtLoad = true`, `KeepAlive = false`, `LimitLoadToSessionType = Aqua`, `AssociatedBundleIdentifiers`, launching via `/usr/bin/open -g`).
    - Reads combined status via `SMAppService.mainApp` + `SMAppService.statusForLegacyPlist(at:)` (respecting `.requiresApproval` in System Settings), keeps bundle paths updated if moved, prevents duplicate launch registrations, and cleanly removes the fallback LaunchAgent on toggle-off, permission reset (`SelfUninstall`), `--uninstall` (`Uninstaller`), and `Tools/uninstall.sh`.

- MacSuite v1.5.1:
  - **Sleep/Wake Process Resilience & Always-On Recovery (MacBook Fix)**:
    - Ignored `SIGPIPE` process-wide at launch (`main.swift`) and set `F_SETNOSIGPIPE` on every child-guard pipe (`TailIMEHIDMappingGuard`, `TailscaleMountGuard`, `CloudflaredProcessGuard`, `SuperKeyMappingGuard`, `MouseAccelerationGuard`), plus replaced legacy `FileHandle.write(_:)` with `try? write(contentsOf:)` so writing to a closed guard pipe after sleep/wake never silently kills MacSuite.
    - Hardened the bundle-deletion watchdog (`BundleWatchdogPolicy`): refuses to arm from App Translocation (`/AppTranslocation/`), mounted disk images or external volumes (`/Volumes/`), or read-only volumes; pauses across sleep and a 15-second post-wake grace window; requires 3 consecutive strict POSIX `ENOENT` checks on both bundle and executable while the parent directory still exists; and **never** unregisters `SMAppService.mainApp`.
    - Explicitly disabled macOS Automatic Termination and Sudden Termination (`Info.plist` + `ProcessInfo` assertions, without battery-costly `.latencyCritical` or `NSAppSleepDisabled`), and added explicit `applicationShouldTerminateAfterLastWindowClosed -> false`.
    - Added **Auto-relaunch after unexpected exit** (`AppKeepAliveGuardian`, default ON with a toggle under **Settings › General**): a zero-CPU detached `POSIX_SPAWN_SETSID` pipe guardian that exits immediately on clean Quit, Update, Uninstall, Logout/Shutdown (`SIGTERM`/`loginwindow` checks), respects active console sessions (`/dev/console`), enforces a 4-restarts / 5-minute crash-loop budget, and relaunches via `/usr/bin/open -g` if MacSuite ever exits unexpectedly during sleep/wake.
    - Added MacBook camera-notch occlusion detection (`StatusItemPlacementSupport.isOccludedByNotch`) to `iconIsOnScreen()` so reopening MacSuite from Finder/Spotlight opens Settings cleanly whenever macOS pushes the icon behind the notch.
    - Added bounded POSIX `O_APPEND` lifecycle breadcrumb logging (`~/Library/Application Support/com.wmyung.macsuite/lifecycle.log`, 64 KB cap) recording launch path, sleep/wake events, 5-minute `phys_footprint` memory heartbeats, and termination reasons.

### Added
- MacSuite v1.5.0:
  - **Karabiner-Elements & Logi Options+ Companion Architecture (`Option B`)**: retired fragile user-space general per-keyboard `UserKeyMapping` overrides and live Logitech HID++ firmware diversion so MacSuite stops colliding with DriverKit/vendor drivers (while keeping launch-time upgrade recovery shims for v1.4.0 users). Added **Karabiner-Elements Companion Popular Toggles** (`KarabinerCompanionSupport`) that generate schema-exact Complex Modification rules (`apple_vendor_top_case_key_code: "keyboard_fn"`, `is_built_in_keyboard`, non-Apple PC vendor exclusions, `optional: ["any"]`) into `~/.config/karabiner/assets/complex_modifications/macsuite-popular-toggles.json` and open Karabiner's native `karabiner://` import without ever mutating `karabiner.json`, alongside live read-only applied-status badges, `simple_modifications` overlap warnings, per-rule Carbon `RegisterEventHotKey` failure badges, and active running-utility diagnostics.
  - **Rock-Solid Standalone Korean/English Key Without Karabiner (`TailIME`)**: kept and strengthened Karabiner-free Korean/English key switching (`Right ⌘`, `Caps Lock`, `Right ⌥`, `Shift+Space`, `Control+Space`, and Karabiner `F18` companion mode) by adding IOKit `IONotificationPort` keyboard hotplug monitoring, sleep/wake & session-switch reconcile retries (`0.6s` / `2.4s`), Apple Silicon `FIFO` transport built-in detection, runtime Karabiner start/stop detection, and automatic TailIME feature activation when selecting a preset.
  - **Simplified Unified Mouse Button Mapper (`MouseButtonSettings`)**: merged the legacy shortcut-only recorder and universal builder into one clean 2-step UI (**1. Press/pick standard mouse button or side wheel → 2. Pick action**), replaced raw bundle ID / device filter text inputs and hex CID codes with a collapsible App Chooser (`NSOpenPanel`), added one-time migration from `mouseButtonShortcuts` into `mouseControlRules` (keeping the legacy dictionary read-only for downgrade safety), and added a clear companion notice when `Logi Options+` or another mouse utility is running.
  - **Fixed "Uninstall MacSuite Completely" Abort (`SelfUninstall`)**: replaced `FileManager.fileExists || isConfigured()` with POSIX `lstat`-based `SudoersSupport.inspectRuleFiles(at:)` so unrelated personal passwordless `sudoers` files no longer trigger a false-positive admin password prompt and abort uninstall when `/etc/sudoers.d/macsuite-clamshell` is absent; fixed `FanControlService.restoreAndUnregisterForRemoval()` handling `.notFound` and `@unknown default` fail-closed via `FanControlPolicy.removalPlan`; ordered teardown `Tailscale → BatteryLimit → FanControl`; and raised `tccutil reset All` timeout to 15 s.

- MacSuite v1.4.0:
  - **All-Keyboard Shortcuts & External Magic Keyboard Protection (`KeyboardMapper`)**: switched background event tap to `.cghidEventTap` (falling back to `.cgSessionEventTap`), added Carbon `RegisterEventHotKey` base fallback for all modifier-bearing non-`.sendShortcut` rules (including `optional: any`) with 80 ms dedupe guard, replaced `IOHIDManagerOpen` with `IOServiceAddMatchingNotification` (zero extra Input Monitoring prompt) plus staggered Bluetooth/wake retries, added Apple DualTransport (`0x05AC` USB ↔ `0x004C` Bluetooth) device matching and specificity-ordered `.builtInOnly` / `.externalOnly` scoping so `Fn ↔ Left ⌘` never breaks external Magic Keyboard shortcuts, added External Keyboard modifier layout presets (`Standard` / `⌃→⌘ · ⌥→⌃ · ⌘→⌥` / `⌃↔⌘`), System Settings modifier conflict detection, and a live Key Test diagnostic strip.
  - **Built-in SHA-256-Verified `cloudflared` Auto-Installer & Browser Landing Page (`TailscaleFileShare`)**: automatically downloads and verifies the official pinned arm64 `cloudflared` binary (`2026.11.2`) with tar-slip protection and atomic install (zero Homebrew/Terminal needed), waits for `trycloudflare.com` DNS propagation via DNS-over-HTTPS (`1.1.1.1` → `dns.google`) without poisoning macOS `mDNSResponder`, serves a clean browser download landing page (auto-download `?dl=1` for standard links, explicit `POST` button for one-time links so chat/browser prefetches never consume them), and finishes downloads with a graceful TCP FIN flush.
  - **Compact Notch-Safe AI Token Gauge Bar, Zero-Jump Popover/Settings & Menu Bar Icon Recovery**: narrowed dual-bar menu gauge to `48 pt/provider` (`~102 pt` for 2 providers) with high-contrast dynamic borders, fixed Codex & Claude rate-limit ingestion edge cases, added live preview & notch-occlusion warning with 1-click position reset, added zero-jump pre-anchored popover opening and Settings window stability (no longer shoved by popovers or moved across clicks/Spaces), and fixed `MenuBarOrganizerService` trapping MacSuite's own icons on recreation with actionable recovery controls.
  - **Discoverable Universal Mouse & Bluetooth Controller Key Settings**: added `.mouseButtonShortcuts` to the default Essential preset with one-time v1.4.0 upgrade migration, moved **Mouse Button & Bluetooth Controller Shortcuts** to the top of **Settings › Mouse**, made the Universal Mouse & Bluetooth Controller mapper always visible with auto-enable on preset/rule addition and running-app conflict detection for competing mouse utilities.
  - **TailIME Machine-Bound `0600` Identity Store & 1-Click Keychain Recovery**: stores MacSuite's Curve25519 identity key in an owner-only `0600` machine-bound (`IOPlatformUUID`) local file excluded from backups (`NSURLIsExcludedFromBackupKey`), eliminating recurring `"키체인 접근 허용 필요"` lockouts across app updates while transparently migrating existing Keychain keys to preserve all Tailscale pairings and adding dual recovery buttons (**Unlock Keychain Once** / **Recover with Fresh Local Key**) in both TailIME Settings and the Menu Panel quick strip.
  - **Zero-Buffering AI YouTube Playlist Playback (`AIPlaylistService`)**: replaced HTTP-403-prone direct `yt-dlp -g` streaming with a rolling local `.m4a` cache (`~/Library/Caches`, LRU 15 files / 150 MB, swept on launch & quit), N+1 background prefetch with in-flight coalescing, `setsid` process-group cancellation (cleanly terminating both `yt-dlp` and `ffmpeg` on skip), and actionable `yt-dlp` error classification with a 1-click update button.
  - **Global UI Layout & Korean Typography Audit**: widened cramped pickers/recorders, added `ViewThatFits` responsive wrapping and `.fixedSize(horizontal: false, vertical: true)` across Settings and Menu Panel views to eliminate clipped Korean labels and awkward line breaks.

- MacSuite v1.3.0:
  - Added **AI YouTube Playlist Player** (`AppFeature.aiPlaylistDJ`): type any mood, genre, or activity keyword to curate and continuously stream a YouTube music playlist in the background (`AVPlayer` + `yt-dlp`) with zero DJ chatter, coordinated with World Radio via `MacSuiteAudioCoordinator` so audio never overlaps. Supports a 4-tier selectable curation engine (**Auto / Codex CLI / Claude Code CLI / weak-linked macOS 26 Apple On-Device `FoundationModels` / local Ollama `127.0.0.1:11434` / keyless direct YouTube search**), smart official-audio candidate filtering, saved playlists, scrubber/shuffle/repeat transport, Menu Panel quick strip, and 1-click handoff to YouTube Downloader.
  - Added **Offline QR Code Generator** (`AppFeature.qrCodeGenerator`) under **Settings › Files**: turn any link or text into a crisp high-resolution QR code locally offline via `CoreImage` (`CIQRCodeGenerator`) with configurable error correction (`L/M/Q/H`), resolution (`512/1024/2048 px`), optional bottom label, Copy Image, Save PNG, and recent history — plus Copy QR & Save PNG inside Temporary File Share popovers.
  - Added **Per-Monitor Display Rotation (`0° / 90° / 180° / 270°`) & Per-Monitor Global Rotation Shortcuts** inside **Display Resolution & HiDPI**: dynamically bridges macOS `MonitorPanel.framework` (`MPDisplayMgr` / `MPDisplay`) verified via public `CGDisplayRotation`, shares the 15-second auto-revert slot with resolution changes, persists crash-recovery state before rotating, shows a floating confirmation HUD directly on the rotated monitor, and registers per-monitor Carbon global shortcuts (`RegisterEventHotKey`) keyed by stable monitor serial/UUID.
  - Added **Pure-Swift HWP v5 & HWPX Document Conversion** inside **PDF & File Converter**: converts Korean Hangul `.hwp` (v5 OLE2 CFBF with bounded FAT/MiniFAT cycle guards and `HWPTAG_PARA_TEXT` 8-unit control decoding) and `.hwpx` (zero-disk `InMemoryZIPReader` + `XMLParser` following `Contents/content.hpf`) directly to **PDF, DOCX, RTF, HTML, TXT, and Markdown (`.md`)** offline, with a bounded LibreOffice fallback for legacy HWP 97 (`V3.00`) files.
  - Added **Cloudflare Quick Tunnel (`trycloudflare.com`) & Local Wi-Fi (LAN HTTP) File Sharing** to **Temporary File Share**: share any file or folder with a public HTTPS browser download link without requiring Tailscale on either the sender or receiver (`cloudflared` quick tunnel with orphan PID cleanup, QUIC→HTTP/2 fallback, strict URL validation rejecting `api.trycloudflare.com`, and local LAN direct HTTP). Tailscale Funnel now surfaces the exact `https://login.tailscale.com/f/funnel...` enablement link plus a 1-click Cloudflare fallback button.
  - Added **Karabiner `.zip` Backup Importer, Built-in Recommended Productivity Preset & Popular 1-Click Toggles** to **Keyboard Mapper & Shortcuts**: imports `karabiner.json` directly from `.zip` backups in memory without touching disk, ships a generalized built-in productivity preset, and adds 1-click toggles for **Korean `₩ → backtick`**, **`Shift + Backspace → ⌦`**, **`\ → ⌦`**, **`Fn ↔ Left ⌘`**, **`Right ⌘ → Korean/English`**, and **Caps Lock quick role (`Default / Escape / Control / Korean/English`)**.
  - Upgraded **World Radio 3D Globe**: smooth horizon-clamped even-odd landmass fills, atmospheric blue glow, ocean gradient, near-land city filtering, smooth scroll/pinch/double-click zoom (`0.75x–40x`), momentum inertia, and non-destructive spinning (rotating the globe previews cities under the reticle with a floating "Listen to this city" button without interrupting the currently playing station; opt-in spin auto-tune is off by default).
  - Upgraded **YouTube Downloader**: fixed `--print` suppressing progress bars by explicitly enabling `--progress --progress-template` with throttled deterministic `%`, speed, ETA, and dual current-item + overall playlist progress bars; fixed full playlist downloads so `/playlist?list=` links (and watch links with `Download full playlist` on) save every video cleanly into a numbered subfolder with partial-success reporting and bounded auto-mix limits.
  - Fixed **Keyboard Shortcuts Reliability Without Karabiner**: switched exact modifier shortcuts to a hybrid Carbon `RegisterEventHotKey` + dedicated high-priority background `CGEventTap` thread with modifier-specificity ordering (`⌃⇧⌘W` beats `⇧⌘W`), cached frontmost app & Korean input source, wake/watchdog re-arming, `software_function.open_application` support, auto-enabling on rule add, and placeholder-aware imported device matching.
  - Fixed **Settings Window Jumping Across Monitors**: persists and restores exact Settings window origin and size across clicks, displays, and relaunches, closing an overlapping menu popover rather than shoving Settings to another position.
  - Fixed **Menu Bar AI Token & Quota Bar Visibility**: polls default `~/.codex` limits via `AgentCodexServer.check`, activates `CodexProfileLimitsService` when AI Token Bar is enabled, renders clear percentage + stacked dual color bars with dynamic Light/Dark colors and loading/token fallbacks, and displays Codex profiles and auth diagnostics in the popover.
  - Added per-page and per-file progress percentages across PDF merge/extract/delete/rotate/image export and batch file conversions.

- MacSuite v1.2.0:
  - Added **Menu Bar AI Token & Quota Bar** (`AppFeature.aiTokenBar`): standalone live menu bar status item for Claude, Codex, Cursor, OpenCode, and GitHub Copilot (works independently without Notch Bar), featuring dual session/weekly quota gauge bars, percentage/token/compact modes, reset countdowns, and a detailed dropdown popover.
  - Added **Visual Page-by-Page PDF Editor** inside **PDF & File Converter**: interactive thumbnail grid with drag-and-drop page reordering, clockwise/counter-clockwise rotation, duplicate, delete, multi-select batch operations, multi-PDF page insertion, 40-step Undo/Redo, and non-destructive PDF export.
  - Added **Worldwide Radio Player** (`AppFeature.worldRadio`): interactive 3D Natural Earth orthographic globe with Radio Browser HTTPS station directory, geographic city clustering, Korean/English country alias & genre search, favorites, weighted random city jump, background `AVPlayer` streaming with timed track metadata, sleep timer, and Menu Panel quick strip control.
  - Added **Keyboard Shortcuts, Per-Keyboard HID Remapper & 1-Click Korean/English Setup** (`AppFeature.keyboardMapper`): everyday Karabiner-Elements alternative supporting global App/Folder/Window/Action shortcuts (with `optional: any` modifier matching), Home/End (+ Shift) line navigation with terminal exclusions, per-keyboard and global `IOHIDServiceClient` multi-mapping (`Fn / Globe 0xFF00000003`, L/R modifiers, Caps Lock, `\ → ⌦`, F13–F20) with hotplug/sleep-wake/crash/uninstall recovery, 1-click Korean/English presets, and a strictly read-only `karabiner.json` preview importer.
  - Added **Universal Mouse & Bluetooth Controller Button / Thumb-Wheel Mapper**: Logi Options+ alternative supporting Middle Click (button 2), buttons 3–31, side/thumb wheel, generic Bluetooth/USB HID controllers & remotes (`IOHIDManager`), and user-space Logitech HID++ 2.0 (`0x1B04` `REPROG_CONTROLS_V4`) diversion with clean restore; direct 18-action Window Layout invocation, button-held drag Move/Resize windows (with edge snapping & Escape cancel), continuous thumb-wheel document/web zoom (per-app pinch gesture or `⌘+`/`⌘-`), per-device & per-app profiles, and generic presets.
  - Added **Complete 18-Action Window Management**: added `.maximizeHeight`, `.makeSmaller`, and `.makeLarger` to `WindowLayoutService`, configurable resize step points & Almost-Maximize margin, 1-click 18-action preset, and a read-only external `.plist` / `.json` shortcut importer with conflict preview.
  - Moved **Tailscale Temporary File Share** (`AppFeature.tailscaleFileShare`) into its own dedicated Settings page under **Files** (while remaining accessible from Tailscale Quick Panel) and extended expiry presets up to **3 days, 7 days, 30 days, and Unlimited (until manually stopped)**.
- MacSuite v1.1.2: added an always-visible in-app **Update** button in the Menu Panel footer and enabled settings- and permission-preserving self-updates for persistently signed MacSuite DMGs (`Tools/make-dmg.sh` now signs release DMGs and `UpdateInstallerSupport` enforces pinned leaf-certificate `codesign` verification without failing Apple Gatekeeper on persistent self-signed builds).
- Added **YouTube Downloader** (`AppFeature.youtubeDownloader`) for saving YouTube video (MP4: Best / 4K / 1080p / 720p / 480p) and audio (M4A / MP3 / WAV) with a one-click SHA-256-verified standalone `yt-dlp_macos` installer, zero-shell argument handling, live progress, cancel, and Finder reveal.
- Added **PDF & File Converter** (`AppFeature.pdfFileTools`) with native `PDFKit` merge, split every N pages, extract/delete/rotate pages, PDF ↔ image conversion, and local batch conversion across images (PNG/JPEG/HEIC/TIFF/BMP/PDF), documents (DOCX/RTF/HTML/Markdown/TXT ↔ PDF), structured data (CSV/TSV/JSON/PLIST), and optional `ffmpeg` media formats.
- Added **Tailscale Temporary File Share** inside the Tailscale Quick Panel (`TailscaleFileShareService`): drag-and-drop any file or folder to generate an expiring HTTPS link over Tailscale Funnel (public) or Tailscale Serve (tailnet-only) with 128-bit random tokens, byte-range streaming, optional one-time download, link-preview bot protection, QR code display, automatic mount teardown, and strict non-destructive port isolation.

### Fixed
- Fixed keyboard Korean/English key loss when `TailIME` / `MacSuite` is quit, force-killed, uninstalled, or dragged to the Trash while running: added `TailIMEHIDMappingGuard` (kernel-pipe crash/kill/deletion recovery with built-in `/usr/bin/hidutil` fallback), upgraded `SuperKeyMappingGuard` with deleted-bundle recovery, added a live app-bundle deletion watchdog and clean `SIGTERM` handler in `AppDelegate`, made `SelfUninstall`, `--uninstall`, and `Tools/uninstall.sh` restore keyboard HID remaps, menu bar icon spacing, Tailscale share mounts, and MacSuite's Keychain identity unconditionally, and added a one-click **Restore keyboard HID mappings** button in TailIME Settings.
- Made **Menu Bar Organizer** (and all MacSuite modules) installed by default in the Essential preset, surfaced a 1-click toggle chip in the Menu Panel quick strip, and added Korean/English search aliases (`히든`, `히든바`, `메뉴바`, `인핸스드`, `노치`, etc.).
- MacSuite v1.1.1: fixed standalone `TailIME.app` → `MacSuite` Keychain identity migration (`importLegacyTailIMEIdentity` now replaces MacSuite's auto-generated key on explicit import, detects legacy peer/key mismatch with a 1-click import banner in Settings and the Menu Panel quick strip, auto-imports when switching from standalone `TailIME.app`, evicts superseded stale peer records on the same Tailscale IP when re-pairing, auto-opens TailIME Settings on incoming SAS pair requests, and clears stale reachable status on ping timeout).

### Removed
- Removed all feedback forms, opinion/review prompts, Buy Me a Coffee donation UI, post-update support invitations, and unused community/social links (`SupportSettings`, `FeedbackView`, `FeedbackService`, `UpdateSupportIntroView`, `SUPPORT.md`).

### Added
- MacSuite v1.1.0 (independent GPL-3.0-or-later fork of Vorssaint 3.4.5): integrated TailIME natively inside MacSuite with per-app auto language switching, per-app language memory, a translucent `가`/`A` caret indicator, and a unified Menu Panel quick strip.
- Battery Charge Limit SMC daemon with charge cap (50-95%), hysteresis, MagSafe LED sync, Top-Up to 100%, Force Discharge with sleep safety, battery temperature heat protection, daily scheduled Top-Up, and 4-stage calibration.
- Menu Bar Organizer with Normal and Enhanced floating popup bar modes, notch-friendly icon spacing presets, and display topology auto-rules.
- Display Resolution & HiDPI module for external and built-in displays with refresh rate switching and a 15-second auto-revert safety guard.
- Universal Bluetooth Earphones & Mic Lock module supporting all standard Bluetooth earphones and headphones with one-click connect/disconnect and automatic microphone lock to prevent SCO audio quality drops.
- Tailscale Quick Panel with peer status, one-click IP copy, SSH and Screen Sharing launchers, quick ping, and Exit Node switching.
- Always-Block Apple Music / iTunes launch protection without requiring Accessibility permission.

### Changed
- Rebranded independently as MacSuite (`com.wmyung.macsuite`) with original geometric icon, clean-room Notch Bar tour GIF, bundled `LICENSE.txt` and `NOTICE.txt`, and GPLv3 legal notices in About settings.

## [3.4.5] - 2026-11-25

### Summary
This update reduces the work Vorssaint does at startup and improves window switching, microphone and display controls, clipboard history and screenshots. Cleaner also protects data it can match to installed audio plugins. Keep Awake can wait through brief power interruptions, and the Command Bar can calculate with units.

### Added
- The Command Bar calculator handles arithmetic with units, including rates such as `100 km / 2 h to km/h` and mixed measurements such as `5 ft 11 in in cm`. You can reuse the result in the next calculation. Thanks to @iva-zhu and @andy-kelly.
- Keep Awake can keep an automatic session active through a brief charger interruption. Choose a delay of up to 60 seconds in the Power rule. The default is zero. Thanks to @ywu73 and @Backware.
- Save current preferences to the XDG settings file from Settings > Advanced > Backup. The confirmation shows where the file will be saved. Saved settings and exported backups are readable only by their owner. Use a destination that supports private files. Thanks to @whizzzkid.
- Notch Bar can show Cursor's active project, new turns and completion notices from local transcripts. Thanks to @Arhurpro77.
- AI Agents shows Cursor token usage when a local transcript includes a dated response with usage counts. It picks up corrected counters. Spending, trends and activity identify partial costs when usage or pricing is missing. The trend chart distinguishes an unmeasured interval from a measured zero. Thanks to @iva-zhu.

### Changed
- Clipboard history searches index the start of long entries and search the remaining text in the background. Searches in different panels keep their own results. Thanks to @iva-zhu.
- The window switcher opens faster on repeated shortcuts and follows the most recently focused window, even when it has just opened. Press Esc to cancel while the switcher checks for new windows. Thanks to @LeLocTai.
- Vorssaint starts without loading unused Shelf, display and Command Bar services. Active shortcuts and recovery for displays previously left off still work. Thanks to @iva-zhu.
- Window move gestures and edge snapping share pointer events. Starting another drag or handing it to macOS with Option cancels a pending snap. Thanks to @iva-zhu.
- Low disk space alerts repeat at most once every six hours per volume, with an earlier alert if free space drops below half the warning threshold. Thanks to @ywu73.

### Fixed
- AI Agents includes GPT-6.2 Astra, Sol and Astra Law usage in API cost estimates and budget alerts when a rate is available. Thanks to @CommanderCRM for reporting the missing estimates.
- Camera Preview fits the camera image inside the floating mirror and Notch Bar, including wide and portrait video. Thanks to @iva-zhu and @amithm7.
- The Homebrew installed-package filter fits the menu panel with long labels and package counts. The selected option keeps keyboard focus when the filter changes layout. Thanks to @blakster and @andrewcdelaney.
- Notch Bar keeps the Explore search text when a query has no matches, so typing and deleting continue from the cursor. Thanks to @imuhammadnadeem and @kaiwenfa.
- After sleep, Fan Control retries a saved curve if the hardware needs time to respond and the app can confirm it handed its own session back to the system. It preserves another controller’s active session and respects the hardware’s safety limits. If a handoff is uncertain, the app keeps checking and enables Apply once it confirms system control. Use Apply to rearm the saved curve. The panel shows the reason for a safety stop when the helper can identify it. Thanks to @SanRive.
- The uninstaller and cleaner count files next to symbolic links. Nested app components are detected, and wallpaper scans still skip packages. Thanks to @retomi and @salvatoremiceli.
- Cleaner keeps preferences, support files and caches it can match to audio plugins found in the standard plugin folders. It checks again before moving a selected item to the Trash. Caches and logs that only share a vendor with an installed plugin stay unchecked. Cleaner leaves a login item in place when it cannot confirm that the executable is gone or when moving it would require an administrator password. Thanks to @heisdanne and @imuhammadnadeem.
- Monitor speakers that stay silent at zero volume can play again when you turn the volume up. Restoring sound respects the configured volume limit. The limit still applies if you switch audio outputs or turn off speaker controls mid-adjustment. Vorssaint verifies the monitor’s connection before sending an unmute. The mixer and volume indicator show mute only when the monitor confirms it. Switching outputs during an adjustment no longer sends the volume feedback sound to the new output. Thanks to @trenaryja.
- Notch Bar lets macOS handle volume keys on USB outputs that lack a compatible main volume control. If an output cannot provide a reliable volume step or confirm a change, subsequent presses also go to macOS, including fine steps. Thanks to @royhenengel and @Snrlx-Media.
- Brightness and speaker controls can reach compatible monitors connected through the built-in HDMI converter on certain Macs. Brightness can control two identical monitors when their connection details identify one of them. Thanks to @davidmessem.
- When Show over the menus is off, Notch Bar leaves room for menu bar icons on macOS 27, including on displays without a camera notch. If an app is slow to respond, the island checks the space on the selected display. Thanks to @razeenwasif.
- Drop images or videos from Finder onto the open Media tool in Notch Bar. A new drop leaves an active conversion running. Thanks to @KushagraIndurkhya.
- The disk image installer skips hidden mounts, temporary build images and folders marked with `.vorssaint-no-install`. For images outside Downloads that have no quarantine flag, the option to move the image to the Trash starts unchecked. Thanks to @Zekuath.
- Mic Mute limits repeated writes to unresponsive virtual inputs, including the Teams loopback driver. It checks even a small positive gain and warns when silence cannot be confirmed. If older settings do not identify the microphone or control that was muted, check its levels in the mixer. Adjusting an input in the mixer during a pending restoration gives you control of all its channels. Microphones stay muted if a headset reconnects while another device appears. Thanks to @JosueM1109, @howardyu60211 and @hash00.
- The volume mixer gives regular apps launched by another app their own controls and saved levels, including Steam games. Thanks to @binjamshid.
- Clicking a control in the menu bar panel from another app activates the control and keeps the panel open. Thanks to @nodegan.
- Window Layout still snaps a normal drag when macOS Option-drag tiling is enabled. Holding Option hands that drag to macOS. Thanks to @iva-zhu.
- Shelf stays responsive while it prepares a file drag from iCloud or another slow volume. Files inside a package remain protected from moves. A thumbnail update during a drag preserves the gesture. Thanks to @iva-zhu.
- Click a window in the frozen screenshot picker to capture its current contents, including visible video, without capturing overlapping apps. Dragging a region still uses the frozen image. Thanks to @iva-zhu.
- The screenshot editor uses less memory for crops and undo history. Canceling a drawing preserves earlier edits. You can use Undo while typing a caption, and closing the editor asks before discarding it. Thanks to @iva-zhu.
- Audio device priority recognizes a returning AirPlay receiver when its session identifier changes and merges its existing duplicates. Other audio devices keep their saved priorities, including devices with the same name. Unavailable entries can be removed from either list. Thanks to @EugeneCarldotme and @TC-Virtuoso.
- When a call app unmutes a microphone, Mic Mute can restore the saved levels for every microphone it muted. Enable this in Settings > Sound > Mute microphone. It is off by default because an automatic gain change during recording can also trigger it. Thanks to @Narangor.
- Clipboard history saves copied spreadsheet cells as text and preserves the tabs and line breaks supplied by the spreadsheet. Image and file copies keep their original types. Thanks to @ego1s1.
- macOS handles app switching while an exclusive full-screen game covers the window switcher. Vorssaint resumes its shortcuts when the game leaves full screen. Thanks to @nh4ttruong.
- If macOS pauses the window switcher's input filter, the switcher waits until it can dismiss the interrupted session before filtering keys and clicks again. Thanks to @GeezusChrotch.
- Settings opens on Macs without a backlit keyboard and only offers keyboard light controls on supported hardware. Thanks to @13v13reddy.
- Super Key waits for a Bluetooth keyboard after login or wake and checks its existing mappings before turning on. Thanks to @iva-zhu.
- On the 14-inch M1 Pro MacBook Pro (MacBookPro18,3), Fan Control can keep a custom curve active while the GPU sleeps. It returns the fans to system control when it cannot verify a safe configuration. Thanks to @STUXKY.

### Contributors
Thanks to @13v13reddy, @amithm7, @andrewcdelaney, @andy-kelly, @Arhurpro77, @Backware, @binjamshid, @blakster, @CommanderCRM, @davidmessem, @ego1s1, @EugeneCarldotme, @GeezusChrotch, @hash00, @heisdanne, @howardyu60211, @imuhammadnadeem, @iva-zhu, @JosueM1109, @kaiwenfa, @KushagraIndurkhya, @LeLocTai, @Narangor, @nh4ttruong, @nodegan, @razeenwasif, @retomi, @royhenengel, @salvatoremiceli, @SanRive, @Snrlx-Media, @STUXKY, @TC-Virtuoso, @trenaryja, @whizzzkid, @ywu73 and @Zekuath.

## [3.4.4] - 2026-11-11

### Summary
This update fixes a startup crash on macOS Sonoma 14.0 and 14.1. It also adds volume controls for supported monitors, automatic scrolling screenshots, and faster GIF exports.

### Added
- Control supported monitor speakers from Displays settings, the mixer or Notch Bar. Set the step size and limits for volume up and down. Thanks to @jairuspace, @sambet1997, @morhaf-ko, @ruvelro and @Wahab417.
- Start a scrolling screenshot with its own shortcut. You can scroll manually or let Vorssaint scroll the selected window. Thanks to @EugeneCarldotme.
- The uninstaller can offer to review leftover files when you move the last copy of an app to the Trash in Finder. This is off by default. Both uninstaller result views now offer Select all, and cleanup still asks for confirmation. Thanks to @zamai, @ilim-cell and @heyseere.
- Hold a modifier key to scroll faster with a mouse wheel. Set the speed from 2× to 15× in Mouse settings. Thanks to @VlodekH.
- You can turn off hover selection in the window switcher and choose windows by click or keyboard. Hovering at either end still scrolls a long row of icons. Thanks to @victorioustr.
- Edge snapping can restore a window’s previous size when you drag its title bar. A click leaves it snapped. This is off by default and respects ignored apps. Thanks to @nisayera.
- Load shared preferences at launch from a read-only settings file. The default path is `~/.config/vorssaint/settings.plist`. Unlisted settings stay local, including your snippet library if you leave it out. Thanks to @whizzzkid.

### Changed
- GIF exports use less memory and run faster on supported GPUs. Choose a frame rate and export at full resolution or scale down with matching captions. Canceling Copy as GIF during preparation preserves your clipboard. Thanks to @COMEBACKISREAL and @oskarsss.
- Resize large clipboard images before editing. The screenshot editor keeps supported formats and the primary HEIC image’s orientation. Thanks to @kit101.
- Keep Awake resumes a manual session when Vorssaint restarts, with its original end time. Thanks to @stieludv.
- Clear a Keep Awake or Quick Snippet Menu shortcut without disabling the feature. It stays cleared after restarts and backup imports. Thanks to @maxmeis.
- Supported DDC monitors can use software dimming. Switching to it cancels pending hardware brightness changes. Thanks to @yavuzmeteafsar.
- Clipboard history remembers where you placed its list window and keeps it on screen when displays change. Thanks to @maxmeis.
- AI Agents includes API cost estimates for GPT-6.1 Terra and GPT-Rosalind Discovery.

### Fixed
- Opening Vorssaint no longer requires audio features missing from early macOS Sonoma. Thanks to @oyjt for tracking down the startup crash.
- If a disabled MacBook display wakes at the lock screen, Vorssaint waits until you unlock and an external display is active before turning the built-in display off again. Thanks to @jankorbay.
- When a closed-lid Keep Awake session ends, Vorssaint skips the sleep request if the Mac is plugged in and using an external display. On battery it requests sleep if macOS allows it. Thanks to @ruvelro.
- The window switcher opens faster and flashes less when restoring minimized windows. Its shortcuts also work during secure input, including All windows. Quit and close stay disabled in that mode. Thanks to @zhanghao87 and @phatina.
- Focus follows mouse can recover keyboard focus without raising the window. Drag and resize still work when an app can’t identify the control under the pointer. Thanks to @jerome-queck and @carlhuareforge.
- Tapping Caps Lock toggles capitals when that’s its Super Key solo action. Fixed a crash when Super Key reapplied the keyboard mapping at startup. Shortcut recording also recognizes Super Key combinations while the mapping starts. Thanks to @iva-zhu and @roypadina.
- Mic Mute lowers input volume to zero on supported microphones and reapplies mute if another app changes it. It remembers each channel’s level across upgrades and reconnects. Thanks to @samueljim.
- Per-app volume changes sound smoother. Mute takes effect immediately across audio interruptions, and routine mixer checks preserve per-app levels. Thanks to @Chubi01 and @meowvan666.
- Brightness controls read the correct range from DDC monitors and refresh previously saved ranges. Thanks to @nikigan.
- Notch Bar hides over full-screen apps on each display and returns when you exit full screen. Thanks to @sugar-king.
- Mirrored banners no longer flash on macOS 26, and opening Notification Center no longer brings old messages back into Notch Bar. Notch Bar settings now explain which macOS alerts to enable for each app. Thanks to @heyseere, @CanSonmezz, @0mgABear and @Tomaubier.
- A click on a Notch Bar notice is canceled if the notice changes before release. Swiping across mixer faders leaves the volume alone. Sliders follow the pointer to both ends. Thanks to @stieludv.
- The music player shows and opens the Safari or WebKit app playing the audio. Thanks to @Zekuath.
- Recording previews and exports reuse graphics resources to limit memory growth and keep imported videos in their original orientation. Compact media panels scroll as one page. Thanks to @Zekuath, @zepeng-jin and @kit101.
- Settings search opens the right section for low disk space alerts, scrolling screenshots and Trash cleanup. Thanks to @MaximilianMauroner.
- In Windows App and Microsoft Remote Desktop, picking a clipboard entry leaves it ready to paste manually and avoids typing a stray “v”. Thanks to @mevichitra.
- Smooth Scrolling preserves normal wheel distance in Vorssaint panels. Its switch appears in the menu panel even when it’s the only control. Thanks to @iva-zhu and @EugeneCarldotme.
- Cleaner protects installed apps’ support folders, including Battle.net’s, during scans and cleanup. Thanks to @lsopenad.
- Reopen the last Homebrew log from App Updates, even with the Homebrew page off. It stays until you clear it, run another command or quit. Thanks to @iva-zhu.
- Resetting a Claude Code session stops its activity timer without a completion notification. Thanks to @iva-zhu.
- Command Bar outlines the selected result on dark backgrounds and keeps destructive actions red. It also converts mixed feet and inches, such as `5ft 11 in cm`. Thanks to @heyseere and @andy-kelly.

### Contributors
Thanks to @0mgABear, @andy-kelly, @CanSonmezz, @carlhuareforge, @Chubi01, @COMEBACKISREAL, @EugeneCarldotme, @heyseere, @ilim-cell, @iva-zhu, @jairuspace, @jankorbay, @jerome-queck, @kit101, @lsopenad, @MaximilianMauroner, @maxmeis, @meowvan666, @mevichitra, @morhaf-ko, @nikigan, @nisayera, @oskarsss, @oyjt, @phatina, @roypadina, @ruvelro, @sambet1997, @samueljim, @stieludv, @sugar-king, @Tomaubier, @victorioustr, @VlodekH, @Wahab417, @whizzzkid, @yavuzmeteafsar, @zamai, @Zekuath, @zepeng-jin and @zhanghao87.

## [3.4.3] - 2026-10-29

### Summary
More reliable window switching, audio, screenshots and display recovery, with safer file handling and app removal. New options include an all-windows shortcut, Claude account selection, scroll-to-zoom, a Quit apps panel and more flexible calendar countdowns.

### Added
- The window switcher has an optional All windows shortcut that cycles through individual windows across apps in every layout, including Large icons. Settings → Window switcher → All windows. Thanks to BrainAPP for the suggestion.
- AI Agents can select an existing Claude Code account profile and show the monitored account. Local usage and plan limits follow the selected profile. Settings → Notch Bar → Content → AI Agents → Claude account.
- Notch Bar level controls and the menu panel's mixer can be adjusted with a mouse wheel or trackpad. Thanks to @JB-OD.
- Notch Bar can start event countdowns 15, 30, 60 or 120 minutes before an event and keeps longer countdowns fully visible. Thanks to @Aryan-Saini.
- An optional Pinch Zoom feature turns a modifier and mouse-wheel movement into pinch gestures in supported apps, with a choice of modifier and scroll exceptions. Thanks to @ahmadhatahet.
- An optional Quit apps panel can request normal quits for one app, all apps or all except the current app, with a saved list of apps to keep running. Thanks to @thedankest.
- Command Bar converts days, weeks and fixed 365-day years, with English and Portuguese unit names. Thanks to @asim-sde.
- Settings backups can be exported or imported with `--export-settings FILE` and `--import-settings FILE`; importing requires the app to be closed. Thanks to @DrakeEvans.
- Clipboard history can show source app icons in list view. The option starts off and preserves file icons and selection controls. Settings → Clipboard history → Show source app icons in list view. Thanks to @ywu73.
- Notch Bar can show a volume row below the music player. Settings → Notch Bar → Content → Music → Show volume in the player.
- Screenshots can copy the image, including edits, without a file URL for apps that otherwise paste an attachment. Settings → Screenshot → Copy as image only.
- Quit on close can handle selected menu bar apps that keep a Dock icon after their last window closes. The list starts empty, and existing exceptions still apply. Settings → Quit on close → Menu bar apps to quit.
- Window layout can reserve space for Stage Manager when maximizing or arranging windows, including the green-button override. Settings → Window layout → Reserve space for Stage Manager.
- Switch Spaces by dragging a button now accepts the middle mouse button, including upward drags for Mission Control and downward drags for App Exposé. A short click keeps its normal behavior. Settings → Mouse → Mouse button shortcuts.

### Changed
- Homebrew opens installation, setup and password-required commands in your default terminal, without requiring Terminal Automation permission. Thanks to @hertza-haeon.
- Snippet lists in Settings and the library use alphabetical order. Thanks to @Zekuath.
- Clipboard history keeps fewer decoded thumbnails in memory to reduce its memory use.
- Command Bar accepts British unit spellings and spaced fluid-ounce names.
- The window switcher's icon row, previews and hints use Liquid Glass when available and enabled.
- The window switcher allows up to 10 columns while preserving Auto and screen-width limits. Settings → Window switcher → Options → Maximum columns. Thanks to @EugeneCarldotme.

### Fixed
- Display controls keep manually disabled monitors off after wake while protecting the last usable display. You can still turn a monitor back on explicitly. Thanks to @Fenrir200678.
- Network readings avoid double-counting traffic on mirrored virtual interfaces and false spikes when switching connections. Thanks to @Zekuath.
- Super key modifiers reach session-based hotkey tools regardless of startup order, including after login. Shortcut recording still owns the source key and its solo actions. Thanks to @complicat9d for the diagnosis.
- Notch Bar's clipboard supports Control-N and Control-P to move through history, matching the separate clipboard panel. Thanks to @avgrpg for the report.
- The uninstaller checks Homebrew again for each app and pauses removal when its package status cannot be verified, with a refresh action to retry. Thanks to @tzimpel.
- URL Cleaner cleans Safari links that carry rich previews, preserving supported previews and removing tracking from their navigation addresses. Thanks to @anschmieg for the diagnosis.
- Shelf copies files dragged from inside app packages or libraries, preserving the originals. Ordinary files and whole packages can still move. Thanks to @Dexist-hub.
- Media image exports and newly saved image profiles preserve a zero watermark margin. Thanks to @JeanBaeez.
- URL Cleaner rules added from links with login details or ports now match the intended site. Previously saved rules containing login details or ports need to be added again. Thanks to @g1obalworlds.
- The radial menu's action editor keeps its file picker over the editor window, avoiding an invisible panel on multi-display setups. Thanks to @saiganeshreddy7.
- Mic Mute describes its device-control limits and reports known failures even when no microphone could be changed. Siri and some apps may still hear audio. Thanks to @sarat03 for the diagnosis.
- The onboarding feature picker stays responsive when scrolling. Thanks to @yousefhamza.
- Wallpaper previews for ultra-wide images stay within their grid cells. Thanks to @ozanuslan.
- Notch Bar keeps volume, brightness and keyboard-light notices at a stable width as the percentage gains a digit. Thanks to @nikigan.
- AI Agents cards keep "left" or "used" beside limit percentages, even in narrow layouts. Thanks to @sakemyali.
- AI Agents settings previews show example limit percentages when account limits are unavailable. Thanks to @hrithiksaini99.
- Command Bar finds English built-in commands and system answers when the interface uses another language. Thanks to @ywu73.
- Clicking outside Notch Bar dismisses its screenshot preview while preserving active sharing, pinned surfaces and clicks in copies on other displays. Thanks to @samanyudas.
- Extra Brightness keeps app windows visible in Mission Control's desktop thumbnails. Thanks to @othmanehousni.
- The Features page keeps its scroll position when restart and unused-feature notices appear or disappear.
- The window switcher reaches fullscreen windows and windows on other Spaces more reliably, shows their titles and avoids sending duplicate close requests.
- The window switcher opens more efficiently when many windows are open.
- The window switcher's search field stays within its panel and remains readable on light backgrounds and Liquid Glass.
- Focus follows mouse preserves window order when Bring the window to the front is off.
- Quit Protection follows changes to macOS app-switcher shortcuts and respects required Fn, preventing unprotected quits after Vorssaint's switcher closes. Thanks to @ruvelro.
- Quit on close no longer mistakes leftover entries from closed windows for open windows. Minimized windows and windows on other Spaces still count as open.
- The menu bar panel recovers from interrupted closes so later clicks can open it again.
- Recent captures keeps its Clear history confirmation open and removes a pending confirmation when the palette closes.
- Notch Bar moves between displays without stretching, losing mouse input or restarting the music bars.
- Notch Bar's timer ruler fills the available width near its minimum and maximum durations, keeping the selected minute visible.
- Volume keys advance supported USB outputs that round volume changes into fixed steps, and feedback follows the device's confirmed level.
- Volume mixer keeps volume adjustments working on supported multichannel outputs and recovers when audio formats or sample rates change.
- Low disk-space alerts use refreshed capacity readings to avoid false warnings.
- System monitor improves CPU temperature sensor detection on M1 and 14-core M4 Max Macs.
- Power can use DC input readings on desktop Macs when adapter readings are unavailable.
- Fan Control attempts to restore System control after hardware failures, offers a retry if restoration fails and hides outdated temperatures when its helper stops responding.
- The menu bar panel no longer draws a second background with mismatched corners on macOS Sonoma and Sequoia.
- Scrolling screenshots preserve the selected width, keep sparse Terminal output aligned and continue through smaller overlaps on long pages, including blank spacing and low-contrast content.
- The cleaner leaves system log files out of app leftovers.
- Command Bar handles extreme date calculations without crashing and preserves very small results in non-temperature unit conversions.
- Clipboard history ignores marked temporary content and restores the previous copy without another notice, while preserving ordinary copies and sensitive-text filtering.
- Pinned GPU, temperature and fan menu bar readings follow the selected System monitor update interval.
- Notch Bar's full-screen hiding recognizes games whose windows cover the desktop without entering a separate full-screen space.
- Notch Bar's Hide content in full screen blocks hover opening again. Hidden until hover in full screen is a separate option under Settings → Notch Bar → Behavior → Display.
- Notch Bar stays responsive during slow Bluetooth discovery and ignores outdated connection alerts after sleep or when alerts are turned off.
- Volume mixer recognizes headphones from their Core Audio device information, including models whose names do not say headphones.
- Volume mixer leaves Discord and Teams audio untouched by default to prevent call echo when sharing audio. Their app menus can re-enable volume control, with a reminder to turn it off before sharing; saved levels and outputs are preserved.
- Volume mixer avoids audio cutouts and delayed playback after brief interruptions in captured sound.
- Screen recordings avoid loud noise from 16-bit USB microphones.
- Screenshot area selection keeps its crosshair over other apps, and card shadows follow the captured window's own rounded corners.

### Contributors
Thanks to @0miicr0n, @AB-boi, @ahmadhatahet, @ALaunert, @anschmieg, @Aryan-Saini, @asim-sde, @avgrpg, @BerkUyku, @Blasted246, @buhbyehotmail, @complicat9d, @derpyjoystick, @Dexist-hub, @DigitalWestern, @dimashpt, @dimitarmanov, @dongzoor, @DrakeEvans, @eliamarinen, @EugeneCarldotme, @fablau, @Fenrir200678, @Forenzo, @g1obalworlds, @globeatin, @Goonwb, @hash00, @hertza-haeon, @hrithiksaini99, @i0208, @ilvesBogdan, @iva-zhu, @Jacob-9909, @jainnam-1993, @JB-OD, @JeanBaeez, @kidtaroi, @Likheet, @LJXXXD, @MartinSchlender, @Mikkeep, @mthsmb, @muratozturk5, @nikigan, @oc7opu5, @othmanehousni, @ozanuslan, @pedro-fontinele, @pedrozimmermannsoares, @raymondchins, @RKeyProg, @rochapaesc, @ruvelro, @saarmiara, @saiganeshreddy7, @sakemyali, @samanyudas, @shlee0932-afk, @Spokplacenta, @stors789, @TarGz, @thedankest, @tzimpel, @ve3dy, @ygh1254, @yousefhamza, @ywu73 and @Zekuath.

## [3.4.2] - 2026-10-21

### Summary
A cleaner Notch Bar, clearer updates, more flexible screenshots and clipboard history, and smoother everyday controls. This release also improves AI Agents, recordings and window switching, with many fixes.

### Added
- After an update, What's New shows changes for the features you use, followed by the support page. Settings → About → Updates.
- Notch Bar can show the keyboard input source when it changes. Settings → Notch Bar → Activity → Indicators.
- Notch Bar can open and close with a keyboard shortcut. Settings → Notch Bar → Behavior → Opening.
- Notch Bar set to Hidden until hover can appear for activities, indicators and notifications, then hide again. Settings → Notch Bar → Behavior → Opening → Show activity and indicators.
- Notch Bar can find covers for YouTube and YouTube Music in Firefox, Zen and other Firefox-based browsers. Cover lookups stop when disabled and ignore outdated replies. Settings → Notch Bar → Content → Music → Find covers for Firefox and Zen.
- AI Agents can show limits for each separate Codex account. Settings → Notch Bar → Content → AI Agents.
- The screenshot editor adds Spotlight, canvas expansion and editable images pasted with Command-V; previews can copy text when Copy text from screen is installed.
- Clipboard history can remove old items after a set number of days while keeping pinned items. Settings → Clipboard history → Keep items for.
- The window switcher can limit how many items fit in a row. Settings → Window switcher → Options → Maximum columns.
- Window layout can snap windows moved with the modifier drag when Snap windows at screen edges is on. Settings → Window layout → Window dragging.
- The scratchpad shows Markdown task lists as checkboxes, and Shift-Return continues a list.
- App Updates can exclude any app, including one with no update showing. Settings → App updates → Update exceptions.

### Changed
- Notch Bar has a simpler layout, a compact music player and page controls beside the camera. Pin, Settings and Close move to the context menu.
- Notch Bar's clipboard page opens on the last copy, keeps search behind a button and can show compact entries. Settings → Notch Bar → Content → Clipboard.
- Notch Bar closes when a file or link is dragged out of its Shelf, making room for the drop destination; a pinned island stays open.
- AI Agents reads Claude's limits through Claude Code when installed, including use on other Macs.
- Command Bar opens and searches faster, with smoother opening inside Notch Bar.
- Clipboard history's sensitive-text filter is off by default, including after upgrading, and no longer rejects ordinary commands, output or links just for words such as "token" or "password". Confidential copies and ignored apps stay out. Settings → Clipboard history.
- Volume mixer sliders follow perceived loudness while preserving saved levels, and the headphone-disconnect setting can now silence the speakers.
- Settings → Features uses Install and Uninstall buttons instead of switches.
- Release notes shown before updating can be turned off. Settings → About → Updates.

### Fixed
- Quit Protection lets macOS Command-Tab handle Q for the selected app, and sends confirmed quit shortcuts through to remote desktop and virtual machine sessions.
- Quit on close keeps apps running when windows are minimized or floating controls, slideshows or Open dialogs remain.
- The window switcher, Dock Preview and Watch pause captures when macOS takes too long to check screen access, reducing the risk of a logout under heavy load. Thumbnails also pause while the display sleeps or the screen is locked.
- The window switcher, Dock Preview and Command Bar omit closed windows and helper entries, and selecting a window brings only that window forward.
- The window switcher includes apps such as Xcode's Device Hub and can show fullscreen windows from other desktops when Show fullscreen windows is on.
- The window switcher gives Command-Tab back to macOS while secure input is active, so the shortcut keeps working.
- Dock clicks and Dock Preview target the correct instance of an app with multiple processes, and hovering the Dock no longer waits on a frozen neighboring app.
- Window switcher, Dock Preview, mouse features and Window layout recognize programs added by path, including Java runtimes used by games.
- Smooth scrolling stays in its original window or scroll area, and Focus follows mouse keeps address bar suggestions and other pop-ups open.
- Mouse navigation handles rapid Back and Forward clicks and leaves unsupported clicks to the app.
- Mouse features leave Launchpad alone when Launchpad or the Dock is listed under Apps to leave alone.
- Cleaning Mode keeps middle click and debounce suspended, and input taps stopped for permission cleanup or shutdown stay stopped.
- Notch Bar fits the physical notch when the menu bar is taller, with Hide gap below notch off by default, and opens on hover on displays without a notch when hidden in full screen.
- Notch Bar keeps playing music ahead of the idle companion and selectable beside AI activity, finds lyrics across more catalog variations and shows the playing app's icon when a cover is missing.
- Notch Bar's scratchpad shortcut opens and closes it reliably, shortcuts to other pages expand active capture controls, and timed screenshot previews close as expected.
- Volume keys handle coarse steps and show the correct output icon, and Volume mixer controls mute at 0% without crashing on invalid microphone readings.
- Volume mixer sliders keep their latest value, AirPlay pauses and resumes with playback, and Studio Pro 8 stays outside audio routing.
- Paste as plain text and snippets cancel after a newer copy, and snippets remove their whole trigger in address bars with autocomplete.
- Clipboard history, Notch Bar, Command Bar, snippets and Quick Launcher accept numeric keypad shortcuts.
- Command Bar preserves hidden apps and text spacing, reads more browser selections, finds Xcode tools and copies script results reached through partial names or shortcuts.
- Command Bar handles leap days, invalid dates and large calculator results without losing meaningful digits.
- Screenshots keep selection drags and the dimmed overlay working across capture modes, and the editor keeps every tool reachable in short windows.
- Single-window recordings capture only that app's sound, including when a browser starts playback during recording.
- Recordings fall back to H.264 when HEVC rejects the size, start and export more smoothly, and save or copy long recordings as GIFs without excessive memory use.
- AI Agents follows OpenCode 2, keeps edited Codex conversations together with their reviews and subagents, and improves Claude renewal estimates.
- Display brightness ignores stale monitor replies and keeps controls for mirrored displays; Extra Brightness preserves windows in Mission Control's desktop thumbnails.
- System monitor reads CPU temperature from the hottest M4 Pro cores, updates battery readings promptly and can show accessory batteries without their menu bar item.
- App Updates avoids false updates from incompatible version numbering, compares beta and rc numbers correctly, and opens destinations without freezing.
- The uninstaller handles iPhone and iPad apps and rejects apps nested inside another app; Disk Image Installer ignores Homebrew's cached installers.
- The Settings window no longer freezes or jumps while scrolling Monitor or installing features, and Wallpaper's file pickers open in front on the first click.

### Contributors
Thanks to @2-Chengs, @69grcv8vfm-sys, @AB-boi, @Acronyxxx, @Adridot, @ahmedabdullah-o, @akune, @Alpaka05, @andrewgribben, @baacon, @bebricoOOOOOOf, @becastellani, @beckhauser, @benjcrich, @bharathvbcr, @brtkdev, @capozz03, @carltonking, @cdbrandt729-code, @chadfidev, @Chubi01, @claude, @COMEBACKISREAL, @cprecioso, @CSkjolden, @DanyRodier, @DigitalWestern, @Dusk-afk, @eioz, @emreertunc, @Ep0chalypse, @EtienneLescot, @EugeneCarldotme, @fandiyi047, @galpressman, @georgeat8, @gustavoramalho, @Hackmodford, @Hongsheng-Y, @iancenry, @iltonandrew, @jainnam-1993, @JeanBaeez, @JoeC-Dev, @jonathanrparis, @joshrad-dev, @juanra, @kit101, @LechTheMitch, @Likheet, @LoBot9, @louisboii747, @luantedesco, @ManuLorenzzo, @marianhoenscheid, @Memphizzz, @mendozal, @mikeknight85, @mmoradi97, @Mohamed-Elshesheny, @mohammadhprp, @morhaf-ko, @mr-tco, @mschoeffmann, @N-o-c-t-i-s, @Narangor, @nateships, @ncesar, @Noelia09, @npcmail010, @oecer, @oskarsss, @pedro-fontinele, @PerretWilliam, @PHSM22, @PratikPawar1401, @rgndxzzk, @rhukster, @RKeyProg, @RoccoRakete, @rohanod, @root-daemon, @runxel, @samanyudas, @Samuel61904, @schematicdnb, @skiner68, @StudioKeys, @suhrudsh, @thitiwats, @Timothy-ZhangYF, @tyfoan, @ucrbuffalo, @unfilet, @voljumet, @webipsum, @webuildfabian, @Werkezeugs, @xftvl, @Yahddyyp, @yuzu-octopus, @ywu73, @zepeng-jin, @zhanghk2001 and @Zvzdov.
Feedback: Brain.

## [3.4.2-beta.2] - 2026-10-20

### Summary
Clipboard history that can expire old items and a hidden Notch Bar that still shows activity, plus fixes for AirPlay, displays, battery updates and more.

### Highlights
- **A hidden island that still shows activity.** Notch Bar set to Hidden until hover can come into view for activities, indicators and notifications, then hide again. Settings → Notch Bar → Behavior → Opening → Show activity and indicators.
- **Clipboard history that expires.** Items can be removed after a set number of days, while pinned items stay. Settings → Clipboard → Keep items for.
- **⌘Tab under secure input.** When the window switcher replaces macOS ⌘Tab, the shortcut no longer goes dead while another app has secure input on, as password fields do.

### Added
- Clipboard history can remove items after a set number of days, while pinned items stay. Settings → Clipboard → Keep items for.
- Notch Bar set to Hidden until hover can still come into view for activities, indicators and notifications, then hide again. Settings → Notch Bar → Behavior → Opening → Show activity and indicators.

### Changed
- Notch Bar closes when a file or link is dragged out of its Shelf, so it no longer covers browser tabs or other places to drop it. A pinned island stays open.

### Fixed
- Notch Bar's Now Playing page shows the Explore button again when Explore is not a floating button, and can grow a little to fit it while a song plays. The System page shows it too where it had no top row, such as on displays without a notch.
- Dock Preview avoids waiting on a frozen neighboring app when hovering the uncovered Dock.
- Mirrored displays stay listed with their own display brightness controls and power button, including the built-in screen.
- Battery readings update promptly when connecting or disconnecting power, including when background monitoring uses a longer interval.
- Screen capture's dimmed overlay keeps covering the display when switching between screenshot, recording and color picker.
- Volume mixer controls show their own tooltips, with the reorder hint kept on each app's icon and name.
- Command Bar keeps meaningful digits in large calculator results and reused expressions while still hiding small rounding noise.
- App names in the Settings window, clipboard history and Notch Bar's player no longer end in ".app" when the Finder shows all filename extensions.
- The volume mixer's AirPlay stream pauses once routed apps go quiet, so iPhones and HomePods stop showing the Mac as playing, and sound comes back after pausing from the phone.
- Command Bar copies a script's output and closes when the script row was reached by part of its name or opened from its shortcut.
- Settings says when the chosen display keeps Notch Bar off displays without a notch, such as a monitor beside a MacBook, and offers All displays. Settings → Notch Bar → Layout → Displays without a notch.
- Focus follows mouse keeps Chrome's address bar suggestions and other pop-ups open when the pointer moves between them and their window.
- App Switcher, Dock Preview and Watch pause window captures while macOS is slow to check the app's permission to see the screen, which could log you out under heavy load. Thumbnails also stop updating while the displays sleep or the screen is locked.
- App Updates stops showing false updates for apps numbered differently in the public catalog, such as Private Internet Access, Sonos, Sublime Text and Positron, and lists apps it can't compare, such as Unified Remote and Android Studio, under Versions not compared.
- A custom Notch Bar width applies to Controls, Now Playing and Timer again, and the Layout preview shows the island at the size it opens. Settings → Notch Bar → Layout → Size.
- On a display without a notch, Notch Bar hidden by Hide content in full screen opens on hover, not only with its shortcut.
- A timed screenshot preview on Notch Bar set to Hidden until hover closes on its own again while the mouse moves.
- When the window switcher replaces macOS ⌘Tab, the shortcut no longer goes dead while another app has secure input on, as password fields do. macOS's switcher answers until it turns off, and Window switcher settings say why.
- Text Snippets and Command Bar settings no longer claim to know which app holds secure input. They name the app that was active when it turned on, never Vorssaint itself.
- Quit Protection in Screen Sharing and other remote desktop or virtual machine apps passes a ⌘Q confirmed by holding it or pressing it twice on to the other computer instead of quitting the app itself.
- Smooth scrolling keeps its glide in the window or scroll area where it started instead of carrying into the one under the pointer.
- Quit on close no longer quits an app when you minimize its window, as Premiere Pro did.
- Extra Brightness no longer leaves only the wallpaper in Mission Control's desktop thumbnails.

### Contributors
Thanks to @andrewgribben, @baacon, @bebricoOOOOOOf, @becastellani, @bharathvbcr, @cdbrandt729-code, @Chubi01, @Dusk-afk, @emreertunc, @iltonandrew, @jainnam-1993, @juanra, @Likheet, @marianhoenscheid, @mendozal, @mikeknight85, @mmoradi97, @mschoeffmann, @pedro-fontinele, @RKeyProg, @rohanod, @root-daemon, @StudioKeys, @suhrudsh, @ucrbuffalo, @webipsum, @Yahddyyp and @Zvzdov.
Feedback: Brain.

## [3.4.2-beta.1] - 2026-10-18

### Summary
A cleaner Notch Bar, a What's New window that shows what changed in the features you use, and new screenshot editor tools. Also a faster Command Bar, better AI Agents, recordings and window switcher, and many fixes.

### Highlights
- **What's New for the features you use.** After an update, a window shows what changed in the features you use, and the release notes before updating can be turned off. Settings → About → Updates.
- **A cleaner Notch Bar.** The open island drops page titles and the ⋯ menu, keeps each page's controls beside the camera and plays music in a compact Now Playing player.
- **New screenshot editor tools.** The editor adds a Spotlight tool, canvas expansion and image layers pasted with Command-V.
- **AI Agents for every Codex account.** Limits show for each separate Codex account, and Claude's limits come through Claude Code, so use on other Macs counts. Settings → Notch Bar → Content → AI Agents.

### Added
- Notch Bar can show the keyboard input source when it changes. Settings → Notch Bar → Activity → Indicators.
- Notch Bar can open and close with a keyboard shortcut. Settings → Notch Bar → Behavior → Opening.
- Notch Bar can find covers for YouTube and YouTube Music playing in Firefox, Zen and other Firefox-based browsers. Settings → Notch Bar → Content → Music → Find covers for Firefox and Zen.
- AI Agents can show limits for each separate Codex account. Settings → Notch Bar → Content → AI Agents.
- After an update, What's New shows what changed in the features you use. The release notes before updating can be turned off. Settings → About → Updates.
- The screenshot editor adds a Spotlight tool, canvas expansion and image layers pasted with Command-V.
- Screenshot previews can copy the text in a capture when Copy text from screen is installed.
- The window switcher can limit how many items fit in a row. Settings → Window switcher → Options → Maximum columns.
- With Snap windows at screen edges on, a window moved with the modifier drag also snaps.
- The scratchpad shows Markdown task lists as checkboxes, and Shift-Return continues a list.
- App Updates can leave out any app, including one with no update showing. Settings → App updates → Update exceptions.

### Changed
- The open Notch Bar drops page titles, the ⋯ menu and the companion, keeps each page's controls beside the camera and has a compact Now Playing player. Pin, Settings and Close are a secondary click away.
- Notch Bar's clipboard page opens on the last copy, keeps search behind a button and can show compact entries. Settings → Notch Bar → Content → Clipboard.
- AI Agents reads Claude's limits through Claude Code when it is installed, so use on other Macs counts.
- Command Bar opens and searches faster.
- Clipboard history's sensitive-text filter is now off by default, also after upgrading. Copies marked as confidential and ignored apps stay out. Settings → Clipboard.
- Volume mixer sliders follow perceived loudness, and saved levels keep how loud each app plays.
- The Volume mixer can lower the speakers to silence when headphones disconnect, and 0% also mutes them.
- Recording a single window captures only that app's sound, and Save as GIF and Copy as GIF work for recordings of any length.
- With Show only the current desktop on, the window switcher still lists fullscreen windows from other desktops while Show fullscreen windows is on.
- The menu bar panel's Super key row names its mapping while the key is on.
- The Power card can list accessory batteries without the menu bar item. Settings → Monitor → Power.
- Settings → Features installs and uninstalls each feature with a button instead of a switch.

### Fixed
- Notch Bar no longer runs below the physical notch when the menu bar is taller than it, and Hide gap below notch is now off by default. Settings → Notch Bar → Layout → Notch fit.
- Notch Bar hides its focus ring until you use the keyboard, keeps slider levels off the top row and shows the playing app's icon for songs without a cover.
- Notch Bar's home and Tools pages fit their tiles at small custom sizes instead of cutting off a column.
- Playing music takes the idle companion's place in Notch Bar and stays selectable beside AI activity.
- The island scratchpad's shortcut opens and closes it every time.
- Clipboard, Scratchpad, Quick Launcher and Shelf shortcuts expand the island's capture controls instead of opening the island after the capture.
- With the capture controls in Notch Bar, a selection drag that starts on the desktop draws a selection.
- Lyrics are found for more songs whose titles, albums or artist credits differ between catalogs.
- Volume keys keep moving on outputs that only take coarse steps, and 0% from the menu bar panel, Command Bar or a volume key also mutes the output.
- Volume feedback shows the selected headphones or AirPods icon, also when muted.
- Audio controls no longer crash with microphones that report an invalid volume, such as the Insta360 Link 2C Pro.
- The mixer treats Studio Pro 8 as a DAW and leaves its audio routing alone.
- The window switcher, Dock Preview and Command Bar no longer list windows a hidden app already closed or blank helper entries, and choosing a window brings only that window forward.
- The window switcher lists apps that macOS reports without a process ID, such as Xcode's Device Hub, with their windows.
- Window switcher and Dock Preview can pause thumbnails in programs that are not apps, such as the Java behind Minecraft, and mouse features and Window Layout recognize such programs added by path.
- Window switcher settings explain why replacing macOS app shortcuts locks some choices.
- Dock clicks and Dock Preview act on the right instance of an app that runs as several processes.
- Mouse navigation handles quick switches between Back and Forward and gives side clicks back to apps without Back or Forward commands.
- Mouse features leave Launchpad alone when Launchpad or the Dock is listed under Apps to leave alone.
- Cleaning Mode keeps middle click and debounce suspended, and input taps stopped for permission cleanup or shutdown no longer restart.
- Clipboard history's optional sensitive-text filter no longer rejects commands, terminal output or links just for mentioning words such as "token" or "password".
- Paste as plain text and snippets cancel when a newer copy replaces the clipboard first.
- Snippets no longer leave the trigger's first character in address bars that complete what you type.
- Number shortcuts in Clipboard history, the island's clipboard page, Command Bar, the snippet list and Quick Launcher also work with the numeric keypad.
- Command Bar keeps an app hidden after its shortcut hides it, reads more browser selections and keeps spaces and line breaks when changing letter case.
- Command Bar finds the tools inside Xcode, such as Simulator and Instruments, and handles February 29 and impossible dates such as April 31.
- The uninstaller removes iPhone and iPad apps, refuses apps that live inside another app and says why it refuses one.
- App Updates opens destinations without freezing and treats beta10 and rc10 as newer than beta9 and rc9.
- Disk Image Installer ignores Homebrew's cached installers.
- The screenshot editor keeps every tool reachable in short windows.
- Recordings and exports fall back to H.264 when HEVC cannot encode their size, starting a recording no longer freezes the interface and exporting makes it stutter less.
- Window recordings keep only their app's sound after a browser starts a video mid-recording.
- AI Agents follows OpenCode 2, keeps an edited Codex conversation working as one task with its reviews and subagents, and estimates Claude renewals safely after long gaps.
- CPU temperature on Apple M4 Pro reads its hottest cores, so alerts and fan curves react in time.
- Display brightness ignores stale DDC replies from other monitor controls.
- Settings → Features no longer jumps or goes blank when a feature is installed or removed while scrolled down.
- Port Manager shows ports and PIDs without thousands separators.
- Quit on close keeps apps running while they still show something, such as a floating control bar, a slideshow or an Open dialog.

### Contributors
Thanks to @2-Chengs, @69grcv8vfm-sys, @AB-boi, @Acronyxxx, @Adridot, @ahmedabdullah-o, @akune, @Alpaka05, @beckhauser, @benjcrich, @brtkdev, @capozz03, @carltonking, @chadfidev, @claude, @COMEBACKISREAL, @cprecioso, @CSkjolden, @DanyRodier, @DigitalWestern, @eioz, @Ep0chalypse, @EtienneLescot, @EugeneCarldotme, @fandiyi047, @galpressman, @georgeat8, @gustavoramalho, @Hackmodford, @Hongsheng-Y, @iancenry, @iltonandrew, @JeanBaeez, @JoeC-Dev, @jonathanrparis, @joshrad-dev, @juanra, @kit101, @LechTheMitch, @Likheet, @LoBot9, @louisboii747, @luantedesco, @ManuLorenzzo, @Mohamed-Elshesheny, @mohammadhprp, @morhaf-ko, @Narangor, @nateships, @ncesar, @noctisyuan123-lgtm, @Noelia09, @npcmail010, @oecer, @oskarsss, @PerretWilliam, @PHSM22, @PratikPawar1401, @rgndxzzk, @rhukster, @RoccoRakete, @runxel, @samanyudas, @Samuel61904, @schematicdnb, @skiner68, @thitiwats, @Timothy-ZhangYF, @tyfoan, @unfilet, @voljumet, @webuildfabian, @Werkezeugs, @xftvl, @yuzu-octopus, @ywu73, @zepeng-jin and @zhanghk2001.

## [3.4.1] - 2026-10-08

### Summary
Notch Bar now works on Macs and displays without a notch, on every display at once and on the Lock Screen. It adds a companion, Watch for any window, more AI agents, and new music, audio and calendar controls, while using much less battery. Window layout gets configurable snap areas, screenshots can go to the Shelf or a temporary link, and many bugs are fixed.

### Notch Bar
- Floats as a capsule on Macs and displays without a notch, can show on every display at once and appears on the Lock Screen.
- A companion rests beside the camera, reacts to what happens and can carry the Command Bar out of the island. Settings → Notch Bar → Companion.
- Watch turns part of any window, like a progress bar, into a live activity. Settings → Notch Bar → Content → Watch.
- AI Agents adds OpenCode and GitHub Copilot, a choice of which limit to show and Codex banked resets.
- Music adds shuffle, hover controls, browser and video playback, and opens your music app when nothing plays. Controls add a microphone fader and a keyboard light slider.
- Calendar adds countdowns to the events you choose, the time left in the current event, week numbers and a choice of calendars.
- Animations use much less GPU and battery, and timer and countdown digits roll to each new value.

### Added
- Window layout snap areas: each edge and corner can use any placement, an edge can split into up to four areas, and windows snap across the edge two displays share.
- Screenshots can go straight to the Shelf, upload as temporary links, blur or erase only the text in an area and capture the full screen from the selection. Recordings can copy as GIFs.
- On macOS 27 and later, the Volume mixer can send one app to an AirPlay speaker.
- Command Bar previews and converts colors and remembers your app and emoji choices.
- A custom menu bar icon, linear scrolling, a fixed Spaces order, per-core CPU load, network speeds in bits and Focus follows mouse without raising windows.

### Changed
- The menu bar panel lists tools one line each, Keep Awake starts with one click, and the Settings sidebar can be hidden.
- Clipboard history opens as a resizable list or a shelf of cards that shows where each copy came from.
- New features wait on the Features page instead of installing themselves on update.

### Fixed
- Bug fixes in Notch Bar, including music and lyrics, notices, hover and closing, AI Agents timing, battery and volume keys.
- Bug fixes in the window switcher, Dock Preview, window layout and focus follows mouse, including lag, stutter and placement across displays.
- Bug fixes in screenshots, recordings and the volume mixer, including quiet audio on outputs with many channels and lost pen strokes.
- Bug fixes in Clipboard history, paste as plain text, Command Bar, Cleaner, Uninstaller, Settings and the menu bar panel, including a freeze while scrolling the Features page.

### Contributors
Thanks to @0mgABear, @0miicr0n, @1119350264, @69grcv8vfm-sys, @AB-boi, @abdulshahid1, @acicovic, @Acronyxxx, @adam8833, @adhvikrayaprolu, @adnn-alc, @ahfornitani, @akune, @AlirezaBs, @arsarsars1, @Aryan-Saini, @ashishsnair, @ashwanthbalakrishnan5, @asim-sde, @Babelfisch, @Bald-M, @bebricoOOOOOOf, @benjaminbelloeil, @benjaminbrtrd, @bmrtfm, @Borisserz, @bravest-cat, @bweh, @cedigang, @claude, @daniel-dosiper, @dc0dr, @djc041006-bot, @dreammissnot, @elliotnev27, @emilianorobles, @emreertunc, @EugeneCarldotme, @fakepooh, @Ffinnis, @frieddeli, @Frozen0wl, @fuck713, @georgebnov, @Goonwb, @gorillasuti, @gxlactuss, @Harshul23, @hartra344, @HirschiK, @I-Have-No-Idea-What-Im-Doing-Right-Now, @iamprasad88, @IanHollow, @ilim-cell, @iltonandrew, @itsalexcoman, @iva-zhu, @JamesOBrien2, @jd4386, @JeanBaeez, @JoaoPedroSedrez, @Kernel-Hunter, @kushalvora, @LeChaEgg, @leekunwu, @liambennett1223-jpg, @luantedesco, @marjue12255, @massisenergy, @MaximilianMauroner, @MehmetHuseyinDelipalta, @mgailius, @mikeknight85, @mugurc, @muhammad-p, @muskecan, @mynameisluke, @naes993, @Narangor, @nickciava98, @nik2k-7, @niukanen1, @nkudrin713, @npcmail010, @NRanjan-17, @nzc0der, @odeioabacate, @oecer, @oskarsss, @ozanuslan, @PathGao, @PeshangALO, @Polovinkin, @priyanshuvishnoi, @Qarru, @raulpop8, @rebdeg, @renan-tiberio, @Retr0MrWave, @rhymeswithjazz, @rodalpho, @ruvelro, @sagnikonly, @samanyudas, @samueltpoj, @sarat03, @schnyders, @scream1ng, @Shlok-gupta08, @shlok1806, @sigwrench, @sim-pez, @slantie, @soguy, @suhrudsh, @tbills08, @tenbux, @theafox, @theguru789, @ThelloD, @thitiwats, @tobyadams87, @trac3r00, @tyteachestech, @veged, @velit, @Void1-1, @wenujacodes, @wuast94, @Yahddyyp, @yasinozmeen, @yuzu-octopus, @ywu73, @zecarreira, @zxedacus, alexandrejs, Barbel Design, Brain, Bureka, DeWalt Brushless, Emanuele Frasca, Emirhan, Gabriel, ItsMoses, Martimm500, Pinea, Shiro, the/master and yellow.

## [3.4.1-beta.5] - 2026-10-08

### Summary
The resizable Clipboard list is back, alongside improvements to music controls, search, downloads and audio routing.

### Highlights
- Clipboard history opens as a resizable list again, with room for a preview and selection actions on smaller screens. The card layout remains available in Settings → Clipboard → History layout.
- Command Bar remembers your app and emoji choices after a restart. Use Forget learned ranking in Settings to clear them.
- When nothing is playing, click the cover or playback controls in Notch Bar to open your music app. Choose the app in Settings → Notch Bar → Content → Music. Opening it does not start playback.

### Changed
- AI Agents is a separate choice when installing Notch Bar. Updates preserve existing settings. Its frequent log checks pause when there are no active sessions or recent logs.
- Clicking a completed download's name or icon opens it in its default app. Finder and Shelf actions remain available.
- The Settings sidebar can be hidden and shown from the toolbar or with Control-Command-S, including in full screen.

### Fixed
- Screenshots taken with Freeze screen on include Notch Bar when Show in screenshots and videos is enabled. Capture controls and previews stay out.
- Safari downloads show progress and completion notices, including quick downloads.
- Command Bar takes keyboard focus when its drop animation finishes.
- The calculator handles expressions such as `100 - 20 - 30` and `8 / 2 / 2` without treating dates or times as calculations.
- Watch reads the complete percentage, including values above 999%, spaces between thousands and negative signs.
- Notch Bar recognizes tracks from mpv launched in Terminal when it reports playback to macOS.
- Cleaner no longer lists an installed app's preferences as leftovers. Cleaner and Uninstaller also avoid confusing unrelated apps with shared components.
- Uninstalling the last copy of an app clears its Command Bar shortcuts, aliases, pins and hidden entries.
- Paste as plain text preserves images, videos and files, including when assigned to Command-V.
- Brightness keys keep their press and release together when displays reconnect or the pointer changes displays.
- The menu bar panel opens on the next click after closing, without the delay that could swallow that click.
- Scrolling through Dock previews no longer jumps back to the hovered window.
- Per-app audio output choices stay in effect at 100% volume. Changing the output for all apps also reroutes apps that were still using the previous device.
- Switching to Wine apps no longer sends the extra mouse press that could leave a button stuck in games.

### Contributors
Thanks to @bmrtfm, @Harshul23, @JeanBaeez, @MaximilianMauroner, @Narangor, @oskarsss and @yasinozmeen. Feedback: alexandrejs, Barbel Design, Brain, Bureka, Emirhan and Gabriel.

## [3.4.1-beta.3] - 2026-10-08

### Summary
Notch Bar adds audio controls, music shortcuts and battery warnings while using less GPU and power. Window layout gains configurable snap areas, Clipboard history presents copied items as a shelf of cards, and screenshots can go straight to the Shelf.

### Notch Bar
- Tools uses the quick panel's wand icon, so it is easier to tell apart from the sections button.
- When hover opens Notch Bar, you can set how long it waits before closing, from 0.10 to 2 seconds. Settings → Notch Bar → Behavior → Closing time.
- Controls can show a keyboard light slider next to Volume and Brightness, and its icon turns the light off and on. Settings → Notch Bar → Content → Controls.
- The mixer puts a microphone fader beside the output, with mute and an editable percentage on supported devices.
- The music page can switch shuffle beside the playback controls for players that offer it. The first press asks for Automation permission.
- Up next says when the player does not share its upcoming songs, instead of showing an empty queue.
- The volume indicator stays hidden while headphones like AirPods Pro adjust their own level. Volume keys still show it.
- With Hide timer countdown on, the closed island shows the timer when time is up and keeps it until you dismiss it.
- The music bars and AI agent animations use much less GPU and battery, most of all on 120 Hz displays.
- Switching between Timer, Pomodoro and Stopwatch animates as changing pages does, instead of the island jumping to its new size.
- Now Playing follows music and videos from browsers and other apps on its own, and a paused video stays instead of switching to paused music. Settings → Notch Bar → Content → Music → Automatically include videos and other apps.
- Gestures open and close the island with shorter swipes and quick flicks.
- The calendar month can number its weeks. Settings → Notch Bar → Content → Calendar → Week numbers.
- AI Agents stops counting a Claude Code turn once the Mac has been offline for about 20 seconds, unless a shell command is still running.
- Opening lyrics or Up next no longer changes the size of the player above them.
- The companion hides in the island by default when nothing is going on and comes out to visit and react. You can turn this off to keep it beside the camera. Settings → Notch Bar → Companion → Hide when idle.
- Hovering over the cover in the closed island shows the song and artist. Hovering over the music bars reveals a play and pause button.
- In the Layout editor, the button of a section turned off in Content now looks dimmed, since the island leaves it out until the section is back on.
- Options that need an uninstalled feature, like Lyrics, Gestures or Command Bar in the island, now read off and grayed, with a button to Features.
- At rest keeps a choice that can't show just now, dimmed, with a link to what brings it back.
- Hide gap below notch closes the thin strip of wallpaper beneath the island and is on by default. Settings → Notch Bar → Layout → Notch fit.
- The resting battery icon follows the charge and shows when the Mac is plugged in. It can turn red when low, warn in amber first, and use the same colors in the menu bar. Settings → Notch Bar → Activity → At rest → Battery.

### Added
- The screenshot editor's Pixelate tool is now Blur, and it can pixelate, blur or erase a whole area or only the text inside it.
- Window layout snaps to the edge two displays share once you slow down there, and a quick drag still carries the window to the other display.
- Each edge and corner that snaps a dragged window can use any placement, like a third or two thirds, and an edge can be split into up to four areas. Settings → Window layout → Window dragging.
- Network speeds can show in bits per second. Settings → System monitor → Network speed unit.
- Connected Devices opens from the System section of the menu and from the island's System page, without its menu bar widget.
- Tapping CPU in the System section of the menu shows the load of each core, grouped by core type. Settings → System monitor → CPU → Per core.
- In the Clipboard history window, the preview lays out copied JSON one value per line, and a picture's preview can copy the text in it.
- The screenshot editor can add its result to the Shelf, an image on the Shelf opens in the editor from its right-click menu, and every capture can go to the Shelf on its own. Settings → Screen capture → Add to the shelf automatically.

### Changed
- Clear unpinned asks first everywhere and says how many items it removes. Anything copied while it asks is kept.
- The Clipboard history window is a shelf of cards along the bottom of the screen, and each card shows the app the copy came from.
- Pressing an app's Command Bar shortcut while its window is in front hides the app, and the next press brings it back.

### Fixed
- Editing or discarding a screenshot, or turning off temporary links, prevents a late upload from copying a link to the original capture. Links returned after cancellation are revoked when the server can be reached.
- Watch stays stopped when an earlier area selection or capture preparation finishes late.
- Displays checks the connected screens again before turning one off, so unplugging another screen during the operation does not leave the last usable display disabled.
- AI Agents finishes only the Claude Code command named by a tool result, even when its output mentions other commands.
- Installing Developer no longer removes older official Vorss or Vorssaint Utils apps.
- The Clean button stays reachable in compact Cleaner panels in Notch Bar, the menu and the quick launcher.
- Screen recordings release their audio-device monitoring when they stop, and cancelling startup no longer tries to release the same audio tap twice.
- The Empty the Trash confirmation opens above Notch Bar and accepts mouse and keyboard input.
- In the Clipboard history window, a new copy no longer moves the highlight, so Return pastes the entry you picked.
- The screenshot editor no longer misses lines of text in very large and scrolling captures.
- Pen drawings in the screenshot editor no longer disappear when the stroke returns to its starting point.
- Focus follows mouse no longer flickers toward the window behind an open sheet or dialog, like a file list in System Settings.
- With Click the Dock icon to hide on, clicking a frontmost app that has no windows opens a new window instead of hiding it.
- The power reading in the menu bar follows the chosen update interval while the panel is closed.
- The Command Bar calculator and unit conversions accept both decimal separators where thousands are grouped with a space or an apostrophe, reject misplaced grouping separators and never read a number that starts with 0 as thousands.
- Automatic Clean URL leaves a copy alone when it carries more than the link, like several items or a picture, or a different link target. It preserves case-sensitive paths and leaves a newer copy untouched if it arrives while the previous one is still being read.
- The manual Clean URL result follows the link and rules as you edit them, and switching a site off keeps the names you added.
- Holding an extra mouse button to use the radial menu now highlights and picks slices.
- The screenshot editor keeps all its controls inside the window for small captures.
- Vorssaint no longer stops responding at launch while macOS is slow to report Launch at Login.
- Removing an app with the Uninstaller frees its Command Bar shortcut for another app.
- The mute key no longer lowers the volume when the output loses its mute control right after the press.
- In the Volume mixer, an app set below or above 100% no longer turns much quieter on outputs with four to eight channels, like a TV over HDMI or an audio interface.
- Screen recordings no longer capture the Mac's sound much quieter on outputs with four to eight channels, like a TV over HDMI or an audio interface. The island's live music bars also compensate for the quieter signal.

### Contributors
Thanks to @AB-boi, @Acronyxxx, @adam8833, @Babelfisch, @dc0dr, @djc041006-bot, @emilianorobles, @georgebnov, @gorillasuti, @gxlactuss, @iamprasad88, @JamesOBrien2, @JeanBaeez, @luantedesco, @massisenergy, @mgailius, @mugurc, @mynameisluke, @naes993, @Narangor, @nik2k-7, @niukanen1, @nkudrin713, @odeioabacate, @oskarsss, @PathGao, @Polovinkin, @priyanshuvishnoi, @samanyudas, @samueltpoj, @sarat03, @suhrudsh, @ThelloD, @velit, @wuast94, @ywu73 and @zecarreira. Feedback: Barbel Design, Brain and Martimm500.

## [3.4.1-beta.2] - 2026-10-06

### Summary
This beta gives Notch Bar a companion that rests beside the camera, reacts to what happens and carries the Command Bar out of the island. Watch turns any part of a window into a live activity, and AI Agents now follows OpenCode and GitHub Copilot. On macOS 27, one app can play through an AirPlay speaker.

### Highlights
- **A companion in the island.** It rests beside the camera and comes out to react to music, timers, AI agents, downloads and more. Settings → Notch Bar → Companion.
- **The Command Bar drops out of the island.** The companion becomes its face and takes it back when it closes. Settings → Notch Bar → Companion → Command Bar in the island.
- **Watch any window.** Pick part of a window, like a progress bar or a score, and the closed island shows what it reads. Settings → Notch Bar → Content → Watch.
- **More AI agents.** AI Agents follows OpenCode and GitHub Copilot next to Claude Code and Codex. Settings → Notch Bar → Content → AI Agents.
- **One app on AirPlay.** On macOS 27 and later, the Volume mixer can send a single app to an AirPlay speaker. Settings → Volume mixer.
- **Screenshots as links.** A new shortcut uploads the latest screenshot as a temporary link and copies it. Settings → Screen capture → Temporary links.

### Notch Bar
- A companion can live in the island, resting beside the camera and reacting to music, timers, AI agents, downloads and more. Betas install it if you use the Command Bar with the island. Settings → Notch Bar → Companion.
- The Command Bar shortcut can drop the bar out of the island with the companion as its face, or open it inside the island. Typing as it drops shows the bar right away, and closing it sends the drop back. Settings → Notch Bar → Companion → Command Bar in the island.
- Watch turns part of any window into a live activity and speaks up when it changes or shows a text or number you set. Nothing leaves the Mac. Settings → Notch Bar → Content → Watch.
- AI Agents follows OpenCode and GitHub Copilot next to Claude Code and Codex, reading only what changed since the last launch. Settings → Notch Bar → Content → AI Agents.
- The closed island can show the Session or Week limit instead of the one closest to running out. Settings → Notch Bar → Content → AI Agents → Limit to show.
- The closed island can hide the timer countdown while the timer keeps running. Settings → Notch Bar → Content → Timer → Hide timer countdown.
- The timer remembers the last duration you set, and its finished notice keeps the timer's orange.
- The Notifications page can clear its inbox from the header, after confirmation.
- Notices beside the camera take only the room they need on each side, and level notices ease to a new width instead of jumping.
- The capsule sits centered in the menu bar and grows around its content on hover. Capsule fit's Width and Height now rest in the middle at 0, capped at 40 and 4. Settings → Notch Bar → Layout → Capsule fit.
- The Now Playing page is calmer, with plain controls, times beside the position bar and clear next steps when there are no lyrics or queue.
- Up next shows song covers and no longer blanks out on next or previous.
- Switching activities in the closed island slides the highlight and changes the strip in place, and play and pause react at once.
- An event countdown paired with music or AI agents takes only the width it needs, and clicking it opens that event on the Calendar page.
- The camera mirror fills the island's page, with Stop camera over the image.
- On the Clipboard page, Return pastes the first entry right away, as the history window does.
- The Downloads page without a folder explains what it does and offers a Choose Folder… button.
- Long pages and rows fade at their edges on macOS 15 and later.
- Menus opened from the island's buttons use its dark look.
- On the Lock Screen, the padlock island matches the music strip, and the player and activities leave with the lock screen as the Mac unlocks.

### Added
- Window layout accepts pointer shortcuts made only of modifiers, and Maximize with Margin has an adjustable margin.
- An optional fixed Spaces order stops macOS from rearranging desktops by recent use.
- Port Manager rows can copy their port, PID or address and open TCP listeners in a browser.
- App usage lists offer Force Kill when Kill Process is installed.
- Return or Enter copies the selected color and closes the color picker.
- The recording editor can copy the edited recording as an animated GIF.
- The screenshot confirmation preview can be hidden or kept from 1 to 10 seconds or until dismissed. Settings → Screen capture → Screenshot → More options.
- A new shortcut, off by default (⌃⌥⌘U), uploads the latest screenshot as a temporary link and copies it, never an edited or discarded capture. Settings → Screen capture → Temporary links.
- The screenshot selection has a Full screen button for the display under the pointer.
- On macOS 27 and later, the Volume mixer can send one app to an AirPlay speaker while the rest keeps playing where it was. Choose AirPlay in the app's output menu.
- Clipboard searches highlight the matching words, and Control-N and Control-P move through the history.
- Option-Up and Option-Down move lines in Scratchpad and the snippet editor.
- Focus follows mouse can focus a window without raising it, with a hover delay from 100 ms to 3 seconds.

### Changed
- The switcher is named Window switcher, and screens are consistently called displays.
- Monitor settings put each reading's options beside its label, and history graphs show their scale.
- The Settings sidebar groups tools like the Features page.
- With Group dependencies on, Homebrew lists dependency updates under the packages that need them.
- Pasting or copying an entry from Clipboard history moves it to the top. Pinned entries keep their place.
- Deleting a Radial Menu profile asks for confirmation.

### Fixed
- Displays switched off in Vorssaint keep their power-on control, and a different monitor on the same connection is not switched on in their place.
- Clipboard history reopens at the top, searches large histories faster and keeps copied lists of links intact. Clipboard settings has one Clear unpinned button.
- URL cleaning removes tracking parameters without rewriting the rest of the link.
- Quick pointer passes no longer leave Notch Bar enlarged or open, header buttons hide again when the pointer leaves, and Expand on hover opens directly.
- A click at the top edge while the island grows opens it, and Keyboard navigation no longer leaves a focus ring around the camera.
- Notch Bar keeps the current song while a web player loads the next one, switches to a browser that starts playing and shows play and pause as the player reports them.
- Lyrics are found for songs without an album, and their timing buttons are easier to click.
- Notch Bar mutes the output when its volume keys reach zero, and after sleep the volume and mute keys start from the real level.
- Brightness keys and shortcuts ease the display to each level, and brightness and volume keys with Option, Command or Control reach macOS again.
- On a Mac with a notch, Show outline no longer hides behind the camera, and page titles too long for the space beside it move to a row below.
- The Combine menu names each pair in the order the island shows it.
- AI Agents shows the 5-hour session renewing on time, reads the Codex limit of Business accounts and ends a Claude Code turn when a tool finishes it.
- Checking or using a banked Codex reset no longer refreshes plugin marketplaces.
- The Command Bar's Kill Process rows follow the page's sort, and its Actions list includes Uninstall Application, Emoji and Kill Process.
- Searching a feature in the Command Bar lists its switch first, and app shortcuts there can take over a macOS shortcut.
- Window switcher stays responsive while preparing previews, keeps showing busy apps and no longer raises a window twice after a Space switch.
- Window captures keep sheets and dialogs when the window spans two displays.
- Maximize no longer restores the old size of a window moved from another display.
- With Snap windows at screen edges on, dragging inside apps such as Logic Pro no longer stutters, and Move and resize by dragging no longer stalls other input.
- Dock Preview keeps its gaps with Large and Extra large cards and stays in place when the Dock hides automatically.
- With three-finger drag on, a four-finger press works as a middle click, and the setting says when no readable trackpad is available.
- Confirming Quit Protection for Steam quits it instead of only closing its window.
- Keep Awake can use helper apps inside another app as triggers, and a running session brings back the hidden app icon.
- The Shelf keeps its edge peek after a drop while the source app delivers the file.
- With the adapter connected but charging paused, the battery shows the bolt and the Mac is described as plugged in.
- The system monitor moves sizes and rates to the next unit at the boundary, and odd SMART or accessory battery values no longer crash the app.
- App Updates no longer offers the installed release again when only its letter case differs.
- Settings backups keep capture folders and the music app path on each Mac.
- Fast magnifier zoom crosses its range in a few wheel notches.
- Cancelling a GIF export no longer leaves an empty file behind.
- The Uninstaller and its Command Bar list offer only apps it can remove, and `Tools/uninstall.sh` now removes the password-free closed-lid rule.
- Cleaner no longer treats renamed screenshots as untouched captures.
- When Launch at login waits for approval, General settings says so and links to System Settings.
- Radial Menu settings say when a profile has nothing that opens it, and a mouse button opens only one wheel.

### Contributors
Thanks to @0mgABear, @69grcv8vfm-sys, @acicovic, @adhvikrayaprolu, @adnn-alc, @akune, @AlirezaBs, @ashwanthbalakrishnan5, @asim-sde, @Bald-M, @bebricoOOOOOOf, @benjaminbelloeil, @benjaminbrtrd, @bmrtfm, @Borisserz, @bravest-cat, @claude, @dc0dr, @dreammissnot, @elliotnev27, @emreertunc, @EugeneCarldotme, @fakepooh, @Ffinnis, @frieddeli, @Frozen0wl, @fuck713, @georgebnov, @gorillasuti, @hartra344, @IanHollow, @ilim-cell, @iltonandrew, @itsalexcoman, @iva-zhu, @JamesOBrien2, @jd4386, @JoaoPedroSedrez, @kushalvora, @LeChaEgg, @leekunwu, @liambennett1223-jpg, @marjue12255, @MehmetHuseyinDelipalta, @mikeknight85, @nickciava98, @niukanen1, @NRanjan-17, @nzc0der, @oecer, @oskarsss, @ozanuslan, @PathGao, @PeshangALO, @Qarru, @raulpop8, @renan-tiberio, @Retr0MrWave, @rodalpho, @ruvelro, @sagnikonly, @samanyudas, @sarat03, @schnyders, @Shlok-gupta08, @shlok1806, @sigwrench, @sim-pez, @soguy, @tbills08, @tenbux, @theafox, @theguru789, @thitiwats, @tobyadams87, @trac3r00, @wenujacodes, @Yahddyyp, @yuzu-octopus and @ywu73. Feedback: Barbel Design, Emanuele Frasca, Pinea and the/master.

## [3.4.1-beta.1] - 2026-09-29

### Summary
This beta takes Notch Bar beyond the notch. It floats as a capsule on displays without one, can show on every display at once and now also appears on the Lock Screen. The menu bar panel gets a cleaner layout and opens centered again on macOS 14 and 15, and Siri AI on macOS 27 no longer opens Vorssaint's Settings.

### Highlights
- **A floating capsule.** On external monitors and Macs without a notch, Notch Bar floats in the middle of the menu bar and opens from it, like a phone's island. Settings → Notch Bar → Layout → Displays without a notch.
- **Every display at once.** The island can show on all your displays, and a click on any of them opens it right there. Settings → Notch Bar → Behavior → Display → All displays.
- **On the Lock Screen.** Music gets a player you can seek, and the timer, AI agents, downloads and your next event share a line under the clock. On a display with a notch, a padlock opens as the Mac unlocks. Settings → Notch Bar → Activity → Lock Screen.
- **Countdowns to the events you choose.** Right-click an upcoming event on the island's Calendar page and choose Add Countdown. The island can also show the time left in the event in progress and pair a countdown with music, a timer, a download or an AI agent. Settings → Notch Bar → Content → Calendar.
- **Keep Awake at a glance.** A running Keep Awake session shows the time it has left in the closed island. Settings → Notch Bar → Content → Controls.
- **Rolling digits.** Timer and countdown digits roll to each new value, unless Reduce Motion is on.
- **A cleaner menu bar panel.** Utilities, Controls and Quick toggles share one card, one line per tool.
- **Colors in Command Bar.** Type a color to preview it, then convert it with "to hex", "to rgb", "to hsl" or "to swift".

### Notch Bar
- On displays without a notch, such as external monitors, the island floats as a capsule in the middle of the menu bar and opens from it, as a phone's island does. A song shows its title for a few seconds as it starts, then only its cover and sound bars. To keep the simulated notch, choose Notch in Settings → Notch Bar → Layout → Displays without a notch. Capsule fit, on the same tab, makes the capsule wider, taller or lower.
- The island can show on every display at once. The one under the pointer responds, the others show what it shows closed, and a click on any of them opens it there. Choose All displays in Settings → Notch Bar → Behavior → Display.
- The island can follow the pointer between displays, so files dropped on it on one display can be dragged out on another. Choose Follow pointer in Settings → Notch Bar → Behavior → Display.
- The island can appear on the Lock Screen. Music gets a player you can seek, in Liquid Glass on macOS 26 and later. The timer, AI agents, downloads and the next event share a line under the clock. On a display with a notch, a padlock opens as the Mac unlocks. Turn on Show on the Lock Screen, and optionally Lock and unlock sounds, in Settings → Notch Bar → Activity → Lock Screen.
- The closed island can show a running Keep Awake session with the time it has left. Turn it on in Settings → Notch Bar → Content → Controls.
- Right-click an upcoming event on the island's Calendar page and choose Add Countdown to count down to just that event. The option appears while Event countdown, which counts down to every timed event, is off in Settings → Notch Bar → Content → Calendar.
- The event countdown can be paired with a timer, music, a download or working AI agents from the Combine menu, which appears when the pointer rests on the closed island while more than one activity is running.
- The island can count down the last hour of the calendar event in progress, alongside or instead of the countdown to the next one. Turn on Time left in current event in Settings → Notch Bar → Content → Calendar.
- Choose which calendars appear, grouped by account, in Settings → Notch Bar → Content → Calendar → Calendars shown. Hiding a calendar clears its events right away.
- The island's Controls page shows a running timer's clock and your next appointment on their shortcuts.
- Microphone mute and unmute notices show in the closed island in place of the separate popup. They can be turned off with Microphone in Settings → Notch Bar → Activity → Indicators.
- The island can keep opening on the page chosen in When reopening while music, a timer or another activity is showing. Turn off Open the visible activity in Settings → Notch Bar → Behavior → Opening.
- The island can be fitted to the notch's width and height on Macs where an edge of the notch shows around it. Use Notch fit in Settings → Notch Bar → Layout.
- The open island can use a translucent background while Liquid Glass is off. Turn on Translucent background in Settings → Notch Bar → Layout → Size.
- The AI Agents page adds a Resets card for Codex that shows how many banked resets you have and when the next one expires, and uses one after you confirm. Show or hide it in Settings → Notch Bar → Content → AI Agents → Cards.
- The Recent captures page can clear the whole history from its header, as the menu bar panel already could.
- Timer and event countdown digits roll to each new value, unless Reduce Motion is on. In the closed island only the minutes roll, which saves energy.
- Notification banners fit their message instead of always using the same wide strip, and keep one width while several messages arrive in a row.
- On macOS 27, Hide the system banner, formerly Dismiss the system banner, takes the original off screen as soon as the island shows the message instead of closing it about a second later. Its sound plays to the end and it still goes to Notification Center. The option is in Settings → Notch Bar → Content → Notifications.
- Screen capture controls start compact, open while the pointer rests on them and close when it leaves. Open, they place their title and buttons in the top row, beside the camera when they fit, and away from the island's edges, so less of the screen is covered.
- Escape steps back one level, closing the mixer options, month grid, lyrics or queue, or leaving a detail opened inside the island, before it closes the island.

### Added
- Command Bar previews a color typed on its own and converts it with "to hex", "to rgb", "to hsl" or "to swift". Return copies it.
- The Vorssaint menu bar icon can be replaced with a symbol from a gallery, or with any SF Symbol typed by name. Settings → Menu bar → Menu bar icon.
- Scratchpad adds a formatting toolbar in both the floating pad and Notch Bar, opened from its Formatting button, and native text search with Command-F. Its text size is set in Settings → Scratchpad → Text size.
- The Shelf shortcut can add the files selected in Finder. Turn on Add the Finder selection with the shortcut in Settings → Shelf.
- App Updates can skip one version of an app or stop checking an app altogether, so it stays out of update results and alerts. Right-click the app in Settings → App updates or in the menu bar panel. Choices can be undone under Update rules on the same page.
- App Switcher can browse apps with a mouse wheel or trackpad while it is open, with precise wheel movement and consistent scroll direction.
- Optional linear scrolling moves a fixed distance per wheel notch, with a separate list of apps to leave alone. Install it from Settings → Features → Mouse and keyboard, then adjust Lines per step in Settings → Linear scrolling.
- Brightness keys and display brightness shortcuts can move in half or quarter steps. Choose Brightness key steps in Settings → Displays → More options, shown while Control displays is on.
- When several installed features were never turned on, the Features page offers to uninstall them, with Undo, or to keep them. Settings → Features → Never turned on.

### Changed
- The menu bar panel lists Utilities, Controls and Quick toggles one line per tool in a single card. Descriptions move to tooltips and edit mode, while permission notes, status and side effects such as a Finder restart stay on the row.
- New features wait on the Features page instead of installing themselves on update, starting with linear scrolling.
- App Switcher and Dock Preview each keep their own list of apps where window previews pause, in Settings → App switcher → Window thumbnails and Settings → Dock Preview → Window thumbnails. The switcher's list starts as a copy of the one they shared.
- Keep Awake starts with one click from duration chips or an end time in the menu bar panel. The switch and shortcut restart the last choice, and the panel explains when battery protection prevents a session.

### Fixed
- Notch Bar no longer closes when you click or point at a popover that extends past its edge, such as the Keep Awake end time picker.
- The activity chosen in the closed Notch Bar stays chosen when a song changes or an agent pauses between turns, instead of switching back to the timer.
- Notch Bar keeps the current song on screen while a player loads the next one, instead of briefly showing an empty music page and changing size. With the New track indicator on, the compact island keeps the previous song until the indicator shows the next one.
- Clicking the Now Playing cover in Notch Bar, or the radial menu's Now Playing card, brings the playing app to the front instead of doing nothing, and shows its window again when it was closed.
- Volume keys play the macOS feedback click again while Notch Bar shows the volume, following the system's Play feedback when volume is changed setting and Shift.
- Setting the volume from Command Bar no longer adds a floating confirmation under the volume notice in Notch Bar.
- Notch Bar stops the Claude Code timer as soon as its session is quit or its terminal closes in the middle of a task, instead of counting for up to ten more minutes.
- AI Agents no longer keeps Vorssaint busy for minutes after launch on Macs with a long Codex history.
- Notch Bar accessory alerts no longer show a connection notice when a phone, tablet or computer connects to the Mac over Bluetooth.
- Notch Bar's Tools page no longer scrolls by itself while the pointer rests on a tool away from the center, so tools stay put and are easy to click.
- Notch Bar's Fan Control page is as tall as its card, instead of opening a tall, mostly empty page even with the Compact size.
- On Macs without a battery, Notch Bar settings no longer offer Battery at rest or among its indicators, and an island already set to show the battery at rest stays empty instead of showing a battery icon with no charge.
- Some Mac mini, Mac Studio and iMac models no longer show an empty Battery card in Notch Bar, or battery readings, alerts and settings they cannot use.
- Holding or dragging an icon in the Dock no longer opens the Shelf, in Notch Bar or in the menu bar drop zone.
- Text fields in Notch Bar, the menu bar panel and Quick Launcher yield Esc to input method composition, so it cancels the text being composed in Chinese, Japanese and Korean instead of closing the island, the panel or the open utility, or discarding a Volume Mixer percentage being typed.
- The menu bar panel opens centered under its icon again, without a gray band along its top and right edges on macOS 14 and 15, and tall tabs no longer open it beside the icon.
- Opening or using Siri AI on macOS 27 no longer opens Vorssaint's Settings or menu bar panel.
- Closing the menu bar panel returns focus to the previous app without switching desktops.
- Esc in Settings no longer closes the menu bar panel open beside it, so it clears a search or closes a sheet there. A confirmation or popover opened from the panel now closes before the panel does.
- The menu bar panel shows the Controls tab when Focus follows mouse is the only installed control, so its switch is no longer out of reach.
- VoiceOver reads the name of every menu bar panel tab instead of its symbol.
- Expanding a weekly Automatic cleanup in the Cleaner no longer cuts off the edges of the menu bar panel or Quick Launcher. The weekday moves to its own row when it does not fit beside the time.
- Scrolling the Features page in Settings no longer stutters or freezes the app.
- The Features page shows that App Switcher and Super key also listen to the mouse, and that the music app blocker listens to the keyboard, as does Brightness when its key options are on.
- App Switcher no longer lags while stepping through apps with Tab, and activating an app no longer stalls Vorssaint while its window previews warm up.
- Dock Preview, App Switcher and Command Bar list every window of an app that was hidden and shown again, not only its front window.
- Dock Preview's Panel background slider, which has no effect on Liquid Glass, is turned off while Liquid Glass is on and points to System Settings → Appearance instead.
- Window Layout edge snapping remains available when displays share Spaces and macOS tiling controls are unavailable.
- Mouse side buttons go back and forward again in Safari, Finder and other apps on keyboard layouts such as German and French.
- Keyboard and mouse debounce now honor the configured interval on Apple silicon, and scrolling features use consistent event timing.
- Radial menu profiles refuse a shortcut that another profile or feature already uses, and other shortcut settings now warn when a combination belongs to a radial menu profile.
- The Keyboard Shortcuts page lists the shortcuts radial menu profiles use and links to the Radial menu page to change them, instead of showing an outdated shortcut whose changes had no effect.
- Extra Brightness no longer hides purchase confirmations in the system app store or administrator password prompts.
- Clipboard History search reuses prepared text while typing in long histories, reducing repeated processing.
- Scratchpad warns in both views when notes cannot be saved and shows a warning if the final save fails while closing.
- Homebrew commands and app update checks use proxy and mirror settings exported by the user's shell, allowing package operations on networks where direct access is blocked.

### Contributors
Thanks to @0mgABear, @0miicr0n, @abdulshahid1, @ahfornitani, @arsarsars1, @Aryan-Saini, @ashishsnair, @bebricoOOOOOOf, @bweh, @cedigang, @daniel-dosiper, @Ffinnis, @Frozen0wl, @Goonwb, @gorillasuti, @HirschiK, @I-Have-No-Idea-What-Im-Doing-Right-Now, @IanHollow, @ilim-cell, @iva-zhu, @Kernel-Hunter, @muhammad-p, @muskecan, @npcmail010, @PathGao, @renan-tiberio, @rhymeswithjazz, @ruvelro, @sarat03, @scream1ng, @shlok1806, @slantie, @trac3r00, @tyteachestech, @veged, @Void1-1, @Yahddyyp and @zxedacus. Feedback: Brain, DeWalt Brushless, ItsMoses, Pinea, Shiro and yellow.

## [3.4.0] - 2026-09-27

### Summary
Notch Bar brings music, live activities and everyday tools together at the top of your screen, including a dedicated view of your AI agents. Version 3.4.0 also expands window management, capture and clipboard tools, adds automatic audio device switching, and improves everyday reliability and performance.

If you use Extra Brightness on 3.3.5, turn it off before updating so it cannot cover the administrator password prompt.

### Notch Bar
- An optional, experimental island for Macs with or without a camera cutout, with customizable layouts, click or hover opening, gestures and keyboard navigation.
- Control music with seeking, synchronized lyrics and the player's queue. Follow music apps automatically or choose a playback source; online lyric lookup requires separate consent.
- Keep timers, focus cycles and a stopwatch within reach, browse your calendar, and preview or revisit notifications.
- Choose which activity stays visible beside the camera, or combine a timer with music, a download or a working AI agent.
- Follow local AI agent activity, plan limits, API value and usage history, with alerts for completed tasks and usage limits. Usage data stays on your Mac.
- Reach Clipboard History, Shelf, Scratchpad, the volume mixer and device controls without leaving the island. Drag in files for storage or media tools, and manage captures from its header.
- Arrange sections and shortcuts with a live preview, choose where the island reopens, and customize its outline, Liquid Glass, display and full-screen behavior.

### Added
- Screenshots gain custom watermarks, sharing, pinning and editor shortcuts. Screenshot and recording editors offer adjustable blur strength, and recordings can export at speeds from 0.25× to 4×.
- Clipboard History gains a resizable window, image editing and color swatches. Shelf keeps pinned items across restarts and accepts complete attachments dragged from other apps.
- Window Layout adds quarter rows and columns, vertical thirds, app exceptions and width cycling. New shortcuts help move windows and the pointer between displays, including stacked monitors.
- App Switcher adds filtering by the pointer's display and optional instant selection. Dock Preview gains an experimental option to keep an auto-hidden Dock visible while browsing.
- Audio device priority switches to the highest-ranked connected output or microphone. The volume mixer adds microphone volume, pinned apps and a saved custom order.
- Display controls add extra dimming for supported external monitors, custom brightness shortcuts and optional built-in display dimming with the lid closed. Keyboard brightness is adjustable from the panel.
- Command Bar adds scientific calculations, emoji skin tones and up to 64 custom shortcuts.
- Keep Awake adds separate Duration and Until modes and stricter automation conditions. Fan Control can optionally resume a manual speed or curve after restart or sleep.
- An optional wallpaper gallery in the menu panel.
- Slovak and Ukrainian translations throughout the app.

### Changed
- Settings gains grouped navigation, Back and Forward buttons and clearer feature setup. Newly installed features start their main behavior unless a previous choice was saved.
- Package management offers direct installation from search and groups dependencies; Cleaner and Uninstaller scans can be cancelled.
- Lower temporary memory use in the screenshot editor.

### Fixed
- Bug fixes in App Switcher, Dock Preview and multi-display behavior, including window focus, unwanted resizing, slow previews and panel placement.
- Bug fixes in screenshots and recordings, including image sharpness, scrolling captures, audio synchronization, saving and capture shortcuts during a recording.
- Bug fixes in Clipboard History and audio controls, including recovery after clipboard service restarts or stalled playback, and clearer handling of failed copies and microphone changes.
- Reliability fixes for permission resets, keyboard input, sleep restoration, cleaning, uninstalling and menu bar icon recovery, with clearer reporting when an operation cannot finish.

### Contributors
Thanks to @1119350264, @adnn-alc, @akeslo, @akune, @anandghegde, @ancoesat, @aniruddhaadak80, @archieamas11, @bebricoOOOOOOf, @Borisserz, @brandom, @cdbrandt729-code, @celltower, @cjscld, @COMEBACKISREAL, @dajiaohuang, @DarkEden-coding, @delfu, @DiogoDuart3, @DocEmmetBrown, @drybx, @EdenRochmanSharabi, @ethanbeau, @EugeneCarldotme, @fakepooh, @fermincasagrande, @frixaco, @Frozen0wl, @GabrielDazzi, @georgebnov, @GolamRafi27oo, @ilim-cell, @iltonandrew, @integral-llc, @iva-zhu, @JashRashne, @justin-chiam, @Kernel-Hunter, @kirolos-esmat, @KumarSashank, @kxnstandin, @loburets, @Logimon, @MakhBeth, @maodijim, @marcelharinck, @MaximilianMauroner, @MrDXTR, @muskecan, @naveenkrdy, @NongKnot, @npcmail010, @overstock718, @owendaw, @PathGao, @pergioa, @rado9904, @ranak8811, @rkrkrkk, @root800080, @ruvelro, @samanyudas, @Samuel61904, @samueljim, @santi-ug, @sarat03, @shlok1806, @stephansann, @tenbux, @trac3r00, @tuttopassastudios, @Yahddyyp, @Yash121l, @ywu73, @zamai, @zeuslcf, @zorahrel, Azelance, Brain, DucemMortis, Jets, Monolithic capacitor, Mower, Pinea and Slipshady.

## [3.4.0-beta.7] - 2026-09-26

### Summary
External monitors gain extra dimming, and Clipboard History gains a resizable window. Notch Bar lets you choose the activity to display or combine a timer with another activity, and improves clipboard access and full-screen controls. Screen capture is more responsive, and the volume mixer can recover stalled audio.

### Added
- External monitors with readable brightness control offer optional Extra dimming in Settings. The lower part of the slider dims the picture below the monitor's hardware minimum, while the rest keeps using hardware brightness.
- Clipboard History's separate window resizes by dragging an edge or corner, and remembers the chosen size.
- Notch Bar's Clipboard page pastes the first nine entries with ⌘1–⌘9, as the separate window does, and shows the shortcuts while the island has the keyboard.
- App Switcher can skip highlight, scrolling and panel resize animations while browsing, with smooth selection still the default.
- Notch Bar's fan card opens Fan Control with its manual speed and curve controls, and still shows each fan's speed when the fan helper is unavailable.
- When several activities are active, hovering over the closed Notch Bar reveals named choices. Select one activity on its own, or use Combine to show a timer beside music, a working agent or a download; the choice lasts while that activity remains available.

### Changed
- AI agent usage reads large logs with less temporary memory and avoids unnecessary display updates. Alerts queued by a stopped session no longer appear after restarting the feature.
- The closed Notch Bar gently grows on hover before a click or a configured hover opening, while respecting Reduce Motion and available menu bar space.
- On displays without a camera cutout, Notch Bar stays visible through app and display focus changes when Show over the menus is enabled, including at rest. With that option off, it uses measured free space only after finding menu geometry on the chosen display.
- With Hide content in full screen enabled, Notch Bar keeps a black, clickable cutout over the camera in full screen, and clicking, hovering or a shortcut opens its tools. A simulated cutout stays hidden until a shortcut opens it.
- Unavailable cards in Notch Bar settings open the feature, island section or Displays setting they need. After updating, island users whose brightness feedback waits for Control displays are invited once to turn it on.
- Liquid Glass has separate switches for Notch Bar and for other windows and panels. The island keeps its current look after updating.
- Command Bar shortcuts allow up to 64 bindings, enough for every letter and other commands.
- The mouse extra-click filter shows its window directly in Settings and can be tuned in 1 ms steps.
- Quit on Close's Settings warns that apps such as screen recorders may keep working after their last window closes, and points to Exceptions to prevent an unwanted quit.

### Fixed
- Scrolling screenshots respond faster to wheel, keyboard and scrollbar movement, preserve completed content after later capture failures and avoid transparent seams. The screenshot preview releases focus before opening the editor.
- Long window titles in App Switcher and Dock previews stay still when Reduce Motion is enabled.
- Notch Bar stays off external monitors in closed-lid mode when Built-in display is selected, and returns to the laptop display when it becomes available again. While hidden it does no background work, and a finished timer rings once the island is back. Macs without a built-in display keep the island on the main display.
- Notch Bar sends a player's supported Play or Pause command when available, improving control of radio streams.
- Temperature alerts show their limits and notifications in the selected temperature unit.
- With inactive apps hidden, the volume mixer shows an app as soon as it starts playing.
- Volume mixer detects audio processing that stalls after initially working and attempts recovery without requiring a reset or restart. Adjusting an app's volume also checks its audio path.
- Clipboard History no longer refreshes the whole list when the pointer moves between entries.
- Turning off automatic copy for screenshots also stops the after-capture Copy action, so captures no longer reach the clipboard. Save and copy becomes Save.
- Screenshot, text and color shortcuts work during a recording when their capture menu is turned off, and leave the recording running. With the menu on, they still wait for the recording to end.

### Contributors
Thanks to @1119350264, @EugeneCarldotme, @loburets, @ranak8811, @ruvelro, @Samuel61904 and @stephansann.

## [3.4.0-beta.6] - 2026-09-25

### Summary
Settings is easier to navigate and highlights linked sections together. New Notch Bar setups start compact with their sections turned on, and the island adds an optional outline, animated compact music and better play/pause for video players. Features installed from the Features hub now start working right away.

### Added
- Notch Bar can show an optional outline, white at rest and orange around a compact timer, including in the layout preview.

### Changed
- A new Notch Bar setup starts compact, opens by click, keeps the app panel in its own window and installs its extensions, with lyrics, queue, notifications, agents, downloads and activity indicators turned on. Islands already set up keep their current behavior.
- Installing a feature from its Features hub row, a preset or the first-run picker turns on its main behavior unless an earlier choice was saved, so tools such as Quit on Close work right away. Install all only makes features available.
- The compact timer strip fits its wings to the reading and companion, places their content at the island's ends, and resizes when the reading or working agents change.
- Settings groups the sidebar into sections, opens tool options in focused pages, and makes the Features catalog and navigation easier to use. Linked settings receive one outline around the whole section, and display brightness shortcuts show an icon.
- Compact music stays visible while the island retracts, fades into another activity, and yields to new playback. Reduce Motion skips the animation.

### Fixed
- Notch Bar play/pause works with the active video player even when its media session has no item identifier.
- Homebrew search results offer a direct install button in Notch Bar and the menu panel, and reflect the installed state after a package changes.
- Clipboard History keeps recording after the macOS pasteboard service restarts, instead of silently stopping until Vorssaint is relaunched.

### Contributors
Thanks to @npcmail010 and @zorahrel.

## [3.4.0-beta.5] - 2026-09-25

### Summary
Notch Bar gains optional calendar and music indicators, room for a timer beside music or a working agent, and a spring animation. This beta also adds audio device priority, more window layouts, screenshot sharing, pinned Shelf items, and Slovak and Ukrainian. It fixes focus and permission-reset issues while reducing background work and screenshot editor memory use.

### Added
- An optional calendar indicator counts down the hour before the next timed event; a separate, optional New track indicator briefly shows each song. Both are off by default.
- A running timer can share the closed island with music or a working agent. An option can hide the menu bar icon while Notch Bar is available; the icon returns when the island is off and still appears for updates or a muted microphone.
- Clipboard History images can open in the Screenshot Editor without replacing the clipboard, and copied color values show a swatch.
- The screenshot preview can pin a capture, and the preview and editor can share it through the macOS Share menu. The editor adds a separate text size and adjustable blur strength for screenshots and recordings.
- Window Layout adds quarter rows and columns, vertical thirds, an Ignore apps list, and an optional cycle through side widths. Repeating Top or Bottom Half can move a window to a stacked display. Maximize windows can keep the native full screen button in chosen apps; a shortcut can move the pointer to the next display.
- Audio device priority can rank outputs and microphones and switch to the highest-ranked connected device. It is off until installed from the Features hub. The menu bar can also count connected external USB devices.
- Shelf items can be pinned across uses and restarts. Its menu bar drop zone can appear as a top-center badge, and its settings offer the same Notch Bar or separate window choice as the island settings.
- Fan Control can resume a manual speed or curve after restart or sleep, and closed-lid mode can dim the built-in display. Both options are off by default. A keyboard light slider is available in the menu panel and Settings.
- The menu panel can apply still wallpapers from a new, optional Wallpaper section. Smooth scrolling adds an optional Coast slider, and a radial menu can open with a four-finger tap when that gesture is free.
- Command Bar scripts can run directly from their global shortcut when enabled. Settings adds Back and Forward buttons, and Monitor can show available or used disk space instead of a percentage.
- The Cleaner can list forgotten screenshots as an unchecked category, subject to its age setting. Slovak and Ukrainian are now available throughout the app.

### Changed
- Settings lists tools directly in the sidebar and gives Dock Preview and Dock clicks their own page. App Switcher and Dock Preview keep separate preview sizes.
- App Switcher separates apps without open windows. Its minimized-window preference also applies to apps hidden with Cmd+H by default, with a new switch to exclude them. The App shortcuts table can be sorted by any column.
- The chosen replacement for Music can start playing when Play/Pause opens it, after Automation access is granted. Play after opening replacement is on by default and can be turned off. The menu panel uses the native macOS popover animation.
- Notch Bar uses narrower music and download indicators, keeps a download's name and progress bar when space allows, and shows clearer connection notices. It adds a spring animation for opening and closing, and floating buttons that match Liquid Glass. Notices shrink into the island as they close.
- Homebrew's Installed list groups dependencies under their parent packages, with a switch to restore the flat list. Port Manager marks listeners available on every network interface.

### Fixed
- Notch Bar stays in place across desktops, full screen and a hidden menu bar, steps aside in Mission Control, and remains open when hovered from another display. The menu bar icon returns while the island is hidden in full screen.
- Notch Bar keeps its glass dark during transitions, its playback controls steady while checking access, and its search and settings controls usable in narrow windows. Lyrics now match Apple Music singles and EPs.
- Notch Bar keeps Open available for notifications from closed apps. Clipboard search selects results with the arrow keys and activates one with Return; Reduce Motion no longer flashes page content during opening.
- Brightness keys from external keyboards reach Notch Bar and the overlay. When the island is hidden, turning off its brightness indicator leaves the system indicator in charge.
- Extra Brightness stays active while Vorssaint's own controls are in use and comes down before an update's administrator prompt. External-monitor brightness keys keep a level just set with a slider.
- Clipboard History loads image previews in the background, keeps pinned entries within its storage limit, and reports when a quick paste cannot reach its target. Command Bar reports failed copies and changes brightness on the display under the pointer.
- App Switcher preserves focus order and avoids a second focus attempt after a window is already in front. It and Dock Preview no longer hit controls at the top-left of a window they activate; minimal Dock previews no longer leave empty bands.
- Panels, captures and window drops follow the pointer's display even at its top edge. Floating panels stay out of tiling window managers.
- A mouse wheel now scrolls sideways lists, such as the Notch Bar mixer and App Switcher, when nothing around them scrolls vertically.
- A window capture includes a sheet on macOS 27. Shelf files in Notch Bar respond to the first click and can be dragged out; the screenshot preview responds to Command-W.
- Settings search keeps keyboard focus. The capture tool picker and Notch Bar settings fit narrow windows, and the Features hub and menu panel improve VoiceOver labels and explanations.
- The Cleaner and Uninstaller can cancel a scan. Permission reset, complete uninstall, settings export, automatic cleanup, Super key access and partial microphone mute failures report when they could not finish. Permission reset now stops before revoking access if sleep restoration or system-service detachment fails.
- Homebrew uninstall refuses stale confirmations. Mic Mute restores each input channel's own level, and switching to an already-active output no longer reports failure.
- Closed-lid dimming applies immediately when enabled with the lid already closed. CPU readings recover after a long pause, and refreshing AI usage totals while an agent works uses about a quarter of its previous CPU. Bluetooth power is queried only when a restore is owed.
- Wallpaper scans and thumbnail preparation wait until its gallery opens, and screenshot pixelation keeps small sampled mosaics instead of full-size copies for each strength.
- Fan Control stops redrawing its curve editor after the menu panel closes, which kept CPU use high. App Updates no longer reports an update when the installed version only adds a leading v, such as v2.0.11.1.
- Window Layout shortcuts continue while Disk Image Installer alerts are open, and its Settings page no longer shows an empty row.

### Contributors
@ancoesat, @aniruddhaadak80, @archieamas11, @celltower, @delfu, @DiogoDuart3, @DocEmmetBrown, @drybx, @ethanbeau, @frixaco, @Frozen0wl, @GabrielDazzi, @georgebnov, @ilim-cell, @integral-llc, @iva-zhu, @Kernel-Hunter, @kirolos-esmat, @KumarSashank, @MakhBeth, @maodijim, @MaximilianMauroner, @npcmail010, @overstock718, @PathGao, @rado9904, @root800080, @ruvelro, @samanyudas, @samueljim, @sarat03, @shlok1806, @tenbux, @Yahddyyp, @zamai and @zeuslcf. Feedback: Azelance, Brain, DucemMortis, Jets, Monolithic capacitor, Mower, Pinea and Slipshady.

## [3.4.0-beta.4] - 2026-09-23

### Summary
Notch Bar adds an AI Agents section for Claude Code and Codex, lets you choose the playback source and can hide in full screen, with clearer lists, controls and settings. App Switcher and Dock Preview no longer resize the windows they bring forward.

### Added
- Notch Bar adds an AI Agents section that follows Claude Code and Codex from the logs they keep on this Mac: plan limits and when they renew, API value, live work, models, projects and a 13-week activity map. A working agent can show beside the camera, and notices report long tasks finishing and limits running low or renewing. The section is off by default and your usage stays on the Mac; prices come from a public list that ships with the app and can refresh daily.
- Notch Bar lets you choose the playback source, such as a browser while a music app is playing, or return to Automatic.
- Notch Bar can hide while an app is in full screen on its selected display. The option is off by default.

### Changed
- Notch Bar's Content settings list sections with checkboxes and drag to reorder, show the chosen section's options and preview the island live. Settings also explain unavailable indicators, pages and Controls shortcuts, and Scratchpad joins the opening destinations, opening in the island by default.
- Notch Bar shows compact activity over crowded menus by default, unless you turned it off. Thanks to @Yahddyyp.
- Notch Bar uses tighter compact strips and narrower volume, brightness and keyboard backlight indicators, and places navigation and titles beside the camera when there is room. Update controls adapt to narrow headers in every language. Thanks to Pinea for the feedback.
- Notch Bar restores vertical calendar and clipboard lists, and long event titles can wrap. Explore shows three rows of sections in the Compact and Spacious layouts and scrolls one row at a time, with dots beside the grid to jump between rows. Shortcut and Tools rows fill in reading order and center a short last row, and arrow keys follow the same order.
- The Notch Bar mixer aligns its faders, enlarges volume controls and click targets, shows the output device name and uses a speaker icon for its floating button.
- Notch Bar lists visible files and folders from the selected Downloads folder, newest first, including images saved directly from a browser.
- The Notch Bar layout editor previews the real home page at scale, with the cards and shortcuts you have configured.
- With Liquid Glass enabled, the expanded Notch Bar uses clear glass with a dark top that fades toward the lower edge, and it looks active as soon as it opens. Resting and compact strips stay black, and Reduce Transparency keeps the solid surface.

### Fixed
- Notch Bar opens on the first hover after closing under the pointer, such as after pressing Escape or clicking its header.
- Notch Bar keeps floating buttons clear of the menu bar and inside short windows, lets empty areas between controls take clicks and scrolling, and no longer closes unexpectedly when clicked inside.
- Notch Bar keeps clipboard and mixer actions visible in short layouts, fits the camera mirror at 4:3 with its stop button and keeps horizontal scrollbars off controls. System fills balanced rows that leave room for cards to grow on hover, and the clipboard page focuses its search field.
- Notch Bar keeps artwork through play/pause updates and while the next cover loads, shows volume and brightness in its open header, and gives battery alerts more padding. Thanks to @Yahddyyp.
- Notch Bar keeps the artist visible while a song plays, keeps expanded playback controls visible while player access is being set up, and lets the artwork glow fade into its margins.
- Notch Bar's resting strips match the camera cutout's height and corners, so no dark line shows under the notch, and keep the battery icon and percentage, including `100%`, clear of the curved edges.
- Notch Bar's calendar and notification times follow the system's region and 12/24-hour clock, while day and month names stay in the app's language.
- Notch Bar keeps accessory notices compact, with device icons that do not suggest an incorrect battery level.
- Notch Bar leaves persistent native alerts open when replacing notifications, so mirroring an alarm does not dismiss it.
- Dialogs opened from Notch Bar, such as importing lyrics, choosing the Downloads folder, saving media or archives, renaming, closing and saving a Scratchpad, and confirmations in its tools, appear above it without changing its size, appearance or keyboard focus.
- Screenshot preview actions stay in the Notch Bar header above the image, with compact buttons that leave room for the title.
- Notch Bar opens and closes cleanly inside Mission Control, and animates its dismissal on displays without a camera cutout when the menu bar has no room for it to rest.
- App Switcher and Dock Preview bring the selected window forward without resizing it toward the top-left corner of the screen.
- Window captures skip decorative borders that other apps draw around windows, and the recording editor shows the full picture while you choose a zoom focus. Thanks to @Yahddyyp.
- The recording editor drops a zoom or blur selection that undo removed, so choosing a focus point or drawing a blur area no longer does nothing.
- Cleaning Mode waits for mouse buttons held during unlock to be released before closing. Thanks to @bebricoOOOOOOf.

## [3.4.0-beta.3] - 2026-09-20

### Summary
This beta focuses on Notch Bar, with a horizontal layout in place of the vertical stack and updated music, notifications, timers and controls. Dock Preview also gains an experimental option to keep an auto-hidden Dock visible while you browse previews.

### Changed
- Notch Bar adopts a horizontal layout, with side-by-side cards, a redesigned mixer, compact calendar and timer controls, and an embedded Scratchpad.
- Notch Bar can be shorter, down to 260 points, with content that adapts to the available space. Opening it during music, a timer, a download or a notification goes straight to that activity.
- App Switcher shows more window previews when space allows, including two side by side.

### Added
- Notch Bar previews notification messages on hover, with actions to open, dismiss or browse the inbox.
- Notch Bar gains a stopwatch and optional music bars that follow playback. Music bars require system audio permission.
- Notch Bar can show compact activity over menu bar items, off by default under At rest in settings.
- Dock Preview can experimentally keep an auto-hidden Dock visible while you browse window previews. Enable it under More options; it is off by default.
- Screen recordings export video, GIFs and shared links at custom speeds from 0.25× to 4×, with pitch-preserving audio.
- The mixer adds microphone volume control on supported devices, plus pinned apps and a saved custom order.
- Command Bar adds scientific calculations and emoji skin tones.
- Keep Awake offers separate Duration and Until modes and can require all selected automation conditions to remain active.
- Clipboard History can show the latest copied content beside the menu bar icon.

### Fixed
- Notch Bar more reliably identifies playing media, avoids flickering on displays without a camera cutout, and stays out of tiling window managers.
- Notch Bar uses clear on/off switches for Mac sound and microphone when selecting a screen recording.
- Keep Awake restores lid sleep after timers, battery cutoffs and quitting.
- Command Bar no longer requests Keychain access for query learning. Query-specific learning now lasts only until the app quits; general usage ranking remains saved.
- A missing menu bar icon can recover automatically after an update. Manual recovery points to Allow in the Menu Bar in macOS settings when the app is blocked.
- Clearing permissions now stops input listeners, preventing keyboard freezes.

### Contributors
Thanks to @muskecan, @ywu73, @GolamRafi27oo, @Borisserz, @justin-chiam, @marcelharinck, @tenbux, @sarat03, @DarkEden-coding, @cjscld, @ruvelro, @owendaw, @iva-zhu, @adnn-alc, @MrDXTR, @Yash121l, @kxnstandin, @JashRashne, @EdenRochmanSharabi, @pergioa, @naveenkrdy, @EugeneCarldotme, @samanyudas, @PathGao, @NongKnot, @shlok1806, @iltonandrew, @tuttopassastudios, @brandom, @COMEBACKISREAL, @Yahddyyp, @rkrkrkk, @akune, @dajiaohuang and @akeslo.

## [3.4.0-beta.2.1] - 2026-09-16

### Summary
Notch Bar can hide until you hover, reopen where you choose and keep capture controls out of the way while you select. This beta also adds screenshot watermarks, makes screenshots and recordings sharper, and fixes Dock previews, timers, music, alerts and recording audio.

### Hotfix
- Notch Bar shows an Update button only while open.

### Added
- Notch Bar can stay completely hidden and appear only when you move the pointer to the top of the screen.
- Notch Bar can reopen on the page you left or always on a section you choose.
- Dragging images or a video onto Notch Bar lets you choose between the shelf and the media tools.
- The screenshot editor can add your own text or image as a watermark, with position, size, transparency and rotation. Thanks to @Logimon.
- Image conversion can name results with a menu of placeholders and save batches in their own subfolder. Thanks to @ruvelro.

### Changed
- Capture controls in Notch Bar collapse while you select and after a few idle seconds, and come back with a click or hover.
- You can choose how long the pointer needs to stay on Notch Bar before it opens.
- Notch Bar matches each display's menu bar height and shows the track name on screens without a camera cutout. Thanks to @ruvelro.
- Timers longer than an hour now show hours and minutes wherever the time appears.
- Compact timers have more room beside the camera and stay there when menu space changes, including in full screen.
- Recordings in Balanced quality keep the full screen resolution, so text stays as sharp as in the system recorder.

### Fixed
- Dock Preview and App Switcher keep windows from other desktops available, with an optional Dock filter and no empty flashes during desktop changes.
- Notch Bar stays in place when the desktop is revealed after opening on hover.
- Notch Bar shows the right headphone icons, keeps device alerts readable and no longer shows a wrong volume alert when switching outputs.
- Notch Bar no longer shows playing music at rest when you turned that off, while the music controls remain available.
- Displays without a camera cutout get a simulated cutout inside the menu bar that keeps its shape when opening. Thanks to @Yahddyyp.
- Screen captures start on the first drag and keep the selector and magnifier smooth while the controls are in Notch Bar. Thanks to @ruvelro.
- Saved, copied and shared screenshots open at their real size and stay as sharp as system screenshots.
- Screenshot previews take the keyboard when they appear, so ⌘C and ⌘S work right after a capture, with a switch in More options.
- Screen recordings no longer fail to save when the microphone or system audio changes format while recording.
- Image conversion applies the chosen watermark transparency and centers previews. Thanks to @ruvelro.

## [3.4.0-beta.2] - 2026-09-16

### Summary
Notch Bar can hide until you hover, reopen where you choose and keep capture controls out of the way while you select. This beta also adds screenshot watermarks, makes screenshots and recordings sharper, and fixes Dock previews, timers, music, alerts and recording audio.

### Added
- Notch Bar can stay completely hidden and appear only when you move the pointer to the top of the screen.
- Notch Bar can reopen on the page you left or always on a section you choose.
- Dragging images or a video onto Notch Bar lets you choose between the shelf and the media tools.
- The screenshot editor can add your own text or image as a watermark, with position, size, transparency and rotation. Thanks to @Logimon.
- Image conversion can name results with a menu of placeholders and save batches in their own subfolder. Thanks to @ruvelro.

### Changed
- Capture controls in Notch Bar collapse while you select and after a few idle seconds, and come back with a click or hover.
- You can choose how long the pointer needs to stay on Notch Bar before it opens.
- Notch Bar matches each display's menu bar height and shows the track name on screens without a camera cutout. Thanks to @ruvelro.
- Timers longer than an hour now show hours and minutes wherever the time appears.
- Compact timers have more room beside the camera and stay there when menu space changes, including in full screen.
- Recordings in Balanced quality keep the full screen resolution, so text stays as sharp as in the system recorder.

### Fixed
- Dock Preview and App Switcher keep windows from other desktops available, with an optional Dock filter and no empty flashes during desktop changes.
- Notch Bar stays in place when the desktop is revealed after opening on hover.
- Notch Bar shows the right headphone icons, keeps device alerts readable and no longer shows a wrong volume alert when switching outputs.
- Notch Bar no longer shows playing music at rest when you turned that off, while the music controls remain available.
- Displays without a camera cutout get a simulated cutout inside the menu bar that keeps its shape when opening. Thanks to @Yahddyyp.
- Screen captures start on the first drag and keep the selector and magnifier smooth while the controls are in Notch Bar. Thanks to @ruvelro.
- Saved, copied and shared screenshots open at their real size and stay as sharp as system screenshots.
- Screenshot previews take the keyboard when they appear, so ⌘C and ⌘S work right after a capture, with a switch in More options.
- Screen recordings no longer fail to save when the microphone or system audio changes format while recording.
- Image conversion applies the chosen watermark transparency and centers previews. Thanks to @ruvelro.

## [3.4.0-beta.1] - 2026-09-15

### Summary
Notch Bar is the focus of this update, bringing music, timers, calendar, notifications, downloads, files and everyday controls beside the camera. Improvements also cover App Switcher, clipboard, captures, recordings and cleaning.

### Notch Bar
- An optional island for Macs with or without a camera cutout, with customizable layouts, hover expansion, gestures and trackpad feedback.
- Music controls include seeking, synchronized lyrics and the player's queue, with music apps taking priority over browser videos.
- Drag floating shortcuts beside or below the island, and reach its sections through a searchable gallery and keyboard navigation.
- Timers and configurable focus cycles stay accurate through sleep, with repeating sound alerts for up to five minutes.
- Browse appointments by month and mirror new notifications, with an optional inbox that clears when the Mac locks.
- Follow downloads from a chosen folder, organize shelf files, create ZIP archives, convert media and open the camera mirror.
- Volume, brightness, keyboard light and accessory alerts share a black surface that stays consistent across appearances.
- Online lyric lookup needs separate consent and sends only the title, artist, album and duration, never audio.

### Added
- Notch Bar brings music, timers, calendar, notifications, downloads, files and controls beside the camera, off until you turn it on in Settings.
- Shelf accepts attachments dragged from other apps, preserving complete files and original names. Thanks to @Borisserz.
- Display brightness gains optional custom shortcuts for the primary display or the display under the pointer. Thanks to @EugeneCarldotme.
- App Switcher can show only windows on the display under the pointer, staying closed on empty displays. Thanks to @EugeneCarldotme.
- Scratchpad tabs can be created with Command-T and closed with Command-W, keeping confirmation for notes with text. Thanks to @Borisserz.
- Screenshot gains custom editor shortcuts and optional keyboard focus for previews. Thanks to @santi-ug.

### Changed
- The App Switcher opens more smoothly when many windows are open. Thanks to @bebricoOOOOOOf.

### Fixed
- Clipboard History skips expired copies, reports failed writes and avoids automatic paste after failure. Thanks to @MaximilianMauroner.
- Fan Control keeps trying to take over stopped fans on Macs that lack the firmware unlock key. Thanks to @Yash121l.
- Power keeps the system reading legible beside its graph while editing the panel. Thanks to @COMEBACKISREAL.
- Screenshots respect editor and pinned-image visibility when switching capture tools, while recordings keep capture windows hidden. Thanks to @anandghegde.
- App Updates clears missing-source warnings only when the catalog can verify the app, preserving incomplete checks otherwise. Thanks to @iltonandrew.
- App Switcher keeps its icon row steady and selected windows visible during searches and window closures. Thanks to @shlok1806.
- Uninstaller reports completed removals accurately, counts recovered space once and keeps real failures visible. Thanks to @Borisserz.
- Screen recordings keep video, audio, cursor effects and typing zooms aligned through startup and pauses, without blank openings. Thanks to @EugeneCarldotme and @fakepooh.
- Menu bar icon recovery waits for placement, preserves full-size content and avoids overlapping attempts. Thanks to @Borisserz.
- Panels and App Switcher stay open when typing with the Accessibility Keyboard, including the first use. Thanks to @fermincasagrande.
- Quit on close keeps incoming calls connected when their app has no open window. Thanks to @Borisserz.
- Cleaner preserves installed customizations and localization folders during manual and scheduled cleanup. Thanks to @EugeneCarldotme and @ywu73.
- App Switcher keeps newly opened windows focused and makes more apps available in crowded window lists. Thanks to @akune.
- The App Switcher no longer shows blank entries for hidden helper windows that apps keep out of window cycling. Thanks to @EugeneCarldotme.
- The menu bar panel keeps one continuous background up to the small arrow at its top. Thanks to @iltonandrew.

## [3.3.5] - 2026-09-06

### Summary
Hotfix update for Dock actions, window focus, video presets, temperature readings and the menu bar icon. Extra brightness can now be toggled from the Displays panel, and the full feature update is included below.

### Changed
- Extra brightness can be switched on and off directly from the Displays panel.

### Fixed
- Dock previews and click actions work while recording the screen or using overlays that let pointer input pass through.
- Focus follows mouse keeps working through recording overlays while respecting windows that actually receive input.
- Video editor presets restore added images with their position, size and opacity for the whole video, independently of the original recording.
- CPU temperature readings are back on Macs where the System panel had stopped showing them.
- The menu bar icon stays visible after updating and keeps the spot you arranged.

### Everything from 3.3.3
Window controls, recording tools and everyday shortcuts gain more options, with less background work and stronger protection for saved content. This stable release brings together the improvements since 3.3.2, including the full beta cycle and the final reliability fixes.

### Performance
- Dock previews: 50% shorter default opening wait, from 400 to 200 ms; 60% shorter app-switching wait, from 250 to 100 ms.
- CPU: less repeated work in window previews, mouse controls, search and cleaning; Quit on close stops causing excess CPU use in watched apps.
- Memory and graphics: fewer retained images and icons, more efficient recording effects, and less repeated work when adjusting watermarks or extra brightness.
- Background activity: fewer unnecessary checks and history writes; unused keyboard and mouse listeners are released when features turn off.

The Dock figures describe configured waits, not total loading time. Battery-life gains and overall CPU, memory or GPU savings have not been measured against 3.3.2.

### Feature highlights
- Protect against accidental quitting and closing, arrange windows with pointer gestures, and drag Dock previews to move windows.
- Blur private details in recordings, add picture overlays, and compress videos or GIFs to a chosen file size.
- Automate Keep Awake for selected apps, switch Bluetooth off during sleep, and customize fan speeds on supported Macs.
- Find more app updates, manage app shortcuts in one place, and create separate radial menus for different tasks.

### Safety and reliability
- Safer saves preserve recordings, captures and notes when operations fail; personal content uses private storage, and cleanup reports files left behind.
- Fixes for unresponsive typing, scrolling, window switching and display controls, plus clearer text and selection in light and dark appearances.

### Details
The selected changes below cover new options and fixes that affect everyday use. Small cosmetic adjustments, tour changes and build-only maintenance are omitted.

### Added
- Quit Protection guards Command Q and Command W with a hold, double press or extra modifier, configurable per app. Thanks to @RuanMD and @PathGao.
- Window Layout offers eight-direction pointer placement, adjustable gaps, selectable snap areas and centered half-width windows. Thanks to @Bald-M, @marcelharinck, @levelupimprovement and @Borisserz.
- Drag Dock previews to move windows, including minimized windows and windows on other desktops. Thanks to @PathGao.
- Dock Preview and App Switcher offer minimal previews; middle-clicking a card closes its window.
- Dock Preview can quit an app from its close button, with an adjustable opening delay. Thanks to @arefshal and @PathGao.
- App Switcher offers screen selection, appearance delay and minimized or fullscreen window visibility options. Thanks to @noahjstewart, @yasinozmeen and @itsofirk.
- Recording tools add timed blur, picture overlays with nine positions, and filmstrip scrubbing with drag-to-cut selection. Thanks to @saminton.
- Video and GIF compression can target a file size you choose. Thanks to @FlowSync0.
- Capture tools offer separate shortcuts, optional mode menus, adjustable magnification and precise keyboard pixel selection. Thanks to @wiidede, @PathGao, @RecoilGaming, @EugeneCarldotme and @ruvelro.
- Recent captures can open directly with a shortcut; recognized text can be joined into one paragraph. Thanks to @ywu73.
- Keep Awake can run for selected apps and pause while the Mac is locked. Thanks to @Borisserz and @Advaith3600.
- Bluetooth on sleep disconnects sleeping Macs from accessories and restores Bluetooth on wake only if it turned it off. Thanks to @marcfusch.
- Mouse controls add acceleration disabling, worn-button click filtering and button-drag gestures for desktops and window overviews. Thanks to @CrowKiller and @iltonandrew.
- Super key supports right-side modifiers, input-source switching and exceptions for selected apps. Thanks to @JoanLaRosa, @BenjaminD2023 and @Borisserz.
- Keyboard shortcuts can adjust keyboard backlight brightness one step at a time. Thanks to @EugeneCarldotme.
- App shortcuts, aliases and pinned favorites have one searchable management page.
- Command Bar adds compact mode, argument-free script shortcuts and an app restart command. Thanks to @kobebrylant, @rhukster and @CSkjolden.
- Radial Menu adds custom profiles, themes, triggers, an interactive editor and a Now Playing card. Thanks to @ruvelro and @PathGao.
- Clipboard history supports 10,000 items or unlimited retention, multiple-item deletion and clearing unpinned items with confirmation. Thanks to @ElPotara and @CSkjolden.
- Text snippets offer a visual date and time builder with timezones and live previews. Thanks to @tenbux.
- Shelf adds file sharing, media thumbnails and optional clearing on close. Thanks to @tenbux and @bilalnoork.
- Kill Process can find, restart or end processes and their children, with confirmation before ending them. Thanks to @naveenkrdy.
- Battery temperature alerts, disk ejection exceptions and a visible-screen Cleaning Mode offer more control. Thanks to @ywu73 and @PathGao.
- Liquid Glass effects can be switched off on macOS 26 and later; the app icon supports system appearance styles. Thanks to @divisionseven.

### Changed
- Fan Control adds continuous manual speeds and editable temperature curves, with current and target fan speeds on supported Macs.
- Power brings battery charge, health, history, temperature, accessories and energy-consuming apps together; System adds compressed memory and cached files.
- App Updates checks publisher feeds and a public catalog, preserves partial results and identifies apps that could not be fully checked.
- Uninstaller and Cleaner find more verified leftovers and clearly identify files they could not remove. Thanks to @PathGao.
- Clean URL offers editable site-specific tracking rules and shows what it removed. Thanks to @PathGao.
- Sound Mixer groups devices, can hide inactive apps and offers finer keyboard volume steps. Thanks to @ruvelro.
- Command Bar remembers choices, tolerates short typos and expands emoji search; Settings search opens matching sections. Thanks to @MaximilianMauroner and @pergioa.
- Window Layout maximizes at the top edge and moves windows between displays when left or right shortcuts repeat.
- Smooth scrolling offers adjustable speed and response across standard and high-refresh displays.
- Window switching, Dock previews, recording effects, cleaning and file organization avoid repeated work. Thanks to @PathGao.
- Quit on close avoids elevated CPU use in watched apps. Thanks to @iltonandrew.
- Clipboard and Shelf show richer image previews; Shelf waits briefly before expanding during a drag.
- Personal clipboard content, Shelf files, recordings and share records use private storage. Thanks to @ThomasWaldmann.
- Scratchpad notes use private storage, stay out of settings backups and preserve unreadable originals. Thanks to @CSkjolden.
- Settings backups preserve local exceptions without exporting machine-specific paths. Thanks to @iltonandrew.
- Disk image installation shows progress and offers to remove the download after installing.

### Fixed
- Typing and shortcuts stay responsive while App Switcher collects windows from slow apps. Thanks to @MaximilianMauroner.
- Clipboard operations no longer freeze Command Bar or quick tools when copied content stalls. Thanks to @PathGao and @atomsbaza.
- Clicks and scrolling stay responsive with mouse controls enabled; focus follows mouse respects held keys, buttons and excluded apps. Thanks to @khichinho.
- Input features step aside during account switching and recover afterward. Thanks to @PathGao and @iltonandrew.
- App Switcher handles more window types, restores native shortcuts after crashes and keeps reverse switching reliable. Thanks to @PathGao, @BenjaminD2023, @owendaw and @justin-chiam.
- App Switcher and Dock previews discard closed windows and show alternate icons consistently. Thanks to @atomsbaza, @iltonandrew, @EugeneCarldotme and @hash00.
- Dock actions bring restored windows forward, stay on the current desktop and respect fullscreen apps. Thanks to @pboucher, @PathGao and @iltonandrew.
- Quit on close detects windows created late; moving windows between displays preserves their size. Thanks to @iltonandrew and @DiogoDuart3.
- Super key preserves held modifiers, restores its source key after crashes and sends Escape correctly. Thanks to @victoraraujo01, @gatzifratzi, @PathGao and @hash00.
- Shortcut recording respects keyboard layouts, detects conflicts and accepts native switcher combinations. Thanks to @PathGao, @alexis-morain, @arsarsars1, @jtprogru and @owendaw.
- Clipboard and snippet searches support input-method composition; multiline snippets preserve every line and rich clipboard content. Thanks to @PathGao and @fermincasagrande.
- Clipboard keyboard navigation stays stable, large previews remain responsive and stored history stays readable. Thanks to @andreisuslov and @naveenkrdy.
- Shelf preserves saved items when its list cannot be fully read. Thanks to @PathGao.
- Capture history preserves images when its list cannot be read or saved.
- Recording saves preserve existing files if export fails or is canceled, and reject incomplete edits or damaged pointer data.
- Recordings avoid doubled mixer audio; stopping while typing no longer risks a crash. Thanks to @PathGao.
- Recording trim handles work from the start; other capture shortcuts leave active recordings alone. Thanks to @lmilojevicc.
- Window captures include dialogs and cross-display windows; scrolling captures avoid repeated footers. Thanks to @iltonandrew.
- Screenshot editing uses full-resolution copied images, and quick previews leave keyboard focus alone. Thanks to @iltonandrew.
- Capture guides stay readable and color picking matches the sampled pixel. Thanks to @nik-2002, @I-Have-No-Idea-What-Im-Doing-Right-Now, @PathGao and @MaksimEgorov.
- Temporary capture links stop appearing available after expiring during sleep. Thanks to @PathGao.
- Sound Mixer recognizes helper audio and prevents stale-audio stutters. Thanks to @PathGao.
- Display controls avoid freezes and restore brightness to the correct monitor after reconnection. Thanks to @ozimosko, @bayujo, @PathGao and @iltonandrew.
- Network readings recover without false spikes; speed tests report server errors and Wi-Fi commands stay responsive. Thanks to @mugurc.
- Memory, processor temperature and per-app resource readings are more accurate. Thanks to @pergioa and @PathGao.
- App installation opens the installed copy; stalled package jobs no longer freeze controls. Thanks to @PathGao.
- Automatic cleaning leaves protected files alone and reports failures; uninstalling restores closed-lid sleep. Thanks to @PathGao and @mugurc.
- Cut files can move into protected folders with system approval; cancellation preserves unfinished moves. Thanks to @aesophor.
- Mouse acceleration settings survive reconnection, and app exceptions recognize more running programs. Thanks to @iltonandrew.
- Keep Awake handles rapid closed-lid changes and more account names. Thanks to @Tr1meputiNe, @iltonandrew and @dhruvsaxena1998.
- Scratchpad reports save failures; Settings and floating panels keep usable sizes and readable controls. Thanks to @AB-boi and @PathGao.
- Light-mode selection, regional numbers, search and translations are clearer across supported languages. Thanks to @PathGao and @watain666.
- Restarting reliably reopens the app, and login settings explain when automatic startup is disabled. Thanks to @PathGao and @wenujacodes.

## [3.3.3] - 2026-09-06

### Summary
Window controls, recording tools and everyday shortcuts gain more options, with less background work and stronger protection for saved content. This stable release brings together the improvements since 3.3.2, including the full beta cycle and the final reliability fixes.

### Performance
- Dock previews: 50% shorter default opening wait, from 400 to 200 ms; 60% shorter app-switching wait, from 250 to 100 ms.
- CPU: less repeated work in window previews, mouse controls, search and cleaning; Quit on close stops causing excess CPU use in watched apps.
- Memory and graphics: fewer retained images and icons, more efficient recording effects, and less repeated work when adjusting watermarks or extra brightness.
- Background activity: fewer unnecessary checks and history writes; unused keyboard and mouse listeners are released when features turn off.

The Dock figures describe configured waits, not total loading time. Battery-life gains and overall CPU, memory or GPU savings have not been measured against 3.3.2.

### Feature highlights
- Protect against accidental quitting and closing, arrange windows with pointer gestures, and drag Dock previews to move windows.
- Blur private details in recordings, add picture overlays, and compress videos or GIFs to a chosen file size.
- Automate Keep Awake for selected apps, switch Bluetooth off during sleep, and customize fan speeds on supported Macs.
- Find more app updates, manage app shortcuts in one place, and create separate radial menus for different tasks.

### Safety and reliability
- Safer saves preserve recordings, captures and notes when operations fail; personal content uses private storage, and cleanup reports files left behind.
- Fixes for unresponsive typing, scrolling, window switching and display controls, plus clearer text and selection in light and dark appearances.

### Details
The selected changes below cover new options and fixes that affect everyday use. Small cosmetic adjustments, tour changes and build-only maintenance are omitted.

### Added
- Quit Protection guards Command Q and Command W with a hold, double press or extra modifier, configurable per app. Thanks to @RuanMD and @PathGao.
- Window Layout offers eight-direction pointer placement, adjustable gaps, selectable snap areas and centered half-width windows. Thanks to @Bald-M, @marcelharinck, @levelupimprovement and @Borisserz.
- Drag Dock previews to move windows, including minimized windows and windows on other desktops. Thanks to @PathGao.
- Dock Preview and App Switcher offer minimal previews; middle-clicking a card closes its window.
- Dock Preview can quit an app from its close button, with an adjustable opening delay. Thanks to @arefshal and @PathGao.
- App Switcher offers screen selection, appearance delay and minimized or fullscreen window visibility options. Thanks to @noahjstewart, @yasinozmeen and @itsofirk.
- Recording tools add timed blur, picture overlays with nine positions, and filmstrip scrubbing with drag-to-cut selection. Thanks to @saminton.
- Video and GIF compression can target a file size you choose. Thanks to @FlowSync0.
- Capture tools offer separate shortcuts, optional mode menus, adjustable magnification and precise keyboard pixel selection. Thanks to @wiidede, @PathGao, @RecoilGaming, @EugeneCarldotme and @ruvelro.
- Recent captures can open directly with a shortcut; recognized text can be joined into one paragraph. Thanks to @ywu73.
- Keep Awake can run for selected apps and pause while the Mac is locked. Thanks to @Borisserz and @Advaith3600.
- Bluetooth on sleep disconnects sleeping Macs from accessories and restores Bluetooth on wake only if it turned it off. Thanks to @marcfusch.
- Mouse controls add acceleration disabling, worn-button click filtering and button-drag gestures for desktops and window overviews. Thanks to @CrowKiller and @iltonandrew.
- Super key supports right-side modifiers, input-source switching and exceptions for selected apps. Thanks to @JoanLaRosa, @BenjaminD2023 and @Borisserz.
- Keyboard shortcuts can adjust keyboard backlight brightness one step at a time. Thanks to @EugeneCarldotme.
- App shortcuts, aliases and pinned favorites have one searchable management page.
- Command Bar adds compact mode, argument-free script shortcuts and an app restart command. Thanks to @kobebrylant, @rhukster and @CSkjolden.
- Radial Menu adds custom profiles, themes, triggers, an interactive editor and a Now Playing card. Thanks to @ruvelro and @PathGao.
- Clipboard history supports 10,000 items or unlimited retention, multiple-item deletion and clearing unpinned items with confirmation. Thanks to @ElPotara and @CSkjolden.
- Text snippets offer a visual date and time builder with timezones and live previews. Thanks to @tenbux.
- Shelf adds file sharing, media thumbnails and optional clearing on close. Thanks to @tenbux and @bilalnoork.
- Kill Process can find, restart or end processes and their children, with confirmation before ending them. Thanks to @naveenkrdy.
- Battery temperature alerts, disk ejection exceptions and a visible-screen Cleaning Mode offer more control. Thanks to @ywu73 and @PathGao.
- Liquid Glass effects can be switched off on macOS 26 and later; the app icon supports system appearance styles. Thanks to @divisionseven.

### Changed
- Fan Control adds continuous manual speeds and editable temperature curves, with current and target fan speeds on supported Macs.
- Power brings battery charge, health, history, temperature, accessories and energy-consuming apps together; System adds compressed memory and cached files.
- App Updates checks publisher feeds and a public catalog, preserves partial results and identifies apps that could not be fully checked.
- Uninstaller and Cleaner find more verified leftovers and clearly identify files they could not remove. Thanks to @PathGao.
- Clean URL offers editable site-specific tracking rules and shows what it removed. Thanks to @PathGao.
- Sound Mixer groups devices, can hide inactive apps and offers finer keyboard volume steps. Thanks to @ruvelro.
- Command Bar remembers choices, tolerates short typos and expands emoji search; Settings search opens matching sections. Thanks to @MaximilianMauroner and @pergioa.
- Window Layout maximizes at the top edge and moves windows between displays when left or right shortcuts repeat.
- Smooth scrolling offers adjustable speed and response across standard and high-refresh displays.
- Window switching, Dock previews, recording effects, cleaning and file organization avoid repeated work. Thanks to @PathGao.
- Quit on close avoids elevated CPU use in watched apps. Thanks to @iltonandrew.
- Clipboard and Shelf show richer image previews; Shelf waits briefly before expanding during a drag.
- Personal clipboard content, Shelf files, recordings and share records use private storage. Thanks to @ThomasWaldmann.
- Scratchpad notes use private storage, stay out of settings backups and preserve unreadable originals. Thanks to @CSkjolden.
- Settings backups preserve local exceptions without exporting machine-specific paths. Thanks to @iltonandrew.
- Disk image installation shows progress and offers to remove the download after installing.

### Fixed
- Typing and shortcuts stay responsive while App Switcher collects windows from slow apps. Thanks to @MaximilianMauroner.
- Clipboard operations no longer freeze Command Bar or quick tools when copied content stalls. Thanks to @PathGao and @atomsbaza.
- Clicks and scrolling stay responsive with mouse controls enabled; focus follows mouse respects held keys, buttons and excluded apps. Thanks to @khichinho.
- Input features step aside during account switching and recover afterward. Thanks to @PathGao and @iltonandrew.
- App Switcher handles more window types, restores native shortcuts after crashes and keeps reverse switching reliable. Thanks to @PathGao, @BenjaminD2023, @owendaw and @justin-chiam.
- App Switcher and Dock previews discard closed windows and show alternate icons consistently. Thanks to @atomsbaza, @iltonandrew, @EugeneCarldotme and @hash00.
- Dock actions bring restored windows forward, stay on the current desktop and respect fullscreen apps. Thanks to @pboucher, @PathGao and @iltonandrew.
- Quit on close detects windows created late; moving windows between displays preserves their size. Thanks to @iltonandrew and @DiogoDuart3.
- Super key preserves held modifiers, restores its source key after crashes and sends Escape correctly. Thanks to @victoraraujo01, @gatzifratzi, @PathGao and @hash00.
- Shortcut recording respects keyboard layouts, detects conflicts and accepts native switcher combinations. Thanks to @PathGao, @alexis-morain, @arsarsars1, @jtprogru and @owendaw.
- Clipboard and snippet searches support input-method composition; multiline snippets preserve every line and rich clipboard content. Thanks to @PathGao and @fermincasagrande.
- Clipboard keyboard navigation stays stable, large previews remain responsive and stored history stays readable. Thanks to @andreisuslov and @naveenkrdy.
- Shelf preserves saved items when its list cannot be fully read. Thanks to @PathGao.
- Capture history preserves images when its list cannot be read or saved.
- Recording saves preserve existing files if export fails or is canceled, and reject incomplete edits or damaged pointer data.
- Recordings avoid doubled mixer audio; stopping while typing no longer risks a crash. Thanks to @PathGao.
- Recording trim handles work from the start; other capture shortcuts leave active recordings alone. Thanks to @lmilojevicc.
- Window captures include dialogs and cross-display windows; scrolling captures avoid repeated footers. Thanks to @iltonandrew.
- Screenshot editing uses full-resolution copied images, and quick previews leave keyboard focus alone. Thanks to @iltonandrew.
- Capture guides stay readable and color picking matches the sampled pixel. Thanks to @nik-2002, @I-Have-No-Idea-What-Im-Doing-Right-Now, @PathGao and @MaksimEgorov.
- Temporary capture links stop appearing available after expiring during sleep. Thanks to @PathGao.
- Sound Mixer recognizes helper audio and prevents stale-audio stutters. Thanks to @PathGao.
- Display controls avoid freezes and restore brightness to the correct monitor after reconnection. Thanks to @ozimosko, @bayujo, @PathGao and @iltonandrew.
- Network readings recover without false spikes; speed tests report server errors and Wi-Fi commands stay responsive. Thanks to @mugurc.
- Memory, processor temperature and per-app resource readings are more accurate. Thanks to @pergioa and @PathGao.
- App installation opens the installed copy; stalled package jobs no longer freeze controls. Thanks to @PathGao.
- Automatic cleaning leaves protected files alone and reports failures; uninstalling restores closed-lid sleep. Thanks to @PathGao and @mugurc.
- Cut files can move into protected folders with system approval; cancellation preserves unfinished moves. Thanks to @aesophor.
- Mouse acceleration settings survive reconnection, and app exceptions recognize more running programs. Thanks to @iltonandrew.
- Keep Awake handles rapid closed-lid changes and more account names. Thanks to @Tr1meputiNe, @iltonandrew and @dhruvsaxena1998.
- Scratchpad reports save failures; Settings and floating panels keep usable sizes and readable controls. Thanks to @AB-boi and @PathGao.
- Light-mode selection, regional numbers, search and translations are clearer across supported languages. Thanks to @PathGao and @watain666.
- Restarting reliably reopens the app, and login settings explain when automatic startup is disabled. Thanks to @PathGao and @wenujacodes.

## [3.3.3-beta.4] - 2026-09-03

### Summary
Vorssaint adds protections for Command Q and Command W, a pause on lock option for Keep Awake, pointer and stray click controls for mice, blur in the recording editor, sharing from the Shelf, and new options across capture, clipboard, Super key, App Switcher, Dock Preview and Window Layout. It also makes the Command Bar, App Switcher, Dock Preview, radial menu and cleaning faster, widens app update and leftover discovery, and fixes input, window switching, clipboard, capture, app installation and audio behavior throughout.

### Added
- Optional protections for Command Q and Command W, with a hold, a double press or an extra modifier, per app and following your keyboard layout. Thanks to @RuanMD and @PathGao.
- Keep Awake can pause while the Mac is locked and resume the rest of the session on unlock. Thanks to @Advaith3600.
- The recording editor can blur any area of the picture for as long as you choose, keeping private details unreadable inside zooms.
- The capture magnifier, optionally on by default, shows a pixel grid with the pointer's color, steps a pixel at a time with the arrow keys and copies the color with C. Thanks to @ruvelro.
- Mouse settings can turn off pointer acceleration for connected mice and restore your previous setting when switched off. Thanks to @CrowKiller.
- Mouse settings can filter the rapid extra clicks of a worn primary, secondary or middle button.
- Mouse button shortcuts can switch Spaces or open Mission Control and App Exposé by holding an extra button and dragging. Thanks to @iltonandrew.
- Super key can use Caps Lock or a right side Command, Option, Control or Shift key. Thanks to @JoanLaRosa.
- Text snippets include a visual builder for date and time variables, with formats, timezones and live previews. Thanks to @tenbux.
- Window Layout can keep a preset gap between snapped windows and the screen edge. Thanks to @marcelharinck.
- The App Switcher can open on the screen under the pointer, the one with the menu bar or the one with the active window. Thanks to @noahjstewart.
- The App Switcher appearance delay is adjustable from 0 to 500 ms. Thanks to @yasinozmeen.
- Dock Preview can quit an app from a thumbnail's × button instead of closing only that window. Thanks to @arefshal.
- Clipboard history can delete a multiple selection at once, with Command Delete and Option Delete. Thanks to @ElPotara.
- Clipboard history can clear all unpinned items from the Command Bar after a confirmation. Thanks to @CSkjolden.
- Clipboard history offers retention limits of 10,000 items and unlimited storage.
- Shelf can clear every item when you use its close button, while hiding and collapsing keep them. Thanks to @bilalnoork.
- Shelf can share its files with any app or person the Mac offers, from a button in its footer or the right-click menu.
- Copy Text from Screen can join recognized lines into a single paragraph with script aware spacing. Thanks to @ywu73.
- Cleaning Mode can keep the screen visible with a discreet corner indicator instead of blacking it out.
- Eject all disks can leave chosen drives mounted, so backup and permanent storage stay connected. Thanks to @PathGao.
- The disk image installer shows progress while it copies and verifies an app, then offers to trash the download and reveal the app, remembering both answers.
- The Command Bar can restart Vorssaint. Thanks to @CSkjolden.
- Radial menu settings include an interactive wheel preview that lets you drag to swap actions, click to configure, and navigate submenus.

### Changed
- Dragging a window to the top edge of the screen now maximizes it, and the update highlights tour covers Window Layout, Quit Protection, and recording blur.
- Smooth scrolling feels consistent on standard and high-refresh displays, with adjustable speed and response and no lost wheel distance.
- The recording editor's filmstrip scrubs as you drag across it. Hold Shift to pick a stretch to cut out, and cut stretches go dark. Thanks to @saminton.
- Settings search and the Command Bar group results under their main page, navigate with arrow keys and deep link to exact sections. Thanks to @pergioa.
- App Updates finds newer versions through a privacy preserving public catalog and opens each app so its own updater stays in control.
- The Uninstaller finds more support files, containers, preference panes and plugins through verified identifiers and signed ownership, and opens every result in Finder. Name related finds start unchecked.
- Cleaner leftover scans cover more preference panes and plugin folders while refusing nested app data, version folders, links and other ambiguous paths.
- Repeating the left or right Window Layout shortcut carries the window to the display on that side, landing on the half it came in through.
- The docked shelf needs a brief hover over its collapsed pill before expanding, so fast drags across the menu bar no longer open it.
- The disk space readout shows available and physical used space, with purgeable capacity when present.
- Process breakdowns normalize per app CPU against active cores and cap grouped GPU and energy at 100%. Thanks to @pergioa.
- The menu panel's Settings button opens the page of whichever utility is on screen. Thanks to @andreisuslov.
- The screenshot editor drag out handle uses a dedicated icon instead of a preview thumbnail. Thanks to @Yahddyyp.
- Simplified Chinese terminology now matches native macOS wording for copying, saving, app names and confirmations. Thanks to @PathGao.
- The Command Bar prepares its rows once while opening and reads battery and memory in the background, so typing stays responsive. Thanks to @PathGao.
- Dock Preview does less work on every mouse move. Thanks to @PathGao.
- Window Layout shortcuts find the app owning the focused window directly instead of scanning every running app. Thanks to @PathGao.
- Long recordings prepare pointer and zoom effects more efficiently before preview and export. Thanks to @PathGao.
- Minimizing a window right after switching to it stops reading window state once the previous app is back, so the keyboard stays responsive. Thanks to @PathGao.
- Window controls, Dock clicks and mouse exceptions share the same on screen window parsing. Thanks to @PathGao.
- Quit on close reads an app's windows once per switch, so apps with many windows cost less to leave. Thanks to @PathGao.
- The App Switcher and window previews skip Accessibility calls for windows they already collected. Thanks to @PathGao.
- Ending a process tree reads the running process list once instead of looking up children one by one. Thanks to @PathGao.
- The downloads organizer checks whether a file stays on the same disk before filing it and skips a second integrity read on a rename. Thanks to @PathGao.
- Cleaning checks which apps are still installed once per run, and not at all when no leftover is selected. Thanks to @PathGao.
- GPU sampling no longer leaves a system resource behind on Macs with more than one graphics processor, and extra brightness does less work per refresh. Thanks to @PathGao.
- The radial menu checks only which extra button opens a wheel, instead of loading every wheel and icon on each event. Thanks to @PathGao.

### Fixed
- An app installed from a disk image now opens from Applications instead of a hidden read-only copy, so large apps start correctly.
- Stopping a recording while you type no longer risks a crash or misplaced typing moments. Thanks to @PathGao.
- Screen recordings capture the Mac's sound once, so apps turned down in the Volume Mixer no longer come back doubled.
- Adding points to a custom cooling curve keeps every sensor and saves without crashing.
- Paste as plain text no longer freezes when the app you copied from is slow to hand the content over. Thanks to @PathGao.
- A Homebrew job that stops responding no longer freezes the panel, while a slow download or build is still allowed to finish. Thanks to @PathGao.
- Keyboard, mouse and media key features step aside during fast user switching, so the active account no longer stalls. Thanks to @PathGao.
- Mouse navigation, button shortcuts and middle click step aside outside the active login session or once Accessibility access is removed.
- Smooth Scroll and Scroll Inverter step aside during fast user switching and resume on return. Thanks to @iltonandrew.
- The radial menu releases its mouse tap and closes any open wheel when accounts switch, so extra button clicks no longer stall. Thanks to @PathGao.
- Cleaning Mode ends when its login session leaves the screen, so its input lock never reaches another user.
- Turning features on and off repeatedly no longer leaves unused keyboard and mouse listeners behind. Thanks to @PathGao.
- Automatic cleaning leaves protected items in place instead of asking for a password while unattended, and reports what it could not move. Thanks to @PathGao.
- Uninstalling verifies that sleep was restored and asks for authorization if it was not, so the Mac never keeps sleeping disabled with the lid closed. Thanks to @mugurc.
- Uninstaller and Cleaner scans accept two part bundle identifiers, so apps with short domain names can be cleaned.
- Uninstalling a feature removes it from Command Bar pins.
- Update, uninstall, migration and relaunch helpers run detached, so they finish even when the app is being closed. Thanks to @PathGao.
- Local builds verify their signing identity and unlock its keychain first, so a rebuild no longer loses system permissions. Thanks to @PathGao.
- The permission guide can start over when an entry from an earlier build is stuck in System Settings, and offers a relaunch once Screen Recording is granted. Thanks to @andreisuslov.
- The App Switcher, Dock icon restore and the process list bring the chosen app to the front instead of behind the one you were using. Thanks to @pboucher and @PathGao.
- The App Switcher lists windows in the background, so shortcuts and typing stay responsive when apps answer slowly. Thanks to @MaximilianMauroner.
- The App Switcher lists windows from apps that draw their own title bar or use borderless windows. Thanks to @PathGao.
- The App Switcher recognizes floating and undescribed workspace windows from professional media apps.
- The App Switcher rejects stale hidden Space surfaces without hiding real fullscreen windows elsewhere. Thanks to @naveenkrdy.
- The App Switcher can take over the matching macOS switcher shortcuts, with crash recovery and a fallback for apps without windows. Thanks to @BenjaminD2023.
- Middle clicking the App Switcher closes only the card under the pointer.
- Adaptive app icons no longer flicker their light artwork while you navigate the App Switcher in dark mode. Thanks to @EugeneCarldotme.
- Dock icon window cycling stays on the active Space instead of switching desktops. Thanks to @PathGao.
- Dock click actions and previews stay behind fullscreen content and handle high rate pointer movement without overloading. Thanks to @iltonandrew.
- Dock previews follow the screen edge when an auto-hiding Dock slides away instead of floating detached. Thanks to @iltonandrew.
- Quit on close now sees windows an app creates after launch, so apps that load their windows late still quit with their last window.
- Quit on close retries when Accessibility first reports no windows, so apps still quit with their last window. Thanks to @iltonandrew.
- Moving a window to another display keeps its size and edge insets instead of scaling. Thanks to @DiogoDuart3.
- Focus follows mouse leaves chosen apps alone and waits for every held button to be released before changing focus. Thanks to @khichinho.
- Accessibility messaging uses one shared timeout floor instead of letting each feature overwrite it. Thanks to @PathGao.
- Super key keeps its modifiers active while you hold a key that does not autorepeat, such as Caps Lock remapped to F18. Thanks to @victoraraujo01.
- Super key restores its source key when the app is force quit, so Caps Lock or a right side modifier is never left inactive.
- Shortcut fields and key displays follow the active keyboard layout and resolve physical keycaps under input methods, so they show the keys you actually pressed. Thanks to @PathGao.
- The Command Bar search field supports Select All, Copy, Cut and Paste, and its shortcuts follow alternate keyboard layouts. Thanks to @alexis-morain and @PathGao.
- The Command Bar capture card records Command Q instead of ignoring it. Thanks to @arsarsars1 and @jtprogru.
- Clipboard and snippet search fields yield to input method composition, so candidates can be navigated and confirmed in Chinese, Japanese and Korean. Thanks to @PathGao.
- Arrow keys in clipboard history no longer fight a hovering pointer, and large previews render without pauses. Thanks to @andreisuslov.
- Escape in the clipboard quick panel clears a selection or closes the panel instead of closing the preview first. Thanks to @naveenkrdy.
- Long clipboard previews in the menu panel stay inside their row instead of overflowing onto neighbors. Thanks to @andreisuslov.
- Clipboard history trims against the encoded file size before saving, so its store stays readable.
- Multi-line snippets paste every line in order, keep rich clipboard content and stay out of history. Thanks to @fermincasagrande.
- Text snippets keep their trigger buffer when typed on the Accessibility Keyboard. Thanks to @fermincasagrande.
- The docked shelf keeps its saved items and files when its list cannot be read completely, instead of clearing them. Thanks to @PathGao.
- Window capture includes sheets, alerts and dialogs stacked on a window, even partly off screen, and still captures windows that cross displays. Thanks to @iltonandrew.
- The screen capture selector keeps its guides, palette and hints readable over bright and mixed backgrounds. Thanks to @nik-2002.
- Switching capture modes keeps the selector stable and refreshes the source only when the new tool needs it.
- Screenshot quick preview no longer steals keyboard focus, so keystrokes stay in the active app until you click it. Thanks to @iltonandrew.
- The screenshot editor holds its minimum size, so the canvas and tools no longer compress into a narrow strip. Thanks to @iltonandrew.
- Temporary screenshot and recording links no longer stay listed as available after expiring while the Mac sleeps. Thanks to @PathGao.
- Volume Mixer attributes detached helper audio to its parent app, so browsers and sandboxed communication apps stay controllable.
- Volume Mixer silences unwritten frames so stale audio no longer stutters, and bounds cleanup so a stalled teardown cannot block other apps. Thanks to @PathGao.
- Music launch blocking fails open when its media key listener is unavailable.
- The radial menu's Now Playing card finds the playing track again on macOS 15.4 and later. Thanks to @PathGao.
- Radial Menu settings explain that its mouse trigger needs an extra button, and that trackpads without one use the keyboard shortcut. Thanks to @PathGao.
- Radial Menu icon downloads stay on the link's own origin and reject redirects, oversized payloads and unsafe dimensions.
- The Homebrew panel refreshes after a partly finished run, so one skipped package no longer leaves stale versions and updates on screen. Thanks to @PathGao.
- Restoring screen gamma checks the display's identity, so a dimmed curve no longer lands on another monitor after a reconnection. Thanks to @PathGao.
- CPU temperature and cooling curves use only mapped processor sensors, read M3 cores and tell an unavailable helper from unsupported hardware.
- Kill Process revalidates the exact process before ending it, so a recycled identifier never targets another one.
- Settings holds its minimum size through resizing and restore, so the sidebar and preferences no longer compress or clip.
- Scratchpad windows drag from anywhere in the top bar, keep generous resize borders and a minimum size, and each tab has a close button.
- Text heavy floating panels stay readable over bright windows when Liquid Glass is on.
- The menu bar battery icon keeps its shape when split into its own item. Thanks to @Yahddyyp.
- Cleaning Mode gives the Escape unlock gesture a 6 second window and resets the count when modifiers are pressed. Thanks to @iltonandrew.
- Mouse exceptions match plain executables and Java runtimes alongside regular apps. Thanks to @iltonandrew.
- Settings backups leave machine local paths out of the file and keep local exceptions across a restore. Thanks to @iltonandrew.
- Screen recording settings in Traditional Chinese for Taiwan use the standard microphone term 麥克風. Thanks to @watain666.
- The What's New video stops a download that never ends and releases it as soon as the window closes. Thanks to @PathGao.
- Feedback reports show readable beta and update channel diagnostics.
## [3.3.3-beta.3] - 2026-08-26

### Added
- General settings now include a Liquid Glass toggle on macOS 26 and later to control translucent glass visual effects across panels and controls.
- The video and GIF tools now include an option to compress directly to a target file size in megabytes, automatically deriving the resolution and frame rate to stay under the limit. Thanks to @FlowSync0.
- Shelf now shows real content thumbnails for dropped images and videos, covering more file types, and decodes saved image thumbnails asynchronously on launch. Thanks to @tenbux.
- The Command Bar now offers a compact mode where the bar opens as a field alone and shows results once you type, with Down arrow revealing the full list. Under Command Bar, off by default. Thanks to @kobebrylant.
- Command Bar script links can now be marked to run on their bare name without an argument, so scripts that work on the clipboard, selection, or files don't need a placeholder word typed after the name. Under Command Bar, off by default. Thanks to @rhukster.
- Monitor alerts can now warn you when the battery stays above a temperature you choose. Under Monitor alerts, off by default. Thanks to @ywu73.
- Radial Menu now supports custom profiles with distinct wheel layouts, color themes, shortcuts, mouse triggers and starter presets, and website links can fetch their actual website icons on demand.

### Changed
- Homebrew package rows can now be selected by clicking the unused space beside the name. Thanks to @pergioa.
- Clipboard history now displays image previews and thumbnails for image files copied from Finder in the quick panel, preview inspector and menu panel.
- Clipboard history now remembers whether you left the preview inspector open or closed across launches.
- New Scratchpad tabs now start at 1 instead of leaving the first tab unnumbered, while existing names stay unchanged. Thanks to @AB-boi and @JashRashne.
- Every screen capture tool now carries its own keyboard shortcut to open directly into screenshot, recording, text copy or color picking, with the active tool shortcut edited at the top of the Screen capture settings page. Thanks to @RecoilGaming.
- The Keyboard Shortcuts page now lists every capture shortcut under one Screen capture group, and expandable shortcut groups are toggled by their whole row, with the chevron moved to the trailing edge. Thanks to @RecoilGaming.

### Fixed
- Fan Control now updates manual and curve cooling speeds during an active session without verification timeouts.
- The Homebrew panel now closes when you click outside it while browsing or searching, and stays open for a confirmation or a running job. Thanks to @pergioa.
- Settings opened from the menu panel no longer stay covered when the two windows cannot fit side by side. Thanks to @FloatingPegasus.
- Muting the microphone from Quick toggles no longer moves the menu panel. Thanks to @FloatingPegasus.
- Fan Control can no longer be installed on a Mac with no controllable fan, including from Install all and first-run setup. Thanks to @PathGao and @Yahddyyp.
- Quit on close no longer causes elevated background CPU usage in watched applications. Thanks to @iltonandrew.
- The Displays section no longer freezes when switching off the built-in display while an external monitor is connected. Thanks to @iltonandrew.
- Subprocess sampling and window enumeration no longer exhaust background dispatch threads or deadlock the main thread. Thanks to @PathGao, @iltonandrew and @SudhanshuBhogal.
- Quick tool confirmation panels and scrolling capture banners now keep long copied text or parameter lists bounded on screen instead of overflowing the display. Thanks to @rhukster.
- App Switcher now keeps walking backwards when you hold Shift and tap Tab again. Thanks to @iltonandrew and @justin-chiam.
- The window-scoped App Switcher (⌘`) no longer collapses into a single tile when one entry per app is enabled. Thanks to @iltonandrew, @AB-boi and @PathGao.
- The screen capture loupe now rings the pixel under the pointer instead of drawing a crosshair across it, and that pixel sits in the middle of the loupe, so the Color picker shows the color it is about to copy. Thanks to @I-Have-No-Idea-What-Im-Doing-Right-Now and @PathGao.
- Screenshot editor crop now snaps selection and resize edges to pixel boundaries, keeping the loupe cross and the final cut aligned to the exact source pixel. Thanks to @PathGao.
- Media settings now keep the title and tool picker in place when More options expands, and matching disclosure rows across Settings toggle from the full label. Thanks to @ruvelro.
- Saved image profiles now restore max-side values up to 20,000 pixels without silently shrinking them. Thanks to @ruvelro.
- Menu bar icon recovery no longer overlaps or hides the item under macOS system items like the battery icon.
- Command Bar and quick tools no longer freeze when copying, opening links, or expanding snippets while the clipboard holds stalled content. Thanks to @PathGao and @atomsbaza.
- Keep going with lid closed no longer fails to set up on accounts whose username contains @ or other non-alphanumeric characters, granting the rule by user ID instead. Thanks to @iltonandrew and @dhruvsaxena1998.
- Uninstallation via script or inside the app now fully clears the Fan Control helper daemon registration, stored application data, caches and ByHost preferences. Thanks to @mugurc.
- The menu bar panel keeps its arrow under the icon when the bar hides itself and the panel content changes height. Thanks to @pergioa.
- Homebrew formulas installed from another tap now show their update on the row. Thanks to @pergioa.
- Super key now shows why it could not remap Caps Lock, instead of staying on with a key that still only toggles capitals. Thanks to @PathGao.
- Holding Super key now also moves and resizes windows by dragging. Thanks to @iltonandrew and @felixblaschke.
- Shelf drop zone and menu bar icon hit testing no longer use off-screen coordinates when the menu bar is hidden in full screen. Thanks to @iltonandrew.
- Settings backup import now coordinates file reading for cloud files and accepts XML backup files.

## [3.3.3-beta.2] - 2026-08-22

### Added
- The app icon has been redesigned and now supports adaptive system appearance modes for light, dark, tinted, or clear icon styles on macOS 26 and later, while macOS 14 and 15 keep the classic icon. Thanks to @divisionseven.
- A new Bluetooth on sleep feature switches Bluetooth off while the Mac sleeps, so a closed laptop stops connecting to headphones it should leave alone. Bluetooth that was already off before sleep stays off, and only what Vorssaint switched off is put back on wake. Thanks to @marcfusch.
- App Switcher now lets you place minimized windows at the end of the list or hide them, and toggle fullscreen window visibility. Thanks to @itsofirk.
- The radial menu now includes a Now Playing media action with a floating track card and direct app access. Thanks to @ruvelro.
- The radial menu editor now includes a broader built-in SF Symbol catalog with runtime availability filtering. Thanks to @ruvelro.
- Sound Mixer now includes an option to hide inactive applications while keeping custom volume and output selections visible. Thanks to @ruvelro.
- Sound Mixer now includes an option to use finer volume steps with keyboard volume keys and rollers. Thanks to @ruvelro.
- Finder Cut & Paste now includes an option in Settings to show or hide the floating panel for staged files, and automatically hides the panel when Finder is in the background.

### Changed
- Command Bar settings no longer put a command key glyph in front of "Open the bar now", read as one paragraph rather than four separate cards, and name what the shortcut opens. Thanks to @PathGao.
- Sound Mixer panel now groups audio devices and organizes preferences in a collapsible Options section.
- Embedded utilities in the Quick Launcher now provide distinct Back and Close buttons. Thanks to @ruvelro.

### Fixed
- System metrics now accurately report used memory by including hardware-reserved tagged memory on supported hardware. Thanks to @pergioa and @PathGao.
- App Switcher now steps one icon at a time when hovering the edge of an overflowing icon row instead of scrolling continuously. Thanks to @BenjaminD2023.
- App Switcher now scales windowless app icons and labels proportionally when preview size is set to small. Thanks to @Yahddyyp.
- Screenshot editor now opens the full-resolution image when editing a file copied in Finder instead of its preview icon. Thanks to @iltonandrew.
- App Switcher now shows an application's user-selected alternate icon instead of the default bundled icon. Thanks to @iltonandrew and @EugeneCarldotme.
- App Switcher and Dock previews no longer show stale previews for windows that were closed or apps that quit. Thanks to @atomsbaza.
- Beta releases now automatically turn on the beta update channel on first launch, ensuring seamless delivery of subsequent beta updates.
- Keep Awake now preserves the order of asynchronous closed-lid sleep requests when rapidly toggled. Thanks to @Tr1meputiNe.
- The Uninstaller now names the items a removal could not move, and offers Full Disk Access on the spot when that permission is what stopped it. Sandboxed app data used to be left behind under a success tick. Thanks to @PathGao.
- Rebuilding the display list after a hotplug, a wake or opening the panel no
  longer reads the screen names from a background thread. The names the sliders
  carry are unchanged. Thanks to @PathGao.
- App Switcher now sizes its window and icon rows from a single shared width, preventing clipping when fewer than three apps are open. Thanks to @iltonandrew.
- Opening Energy settings or the brightness panel no longer dims displays that were already at that brightness. Thanks to @iltonandrew.
- Opening a Shelf tile's context menu now hides its hover tooltip, preventing the tooltip from covering menu items. Thanks to @tenbux.

## [3.3.3-beta.1] - 2026-08-22

### Summary
Vorssaint 3.3.3-beta.1 introduces the opt-in beta release channel and in-app feedback diagnostics alongside full manual and temperature-based Fan Control, directional pointer window layout, an opt-in Kill Process tool and native input-source switching for the Super key and drag-to-place Dock previews. It keeps grouped and windowless App Switcher labels clear, splits App Switcher rows evenly when they wrap, makes Scratchpad controls easier to click, keeps fixed page footers from repeating in scrolling screenshots, restores reliable trimming from the start of a recording, makes administrator approval for updates originate from Vorssaint, keeps messaging app cleanup in Cleaner hidden until you turn it on, keeps Separate metrics in Settings instead of the menu bar panel, lets you open Music yourself while the media-key blocker is on, and shows compressed memory and cached files in the System panel.

### Added
- Window Layout now offers an opt-in Shortcut + pointer layout mode that places the active window toward
  any of eight directions with a native glass-ring HUD. Thanks to @Bald-M.
- The Super key can now use a quick press to switch between enabled input sources
  while a press-and-hold toggles Caps Lock. Thanks to @BenjaminD2023.
- Dock Preview thumbnails can now be dragged to move any window to where they are
  dropped, keeping the size it already had. A minimized window is restored there
  and a window from another desktop is carried across. Thanks to @PathGao.
- Clean URL now removes the tracking parameters that YouTube, X, Instagram, Spotify,
  Reddit, TikTok, Bilibili and Xiaohongshu add to their own share links, while leaving
  the same parameter names alone on every other site. Thanks to @PathGao.
- Clean URL now lists every rule it applies in Settings, where any name can be switched off
  and names of your own can be added to one site or to every site. A whole site's rules can
  be turned off at once, and the list says what the names are for. Cleaning now also names
  the parameters it removed. Thanks to @PathGao.

- The Clean URL switch now says when it acts: it cleans a link as it reaches the
  clipboard, rather than reading as a name for the page it sits on.
- An opt-in Kill Process feature searches running processes to force quit, restart or terminate
  process trees from Settings and the Command Bar. It ships uninstalled. Thanks to @naveenkrdy.
- The System panel now shows compressed memory and cached files next to swap.
- Middle-clicking a window card in the App Switcher now closes that window directly.
- Settings now lets you opt in to receive beta and pre-release updates alongside stable versions.

### Changed
- The App Switcher now splits windows evenly across rows when they wrap, so a
  leftover pair no longer stretches the panel to a full first row. Thanks to @kzenmatthias.
- Separate metrics into their own items now lives only in Settings › Monitor,
  not in the menu bar panel.
- Fan Control now offers System, continuous Manual control from 0% to 100% and
  editable temperature curves with multiple SoC, CPU and GPU rules. It also shows
  current and target RPM for every fan.
- The Cleaner's messaging app downloads tools stay hidden until you turn them on
  in Cleaner. Setups that already use that cleanup keep it.

- Clicking a Dock icon now only restores the windows that Click Dock icon to minimize
  put away. Windows minimized any other way keep the Dock's own restore. Thanks to @PathGao.

- A Dock Preview now opens after 200 ms of rest on an icon instead of 400 ms, and
  Settings carries that wait as an adjustable Open delay. Handing an open preview to
  the next icon takes 100 ms instead of 250 ms. Thanks to @PathGao.

### Fixed
- Super key input-source switching no longer waits on Accessibility marked text
  or a pause after every tap, so a language change takes effect before the next
  keystroke. Thanks to @BenjaminD2023.
- Scrolling screenshots now keep fixed page footers once at the end instead of
  repeating them after every scroll.
- Settings now lists Dock Preview and Dock click as separate named sections, and
  opening Dock click from the Features hub lands on its own controls rather than on
  the Dock Preview block. Thanks to @PathGao.
- Scratchpad tabs and the pin, close, new pad and pad actions buttons now respond
  across their whole area. Thanks to @AB-boi and @PathGao.
- The Scratchpad tab strip now takes the width its row has free, so widening the
  pad shows more of each tab name instead of leaving the space beside the pad
  actions button empty. Thanks to @AB-boi.
- Dock Preview cards now carry the App Switcher's look: the app's icon and the window's
  state along the bottom of a 16:10 picture, the name and its subtitle underneath, and the
  close and minimize buttons in that band rather than over the picture. Thanks to @PathGao.

- Dock Preview cards keep a full title band at every preview size rather than scaling it
  with the card, and the app icon standing in for a thumbnail that has not arrived follows
  the preview size as a watermark. Thanks to @PathGao.

- A Dock Preview beside a Dock on the left or right now runs its cards down the screen
  instead of across it, a hovered panel draws no header, and pinning one is a named item
  in a card's menu. Thanks to @PathGao.

- A window name too long for its band now scrolls while the pointer is on that card, in
  the App Switcher as well as a Dock Preview. Thanks to @PathGao.
- Fan Control now prepares stopped fans before taking manual control and keeps a
  failed attempt visible instead of silently returning to Automatic.
- The Clean URL settings fields now take a click anywhere across their row. Their
  hint used to render as a row label beside a short strip of field, so clicking the
  words did nothing. The parameter list also gained a Save button and shows the
  names as the cleaner reads them, instead of applying each keystroke as it is
  typed. Thanks to @PathGao.
- The grouped simple App Switcher now keeps every window title fully visible and lets
  the window shortcut reach each window, even when showing one entry per app.
- Windowless apps no longer repeat or misplace their name in the App Switcher's Small
  size. Thanks to @Yahddyyp.
- App Switcher grid cards now give their thumbnail the 14 points their chrome
  was reserving and not using, and their title band holds a subtitle without
  clipping its descenders. Thanks to @PathGao.
- Clicking the Dock icon of a background app to restore its minimized windows now
  brings that app forward, instead of leaving its windows behind whichever app was
  already in front. Thanks to @PathGao.
- The recording editor now trims reliably from the beginning of a video when
  dragging the left handle. Thanks to @lmilojevicc.

- A test run no longer leaves a preference file behind in `~/Library/Preferences`
  for every defaults suite it uses. Thanks to @PathGao.
- Screen recorder, Copy text from screen and Color picker can each take a shortcut
  of their own again, opening screen capture already on that mode. Their Settings
  rows no longer record a combination that does nothing. Thanks to @wiidede and
  @PathGao.
- App Switcher window preview warm-up no longer crashes right after startup when
  the system returns duplicate window identifiers. Thanks to @james-rose.
- Clipboard history, its copied images, shelf files, recordings and temporary share
  records are now stored so only your own account can read them. Folders an earlier
  version left readable by other accounts on the Mac are corrected on the next
  write. Thanks to @ThomasWaldmann.
- Administrator approval for updates now originates from Vorssaint instead of a
  system script. Thanks to @dbhorst.
- Switching a display back on from Displays no longer freezes the app. The
  change is now made on the main thread, where macOS expects it, instead of on
  the queue that also carries monitor probing, and the record of which displays
  are off is written with that queue's lock released. Thanks to @ozimosko and
  @bayujo.
- Stopping Music from opening on its own no longer blocks opening it from the
  Dock, Spotlight or Applications. Media keys still cannot launch it.
- The recording editor now reads composition duration directly without background
  queries. Thanks to @Bald-M.
- Launch at login now names System Settings › General › Login Items & Extensions
  when the login item is registered but switched off there, instead of springing
  back with nothing said. Thanks to @PathGao and @wenujacodes.

## [3.3.2] - 2026-08-20

### Summary
Vorssaint 3.3.2 brings one place for screen capture, batch image conversion,
local Command Bar scripts, recent captures, imported video editing, formatted
Scratchpad previews, swap use and window focus that follows the pointer. It also
opens a new Discord community, cuts background energy use and improves
scrolling screenshots, Clipboard, Shelf, Switcher, window controls, audio, displays,
Fan Control, Settings and app maintenance.

### Added
- An optional Focus follows mouse feature brings the window under the pointer to
  the front after an adjustable pause. It ships uninstalled. Thanks to @Bald-M.
- One screen capture shortcut now opens a floating palette for screenshots,
  recordings, screen text and colors, with sound controls and each mode's settings
  kept nearby.
- Media now converts images in batches with resizing, watermarks, renaming and
  reusable profiles. Thanks to @ruvelro.
- Saved Command Bar shortcuts can now run local scripts and show their results as
  you type. Thanks to @tenbux.
- Screenshot and screen recording now open recent captures from the panel, their
  editors and the Command Bar. Thanks to @lmilojevicc.
- Media can now open any video in the recording editor to trim, cut and crop it
  before export.
- Scratchpad can now preview Markdown formatting while every note remains editable
  plain text.
- Command Bar can now search chosen folders, open system settings, reveal saved
  items and assign a direct shortcut to Emoji. Thanks to @ruvelro and
  @MaximilianMauroner.
- The clipboard can now clear itself after a delay, and when the Mac sleeps, the
  display sleeps or the screen locks.
- The quick panel and Radial Menu can now control recording, and the Radial Menu
  can open maintenance tools directly.
- The System panel now shows swap memory in use below the memory reading.
  Thanks to @veniaminMedanov.
- A new Discord community brings help, shared workflows, bug reports, feedback,
  early previews and release news together while the community takes shape.

### Changed
- Monitor settings no longer leave system sensors sampling after the window closes.
  Hidden metric histories and temporary overlays now release work and memory when
  they are no longer visible.
- Clipboard history now opens as a compact palette with uncluttered rows and a
  preview on demand for reading or editing the full item.
- Command Bar now learns result choices for the current session, finds alternate
  and localized app names, supports Control P and Control N, moves by dragging and
  formats feet more naturally. Thanks to @ruvelro, @tingke, @theafox and @tenbux.
- Recording can now pause and resume without gaps, keep an area guide visible and
  start without automatic zooms. Copied screenshots now also work as image files.
  Thanks to @monfxx and @lmilojevicc.
- Shelf now supports range selection, opens from a screen edge, groups compatible
  drops and shows clearer details. Thanks to @cimu233 and @tenbux.
- App Updates now searches more places and offers source controls, while installed
  feature rows lead directly to the relevant Settings controls. Thanks to @ruvelro,
  @PathGao and @dorlugasigal.
- App removal now recognizes when managed apps belong to a package manager. Thanks to
  @MineraleYT.
- Settings now better separates Clipboard controls, explains Full Disk Access and
  keeps inactive or list controls clearer. Thanks to @PathGao.
- The simple App Switcher now cycles individual windows, marks other desktops and
  keeps hidden apps visible. Super key combinations are now customizable.
  Thanks to @AB-boi.
- Menu bar icons now match surrounding items, Volume Mixer accepts exact percentages
  and source builds support older development tools. Thanks to @bambidotexe,
  @KSI-cell and @Bald-M.

### Fixed
- Scrolling screenshots now keep moving content aligned without repeating fixed
  page areas.
- Display controls now keep extra brightness steady, restore the internal display
  after the last external one disconnects and stop retrying unsupported brightness
  checks after wake. Thanks to @stevenyang406, @mayaanhafeez and @danilo-alm.
- Light taps with three fingers no longer trigger a middle click while typing.
- Window tools now center windows with a fixed size, cancel stale placements and handle
  duplicate running processes without quitting the app.
- Capture now supports drawing a fresh crop, preserves translucent window content and
  animates the recording countdown smoothly. Thanks to @lmilojevicc.
- Clipboard keeps large documents, while Shelf refreshes pile counts and controls as
  soon as another item is added. Thanks to @tenbux.
- Command Bar now opens immediately, finds apps outside standard folders and can
  search for keyboard light controls. Screen text recognition now follows the interface
  language. Thanks to @MaximilianMauroner and @PathGao.
- Switcher now survives wake, restores minimized windows, keeps selection aligned,
  reaches Settings, closes windows on other desktops, switches between full screen
  instances across desktops and retains full screen video windows. Its labels now
  follow the saved shortcut without crashing while typing. Thanks to @liuxxxu,
  @AB-boi, @danpalmer and @eioz.
- Quit on close now covers separate guest app windows. Thanks to @danno71.
- Dock Preview focus no longer overwhelms its controls, and Super key works when
  Caps Lock is disabled without leaving it on after a mapping repair.
- Audio boost now smooths loud peaks and Volume Mixer restores sound after a failed
  adjustment. Network, power and accessory battery readings now avoid stale or missing
  values. Thanks to @AB-boi and @subhamayd2.
- Scratchpad resizing, Cleaning Mode display changes and Back and Forward mouse buttons
  now remain stable and responsive. Thanks to @AB-boi, @Polovinkin, @originalspec and
  @jbleuzen.
- App Updates no longer matches store updates to the wrong app, and stale package
  details clear after removal. Thanks to @PathGao and @MineraleYT.
- Setup alignment, configuration from the command line, menu panel focus and initial Fan
  Control approval now behave correctly. Thanks to @danpalmer and @CALLmeDOMIN.
- Fan Control now keeps maximum cooling engaged when the system could reclaim
  automatic mode between control writes. Thanks to @augustoFranke.

## [3.3.1] - 2026-08-09

### Summary
Vorssaint 3.3.1 adds editable recording audio, temporary recording links, one-click app installs,
Fan Control and more configurable window tools. It also improves Settings backups, Keep Awake,
input controls, the menu bar, Switcher, displays, app management, capture, the file shelf and cleaning.

### Added
- Screen recordings can capture Mac sound and microphone separately. Choose them while
  selecting, then adjust or remove each track in the editor.
- Finished recordings can create 1-hour or 6-hour links after local compression to under
  100 MB. Disable under Screen recording.
- A mounted disk image with one app can install it into Applications, eject itself and
  move its download to the Trash. Off by default in Features.
- A configurable shortcut opens a copied image directly in the screenshot editor.
  Under Screenshot, off by default. Thanks to @neon443.
- Window Layout can preview and place a window dragged to any screen edge or corner.
  Off by default.
- Per-app Switcher rules can include apps without windows, keep them window-only,
  or hide them from the Switcher. Under Switcher. Thanks to @Yahddyyp.
- Dock clicks can hide the active app instead of minimizing its windows, off by
  default under Switcher. Thanks to @sidbena.
- Screenshots can include ordinary Vorssaint windows, and recordings can select them
  like other windows, while capture controls stay out. Off by default under Screenshot.
  Thanks to @PathGao.

### Changed
- The App Switcher can hide the shortcut hints below its large icon row.
  Under Switcher.
- Screenshot previews can be dragged directly into folders or other apps as
  full-resolution PNG files.
- Mouse wheel direction can now be inverted separately for vertical and horizontal
  scrolling, including horizontal scrolling with Shift. Thanks to @Jadens-arc.
- Keyboard Shortcuts now groups installed features, shows which shortcuts are active
  and edits them in place, including Super key alternatives.
- App Switcher search can stay open after pressing S, letting you release the shortcut
  while typing. Off by default under Switcher. Thanks to @liuxxxu.
- Dock Preview shows slightly larger thumbnails and gives every window title a clear,
  prominent line beneath its preview.
- Quick toggles can turn the keyboard light on or off from Settings or the menu bar
  panel.
- Simplified Chinese wording now follows system terms and uses native punctuation
  throughout. Thanks to @xueyang-dev.
- Clean URL can remove additional parameter names you choose under its Settings page.
  Thanks to @lmilojevicc.
- Temporary screenshot links can be disabled under Screenshot, removing the sharing
  controls from the preview and editor.
- The radial menu can run Quick toggle actions such as appearance, screen lock
  and hidden files.
- The Command Bar opens a web address typed directly into it. Thanks to @tingke.
- Clipboard history shows each item in full beside the list. Text is selectable and
  editable there. Thanks to @notdanna and @ghostman-git.
- Memory readouts can focus on memory held by apps instead of total memory in use.
  Under Monitor. Thanks to @WazZro.
- Mouse feature exceptions can now choose apps from anywhere on the Mac.
  Thanks to @kyteidev.
- The radial menu can now open from any extra mouse button, not only Back and Forward.
  Thanks to @MineraleYT.
- The optional Fan Control beta shows live fan speed in the panel and menu bar.
  It can cool at maximum for 15 minutes, then returns to automatic control.
- Window Layout can move the active window to the previous display, with an optional
  shortcut. Thanks to @owen-vromans.
- Window Layout can maximize with a 5% margin around the usable screen, with an optional
  shortcut. Thanks to @UnbrokenMango21.
- The screenshot preview can stay near the capture or appear in any screen corner.
  Under Screenshot. Thanks to @lmilojevicc.
- Keep Awake can let displays sleep while the Mac stays awake.
  Under Energy and Options. Thanks to @wenujacodes.
- Keep Awake can optionally toggle with a right click on the menu bar icon.
  Under Energy. Thanks to @yspreen.
- The window shortcut now opens the switcher for the app in front, without
  opening the app list first. Thanks to @mrevanzak.
- The Uninstaller now finds more configuration, cache and helper files owned by
  the selected app. Thanks to @lmilojevicc.
- Scratchpad can keep several named notes in tabs, including their order and
  current selection in Settings backups.
- Clipboard History settings now follow its main switch, while saved items remain
  searchable, reusable and clearable when new capture is off. Thanks to @PathGao.

### Fixed
- The Shelf drop zone now disappears after a drag finishes in another app.
- The menu bar panel now closes when you press Escape.
- The App Switcher can change windows while the screenshot or screen recording editor is open.
- Keyboard input stays responsive in demanding apps when file shortcuts, text
  snippets or Super key are enabled.
- Quick panel is now named consistently in Settings. Thanks to @lgfmartins.
- Newly connected monitors now appear promptly in Displays while their brightness
  controls finish getting ready.
- Quit on close now keeps browser-hosted apps open while their window remains.
  Thanks to @ChaotikTiger.
- App update checks no longer list command-line packages or records left behind after
  their apps have been removed.
- The App Switcher opens quickly when apps run many helper processes. Clicking another
  app now cancels the switch cleanly.
- Scrolling screenshots now let you scroll the chosen area yourself, then finish
  with Enter or Done.
- Copy text from screen retries with a different recognition path when the first
  pass finds nothing.
- Screen recording now freezes the display while an area is chosen. Escape cancels
  selection even if another app took focus.
- Cleaning Mode stays locked until you click Unlock or press Escape five times.
  Trackpad gestures no longer move the screen while cleaning.
- Windowless apps now keep their labels aligned in the App Switcher's Small size.
  Thanks to @Yahddyyp.
- Small app icons now keep the correct artwork in Finder. Thanks to @slrgt.
- Main windows from supported professional media apps now appear in App Switcher,
  Command Tab and Dock Preview.
- Newly placed screenshot annotations can be moved, resized or edited immediately
  while their selection remains active.
- The menu bar panel no longer leaves a focus outline on a different section than
  the one being shown.
- The menu bar panel now opens on the first visible section in your chosen order
  after Vorssaint starts.
- The System panel no longer shows battery readings on Macs without a battery.
- The package manager page and Settings sidebar now keep their tops visible and
  scroll normally.
- Package manager actions now stop cleanly if an underlying command becomes
  unresponsive. Thanks to @PathGao.
- Settings backup imports now reject values of the wrong type instead of applying
  them to unrelated options. Thanks to @PathGao.
- Apps listed under Apps to leave alone now also keep scrolling they generate
  themselves.
- Dock Preview cards now leave your current app in front while you browse.
  A window opens only when you click its card.
- Side-wheel directions can now carry separate mouse shortcuts. Thanks to @JoeMo-GenX.
- Shortcut fields now reject combinations already used by macOS, avoiding both
  actions running together. Thanks to @PathGao.
- In-app updates now stop downloads that exceed the release's expected size.
  Thanks to @PathGao.
- The Uninstaller now stops an app's background parts before moving it to the Trash.
  Thanks to @SeoliteQ.

## [3.3.0] - 2026-08-04

### Summary
Vorssaint 3.3.0 records the screen, captures and shares screenshots, and improves
annotation order. Finder and Window Layout gain new tools and refinements, while
setup and the Command Bar make features, feedback and saved searches easier to use.

### Added
- Screen recording with automatic zooms for clicks and typing, reusable presets,
  direct copy, and video or GIF export. Off by default.
- Screenshots can create temporary links for 1, 6 or 24 hours from the preview or
  editor, with clear privacy details.
- Scrolling screenshots join long pages into one image and stop exactly where
  you choose. From Screenshot or the Command Bar. Thanks to @ruvelro.
- Bug reports and feature ideas can be sent from General or the Command Bar,
  with optional technical details shown before sending.
- A slider for how solid the Dock preview panel looks. Under Switcher, with
  Dock Preview on. Thanks to @ruvelro.
- Window thumbnail capture can pause while chosen apps are in front. Under
  Switcher, thanks to @KDarto.
- Apps the clipboard history skips, so nothing copied in them is saved. Under
  Clipboard. Thanks to @CSkjolden.
- A configurable shortcut renames selected files and folders in Finder. It
  starts on F2, off by default. Thanks to @Mito450.
- Copied images can become PNG files with ⌘V in Finder, off by default under
  Clipboard. Thanks to @AsphaltDemon.
- Separate shortcuts capture the whole screen or reopen your latest screenshot.
  Under Screenshot, both off by default. Thanks to @Yahddyyp.
- A slider makes the Scratchpad background more solid, up to fully opaque.
  Under Quick Tools. Thanks to @hash00.

### Changed
- First setup now asks what you want before requesting only the permissions
  those choices need. Features remain available later in Settings.
- The Command Bar can quit, restart, force quit or send an app to the
  Uninstaller. Newly installed apps appear when the bar reopens.
- Screenshot annotations can move forward or backward through the drawing
  order, with undo support. Thanks to @hash00.
- The System panel can open the Mac's full process inspector from its usage
  list. Thanks to @hash00.
- The Volume Mixer adjusts overall volume directly and can send system sounds
  to a separate output. Thanks to @vkplayz0 and @p3P4.
- Mute microphone now lives in Quick toggles in the menu bar panel. Thanks to
  @AB-boi.
- The Scratchpad now has a pin that keeps the current note open until you close
  it. Thanks to @hash00.
- Window Layout's Restore action now steps back through recent placements.
- App Switcher and Dock Preview now have a Small size that reduces previews and
  the space between them. Thanks to @CSkjolden.
- Selecting an app with no open window in the App Switcher now asks it to open
  one. Thanks to @Yahddyyp.
- The App Switcher now appears immediately, without a pop-in animation. Thanks
  to @CSkjolden.
- The clipboard history no longer saves a copy that an app marks as a
  password, whatever the other options are set to.
- The remaining-time menu bar option now lives with Keep Awake session settings
  under Energy. Thanks to @hash00.

### Fixed
- Quit on close now protects every part of an excepted app, including windows
  run through bundled components.
- Window Layout shortcuts now arrange the active Settings window too. Thanks to
  @vraravam.
- Menu bar readings now dim with the rest of the bar on displays that are not
  active. Thanks to @JaffryGao.
- The App Switcher's initial selection no longer loses part of its border when
  only two apps are available. Thanks to @WiLuX-Source.
- CPU and GPU temperatures no longer drop to impossible single-digit readings
  when a sensor briefly reports bad data. Thanks to @georgo.
- The App Switcher no longer adds a blank duplicate for a window on another
  desktop. Thanks to @CSkjolden.
- App Updates no longer lists Vorssaint itself or versions that need a newer
  macOS. Thanks to @AB-boi.
- A disabled feature no longer blocks its saved shortcut from being used
  elsewhere. Thanks to @AB-boi.
- Three-finger middle clicks now stay reliable when macOS initially reads the
  press as a secondary click. Thanks to @justareported-blip.
- The App Switcher no longer stalls when certain apps are open. Thanks to
  @Sirtx.
- Radial menu submenus now open their action list after creation and keep it
  easy to find later. Thanks to @z76k.
- The radial menu now stays open while the Super Key is held and follows the
  pointer until the key is released. Thanks to @AB-boi.
- The permissions page now explains the App Management access needed before
  updating installed apps. Thanks to @AB-boi.
- The clipboard history no longer drops plain identifier codes when it is set
  to skip text that looks sensitive.
- Picking a window on another desktop now switches over right away, instead of
  stalling for a couple of seconds. Thanks to @CSkjolden.
- The mouse side buttons now go back and forward on keyboard layouts such as
  German and French, where they did nothing at all. Thanks to @thomas-goerlich.
- Extra brightness now holds while you swipe between desktops, instead of
  dropping out until the animation ends. Thanks to @stevenyang406.
- A mouse button set to a shortcut with an arrow or an F key now presses it
  everywhere, including the window shortcuts. Thanks to @hash00.
- A saved search in the Command Bar stays in the list while you type what to
  look for after its name. Thanks to @tenbux.
- Saved Command Bar searches now work with spaces produced by Chinese input
  methods. Thanks to @tingke.

## [3.2.0] - 2026-07-31

### Summary
Vorssaint 3.2.0 adds the Command Bar, one field that finds and runs anything on
your Mac, plus app updates in one list, a searchable snippet menu, a super key
on Caps Lock and mouse button shortcuts.

### Added
- The Command Bar. One shortcut opens a field that finds and runs anything,
  including the menu commands of the app in front. Under Command Bar, off by
  default.
- App updates. One list of the apps with a newer version, ticked the way you
  want, updated together. Under App updates.
- A snippet menu. A shortcut opens your snippets in a searchable list and
  picking one types it at the cursor. Under Text snippets.
- A super key. Hold Caps Lock and it becomes Shift, Control, Option and
  Command together, for shortcuts nothing else uses. Under Super key.
- Mouse button shortcuts. Any extra mouse button can press a key
  combination for you. Under Mouse.
- Full Screen joins the window layouts, the same one the green button gives.
  Under Window layout.
- Screenshots can copy themselves to the clipboard the moment they are
  taken. Under Screenshot. Thanks to @kingstyles.
- Screenshots can run the action you choose right after each capture.
  Thanks to @403Denied.
- Screenshot saves can go into dated subfolders and follow a file name
  pattern you set. Thanks to @403Denied.
- The radial menu gained slices for the Shelf, Cleaning Mode, Keep Awake
  and window layouts. Thanks to @ruvelro.
- You choose how the radial menu opens, by a press or by holding it.
  Thanks to @ruvelro.
- The Cleaner can clear the media a messaging app leaves in your downloads,
  always to the Trash and off by default. An optional organizer files new
  ones into a folder you pick. Thanks to @ruvelro.
- The last capture outline in the screenshot selector can be hidden.
  Thanks to @ruvelro.
- W closes the highlighted window in the app switcher, leaving the app
  running.
- The app switcher can list apps that are running with no window open, the
  way the system one does. Under Switcher, still set to the Finder alone.
- Hide apps from the volume mixer with a right click. The same menu brings
  them back.
- Each removable drive in the Drives tab now has its own eject button.
- Snippet triggers can ignore capitalization, and date variables can follow
  the format you want.
- Each mouse feature can name apps to leave alone, for apps that use the
  wheel and the buttons their own way. Under Mouse.
- The app can stay light or dark on its own, apart from the Mac. Under
  General.

### Changed
- Settings groups App updates, Cleaner, Homebrew and Uninstaller under App
  management.
- Recording a shortcut keeps the keys to itself instead of triggering the
  app or the system.
- "Open the editor right after capturing" became the Edit after-capture
  action, and existing setups keep working unchanged.
- The scratchpad now closes when you click outside it. A toggle under Quick
  tools keeps it floating instead.
- The app switcher now closes when you click outside it.

### Fixed
- Eject all disks now finds every external drive, not only the ones with
  media that comes out, like a memory card. On most Macs it used to say no
  external disk was ready.
- The app switcher now lists windows in the order you really used them. It
  follows the windows you pick with the mouse, and windows of the same app.
- The hot CPU alert no longer fires on a momentary spike. The temperature
  now has to stay above the limit for a few seconds.
- Quit on close no longer leaves apps running after their last window is
  closed, including apps that hide the window instead of closing it.
- The red dot in the panel is gone. It marked the Cleaner as new since an
  older version and could stay on screen for good.
- Showing the menu bar icon again waits for macOS to place it before
  reporting a problem.
- Brightness keys step from where the monitor actually is. After a pause the
  monitor is asked first, so a screen at 80% no longer drops to one step.
- Brightness keys and sliders reach an external monitor again after the Mac
  has slept. The connection is looked up fresh on waking.
- Copy text from screen works again. The area is now picked with the app's
  own selector, the same one screenshots use.
- Muting the microphone now cuts every microphone, not only the one macOS
  is set to. An app pointed at a headset of its own goes quiet too.
- The app pickers list every app again, including the ones macOS keeps
  outside the applications folder.
- The App Switcher and Dock previews now show windows from other desktops
  too, and an option keeps everything to the current one.
- Q in the app switcher quits from the Q on your keyboard, on layouts that
  put the letter somewhere else.
- Undo works in the screenshot editor, and clicking an annotation selects
  it instead of drawing on top. Thanks to @ruvelro.
- The Homebrew settings page no longer breaks in narrow windows.
  Thanks to @ruvelro.
- Opening the Cleaner page no longer blanks the Settings sidebar on the
  newest macOS, and its tool switcher shows again.
- Restoring the panel's quick controls also brings back a hidden Text
  snippets toggle.
- Boosting an app's volume above 100% no longer crackles at loud moments.
- The green button and window layout tools now resize slow browsers
  properly instead of leaving them small or misplaced.
- Volume levels for some games and tools were not saved since 3.1.15. They
  are saved again and old ones come back.
- The mixer repairs its audio path by itself after the Mac wakes, instead
  of leaving an adjusted app silent.
- An app you turned down no longer plays slowed down, or falls silent, on
  earbuds during a call and on some other outputs. Thanks to @danilo-alm.
- Paste as plain text no longer leaves the pasted style on what you type
  next in some rich text apps.
- Shelf items now follow their files across moves and renames. Only a file
  that is really gone steps aside, with a note instead of a drag nothing
  accepts.
- The Drives tab no longer shows a drive's format and location twice.
- External monitors no longer go dark while adjusting brightness, and a
  reconnected screen always comes back visible.
- Minimizing several windows from the Dock icon animates them together
  again, and restoring them ends with the right window on top and
  focused. Thanks to @Zvzdov.
- Monitor blocks in the menu bar sit centered again on macOS 26 and
  earlier. Thanks to @wzxu.

## [3.1.15] - 2026-07-21

### Summary
Vorssaint 3.1.15 fixes starts that could leave the app with no menu bar icon
or quit it right away, freezes where the app stopped responding, a crash
while choosing a screenshot area, and an external display that could go dark
and stay dark. It also gives back the clicks that moving windows by dragging
was taking from other apps, repairs smooth scrolling, the brightness keys and
the shortcut recorder, and brings the window switcher back on the first
press.

### Fixed
- Moving and resizing windows by dragging no longer takes the modifier click
  away from other apps. A click that does not move now goes to the app as
  usual, and the window only follows the pointer once you actually drag.
- The window switcher opens on the first press again after you close every
  window of an app or move to another desktop. With nothing left to switch to,
  the shortcut now stays quiet instead of falling back to the system switcher.
- Smooth scrolling moves the right distance on mice that report the wheel
  continuously, and the speed setting now works on them.
- Smooth scrolling no longer reverses the scroll direction on its own.
  Inverting the direction works alongside it, and so does Shift to scroll
  sideways.
- The app could start with no menu bar icon and quit a few seconds later.
  It now starts reliably, including on a Mac whose display was still waking
  up.
- The app could quit at startup right after an update, while the tour of the
  new features was opening. The tour now keeps the same size on every page.
- The app could stop responding for a while at a time, often right when
  headphones or another audio device connected. It no longer waits on the
  audio system, on other apps that are busy, or on commands that never
  answer, and it stops watching audio properly when the mixer or the mic
  mute is switched off instead of leaving watchers behind.
- An external display could go dark while its brightness was adjusted and
  stay dark until it was unplugged. It recovers now, and a screen switched
  off here comes back at the next start.
- Choosing a screenshot area no longer quits the app when the drag ends with
  more than one finger leaving the trackpad. Cancelling with Escape is safe
  too. Thanks to @lei1024.
- Window Switcher previews show the whole window. A window pushed over the
  edge of the screen used to appear as a thin strip.
- Brightness keys follow the pointer on keyboards other than the built-in
  one, including with the lid closed.
- Per-app volume no longer jumps loud or quiet when an app changes what it
  is playing. Quitting or switching the mixer off puts back the input
  device and the volume it changed.
- The panel stays under its icon when the menu bar is set to hide itself.
  Switching tabs no longer moves it to the edge of the screen.
- Recording a shortcut captures it instead of running it. Delete clears the
  shortcut, more keys can be recorded, and the field no longer overlaps the
  text beside it while it listens.
- The radial menu settings now say whether the app can see the mouse button
  you picked, so a button the mouse itself has taken over is obvious.

## [3.1.14] - 2026-07-18

### Summary
Vorssaint 3.1.14 adds a radial menu that puts your favorite actions on a
wheel around the pointer, Camera preview, a floating mirror for video
calls, and a scratchpad that keeps quick notes in a floating window and
saves as you type. A short tour presents the highlights once after the
update. Screenshots gain a pixel loupe, QR code reading and
solid color blocks, the clipboard history can keep up to 1000 items, and a
long round of fixes covers typing lag with the App Switcher on, brightness
keys on external monitors, Launch at Login, the Volume Mixer and more.

### Added
- A new radial menu puts your favorite actions on a wheel around the
  pointer, from apps and links to media controls. Hold the shortcut or an
  optional side mouse button, point and release. Off by default in Settings
  under Radial menu.
- Camera preview opens a small floating mirror with your webcam from the
  panel, the quick panel or a shortcut. It picks between cameras when more
  than one is connected and closes when you click away.
- A scratchpad keeps quick notes in a small floating window that saves as
  you type. It opens from the panel, the quick panel or a shortcut, and can
  clear itself after days unused.
- The optional brightness overlay shows the percentage after brightness
  changes on the Mac screen and external monitors. Off by default in
  Settings under Energy.
- Screenshots can skip the floating preview and open straight in the
  annotation editor. Off by default in Settings under Screenshot.
- The screenshot selection now has a pixel loupe for precise captures.
  Press Z to show or hide it and scroll to zoom. Thanks to @ruvelro.
- Copy text from screen now reads QR codes and shows their content so you
  can copy it or open the link. The same works from a screenshot's preview
  and editor. You can turn it off in Settings.
- The Disks panel now shows each drive's file system format, like APFS or
  exFAT, next to the drive name.
- The clipboard history can now keep up to 1000 items. Pick the size in
  Settings under Clipboard. Thanks to @ruvelro.
- A short tour opens once after the update, showing the new features with
  a button to set up or try each one right away.

### Changed
- Dock Preview now works with Dock magnification enabled, so the zoom effect
  no longer needs to be turned off.
- The black bar in the screenshot editor is now a solid block that can use
  any of the palette colors.
- Window Switcher now moves to the last item in a shorter next row when the
  down arrow has no item directly below.

### Fixed
- Typing no longer lags in demanding apps while the App Switcher is on.
  Under heavy load, key presses could arrive late and then land all at
  once.
- Brightness keys now really follow the pointer on external monitors that
  macOS drives natively, including with the lid closed. Presses used to
  land only on the built-in display.
- Vorssaint no longer crashes right after launch when macOS returns no power
  source data for the battery readings.
- Closed lid mode no longer asks for the administrator password on every
  toggle. The one-time setup is now verified for real and repaired with a
  single prompt when it stops working.
- Smooth scrolling now works with mice that report the wheel as continuous
  scrolling. Their events were mistaken for a trackpad and skipped.
- Apps that run through a compatibility layer now show up in the Window
  Switcher. Focusing one no longer makes the shortcut fall back to the
  system switcher.
- Browsers that play sound through helper processes now show up in the
  Volume Mixer. macOS does not credit that sound to the app, so the mixer
  traces it back on its own.
- Back/Forward mouse buttons now reach apps that handle them natively, like
  browsers, virtual machines and remote screens, instead of being captured.
  Finder and other apps keep the converted navigation.
- The Shelf area under the menu bar icon no longer appears while a window is
  being moved or resized. It only opens for a real file or content drag.
- Launch at Login no longer turns itself off after the app restarts. The app
  restores the setting when macOS drops it and now explains when it runs from
  a place that cannot open at login.
- Extra Brightness no longer drops briefly as video enters or leaves fullscreen.
- Monitor blocks in the menu bar, including the usage bars, no longer sit a
  couple of pixels above the other status icons on macOS 26 (Tahoe).
- Settings sidebar rows no longer slide over the search field while
  scrolling on macOS 26 (Tahoe).
- The macOS permission prompts now appear in the language the app speaks
  instead of English only.

## [3.1.13] - 2026-07-15

### Summary
Vorssaint 3.1.13 adds a screenshot tool with a quick preview and optional
editor, brightness and power controls for
all your displays, a Quick toggles tab, automatic Keep Awake rules and compact
usage bars in the menu bar. It also keeps Extra Brightness steady around
fullscreen video and returns Finder to the Volume Mixer.

### Added
- Screenshot captures an area, window or screen. A compact
  preview offers copy, save, delete and editing, with stickers, annotations,
  precise crop, optional shadows and backgrounds in the editor.
- Display controls for the Mac screen and external monitors in the menu bar
  panel and Settings. Adjust brightness, turn a display on or off and
  optionally let the keyboard brightness keys follow the pointer. Enable
  Displays under Energy settings.
- A new Quick toggles tab offers one-click actions such as switching between
  light and dark mode, emptying the Trash, ejecting all disks and hiding
  desktop icons. It appears in the menu bar panel and in the quick panel.
- The battery's estimated time remaining can appear in the menu bar and the
  Power panel. The menu bar reading is off by default and can be enabled in
  Settings.
- Keep Awake can start with an external display or while connected to power.
  Combine both conditions in Options or Energy settings.
- Keep Awake can use the Vorssaint, coffee, eye, moon or lightbulb icon while
  active. Choose the icon and its color in Options or Energy settings.
- Window Layout moves and resizes windows from any point with a trackpad or
  mouse. Drag with chosen modifiers to move, add Shift to resize, or use the
  mouse's right button. It is off by default in the panel and Settings.
- CPU, GPU, memory and disk use can appear as compact bars in the menu bar.
  Choose Values or Bars and adjust their colors and medium and high limits in
  Monitor settings.
- Cleaning Mode now blacks out every display while the keyboard is locked.
- Korean is now available throughout the app and can be selected in Settings.
  Thanks to hyo.c (@pshyomin) for the translation.

### Changed
- Package updates now stay at the top of the installed list, with clearly
  labeled controls in the panel.
- Monitor alerts now explain when limits trigger a notification, when short CPU
  spikes are ignored and that the time setting only delays repeated alerts.

### Fixed
- ⌘Tab now falls back to the system switcher when a fullscreen app does not
  expose a switchable window.
- Smooth Scrolling now moves horizontally while Shift is held.
- Dock click to minimize now reacts immediately in more apps and no longer
  opens unrelated windows.
- Closed lid mode now asks for the administrator password only once.
- Extra Brightness no longer flashes when video enters or leaves fullscreen.
- App Switcher now includes apps that draw their windows separately, with
  working previews.
- Finder stays available in the Volume Mixer for Quick Look audio. A switch
  at the bottom can hide it.
- Clipboard History no longer crashes when automatic URL cleaning inspects the
  same copy.

## [3.1.12] - 2026-07-11

### Highlight
Vorssaint is massively optimized, with up to 95 percent less CPU and
energy use than 3.1.11. Cooler, quieter and easier on your battery.

### Summary
Vorssaint 3.1.12 adds a Features hub with one click bundles and honest
energy badges, an onboarding that sets the app up from one answer, a
floating permission guide, text snippets, settings backup and a cleaner
that reaches the storage macOS calls Other. It is also far lighter on
CPU and fixes extra brightness during HDR video, Dock icon dragging and
Dock clicks on Java apps.

### Added
- A Features hub in Settings installs and uninstalls whole features.
  What you uninstall disappears from the entire app and stops loading,
  so it uses no CPU, memory or energy. Nothing is deleted and installing
  brings it back as it was. Its Permissions tab shows which features use
  each permission and flags granted ones nothing is using.
- Start with a bundle. Three one click packs in the hub shape the app
  for volume, windows or battery, and every feature now wears an honest
  energy badge telling what it keeps alive while on.
- Onboarding now ends asking what brought you here. One answer applies
  the matching bundle and setup finishes already shaped for it.
- A small floating guide appears when a permission needs a trip to
  System Settings. It shows the three steps and notices the grant by
  itself.
- Text snippets turn a short trigger into your text, right away or
  after a space, with date, time and clipboard variables. Off by
  default, in the panel's keyboard controls and in Settings.
- The cleaner now reaches the storage macOS calls Other. Old iPhone and
  iPad backups appear with device and date, never preselected, and
  stale Xcode DeviceSupport caches join the developer junk.
- Settings backup exports your whole setup to a file and imports it on
  another Mac. In the Advanced settings.

### Changed
- Deep energy work across the app. Mouse movement, typing, menu bar
  metrics and permission checks stop repeating work they had already
  done. Everything looks and behaves exactly the same, just cooler.

### Fixed
- Extra brightness no longer flickers or drops out while HDR video plays
  or goes fullscreen. The boost now holds steady and follows the panel
  smoothly.
- Clicking the Dock icon to minimize now works with Java apps such as
  DBeaver. Windows the system reports slowly or not at all get a second
  look, and apps without a Minimize All menu use their plain Minimize.
- Dock icons can be dragged and reordered again while Dock clicks are
  on. The click now acts when the button lifts, so press and hold turns
  into a normal drag.
- The side buttons option no longer shows the invert scrolling text
  while active.
- The menu bar panel opens centered under the app icon again. Newer
  macOS builds could strand it against the screen edge until the tabs
  changed.
- Hovering a Dock preview can no longer pull a minimized window back
  out. A window whose state cannot be verified now stays untouched, and
  a Dock that restarts while previews are blocked is picked up again.

## [3.1.11] - 2026-07-10

### Summary
Vorssaint 3.1.11 adds Cleaner, a simpler switcher, more useful Shelf
controls, sixth screen layouts and mouse side button navigation. It also
keeps extra brightness steady, blocks unwanted Music launches and lets
paste as plain text use Command V.

### Added
- The Cleaner finds leftovers from uninstalled apps, caches and logs.
  You review everything first, removed items go
  to the Trash, and the safe part can also run on its own daily or
  weekly. In the quick panel and the menu bar panel.
- Stop Music from opening on its own. With the option on, pressing a
  media key no longer brings up the Music app, and another app of your
  choice can open instead. Off by default, in the General settings.
- The app switcher has a simple app layout with window titles but no
  previews or screen capture, while still restoring minimized windows.
  Off by default in the App Switcher settings.
- Window Layout can place the active window in any cell of a six part
  grid. Each action can receive its own shortcut in Settings.
- Mouse side buttons can navigate back and forward in Finder, browsers
  and compatible apps. Off by default in Mouse settings and the panel.

### Changed
- The Shelf can close and remove items after a successful drop, stay open
  when pinned and ignore automatic opening in chosen apps. File tiles also
  offer Open With and AirDrop from the right click menu.

### Fixed
- Extra brightness no longer fades back a moment after turning on. The
  boost now holds steady and adapts to what the display can sustain.
- Paste as plain text now works when its shortcut is set to Command V.

## [3.1.10] - 2026-07-09

### Summary
Vorssaint 3.1.10 fixes extra brightness, which showed as unavailable on
the MacBook Pro models it was made for.

### Fixed
- Extra brightness is now available on every MacBook Pro with an XDR
  display. It stayed marked as unavailable on those Macs.

## [3.1.9] - 2026-07-08

### Summary
Vorssaint 3.1.9 gives the shelf a home under the menu bar icon, adds
smooth mouse scrolling and extra brightness for XDR displays, and makes
the Settings window resizable. It also fixes typing freezes while a
password prompt is open.

### Added
- Drag a file toward the menu bar and the shelf opens under the app icon
  to catch it. Dropped items stay in a small mark there that opens with a
  click and leaves once the shelf is empty. On when the shelf is on, with
  a switch in the shelf settings.
- The XDR display of MacBook Pro models can now go past its maximum
  brightness, using the reserve the panel saves for HDR. Off by default,
  in the Energy settings, with an intensity slider.
- Mouse wheel scrolling can glide smoothly instead of jumping line by
  line. Off by default, in the Mouse settings, with an adjustable step.
- The dock click to cycle windows option now has a toggle in the menu bar
  panel too, next to the other quick controls.

### Changed
- The Settings window is now resizable, opens tall enough to show the
  whole sidebar and remembers the size you choose.
- Holding the switcher key now stops at the end of the list instead of
  wrapping around, like the system switcher.

### Fixed
- Typing no longer freezes for a few seconds while an app shows a password
  prompt, such as an unsigned app asking for the Keychain.
- The switcher shortcut for windows now works in the plain grid too,
  jumping between the selected app's windows while the switcher is open.
- The extra key on ISO keyboards, such as the caret key on German ones,
  can now be recorded as a shortcut.
- Paste as plain text now asks for the Accessibility permission it needs
  instead of silently swallowing the shortcut when it is missing, and the
  paste lands more reliably once the shortcut keys are released.
- Sidebar items no longer show through the Settings search field while
  scrolling.
- Updating Homebrew packages from a third party tap no longer fails
  silently, offering a one click step to trust the tap and continue.
- Finder no longer shows up in the Volume Mixer.

## [3.1.8] - 2026-07-07

### Summary
Vorssaint 3.1.8 polishes the whole app. The Settings window gains a search
field and clearer groups, the menu bar metrics learn a compact spacing and
can stand alone without the app icon, and the image converter now produces
PDFs. Community requests came along: an optional mute indicator beside the
menu bar icon, a progress bar when files move to another disk, and HEX
colors copied without the # sign. Under the hood, in app updates now
install reliably and show download progress, the shelf keeps its items
across restarts and updates, the quick panel works properly with file
dialogs and drag and drop, and the menu bar panel no longer flickers on
the Volume Mixer page on Macs with busy audio activity.

### Added
- The quick panel now has a close button, so it can be dismissed with the
  mouse as well as with Esc. The first nine tiles also show a small number
  badge, since pressing 1 to 9 launches them straight from the keyboard.
- The quick panel's edit mode now adjusts tools in place: tiles with a gear
  badge (Keep awake, Mute microphone, Color picker and Clipboard) open a
  small card with their closest options, like keeping the Mac going with
  the lid closed, the default duration, the muted mic indicator in the menu
  bar, the copied color format and the clipboard history limit, with no
  trip to the Settings window.
- The window layout grid can now hide the arrangements you never use: a
  tune button in its header switches the buttons to visibility toggles, and
  hidden actions leave the grid while their keyboard shortcuts keep
  working. Most people use a handful of layouts; now the grid can look
  like it.
- Clicking the Dock icon of the app you are using can now cycle through
  its open windows, like the Command backtick shortcut but with the mouse,
  thanks to a community contribution. Off by default, next to the Dock
  click to minimize option; with both turned on, apps with several windows
  cycle and apps with a single window still minimize.
- Middle click can now also fire from a light trackpad tap, without
  pressing: choose three or four fingers next to the middle click option in
  the Mouse settings. Off by default; sliding touches never count, and the
  four-finger choice sidesteps the macOS three-finger drag gesture entirely.
- The menu bar icon now shows when the microphone is muted: a red
  crossed-out mic appears beside it while the mute is on, so a live call
  never catches you guessing. On by default and invisible until you
  actually mute; the switch lives next to the Mute microphone option in
  the Quick Tools settings.
- Cut and paste in Finder now shows progress when files move to a different
  disk: the floating card gains a progress bar with the file name and the
  position in the batch while the copy is still running. Moves inside the
  same disk stay instant and skip the bar.
- The Color Picker can copy HEX values without the leading # sign, for
  design tools that reject it. The option appears under the format choice in
  the Quick Tools settings whenever HEX is selected.
- The image converter can now turn any image into a PDF, following a user
  request: PDF joins JPEG, HEIC and PNG in the format choice, handy when a
  form or service only accepts PDF documents. The quality and maximum size
  controls keep working, so a photo can be shrunk into a small PDF before
  it is submitted. With PDF chosen the start button says Convert to PDF,
  and whenever a result comes out bigger than the original the done card
  says so, since growth is normal for a small photo wrapped in a document.
- The Settings window gained a search field at the top of the sidebar:
  type a few letters and only the matching pages remain, accents and case
  ignored. It also searches by what lives inside each page, so "lid" finds
  Energy and "quick panel" finds Quick tools. With over twenty pages,
  finding the right one no longer depends on remembering which group it
  lives in.
- In app updates now show download progress: the panel banner gets a real
  progress bar with a percentage while the new version downloads, and the
  About page shows the same percentage, so a slow connection no longer
  looks like a stuck update.
- Window layout shortcuts can now be removed one by one, following user
  feedback: most people use a handful of layouts, and every assigned
  shortcut occupies a system-wide key combo other apps then cannot use. A
  new remove button next to each layout clears its shortcut (the button
  shows None), Reset brings the original back, and cleared shortcuts are
  simply never registered.
- Monitor alerts can now fire as often as every 2 minutes, following user
  feedback that 5 minutes was too long to wait for a memory pressure
  warning. And when notifications for Vorssaint are turned off in System
  Settings, the alerts section now says so, instead of leaving enabled
  alerts silently dead.
- A new Keyboard shortcuts page in Settings lists every global shortcut
  currently active in one place, including the window layout combos, so
  nobody has to remember which feature page holds which one. Each shortcut
  keeps being configured where its feature lives.
- The app icon can now step aside while metrics are in the menu bar,
  following user feedback: a new option in the Monitor settings hides the
  icon so only your readings take up space, whether they sit next to the
  icon or as separate items. The icon comes back by itself whenever it is
  needed, when metrics leave the bar and when there is something to show
  you, like a ready update or the muted microphone indicator.
- Menu bar metrics gained a spacing choice, following user feedback that
  the gaps between readings looked too wide. The new Compact look is the
  default: it hugs the numbers, making the whole strip about a quarter
  narrower while still holding enough room that readings can move between
  one and two digits without the bar wobbling. The Standard option in the
  Monitor settings keeps the old behavior of reserving room for each
  metric's largest value.

### Changed
- The app reads much better with VoiceOver: the quick panel tiles, the
  edit badges, the inline option switches and the window layout controls
  now carry proper spoken labels instead of announcing only "button".
- Esc in the quick panel now steps back one layer at a time, closing the
  open options card first, then leaving edit mode, then hiding the panel.
  And a quick panel with every tool hidden now explains how to bring them
  back instead of showing an unrelated hint.
- Panel rows now show their feature's keyboard shortcut in a quiet badge
  when one is active, so the quick panel, Clipboard, Copy text from screen,
  Color picker and Mute microphone remind you of the faster way in. The
  quick panel row also moved to the top of the Utilities section by
  default; a custom order stays as you arranged it.
- The Settings sidebar got clearer groups: a new Files section gathers the
  Clipboard, Cut and paste, Shelf and Media pages, window features stay
  together under Window controls, and Utilities keeps the quick tools. The
  same pages, in places that are easier to guess.
- The introduction now presents the quick panel on its own page, with the
  shortcut and a button to open it right away. It is the fastest way into
  the app's tools and used to be easy to miss.
- The introduction was tightened from sixteen pages to ten: the separate
  tour pages for Cut and paste, Quit on close, the Uninstaller and the
  Temporary area became simple switches on the Optional features page, and
  each feature's own Settings page keeps the full explanation. Installing
  the app should take half a minute, not a slideshow.
- The memory pressure dot option now sits directly under the Memory row in
  the Monitor settings, next to the metric it controls, matching the
  Network row's inline option. Contributed by Games55k.
- App icons in the Volume Mixer are much bigger now, sitting beside each
  app's name and volume slider, so rows are easier to recognize at a glance.
- Selecting several clipboard items now works the Finder way, following
  user feedback: ⌘-click or ⇧-click select rows (an empty checkbox appears
  on hover), and with a selection active the window shows Paste and Copy
  buttons with the count. ⌘C copies the selection without pasting, ready
  for ⌘V wherever you are; Enter and a plain click still paste directly,
  ⌘A selects all visible results and Esc clears the selection first.
  Copied files and images can join a selection too: a files-only selection
  pastes the files themselves, a selection with images pastes as rich text
  with the images embedded (Notes, Mail and TextEdit take everything
  together, plain apps receive the text), and text with file paths combines
  as text.
  Modifier clicks on rows also work reliably now: the window used to treat
  ⌘-click as a window-drag grab, so it never reached the row.

### Removed
- The List navigation mode of the panel is gone: the panel always navigates
  by sections now. Sections were the default and where all the attention
  goes; keeping a second layout of the same panel doubled the ways it
  could break.

### Fixed
- The introduction could get stuck on the menu bar metrics page: the list
  of metrics outgrew the window and pushed the Continue button out of it.
  Every introduction page now scrolls when needed, and the navigation
  buttons always stay visible.
- Per app memory in the Monitor now matches Activity Monitor: it shows the
  same physical footprint figure Activity Monitor uses, instead of a raw
  measure that counts shared memory twice and reads far too high for many
  apps.
- Zoom and music production apps now appear in the Volume Mixer again as
  informational rows saying the app manages its own audio, instead of
  silently missing from the list. They are still never touched by the
  mixer, which is what keeps their calls and sessions working.
- The switcher could miss many apps on busy Macs, including the app in
  front of you and freshly opened ones. The switcher keeps at most 24
  entries, but the cut used to happen in the window server's raw order,
  which puts windows parked on other Spaces before visible ones; now every
  window is collected first, sorted by most recent use, and only then
  trimmed, so the apps you actually use always make the list.
- Routing a music production app through the Volume Mixer could leave it
  producing no sound at all: apps like Logic Pro, Ableton Live, Cubase,
  Studio One, Pro Tools, REAPER and other DAWs drive their own audio device
  and clock, which the mixer's tap cannot do for them. The mixer now leaves
  these apps untouched, the same way it already does for Zoom, so their
  audio always keeps playing; use the DAW's own output settings to route
  them.
- Memory use now stays flat over long sessions, answering reports of the
  app growing to several gigabytes after days of heavy use. Window
  thumbnails for the switcher and Dock Preview are copied into the app's
  own memory instead of holding on to system graphics surfaces, respect a
  memory budget besides the entry count, and are released automatically
  when the Mac runs low on memory; clipboard image previews and the menu
  bar metric renders got hard memory ceilings; and the Volume Mixer lets
  go of its per app audio listeners when apps quit.
- The Show menu bar icon button now places the rebuilt icon beside the
  clock, the last spot macOS hides when the menu bar runs out of room. It
  used to put the icon back at the end near the notch, the first spot to be
  hidden, so on crowded menu bars the button looked like it did nothing. And
  when the icon still cannot appear, the app now explains why (a full menu
  bar, or another menu bar organizer keeping it in its hidden
  section) instead of staying silent.
- A drawing bug made icons render at half their intended size across the
  app, in the Volume Mixer, in the Monitor process rows and in shelf tiles.
  Icons now draw at their full size.
- Updating from inside the app could close it without applying the new
  version and without any explanation. Now, when your user account cannot
  write to the Applications folder, the app asks for an administrator
  password instead of failing silently; with Gatekeeper turned off, the
  update no longer fails its safety check by mistake; running from the disk
  image, the app explains it needs to be moved to Applications first; and if
  an update still cannot be applied, the app tells you why after it
  restarts, brings the offer right back, and routes the next attempt
  through the administrator password when the failure looked like a
  permission problem, instead of leaving you on the old version without a
  word.
- Choosing a file from a tool in the quick panel now works. The file dialog
  used to come up unresponsive (folders would not open, files could not be
  selected and only Cancel reacted), and any click inside it could close the
  quick panel in the middle of the selection.
- The quick panel no longer closes on its own while a tool is open inside
  it. Clicking another app to drag a file into Media, answering a system
  prompt from the Uninstaller, or leaving Homebrew working no longer
  dismisses the panel. With just the launcher grid showing, clicking outside
  still closes it, as before.
- Items placed on the shelf (files, images, text and links) were erased
  whenever the app restarted, including on every update. The shelf now
  remembers its items: they are saved as you add and remove them and come
  back after a restart or an update. Images and GIFs pasted straight into
  the shelf are stored safely for this too, and an item whose file no longer
  exists on disk is skipped instead of coming back as a broken tile.
- The menu bar panel no longer flickers repeatedly while the Volume Mixer
  page is open. The panel used to redraw for every audio system event, even
  when nothing visible changed, so on Macs with busy audio activity (wireless
  audio devices renegotiating, apps opening and closing audio connections)
  it flickered constantly while open. The mixer now updates only when
  something on screen actually changes, and bursts of audio events are
  folded into a single update.
- Two apps with the same name in the Volume Mixer, or two audio devices with
  the same name in the output and microphone lists, could swap places with
  each other whenever the list refreshed. Rows now keep a stable order.

## [3.1.7] - 2026-07-04

### Summary
Vorssaint 3.1.7 adds the quick panel, a floating hub that opens anywhere with
one shortcut and holds your favorite tools, lets a click on the Dock icon
minimize an app's windows, adds a real middle click for the trackpad, saves
copied images and files in Clipboard History, and adds four new tools: copy
text from screen, color picker, mute microphone and paste as plain text. It
also adds Russian and Traditional Chinese (Hong Kong and Taiwan), completes
the window layout shortcuts, organizes the panel Controls into categories,
improves Debounce, keeps Monitor lighter on battery, steadies the RAM menu
bar metric, makes Quit on close safer when switching Desktop spaces, makes
mouse scroll inversion more reliable and improves Dock Preview, menu bar icon
recovery and App Switcher previews.

### Added
- The quick panel: press the shortcut (^⌘V) anywhere and a small floating
  panel appears with your favorite tools, one click or key away: Keep Awake,
  mute microphone, copy text from screen, color picker, Clipboard, window
  layout, Cleaning Mode, Homebrew, Media, Clean URL and the Uninstaller.
  Every tool opens and runs inside the panel itself. Fully customizable in
  place: hide, bring back and drag tools around, with arrow-key navigation
  and 1 to 9 opening items directly.
- Clicking the Dock icon of the app you are using can now minimize its
  windows, like traditional taskbars. Off by default, next to Dock Preview in
  Settings.
- Middle click on the trackpad: pressing with three fingers now works like a
  mouse wheel click. Only a real press counts, so taps, swipes and resting
  fingers never trigger it, and accidental double clicks from tap-to-click
  are filtered out. While the macOS three-finger drag gesture is enabled it
  owns three-finger touches, so the middle click waits and Settings explains
  how to free the gesture. Off by default, in the Mouse tab in Settings.
- Clipboard history now saves copied images and files alongside text. Images
  show a thumbnail and paste back as images; files are remembered as links to
  their location and paste back as the files themselves. Both can be pinned,
  searched and reordered like any text item, and a new toggle in the Clipboard
  settings turns this off.
- Copy text from screen: select any area and the text in it is recognized
  offline and copied, ready to paste. In the panel and in the new Quick tools
  page in Settings, with an optional global shortcut.
- Color picker: grab the color of any pixel with the system loupe and copy it
  as HEX, RGB, HSL or SwiftUI code. In the panel and in Quick tools.
- Mute microphone: one click or a global shortcut cuts the Mac's input in
  every app, and the muted state survives switching input devices.
- Paste as plain text: an optional shortcut pastes what you copied without
  colors, fonts or formatting, and the original formatting stays on the
  clipboard for later pastes. In the Clipboard settings.
- Window layout shortcuts now cover every action. Next Display, thirds and
  two-thirds join the existing halves, quarters, maximize, center and restore,
  and each action row in Settings has its own shortcut recorder.
- Russian is now available throughout the app, thanks to Artur.
- Traditional Chinese (Hong Kong and Taiwan) is now available throughout the
  app, thanks to Jensen.

### Changed
- Vorssaint now updates on a weekly rhythm so every feature arrives better
  tested and more polished; critical fixes still ship right away. The short
  note shown after updating explains it and links to where previews of
  upcoming features are posted.
- The menu panel is cleaner and keeps layout options in Settings.
- The Controls section in the panel is now organized into collapsible
  categories with an at-a-glance count of what is on, so it stays short as
  features grow. Dock click to minimize and the trackpad middle click are now
  right there too, next to everything else.

### Fixed
- Debounce is more responsive while filtering duplicate key presses.
- Monitor uses much less energy while showing live menu bar metrics.
- The RAM metric in the menu bar no longer blinks during brief monitor refresh gaps.
- Quit on close no longer treats Desktop space switching as closing an app window.
- Mouse scroll inversion now works with more external mouse wheels, and no
  longer cancels itself out on mice that report smooth, pixel-precise
  scrolling. Toggling it now visibly changes direction for those mice too.
- Monitor now wakes only when the next reading is due while the panel is
  closed and only slow metrics are shown, instead of waking every refresh
  just to skip the work.
- The menu bar icon recovery can bring the icon back after macOS keeps it hidden.
- App Switcher window thumbnails no longer look skewed while Stage Manager is
  on. Windows parked in the Stage Manager strip get an upright preview right
  away and a sharper one as soon as they become active.
- Longer descriptions in the panel and in Settings are no longer cut off
  mid-sentence, in every language.

## [3.1.6] - 2026-06-30

### Summary
Vorssaint 3.1.6 adds Turkish, makes Clipboard History quicker to use from the quick window, lets Mixer choose how low speaker volume goes after headphones disconnect, adds faster App Switcher back navigation, adds a Network menu bar order option, steadies the Network menu bar metric, cleans up the in app update preview and corrects the menu bar monitor layout so pinned metrics sit centered beside the app icon.

### Added
- Turkish is now available throughout the app, thanks to Abdurrahman.

### Changed
- Clipboard History quick window rows can now be clicked to paste that item into
  the previous app, with Command click copying only.
- Mixer can now choose the volume used after wired or Bluetooth headphones
  disconnect.
- App Switcher can now move backward with Shift while the switcher is open.
- Monitor can now place upload above download in the Network menu bar metric.

### Fixed
- The update preview no longer shows install instructions meant for the download
  page.
- Network speed in the menu bar no longer changes the item width as live traffic
  updates.
- Menu bar monitor metrics now sit centered beside the app icon.

## [3.1.5] - 2026-06-29

### Summary
Vorssaint 3.1.5 adds multi-item paste to Clipboard History, makes Quit on close exceptions easier to set up from installed apps, adds per-app network activity and optional peripheral battery status to Monitor, adds keyboard debounce for duplicate key presses, improves Mixer compatibility with Zoom calls, improves localized feature labels, and improves App Switcher order and shortcuts.

### Added
- Clipboard History can now mark multiple items in the quick window and paste or
  copy them together as one stack.
- Monitor can now show recent per-app network traffic, with download and upload
  activity in the Network panel and the Network detail view.
- Monitor can now show connected keyboard, mouse, trackpad and Bluetooth audio
  device battery in the menu bar and System panel when enabled, with updates
  within a few seconds as devices connect or disconnect.
- Debounce can now filter very fast duplicate keyboard presses, with a 10 ms
  global window adjustable from the panel and optional per-key windows in
  milliseconds.
- The large-icon App Switcher now has a separate configurable shortcut for
  moving between windows of the selected app.

### Changed
- Quit on close exceptions can now be added from installed apps instead of only
  apps that are currently running.

### Fixed
- Clipboard History now preserves the full scheme when a copied web address is
  also provided as a structured URL by the source app.
- Zoom is kept on the normal system audio path so joining calls no longer hangs
  when Mixer boost settings are active.
- The Disk selector in Monitor no longer stops vertical panel scrolling when
  the pointer is over it.
- The large-icon App Switcher now keeps the selected app's window previews
  aligned with the selected icon.
- The App Switcher now reliably returns to the previous app when used twice in
  a row.
- Apps that were running but missing from the old running-app picker, such as
  Signal, can now be added to Quit on close exceptions.
- Feature names, Clipboard controls, Window Layout labels and Monitor alert
  labels now stay localized across all supported app languages instead of
  falling back to English.

## [3.1.4] - 2026-06-27

### Summary
Vorssaint 3.1.4 makes Homebrew in Settings more stable and easier to browse, adds package updates from Homebrew, adds a large-icon ⌘Tab view with visible shortcuts, adds finer Window Layout placement options, improves App Switcher and Dock Preview navigation, expands Monitor menu bar metrics and makes Clipboard History faster to use from the keyboard.

### Added
- Window Layout can now place the active window into left, center and right
  thirds, left or right two-thirds layouts, and the next display.
- Dock Preview can now pin the current preview panel, show position when an app
  has multiple windows, and reliably minimize or restore windows directly from
  each preview card or its context menu. Multi-window previews can also move to
  the previous or next window from the preview header, and pinned previews can
  be dragged to a better position on screen. Multiple pinned previews can stay
  on screen at once while you keep using other apps. The selected preview stays
  visible while navigating long rows of windows, and pinned previews stay open
  until you close or unpin them from the header.
- App Switcher can now show a large icon row with one entry per app, with the
  selected app's window previews above it so a specific window can still be
  chosen directly.
- Monitor can now show disk usage and live disk activity in the menu bar, if
  enabled.

### Changed
- Homebrew now shows package counts in filters and sections, making long
  installed lists easier to scan.
- Homebrew now marks installed packages that have updates available, shows a
  compact update count, can refresh Homebrew itself and can update one package
  directly from the list, the context menu, the detail view or all available
  updates at once. Operation logs and fallback commands can also be copied.
- Clipboard History's quick window now targets the previous item first when no
  items are pinned, supports arrow-key selection, copy-without-paste, keyboard
  pin/delete actions, full-text tooltips and multi-word search.
- App Switcher now filters windows as you type while switching, and App Switcher
  plus Dock Preview show the app name under titles when it helps distinguish
  similar windows.
- The large-icon App Switcher now shows the current app-switching shortcut and
  the shortcut for moving between windows of the selected app.
- What's New and the update preview now show the short summary at the top of the
  release notes.
- Monitor's per-app CPU, GPU, memory and energy lists can now bring a listed app
  forward directly.

### Fixed
- Homebrew in Settings no longer destabilizes the Settings navigation when it
  loads many installed packages.

## [3.1.3] - 2026-06-25

### Summary
Vorssaint 3.1.3 makes Cleaning Mode, Keep Awake, Monitor, Clipboard History and the Window Switcher more reliable, improves readability in the panel and adds optional pointer movement for Keep Awake sessions.

### Added
- Keep Awake can now move the pointer slightly at a chosen interval during
  active sessions, if enabled.

### Fixed
- Cleaning Mode now blocks brightness, media, volume and lock keys while the
  keyboard is locked.
- Keep Awake option text no longer gets cut off in the panel or Energy settings.
- Keep Awake closed-lid mode now handles failed password-free setup more clearly
  and can fall back to the macOS password prompt when needed.
- Battery health now follows the same maximum capacity value shown by macOS when
  that value is available.
- Monitor text in the panel now has better contrast, with steadier alignment for
  power and battery rows.
- Monitor Alerts controls now live in Settings instead of appearing both in
  Settings and the main panel.
- Clipboard History's shortcut toggle can now be turned off even when Clipboard
  History itself is currently disabled.
- The Network menu bar metric is now better centered and easier to read.
- The Window Switcher now focuses only the selected browser profile window,
  including when that selected window is minimized afterward.

## [3.1.2] - 2026-06-24

### Summary
Vorssaint 3.1.2 improves GIF handling in Media and Shelf, adds more Keep Awake control in the panel, lets Monitor metrics use separate menu bar items with focused detail views and expands the Volume Mixer with speaker protection and shortcut-based output switching.

### Added
- Keep Awake can now choose the active menu bar icon color directly from the
  panel, including an option to keep the normal adaptive icon with no active
  color.
- Keep Awake can now start automatically when Vorssaint opens, if enabled from
  the panel or Energy settings.
- Monitor metrics can now use separate menu bar items, so each active metric can
  be positioned independently on crowded or notched menu bars. Clicking a metric
  opens a focused detail view for CPU, GPU, RAM, network, battery or power.
- Volume Mixer can now lower speaker volume automatically when wired or
  Bluetooth headphones disconnect, if enabled.
- Volume Mixer can now cycle through selected system outputs with a global
  shortcut, if enabled.

### Changed
- Monitor and Shelf now use lighter thumbnails and temporary caches, reducing
  memory use while browsing metrics and dragging items.

### Fixed
- GIFs created by Media now stay visible in Finder, including outputs from
  source files whose names start with a dot.
- Panel sections and folded controls now open instantly without extra transition
  animations.
- Folded panel setup sections now open when clicking either the arrow or the
  section title.
- The System panel now shows the separate menu bar items control only when at
  least one menu bar metric is active.
- Shelf now preserves animated GIF data when macOS provides a GIF file or GIF
  data, instead of flattening it into a still image.

## [3.1.1] - 2026-06-23

### Summary
Vorssaint 3.1.1 makes Homebrew package loading more reliable, keeps Clipboard History from disrupting the app you are pasting into and adds direct window closing in App Switcher.

### Added
- App Switcher cards now show a close button on hover, so you can close a
  specific window without leaving the switcher.

### Fixed
- Clipboard History no longer activates Vorssaint when opening the quick history
  window, so paste actions keep their target in apps like Excel.
- Closing a window from Dock Preview or App Switcher now triggers Quit on Close
  when that was the app's last window.
- Homebrew now keeps loading installed packages when Homebrew prints warnings
  before or after its package list.

## [3.1.0] - 2026-06-23

### Summary
Vorssaint 3.1.0 adds three optional tools: Clipboard History for saving and reusing copied text locally, Window Layout for arranging the active window with shortcuts, and Monitor Alerts for notifying you when selected system limits need attention. It also makes Settings easier to browse and improves menu bar metric readability on light and dark wallpapers.

### Added
- Clipboard History, with local text history, pinned items, search, manual order,
  clear controls, sensitive-text skip and quick paste shortcuts.
- Window Layout, with actions for halves, corners, center, maximize, restore and
  optional global shortcuts.
- Monitor Alerts, with optional notifications for high CPU, CPU temperature,
  memory pressure, disk space and battery, configurable from Settings and the
  System panel.

### Changed
- Settings are now grouped into clearer categories.
- Homebrew and Dock Preview no longer show beta labels in the app.
- Clipboard and Window Layout are available in the Utilities panel and can be
  hidden or reordered.
- Menu bar metric text now adapts better to light and dark wallpapers.
- What's New no longer opens again after installing an update, because the
  update flow already shows the changelog before download.

## [3.0.10] - 2026-06-21

### Summary
- This update adds disk monitoring to the System Monitor, with per-disk storage,
  activity, SMART details when available and safe eject controls for external
  drives.
- App Switcher is steadier with multiple windows and fullscreen apps, including
  games.
- App Switcher now has a Finder visibility option for users who prefer not to
  show Finder when it has no open windows.

### Added
- System Monitor now has a Disks section with storage usage, live read/write
  activity, session totals, SMART details when macOS exposes them, per-disk
  selection and Finder-style decimal storage values.
- Disks can now be selected individually, with per-disk details, an Eject action,
  an Eject all action for external drives and safety guards that block eject
  actions for the internal system disk.
- App Switcher can now hide Finder when it has no open windows, while keeping
  Finder windows visible when they exist.

### Fixed
- App Switcher now returns to the exact window you last used in apps with
  multiple windows, instead of letting the app choose a different window.
- App Switcher now switches more reliably when entering or leaving fullscreen
  apps and games.

## [3.0.9] - 2026-06-20

### Summary
- This update focuses on making Vorssaint feel lighter, steadier and more
  reliable during everyday use.
- Menu bar readings for CPU, GPU, RAM and temperatures stay visible through
  brief refresh gaps, while the monitor does less background work when the panel
  is closed or only a few metrics are visible.
- The Volume Mixer is easier to control with one output selection for the system
  and apps, while per-app volume, mute and boost settings stay intact.
- Media tools are more responsive with larger videos and more reliable when
  reading video details or creating GIFs.

### Changed
- The Volume Mixer can now send the whole system and apps to one audio output at
  once.
- The system monitor and menu bar now do less background work, especially when
  the panel is closed or only a few metrics are visible.
- Live monitor updates are smoother and avoid unnecessary redraws while values
  are refreshing.
- Media tools are more responsive with large videos and handle video details and
  GIF creation more reliably.

### Fixed
- GPU temperature, RAM and CPU readings in the menu bar now stay visible through
  quick moments when a value is unavailable instead of disappearing and coming
  back.
- The Network panel now starts measuring correctly when opened directly on
  Network.
- GPU usage in the menu bar now avoids brief spikes when opening the panel,
  while still showing real sustained activity.

## [3.0.8] - 2026-06-20

### Added
- CPU, GPU and battery temperatures can now be pinned to the menu bar as
  metrics, using the selected Celsius or Fahrenheit setting.
- Menu bar temperatures now combine with matching usage or battery charge by
  default, with a setting to split them into separate CPU°C, GPU°C and BAT°C
  blocks.

![Menu bar temperature metrics](https://raw.githubusercontent.com/vorssaint/vorssaint-utils/main/Resources/Images/menu-bar-temperature-metrics.png)

## [3.0.7] - 2026-06-20

### Added
- Utilities now includes Media for local video compression, GIF creation, image
  compression and text extraction from images, with drag and drop, simple
  controls and local-only processing.
- Dock Preview cards now include a red close button on the left for closing the
  real window directly from its preview, and the panel stays correctly sized as
  windows are closed.
- Pending Finder cut operations now include a close button to cancel the cut and
  dismiss the floating HUD.

### Changed
- Menu bar metrics now use a cleaner compact layout with clearer CPU, GPU, RAM,
  battery, power and network readings, custom ordering, persisted choices and
  steadier widths.
- The menu panel uses a subtler glass surface so text and controls stay readable
  across different backgrounds.

## [3.0.6] - 2026-06-20

### Added
- Global shortcuts for Keep Awake, Shelf and App Switcher can now be changed or
  turned off.

### Fixed
- Closed Vorssaint Settings windows no longer linger in App Switcher.
- Minimized windows now stay open and remain available in App Switcher and Dock
  Preview.

## [3.0.5] - 2026-06-19

### Added
- When installing an update, a preview of the new version's changelog is shown
  first, so you can decide whether the update is worth it before downloading.
- After updating, a What's New window summarizes everything since your previous
  version. You can turn it off in Settings > What's New, or with "Don't show
  again".
- The app switcher and Dock previews now have a size option (Normal, Large or
  Extra large) so windows stay easy to identify on large displays.

### Fixed
- Closed-lid mode now reliably brings up the administrator password prompt when
  it is being set up on a Mac that has not granted permission yet, and no longer
  becomes unstable when the request is retried.
- "Clear all permissions" could freeze the Mac's input; it now stops the app's
  event taps before resetting permissions, and feature event taps no longer
  block when Accessibility is revoked.
- Cut & paste for files in Finder (⌘X) shows its on-screen confirmation again:
  Finder Automation is now requested in-process and re-requested if it was lost
  after an update, instead of failing silently.
- When closed-lid mode cannot be turned on, the message now clearly says to
  switch it off and on again to try, instead of a confusing note that pointed at
  your password even when no password was involved.

## [3.0.4] - 2026-06-18

### Added
- Utilities now includes a Homebrew manager for searching, installing and
  uninstalling formulae and casks from the menu panel, with popularity-sorted
  search results and a guided setup flow when Homebrew is not installed.
- The Volume Mixer can now route each app to the system default output or a
  specific speaker, display or audio device.
- The Volume Mixer now includes a global microphone picker that remembers a
  preferred input and restores it when the device reconnects.
- Dock Preview can now show window previews when hovering over open apps in the
  Dock, with a temporary peek before selecting a window.
- This update includes a one-time Dock Preview intro with a short demo and beta
  note.

### Changed
- Panel edit mode now has a clearer OK button, reset control and drag handles
  for reordering items.
- Utilities now defaults to Homebrew first, followed by Uninstaller, Clean URL
  and Cleaning Mode.

### Fixed
- App Switcher now keeps fullscreen windows available when they are on another
  Space.
- App Switcher thumbnails now try a secondary ScreenCaptureKit match for native
  fullscreen windows on another Space.
- Green-button maximization now avoids falling through to native fullscreen when
  the custom resize path cannot run.
- Quit on close now ignores stale AX windows after a real close-button request
  when WindowServer confirms there is no visible app window left.
- Quit on close now follows explicit close-button clicks in apps that do not
  always emit standard window-close callbacks.
- Settings now opens beside the menu panel instead of starting underneath it.

## [3.0.3] - 2026-06-18

### Changed
- The Shelf is easier to grab and move from the header and empty space, while
  still accepting dropped items in the empty area.
- Shelf close and clear controls now have larger hit areas, clearer spacing and
  a danger hover state for clearing items.
- The menu panel footer now uses full button hit areas and handles longer
  translations without overlapping.
- Settings now uses a shorter What's New sidebar label, and update controls live
  in About with the other app details.

### Fixed
- The custom green-button maximize option now animates window resizing instead
  of jumping instantly.
- Window-control click monitoring now avoids slow accessibility checks unless a
  click is actually on a window control, reducing stalls in other apps.

## [3.0.2] - 2026-06-18

### Fixed
- Opening Clean URL or Uninstaller from the menu panel is now more stable on
  macOS 15.

## [3.0.1] - 2026-06-18

### Fixed
- Quit on close now handles apps that keep delayed window records after the last
  standard window is closed, including Spotify and Discord.
- The app switcher no longer shows recently closed Ghostty terminal windows.
- Finder can now be selected from the app switcher even when no Finder window is
  open.
- Finder stays locked in Quit on close exceptions and cannot be quit from the app
  switcher.

## [3.0.0] - 2026-06-18

### Added
- Clean URL is now available in Utilities and Settings, with optional automatic
  cleaning for copied links.
- Panel sections can now be customized inline from the panel: the edit control
  keeps the real panel visible, shows hidden items as muted rows and lets them
  be restored from the same place.
- Utilities now includes an optional green-button window maximizer that keeps
  windows in the current Space and restores the previous size on the next click.
- The menu panel now has a Controls section next to Utilities for quickly
  turning feature-style options on or off.

### Changed
- Menu bar metrics now use a more compact layout with short labels, tighter
  values, a steadier reserved width and an automatic two-line stack when several
  metrics are enabled.
- Menu bar metric labels can now be switched between compact and classic styles
  from Monitor settings.
- Updates no longer open a What's New window for existing users. Release notes
  are available in Settings.
- The Buy Me a Coffee shortcut was removed from the menu panel and first-run
  introduction. It remains in Settings > Support.
- Monitor graphs now include a zero baseline so current levels are easier to
  read.

### Fixed
- The Uninstaller app chooser now stays inside Vorssaint instead of opening the
  system file picker, avoiding unexpected language changes.

## [2.17.3] - 2026-06-17

### Website
- Official site: [vorssaint.com](https://vorssaint.com).

### Added
- Every update now opens a What's New window with the latest release notes and a
  discreet vorssaint.com link.
- The Uninstaller is now available directly in the menu panel's Utilities
  section, with drag-and-drop and Choose app support.
- The menu panel header now includes a Buy Me a Coffee shortcut.

### Changed
- Settings and What's New windows can now be focused from the window switcher.
- The menu bar icon no longer bounces when opening the panel.
- The README now uses focused screenshots and GIFs for each feature.

### Fixed
- Quit on close now detects the last-window close more reliably for apps like
  Safari and WhatsApp.
- The post-update What's New window now opens centered on screen.

## [2.17.2] - 2026-06-17

### Fixed
- Shelf and Cut & Paste HUDs no longer use the native rectangular panel shadow,
  avoiding extra outlines on some macOS display/window configurations.

## [2.17.1] - 2026-06-17

### Fixed
- The release build now uses the macOS 26 runner so the Volume Mixer slider uses
  the same Liquid Glass effect as the Developer build on macOS 26 and later.

## [2.17.0] - 2026-06-17

### Added
- The Battery section now shows apps with significant current energy use.
- The Volume Mixer uses a compact Liquid Glass slider on macOS 26 and later,
  while older macOS versions keep the standard slider.

### Changed
- The Keep Awake status under the app name is now a clearer state indicator.
- Panel metric colors now adapt between Light Mode and Dark Mode for better
  contrast.

### Fixed
- Update notices in section navigation mode now count toward the panel height
  instead of cutting off the content.
- The Settings window now opens in a normal centered position after relaunch,
  instead of appearing under the menu panel.
- Volume Mixer sliders now track system accent color changes more reliably.
- The menu panel no longer opens with its header clipped during first-launch
  layout timing.

## [2.16.1] - 2026-06-16

### Fixed
- Memory usage now matches Activity Monitor's Memory Used total more closely.
- Network readings now ignore another local virtual interface so totals stay focused on real network traffic.

## [2.16.0] - 2026-06-16

### Added
- The menu panel now has an optional section navigation mode, with section icons
  placed below the app header and a centered List/Sections switch in the footer.
- The section navigation mode is introduced during the update flow and is enabled
  by default so existing users can try it right away.
- Shelf drops can now be kept as batches, and loose items can be added into an
  existing stack by dropping them onto it.
- Battery can now be shown as an optional menu bar metric.
- A Fan Control beta entry can be enabled in Monitor settings. Manual control
  remains disabled until Mac models are validated.

### Changed
- Cleaning Mode now lives in a dedicated Utilities section inside the panel.
- The menu panel now fades and slides when opening or closing.
- The section navigation panel now grows only as much as the active section needs,
  instead of reserving a large empty area for shorter sections.

### Fixed
- The Shelf stays visible while it contains files, instead of auto-hiding while
  the user is still collecting items.
- The app switcher now handles apps on other Spaces more reliably when focusing a
  selected window.

## [2.15.2] - 2026-06-16

### Fixed
- The menu panel now resizes smoothly as sections collapse and expand, without
  stale empty space or unnecessary scrolling.
- The Settings window now stays open when clicking outside it, and only closes
  when the user closes it intentionally.
- Clicking the Settings window now hides the menu panel only when the panel is
  overlapping it, while still allowing Settings and the panel to stay open side
  by side for live layout changes.
- App updates no longer open the language chooser or Buy Me a Coffee support
  prompt automatically.

## [2.15.1] - 2026-06-16

### Fixed
- The menu panel opens fully expanded again after updating, instead of restoring
  an old collapsed layout that made it look unexpectedly tiny.

## [2.15.0] - 2026-06-16

### Added
- **Shelf now gets out of the way.** After it appears, it fades away on its own
  after a few seconds if you are not interacting with it.
- **Shelf feels more balanced.** The panel is more square, with a comfortable
  three-column grid instead of a tight horizontal strip.

### Changed
- The menu bar icon now stays full strength while idle, turns amber while Keep
  Awake is active, and still turns blue when an update is available.

### Fixed
- Shaking a file dragged from a Dock stack now opens the Shelf, matching the
  behavior of files dragged from Finder.

## [2.14.0] - 2026-06-15

### Added
- **Now in eight languages.** The interface is available in English, Português,
  Español, Deutsch, Français, Italiano, 日本語 and 简体中文. Choose yours in
  Settings › General; a one-time chooser also appears after updating.

### Fixed
- The Battery label in the system monitor no longer wraps onto a second line.
- The menu bar panel now stays centered with even margins instead of leaving a gap
  on the right when macOS is set to always show scroll bars.

## [2.13.1] - 2026-06-15

### Fixed
- The System monitor step in the welcome tour now scrolls, so its content is never
  clipped at the bottom on shorter windows.

## [2.13.0] - 2026-06-15

### Added
- **Make the panel yours.** Collapse any section you don't use with a tap on its
  header, and drag to reorder the sections from Settings › Monitor. The panel shows
  what matters to you first, with less scrolling.

### Changed
- Cleaning Mode moved into the panel's footer, alongside Settings and Quit.

### Fixed
- **Keyboard shortcuts work in the Settings window.** Cmd+W, Cmd+M, Cmd+H and Cmd+Q,
  plus cut, copy, paste and select all in text fields, now respond as expected.
- Removed an occasional extra outline around the Shelf, and evened out the panel's
  spacing so it no longer sits closer to one edge.

## [2.12.0] - 2026-06-15

### Added
- **Support the project.** A new Support tab in Settings, and a brief one-time note
  when you update, let you back Vorssaint with a coffee if you'd like. It stays
  free, with no subscription, always.

### Fixed
- **Battery health matches macOS.** The health percentage now lines up with the
  "Maximum Capacity" shown in System Information.
- **The menu bar icon is recoverable.** macOS can hide menu bar icons when the bar
  runs out of room, common on Macs with a notch. Now reopening Vorssaint from
  Applications brings the icon back, a new "Show menu bar icon" button in Settings
  rebuilds it, and the icon remembers its position.
- Fixed the Support tab hiding the rest of the Settings sidebar.

## [2.11.0] - 2026-06-15

### Added
- **Cleaning Mode.** Locks the keyboard so you can wipe it down without typing
  anything by accident. Unlock by pressing the same key five times in a row, by
  clicking Unlock on the overlay, or just by waiting, since it releases on its own
  after a minute. Start it from the panel or the icon's menu.

### Fixed
- **Battery health now matches macOS.** The health percentage lines up with the
  "Maximum Capacity" shown in System Information.
- **Removing the menu bar icon no longer locks you out.** The icon can't be dragged
  off the bar by accident, it always comes back on launch, and reopening the app
  from Finder or Spotlight restores it and opens the panel.
- The icon's right-click menu now opens reliably even when the panel is already open.

## [2.10.0] - 2026-06-15

### Added
- **System monitor, expanded.** The panel now shows live network speed (download
  and upload) with session totals; power draw, broken into what the Mac consumes,
  what it pulls from the adapter, and the battery's flow, health, charge and cycle
  count; and history graphs for CPU, GPU, memory, network, power and battery. A
  system uptime line is included too.
- **Metrics in the menu bar.** Pin any of CPU, GPU, RAM, Network or Power next to
  the icon, updated live. Memory can show as a colored pressure dot, a percentage,
  or both. Everything is opt-in, and the text keeps a fixed width so the icon
  never shifts as the numbers change.
- **Internet speed test.** Measure download, upload and latency on demand from the
  Network block.
- **Pick exactly what you see.** Choose which blocks appear in the panel and which
  items appear inside each block, both in Settings and during setup. New options
  default to on, so nothing changes until you tune it.
- **Update notifications.** When a new version is available the menu bar icon turns
  blue and a banner offers it at the top of the panel. Automatic checks are more
  frequent and also run when you reopen the app, so updates surface on their own.

### Fixed
- Fixed two mach port leaks in the CPU and memory sampling that could slowly
  accumulate while the panel was open.

## [2.9.1] - 2026-06-14

### Changed
- The switcher's grouping option now shows **one entry per app**, collapsing all
  of an app's windows into a single entry instead of one per window. Turn it on
  for an app-level switcher rather than a window-level one.

## [2.9.0] - 2026-06-14

### Added
- **Switcher option to merge an app's tabs.** A new setting makes the window
  switcher treat the tabs of one window as a single entry, so apps like Finder
  and Terminal with many tabs no longer flood the switcher. It is off by default;
  when on, only the active tab of each tabbed window is shown.

## [2.8.1] - 2026-06-14

### Fixed
- The mixer slider no longer stays amber after a boosted app returns to 100% or
  below. It goes back to the normal color as soon as the volume is no longer
  above 100%.

## [2.8.0] - 2026-06-14

### Added
- **Volume boost in the mixer.** Each app's volume now goes up to 200%, for when a
  video or call plays too quietly. Above 100% the slider and the percentage turn
  amber so a boost is never mistaken for normal volume, and a one-tap reset button
  returns that app to 100%. At 100% the audio stays bit-perfect passthrough.

## [2.7.3] - 2026-06-14

### Fixed
- The ⌃⌥⌘K shortcut toggles "Keep awake" reliably again. When the temporary shelf
  was also enabled, its global shortcut could swallow the ⌃⌥⌘K key press, so
  nothing happened; the two shortcuts no longer interfere.

## [2.7.2] - 2026-06-14

### Fixed
- On the "Quit on last window close" onboarding illustration, the red close
  button now sits aligned with the other window buttons, instead of off in the
  corner of the window.

## [2.7.1] - 2026-06-14

### Changed
- **The brand badge now sits on a solid black background** instead of the
  previous purple-tinted one, for a cleaner, more neutral look. It affects the
  menu bar panel header, the About tab and the onboarding screens.

## [2.7.0] - 2026-06-14

### Fixed
- **Quit on last window close** no longer quits an app when you leave full screen
  with the green button. Exiting full screen briefly leaves the app without a
  window for a moment, which was being read as the last window closing; it now
  confirms the app is really window-less, after the transition settles, before
  quitting it.

### Added
- **Advanced settings page** with two clean-up tools, each behind a confirmation:
  - **Clear all permissions** resets every permission you granted Vorssaint
    (Accessibility, Screen Recording, Full Disk Access and the rest) and removes
    its login item and closed-lid rule, leaving the app in place. Good for a fresh
    start or before uninstalling.
  - **Uninstall Vorssaint completely** does all of that, removes the preferences,
    moves the app to the Trash and quits, leaving nothing behind. You can
    reinstall anytime.

## [2.6.0] - 2026-06-14

### Changed
- **Vorssaint is now signed with an Apple Developer ID and notarized.** The
  first-launch security warning is gone: downloads open normally, with nothing to
  click around. Releases are notarized and stapled automatically.

### Migration
- **You will grant permissions once on this update.** Notarization requires a
  different signing certificate, which changes the app's code identity, so macOS
  asks you to re-allow Accessibility, Screen Recording and the like a single
  time. After this update the identity is stable again (now an Apple-issued one),
  so future updates keep your permissions as before. Your settings and data are
  untouched.

## [2.5.4] - 2026-06-13

### Changed
- **Less idle background work.** The Full Disk Access check no longer runs on the
  recurring permission poll. That access cannot change while the app is running
  (only across a relaunch), so it is now checked at launch and when the app is
  reactivated instead. This removes a steady stream of denied file accesses for
  anyone who has not granted it, with no change in behavior

## [2.5.3] - 2026-06-13

### Fixed
- **The uninstaller no longer keeps asking for Full Disk Access after you grant
  it.** The app detected access by reading the TCC database, but that file does
  not exist on every macOS version, so the check always failed and the banner
  stayed even with access granted and the app reopened. It now also confirms
  access by listing a protected folder that exists (Safari, Mail, Messages and
  the like), which is reliable across versions. No need to re-grant: the banner
  clears on its own once you are on this version

## [2.5.2] - 2026-06-13

### Fixed
- **Granting Full Disk Access from the uninstaller is reliable now.** The app
  registered itself with the system and opened the settings pane in the same
  instant, so it was often missing from the list. It now reads the always-present
  TCC database (the dependable trigger) and waits for the system to record the
  request before opening the pane. The hint also explains the sure path: if the
  app is not listed, add it with the list's "+" button from Applications

## [2.5.1] - 2026-06-13

### Fixed
- **A 2.5.0 install updated from an older version could move itself to the
  Trash on first launch.** The startup cleanup compared bundle locations too
  strictly and mistook the just-updated app (still at the old path, because the
  previous updater installs in place) for a leftover copy. It now renames that
  bundle to `Vorssaint.app` through a helper that runs only after the app quits,
  always reopening the app, and the leftover cleanup only runs for a bundle that
  is provably not the one running. Recover a trashed copy by reinstalling from
  the DMG: the bundle id is unchanged, so permissions and settings return intact

## [2.5.0] - 2026-06-13

### Changed
- **The app is now "Vorssaint" everywhere the system shows it.** The app file is
  renamed to `Vorssaint.app` and its executable to `Vorssaint`, so Spotlight, the
  Applications list, Login Items, notifications, the permission panes and system
  dialogs all read "Vorssaint", with no trace of the old name
- Internal names follow suit (the audio mixer device, the closed-lid rule file,
  the diagnostics binary) and the source tree moved to `Sources/Vorssaint`

### Migration
- **Updating keeps your permissions, settings and data, with nothing to do.** The
  bundle identifier is unchanged, so every granted permission (Accessibility,
  Screen Recording, Full Disk Access, Automation), your preferences and the login
  item carry over untouched. The update installs `Vorssaint.app` and removes the
  old `Vorssaint Utils.app`; if a copy is ever left behind (for example after a
  manual install), the app moves it to the Trash on its next launch. The
  closed-lid rule file is renamed the next time that toggle is used

## [2.4.7] - 2026-06-13

### Changed
- **The switcher is window-based.** ⌘Tab now moves between windows, including
  multiple windows of the same app, and a quick flick returns to the last window
  you used. The browser-tabs entries were removed

### Fixed
- **Full Disk Access banner** no longer lingers after you grant it: the app
  re-checks when it regains focus and offers a Relaunch button (the access only
  applies to a freshly launched app)
- **Onboarding**: shortcut keys no longer overlap their description text

## [2.4.6] - 2026-06-12

### Changed
- The app is now called simply **Vorssaint** everywhere you see it (menu bar,
  About, onboarding, notifications). The bundle id, signing identity and app
  filename are unchanged, so this update keeps your granted permissions
- README rewritten around what each feature gets you, with the free, local,
  no-account stance up front

## [2.4.5] - 2026-06-12

### Fixed
- **Uninstaller**: apps the system protects (root-owned, installer-based) are
  now removed through Finder, which asks for the administrator password and
  moves them to the Trash like a drag would. The scan also hardens against
  hostile bundle ids and never lists anything outside ~/Library, /Library or
  the picked app

### Changed
- The uninstaller lives directly inside Settings: drop an app on the page, no
  separate window, no enable toggle
- The display now always stays on while a keep-awake session is active; the
  separate toggle is gone
- Cleaner wording across the app and the documentation

## [2.4.4] - 2026-06-12

Stability pass over the whole project: same behavior, fewer ways to fail.

### Fixed
- **Self-update is fail-safe**: the new version is fully copied next to the app
  before the old one is removed, so a failed download/copy can never leave you
  without an app
- **Uninstaller**: scan results landing after you picked a different app are
  discarded (files of app A can no longer be listed under app B); display names
  only strip a trailing ".app"
- **Cut & paste**: an unexpected Accessibility value can no longer crash the
  app from inside the keyboard tap, and a cut superseded by a copy elsewhere
  now dismisses its HUD instead of lingering
- **Shelf**: an image dragged from a web page is kept as an image, not as a
  link to the page

### Changed
- Periodic timers gained tolerances so macOS can coalesce wakeups (less power)
- Internal dedup: one screen-under-mouse helper and one HUD backdrop shared by
  all floating panels; CI workflows moved to the actions' Node 24 lines

## [2.4.3] - 2026-06-12

### Changed
- **Shelf**: tiles are now AppKit-backed so you can select several items (click
  to select) and drag them all out in a single drag

### Fixed
- **Shelf**: you can move the panel again: drag its top bar to reposition it,
  while grabbing a tile still drags the item
- **Shelf**: dropping item(s) somewhere now removes them from the shelf
  automatically (a cancelled drag keeps them)

## [2.4.2] - 2026-06-12

### Fixed
- **Uninstaller**: granting Full Disk Access now actually works. The app
  registers itself with the system first, so it appears (with a toggle) in the
  System Settings list instead of opening to a list it isn't in, and a short
  hint explains how to enable it

## [2.4.1] - 2026-06-12

### Fixed
- **Shelf**: dragging an item out of the shelf now works. The panel no longer
  moves with the pointer, so grabbing a tile starts an item drag instead of
  dragging the whole window
- **Shelf**: shaking the mouse while *moving a window* no longer summons the
  shelf; it appears only when something droppable (a file, image, text or link)
  is actually being dragged

## [2.4.0] - 2026-06-12

### Added
- **Cut & paste files in Finder**: ⌘X cuts the current selection and ⌘V moves it
  into the folder you're viewing, with a floating HUD showing the held items.
  Text fields keep their normal shortcuts. Opt-in
- **Quit on last window close**: when an app that had a window closes its last
  one, it quits, with a per-app exception list (Finder excepted by default).
  Opt-in
- **Complete app uninstaller**: drag an app (or pick one) to find the caches,
  preferences, logs, containers and other files it leaves behind, each with its
  size, then move the selected ones to the Trash and see the space recovered.
  Opt-in
- **Temporary shelf**: a floating area, summoned at the cursor with ⌃⌥⌘D or by
  shaking the mouse mid-drag, that holds files, images, text and links to drag
  back out into any app later; needs no permissions. Opt-in
- A visual onboarding page for each new feature; people updating from an earlier
  version see a one-time "what's new" pass to discover and configure them

### Changed
- Settings moved from a tab bar to a System-Settings-style sidebar, giving every
  feature its own page with room for examples and options

## [2.3.0] - 2026-06-12

### Added
- **Per-app volume mixer** in the panel: set the volume of each app holding an
  audio connection (CoreAudio process taps, macOS 14.4+). A live indicator marks
  apps playing now; volumes persist per app; 100% is untouched passthrough
- **Browser tabs are first-class in the switcher**: each Safari/Chrome/Edge/
  Brave/Vivaldi tab is its own entry

### Changed
- **Switcher is instant**: a browser tab now raises its window immediately
  instead of waiting on the tab-select script, and the panel only appears after
  a short delay so quick flicks switch with no UI
- **Tab-granular toggle**: the switcher tracks a most-recently-used order of
  individual items, so ⌘Tab toggles between two tabs of the same browser just
  like between two apps
- The CPU/GPU/memory breakdown consolidates helper processes under their app
  (one Safari row, not a dozen Web Content rows)

### Removed
- The quick-utilities panel section (hide desktop icons, show hidden files, turn
  off display, eject disks, empty Trash)

## [2.1.0] - 2026-06-12

### Added
- **Per-app resource breakdown**: tapping CPU, GPU or Memory in the panel's
  System section expands the top consumers of that resource. CPU and memory
  come from the process table; per-app GPU% is computed from the accelerator's
  per-process GPU-time counters, sampled as deltas
- **Browser tabs in the switcher**: every Safari/Chrome/Edge/Brave/Vivaldi tab
  appears as its own ⌘Tab entry (the active tab keeps the window thumbnail);
  selecting one focuses that exact tab. Toggleable in Settings › Switcher;
  macOS asks for Automation consent once per browser

## [2.0.2] - 2026-06-12

### Fixed
- **Permissions now survive updates.** Builds are signed with a stable
  self-signed identity (`Tools/setup-signing.sh` locally, shared certificate in
  CI), giving the bundle a constant designated requirement, so macOS keeps
  granted Accessibility and Screen Recording permissions across updates instead
  of dropping them. Falls back to ad-hoc signing on a fresh clone.

### Changed
- The installer **DMG is styled**: a window with the app icon, an arrow and the
  Applications folder for a proper drag-and-drop install.

### Docs
- README/switcher wording updated to ⌘Tab-only (the ⌥Tab option is gone).

## [2.0.1] - 2026-06-12

### Added
- **Automatic updates**: the app checks GitHub Releases (toggle in Settings ›
  General, plus a "Check for updates" menu item), and can download the new DMG
  and self-install with a single click

### Changed
- The window switcher now **always replaces ⌘Tab** (the ⌥Tab option was removed)
- Switcher selection follows a real most-recently-used app order, so a quick
  ⌘Tab→release toggles back to the previous app, matching the system switcher

### Added (switcher)
- Press **Q** while the switcher is open to quit the highlighted app

## [2.0.0] - 2026-06-12

The app was renamed from **Vorss** to **Vorssaint Utils** and prepared for
open source distribution.

### Added
- **System monitor**: CPU/GPU/battery temperatures (SMC), CPU/GPU usage and a
  traffic-light memory pressure indicator in the panel
- **Inverted mouse scrolling**: invert the mouse wheel only, trackpad untouched,
  live toggle (Accessibility)
- **Window switcher**: ⌥Tab (or ⌘Tab takeover) with real window thumbnails
  (ScreenCaptureKit), multi-window support, Spaces/Mission Control friendly
- **Onboarding** in 7 steps: language, Accessibility, Screen Recording,
  monitor tour, optional features, status verification, summary
- **Bilingual interface** (pt-BR / en-US) with live language switching
- New black hole identity: app icon and menu bar glyph with distinct
  active/inactive states and a click micro-interaction
- `--sensors` diagnostic flag (SMC dump for porting to new chips)
- `--uninstall` flag and `Tools/uninstall.sh` for a clean removal (login item,
  TCC permissions, preferences, sudoers rule, no dead entries left behind)
- CI build workflow and automated DMG releases

### Changed
- Renamed to **Vorssaint Utils** (`com.vorssaint.utils`); legacy `Vorss.app`
  is removed by `./build.sh --install`
- The System section now shows only temperatures, usage and memory pressure
- Settings reorganized into General / Energy / Mouse / Switcher / About
- Project restructured into App / Core / Services / UI / Support layers

### Removed
- Clipboard history (and its settings)
- "Sleep now" quick action

## [1.1] - 2026-06-11

Initial internal release as **Vorss**: keep-awake sessions with closed-lid
mode, battery protection, clipboard history, quick utilities and system info.
