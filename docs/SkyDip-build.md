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

## Optional cloud reasoning

Local mode needs no API key. The two cloud profiles are experimental and disabled at launch. The Mac app can use DeepSeek V4.1 Flash 1214 through Vercel AI Gateway or Sail for a decision. Each request uses a single route. A failure returns control to you.

1. Start with a dedicated account. [Sail Starter](https://docs.sailresearch.com/pricing) lists $5 per month in free credit when a payment method is attached. If you accept that requirement, use the [Sail dashboard](https://app.sailresearch.com/) to create a key as described in the [quickstart](https://docs.sailresearch.com/quickstart). [Vercel AI Gateway](https://vercel.com/docs/ai-gateway/pricing) limits free credit to eligible models. Verify eligibility for the exact model before choosing that route. With either provider, confirm that paid usage cannot start, auto-reload is off and there are no purchased credits, additional fees or upstream provider keys. The APIs cannot verify all of this. If you cannot confirm the conditions, keep **On this Mac** selected.
2. Open **Settings → Reasoning**. Choose the provider and enter a stable account ID, free credit balance in USD and the exact cycle end within 32 days. Use the same ID and expiry for the entire cycle. The accepted starting allocation is greater than zero and at most $5. SkyDip limits the cycle to the lesser of your declared balance and $4.50. Do not use the same account from multiple devices or other tools.
3. Enter a key for that provider or use its saved Keychain entry. Keys stay in process memory unless you click **Save to Keychain**. Use **Remove key** with the matching provider and account to delete a saved key. Reconfirm the free-account conditions after changing credentials or limits. For Sail, verify the displayed Starter ASAP rates independently.
4. Choose **Test with sample** and inspect the fixed Blue vs Green question in the floating bar. A click on **Share once** spends some free credit. This check uses the normal account limits and excludes your screen, files, conversations and audio. A correct answer verifies this one request. It does not verify future prices or the provider's billing settings. Never put a key in a chat, issue or repository.
5. Review the exact request when prompted. Screen labels, document excerpts and OCR can include personal information. A preview crop is sent only if you select it for this request. A selection or tab comparison sends excerpts as text. If the preview contains anything sensitive, cancel and return to local mode.
6. Cloud status reports confirmed, estimated, pending and remaining credit. A temporary failure can cause one bounded retry with another reservation. The app refuses requests when it cannot confirm enough credit. A cancelled or interrupted request may still have reached the provider, so its reservation can remain pending. Never delete the ledger to bypass a limit.

The Vercel route checks model eligibility, balance, Particle endpoint metadata and the returned provider. The Sail route checks availability and balance, with rates verified by the user. Use the [provider tests](../tests/test_skydip_providers.py) to review exact assumptions. Vultr is confined to the synthetic benchmark. No live account has qualified a default cloud route in this release.

## Local data and troubleshooting

- The helper starts on demand on an ephemeral IPv4 loopback port. A private launch pipe delivers a random secret scoped to that helper process. It accepts CSV comparison, workbook inspection and preview, saved message parsing, and opted-in model requests. It receives no desktop controls. It normally exits after 90 seconds idle or on cancellation.
- The [Mail tab](SkyDip-mail.md) uses Automation permission for Apple Mail only when you request access. Saved messages and the synthetic exercises need no mailbox account. The Mail tab uses only the local model.
- The app keeps user-defined bundle exclusions in its own preferences. Cloud accounting lives in `~/Library/Application Support/SkyDip/usage.sqlite3`. This can include provider generation IDs, account hashes, dates and amounts. It excludes prompts, audio, images and keys.
- Privacy pause clears the active task, local conversation, images, selections and file previews, and disables Direct Control. It cannot undo input already issued, retract an upload or delete an exported file. Hide and mute have different effects. Use privacy pause before opening sensitive content.
- Use `"$HOME/Applications/SkyDip.app/Contents/MacOS/SkyDip" --permissions` to check the calling process without a prompt. Permissions may differ when launched from Finder. If a microphone or screen prompt was declined, use System Settings → Privacy & Security. Restart the app after changing permissions.
- An unavailable model or an incomplete reply stops the decision. Try a shorter selection, use the whole-command shortcuts or enable a supported system model. If a browser exposes no selected tab, document or scrollbar through Accessibility, the action can be unverified. Inspect the window before retrying.
