# Build SkyDip on an Apple silicon Mac

Use an arm64 shell, Xcode with Swift 6 and a native Python 3.11 or newer. This is a local, ad hoc signed source build. It is not a notarized distribution. Use the latest Xcode and macOS for system speech and on-device vision.

From the repository root, choose one command.

```bash
# Build in the checkout, without installing the app
bash app/scripts/skydip-build.sh

# Build and install for the current user
bash app/scripts/skydip-build.sh --install
```

The first command creates `app/build/SkyDip.app`. Installation writes `~/Applications/SkyDip.app`. Quit SkyDip before replacing it. The helper uses Xcode in `/Applications` when present and honors a shell-local `DEVELOPER_DIR`. To select a specific interpreter, set `SKYDIP_PYTHON` to its absolute path on the first build.

Both modes create a private Python environment at `~/Library/Application Support/SkyDip/Runtime` on first use. The helper installs `httpx[http2]` and `websockets` with their dependencies from wheels. Set `SKYDIP_WHEELHOUSE` to a local directory of compatible wheels to install offline. Existing healthy environments are reused. The service loads only SkyDip modules from the bundle. Leave the base Python installation in place.

The build checks the executable architecture, service imports, app identity and local signature. It does not launch the app, change macOS permissions, read cloud credentials or alter MiniSkydive registration. Run `open "$HOME/Applications/SkyDip.app"` after installation. macOS may ask again for permissions when an ad hoc signed build changes.

## Restore or remove

```bash
# Swap the installed app with its most recent local backup
bash app/scripts/skydip-build.sh --rollback

# Move the installed app to the backup slot
bash app/scripts/skydip-build.sh --remove
```

There is one backup slot at `~/Applications/.SkyDip.previous`. An update or removal replaces the prior backup. After removal, `--rollback` restores the removed app. The helper refuses unrelated items, symbolic links and damaged signatures. Move an unexpected item aside after reviewing it.

To uninstall permanently, move the app, its hidden backup and the dedicated `Runtime` directory to the Trash in Finder. The scripts preserve preferences, Keychain entries and credit accounting. Keep the ledger for any unresolved charges. No administrator privileges or Gatekeeper changes are needed.
