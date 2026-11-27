# Security Policy

## Reporting a Vulnerability

If you discover a security issue in MacSuite (including XPC helper validation, SMC battery/fan daemon safety, TailIME UDP encryption/pairing, or permission handling), please report it privately via GitHub Security Advisories on `https://github.com/wmyung/macsuite/security/advisories` rather than opening a public issue.

## Security Model Highlights

- **Privileged LaunchDaemons (`fan-control`, `battery-limit`)**: Verify caller code-signing requirements dynamically from the binary's own signature, enforce exclusive hardware locks, validate root-owned directories via `lstat`/`openat`/`renameat`, and only write whitelisted SMC keys with read-back verification.
- **TailIME Remote Sync**: Binds exclusively to Tailscale `utun*` interfaces, authenticates all remote control packets with Curve25519 + HKDF + HMAC-SHA256, and requires interactive SAS confirmation before trusting any new peer.
- **Zero Telemetry**: MacSuite makes no analytics or tracking network requests.
