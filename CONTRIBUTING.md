# Contributing to MacSuite

Contributions are welcome under the **GPL-3.0-or-later** license.

## Development Workflow

1. Build and run automated tests locally on Apple Silicon (macOS 14+):
   ```sh
   ./build.sh --test
   ```
2. Build an isolated developer app (`com.wmyung.macsuite.dev`):
   ```sh
   ./build.sh --dev --install
   ```
3. Run targeted test suites while iterating:
   ```sh
   ./build.sh --test-suite=battery-limit --test-suite=menubar-organizer --test-suite=tailime --test-suite=display-mode --test-suite=bluetooth-audio --test-suite=tailscale-quick
   ```

## Guidelines

- Keep all new files licensed under `SPDX-License-Identifier: GPL-3.0-or-later`.
- Preserve existing upstream copyright notices on derived files and document modifications clearly.
- Never commit secrets, certificates, private keys, tokens, or personal data.
- Ensure every new module is gated cleanly behind `FeatureCatalog` so unused features consume zero resources.
