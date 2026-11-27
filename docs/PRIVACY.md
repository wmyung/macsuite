# Privacy Policy

MacSuite runs 100% locally on your Mac.

- **Zero Telemetry & Zero Analytics**: MacSuite does not phone home, collect usage metrics, or contact external analytics servers.
- **Local Processing**: Clipboard history, OCR, screenshots, battery SMC readings, Bluetooth audio routing, and display configurations stay strictly on-device.
- **TailIME Remote Sync**: When explicitly paired by you, encrypted state packets travel exclusively over your private Tailscale `utun*` virtual network interface using Curve25519 + HMAC-SHA256 authentication. No relay server operated by MacSuite exists.
- **Credentials & Keys**: TailIME device identity keys live in your local macOS Keychain (`com.wmyung.macsuite.tailime`). MacSuite never transmits or logs private keys or passwords.
