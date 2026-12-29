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

SkyDip starts in **On this Mac**. Speech, shortcuts, the Mail tab and local file tools stay local. Choose Vercel for reasoning, including Task decisions and comparisons. The floating bar previews each cloud request. Review any recognized text, selections and control labels carefully. A pointer crop is optional where offered. Cancel to keep that request on the Mac. Providers may retain shared content.

### Connect DeepSeek through Vercel

1. **Choose a free-tier team.** [Vercel AI Gateway](https://vercel.com/docs/ai-gateway/getting-started) requires a valid payment method for free credits. The [free allowance](https://vercel.com/docs/ai-gateway/pricing) is $5 per month for eligible models, including [DeepSeek V4.1 Flash 1214](https://vercel.com/ai-gateway/models/deepseek/deepseek-v4.1-flash-1214) at the time of testing. Each request consumes credit. Purchasing credits ends the monthly free allowance for that team. Keep auto top-up off and skip purchases, Token Pass, paid add-ons and upstream provider keys. Use a dedicated team. Stay local if you cannot confirm these conditions.
2. **Create an AI Gateway key.** Go to [AI Gateway → API Keys](https://vercel.com/d?title=AI+Gateway+API+Keys&to=%2F%5Bteam%5D%2F~%2Fai-gateway%2Fapi-keys). Select **Create API Key**, name it **SkyDip**, and start with a **$1 monthly budget**. Copy the key when it appears. A [key budget](https://vercel.com/docs/ai-gateway/observability-and-spend/budgets) is a spending limit. A request can finish above that limit. You need no Vercel deployment, project, separate DeepSeek account or developer token.
3. **Check the key.** In SkyDip, open **Settings → Reasoning → Vercel**. Paste the key beginning with `vck_` into the secure field and click **Check access**. This contacts Vercel for metadata only. It checks account access, model eligibility, available balance, the Particle route and its rates. It sends no model prompt, image, audio or conversation. No balance or renewal date entry is needed. The [credits API](https://vercel.com/docs/ai-gateway/sdks-and-apis/rest-api) cannot certify that the balance is entirely free.
4. **Test a real request.** After checking your team settings, tick the free-only confirmation and choose **Test with sample**. Read the fixed Blue vs Green question in the floating bar and click **Share once**. Expect **Vercel answered Green. Sample passed.** This spends a small amount of credit. A successful sample verifies one request. It does not guarantee future prices, free-tier access or task accuracy.
5. **Optionally save the key.** Choose **Save to Keychain** to keep it on this Mac. Otherwise it stays in memory for the session. On subsequent launches, select **Vercel → Check saved key** and reconfirm the free-only settings. **Change key** clears the current access check. **Remove saved key** deletes this app's saved entry. Revoke the key in Vercel to invalidate it everywhere. Never share it in chat, a screenshot or a repository.

**If setup stops**

- **Zero balance on a new team** · Vercel says the free credit starts with the first request. Confirm the team and payment method. Only if Vercel shows free-tier access for this exact model, try a short synthetic prompt in the [model playground](https://vercel.com/ai-gateway/models/deepseek/deepseek-v4.1-flash-1214) and check again. A playground request is separate from SkyDip's key budget. Stop if the site asks you to buy credits.
- **Rejected key or unavailable model** · Check the team, key expiration, budget and eligibility. A rate limit may need a minute to clear. A changed route price requires review before SkyDip will use it. No paid provider switch is automatic.
- **Lower local limit** · SkyDip caps Vercel use on this Mac at $4.50 over the trailing 32 days and checks available credit before every attempt. Rotating keys and restarting do not refresh this limit. The displayed balance at setup is a snapshot. Vercel's key budget can stop requests sooner.
- **Pending amounts** · A cancelled or interrupted attempt can still consume credit. SkyDip reserves a conservative upper bound for each attempt, including at most one retry for a transient error. Unresolved amounts stay reserved. Keep the usage ledger intact. The [provider checks](../tests/test_skydip_providers.py) and [ledger tests](../tests/test_skydip_vercel_ledger.py) use simulated responses.

### Existing Sail profile

The optional Sail route is separate. Verify [Starter eligibility and rates](https://docs.sailresearch.com/pricing) before using the [Sail dashboard](https://app.sailresearch.com/). Choose **Settings → Reasoning → Sail** and enter the dedicated account ID, key, verified free USD balance up to $5 and the exact cycle end within 32 days. Keep the same ID and expiry throughout the cycle. Confirm the free-only conditions and displayed Starter ASAP rates. The cycle limit is the lesser of the declared balance and $4.50. Review the sample before sharing. Vultr remains confined to the synthetic benchmark.

## Local data and troubleshooting

- The helper starts on demand on an ephemeral IPv4 loopback port. A private launch pipe delivers a random secret scoped to that helper process. It accepts CSV comparison, workbook inspection and preview, saved message parsing, and opted-in model requests. It receives no desktop controls. It normally exits after 90 seconds idle or on cancellation.
- The [Mail tab](SkyDip-mail.md) uses Automation permission for Apple Mail only when you request access. Saved messages and the synthetic exercises need no mailbox account. The Mail tab uses only the local model.
- The app keeps user-defined bundle exclusions in its own preferences. Cloud accounting lives in `~/Library/Application Support/SkyDip/usage.sqlite3`. This can include provider generation IDs, account hashes, dates and amounts. It excludes prompts, audio, images and keys.
- Privacy pause clears the active task, local conversation, images, selections and file previews, and disables Direct Control. It cannot undo input already issued, retract an upload or delete an exported file. Hide and mute have different effects. Use privacy pause before opening sensitive content.
- Use `"$HOME/Applications/SkyDip.app/Contents/MacOS/SkyDip" --permissions` to check the calling process without a prompt. Permissions may differ when launched from Finder. If a microphone or screen prompt was declined, use System Settings → Privacy & Security. Restart the app after changing permissions.
- An unavailable model or an incomplete reply stops the decision. Try a shorter selection, use the whole-command shortcuts or enable a supported system model. If a browser exposes no selected tab, document or scrollbar through Accessibility, the action can be unverified. Inspect the window before retrying.
