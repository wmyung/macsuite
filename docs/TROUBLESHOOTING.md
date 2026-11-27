# Troubleshooting

## Gatekeeper warning on first launch (self-signed release)
If you downloaded a locally signed release `.dmg` onto another Mac, clear the quarantine attribute once after copying to `/Applications`:
```sh
xattr -dr com.apple.quarantine /Applications/MacSuite.app
```

## Accessibility permission stopped working after rebuild
Rebuild with `./build.sh --install` (which uses the stable `MacSuite Local Signing` certificate). If an older ad-hoc grant is stuck, reset it once:
```sh
tccutil reset Accessibility com.wmyung.macsuite
```

## Battery Charge Limit helper not active
1. Open **Settings › Energy › Battery Charge Limit** and register the background helper.
2. Approve `MacSuite` in **System Settings › General › Login Items & Extensions**.
3. Ensure no competing SMC limiter (`AlDente`, `BatFi`, `actuallymentor/battery`) is running simultaneously.

## Clean Uninstall
Use **Settings › Advanced › Uninstall** or run `./Tools/uninstall.sh` to restore normal charging/fan control, unregister LaunchDaemons, and remove preferences cleanly.
