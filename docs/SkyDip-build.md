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

### Install the exact local build you checked

If you have already built and tested `app/build/SkyDip.app`, keep the SHA-256 of its signed executable when you test it. Use that recorded value to install it without running the compiler or signing again. This avoids accidentally switching to a new binary after validation. The command checks the digest and signatures on the source and its staged copy before swapping the installed app.

```bash
# Run on your Mac after a local build
app=app/build/SkyDip.app
exe="$app/Contents/MacOS/SkyDip"
tested=$(shasum -a 256 "$exe" | cut -d ' ' -f1)
codesign --verify --deep --strict "$app" &&
  SKYDIP_LOCAL_ONLY=1 "$exe" --self-test &&
  SKYDIP_LOCAL_ONLY=1 "$exe" --startup-test &&
  bash app/scripts/skydip-build.sh --install-verified "$tested"
```

Quit SkyDip before installing. A digest obtained from an unfamiliar download does not establish its source. This workflow is for a build you compiled yourself.

## Prepare an offline reinstall

For a fresh runtime the installer checks every wheel against [version and SHA-256 pins](../app/scripts/skydip-runtime.txt). Existing working runtimes stay in place during an upgrade. Use the same native Python version and Apple silicon architecture to fill the cache and install it. Pick a private, empty folder outside the repository.

```bash
export SKYDIP_PYTHON="$(command -v python3)"
export SKYDIP_WHEELHOUSE="$HOME/Library/Caches/SkyDip/arm64"
mkdir -p "$SKYDIP_WHEELHOUSE"
"$SKYDIP_PYTHON" -I -m pip --isolated download --require-hashes --only-binary=:all: \
  -d "$SKYDIP_WHEELHOUSE" -r app/scripts/skydip-runtime.txt
# Optional, includes the 482 MB speech model archive
"$SKYDIP_PYTHON" -I -B scripts/skydip_voice.py --cache "$SKYDIP_WHEELHOUSE"

# With the same variables set later, including while offline
bash app/scripts/skydip-build.sh --install
"$SKYDIP_PYTHON" -I -B scripts/skydip_voice.py --install --wheelhouse "$SKYDIP_WHEELHOUSE"
```

The source checkout, Xcode and system language assets are separate prerequisites. With `SKYDIP_WHEELHOUSE` set, the installers disable the Python index and pip cache. An absent speech archive fails before extraction. Use `--archive` with an explicit file path if the verified archive has another name. A broken pack is never marked ready. Quit SkyDip, move an incomplete `Voice` directory aside and rerun the installer. To reclaim download space, remove the cache you created after installation.

## Restore or remove

```bash
# Swap the installed app with its most recent local backup
bash app/scripts/skydip-build.sh --rollback

# Move the installed app to the backup slot
bash app/scripts/skydip-build.sh --remove
```

There is one backup slot at `~/Applications/.SkyDip.previous`. An update or removal replaces the prior backup. After removal, `--rollback` restores the removed app. The helper refuses unrelated items, symbolic links and damaged signatures. Move an unexpected item aside after reviewing it.

To uninstall permanently, move the app, its hidden backup and the dedicated `Runtime` directory and any optional `Voice` and `Quiet` directories to the Trash in Finder. The scripts preserve preferences, Keychain entries and credit accounting. Keep the ledger for any unresolved charges. No administrator privileges or Gatekeeper changes are needed.

## Voice and quiet rooms

In **… → Settings → Voice → Input**, select the built-in microphone if you want to keep listening through headphones. Leave **System default** selected to follow the Mac. A chosen microphone has to be available. If you disconnect it, reconnect it or switch to System default.

For hands-free use, click the mic once and wait for **Listening**. Pause between instructions. Click the mic again to mute. Hands-free uses Apple speech with an optional lightweight check. It does not require a wake phrase and can pick up voices in the room. Muting and privacy pause stop capture.

For very soft speech, enable **Whisper mode** from the bar’s **…** menu. Hold **⌃ ⌥ ⌘ Space**, wait for the waveform, speak, then release after the final sound. SkyDip waits briefly for audio still in transit and discards samples beyond key release. The app sends a clear request straight through the normal control and safety checks. If you see two conflicting versions, hold the shortcut again and repeat your intended request. Alternatively click a reading or use **⌥1** or **⌥2** while the bar has focus, edit the text and press Return. If the second opinion is unavailable or a hold lasts over eight seconds, Apple recognition handles the request. When Apple and Qwen hear the same direction but disagree over a tab, app or window, SkyDip can consult the installed Parakeet pack for up to 900 ms using the existing short audio buffer. This requires the local verifier to be enabled and available. Only the two original navigation requests are eligible. A conflicting name, amount or draft still needs clarification. **Names and spellings** accepts short comma-separated hints. A hint never grants permission.

Use **Check my voice** for a silent practice session. **Hold to talk** and **Hands-free** let you rate what you heard and save numeric results. **Ambient** counts possible commands for up to an hour with execution disabled. **Samples** is a separate, optional recorder for troubleshooting. It saves identifiable prompts and speech only after you click **Save samples**. These files stay in `~/Library/Application Support/SkyDip/VoiceSamples`. Use **Delete recordings** in the same view to remove them. Never attach those files to an issue.

## Optional English voice pack

Apple's built-in speech recognition works by itself. To add a local verifier for short, ambiguous English commands, quit the app after your first installation and run this from the repository root.

```bash
"$HOME/Library/Application Support/SkyDip/Runtime/bin/python" -I -B scripts/skydip_voice.py --install
open "$HOME/Applications/SkyDip.app"
```

The installer uses a checksum-pinned 482 MB [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models) conversion of [NVIDIA Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)). It checks the archive, model components and Python wheels, then runs a load check. Apple silicon wheels are pinned for CPython 3.11–3.15. Allow room for the download, extracted model and isolated environment. The finished pack used about 761 MiB on our test Mac.

Use **Settings → Voice → Double-check similar sounds with Parakeet** to enable or disable it when muted. A separate local process checks short audio snippets in memory. It exits 15 seconds after muting, or immediately on privacy pause. To remove it, quit SkyDip and move only `~/Library/Application Support/SkyDip/Voice` to the Trash.

## Optional Qwen check for whispers

On Apple silicon, this heavier second opinion can use names and local vocabulary during short holds. It has no network client at runtime. Installation downloads approximately 1.88 GB, verifies pinned source and weights, builds the CPU decoder with Accelerate and signs it locally. The private folder is `~/Library/Application Support/SkyDip/Quiet`. A warm decoder used about 2.8 GB peak resident memory in the reference run. Normal commands can keep using Apple with Parakeet. The larger worker is used only for held comparisons, retires after 15 seconds of idle time, and unloads on privacy pause. Under memory pressure SkyDip can fall back to the lighter check or ask you to read the transcript.

```bash
python="$HOME/Library/Application Support/SkyDip/Runtime/bin/python"
"$python" -I -B scripts/skydip_quiet.py --install
```

Quit and reopen SkyDip. In **Settings → Voice** you can disable Qwen independently. To uninstall it, quit SkyDip and move just the `Quiet` folder to the Trash. For an offline reinstall, use a new cache directory and keep the same checkout.

```bash
cache="$HOME/Downloads/SkyDipQuietPack"
"$python" -I -B scripts/skydip_quiet.py --cache "$cache"
"$python" -I -B scripts/skydip_quiet.py --install --source "$cache/source" --model "$cache/model"
```

The optional [Qwen model](https://huggingface.co/Qwen/Qwen3-ASR-0.6B/tree/5eb144179a02acc5e5ba31e748d22b0cf3e303b0) uses Apache 2.0. [qwen-asr](https://github.com/antirez/qwen-asr/tree/924694251d9e0f18e5d86bbd06aa3ab5f870002d) uses MIT. Both licenses are installed alongside the worker.

## Optional cloud reasoning

Choose **On this Mac** for local work. The other choices use DeepSeek V4.1 Flash. The provider can see everything you agree to share. Use a dedicated free account with billing, automatic purchases, provider keys and paid extras disabled. Eligibility can change. A local cap cannot establish what a provider will bill on a differently configured account.

### Connect Sail

1. Check [Starter access and prices](https://docs.sailresearch.com/pricing) and [rate limits](https://docs.sailresearch.com/rate-limits) in your [Sail account](https://app.sailresearch.com/). Use a key with permission to read model and [usage metadata](https://docs.sailresearch.com/usage-endpoints).
2. Open **Settings → Reasoning → Sail**. Use **Paste** or Command-V in the secure field. Click **Check access**. SkyDip looks up the account from the key and checks model availability, rates and promotional balance. This step sends no prompt or screen data. There is no account ID, balance or renewal date to enter.
3. If the free-only conditions are true, enable the free-credit switch. Select **Save to Keychain** to reconnect on launch. To use a previously saved entry, leave the field blank and choose **Use saved key**. Select **Change key** to start over. **Remove saved key** removes this app’s entry. Revoke the key in the dashboard to invalidate it elsewhere.
4. Optionally choose **Test with sample**, review the fixed question, then choose **Share once**. This uses a small amount of credit. The expected choice is Green. **Check access** and this sample serve different purposes.

SkyDip checks the pinned model and rates again on use and limits Sail to $4.50 in promotional usage over the trailing 32 days on this Mac, subject to remaining balance. A positive balance must be marked promotional. An expired key, changed rate, missing balance or missing permission stops the cloud request. Keep **Use the on-device model if the service is unavailable** on for local fallback during rate limits. A Mac without a usable system model may need to wait.

### Other routes

- **Vultr Free** uses the [free Flash model](https://api.vultrinference.com/docs/models/deepseek-v4.1-flash-1214%3Afree) for text only. Use a Vultr Serverless Inference key under **Reasoning → Vultr**. Before each inference, SkyDip requires the catalog to list that exact `deepseek-v4.1-flash-1214:free` ID, zero for every advertised price and no funding requirement. A second check of the outgoing bytes rejects all other names, URLs and fallback fields. A missing or renamed free ID stops the request. SkyDip cannot control a provider's billing system or activity from other clients. Read [data retention](https://api.vultrinference.com/docs/concepts/data-retention) before sharing. The catalog and simulated responses have been checked. An authenticated model response is still unverified.
- **Vercel AI Gateway** uses an eligible [free team](https://vercel.com/docs/ai-gateway/pricing) and a [gateway key](https://vercel.com/docs/ai-gateway/getting-started) beginning with `vck_`. Avoid Token Pass, paid credits, provider keys and automatic top-ups. Confirm current terms and any payment-method requirement on Vercel. If the team reports no credit, switch to Sail or **On this Mac**. A separate local $4.50 rolling limit applies. The API cannot certify every billing setting.
- In **Reasoning**, you can opt in to a saved text backup. Review shows the eligible recipients. Only a rate limit before generation begins, or an active cooldown, can move the request to a reviewed backup. An image stays with the primary. A timeout, an interrupted stream or a cancellation does not resend your prompt to a new provider. Free services can still run out or become unavailable.

### What the review covers

For a single question **Share once** sends the displayed text. For a task, **Share for this task** can cover later observations from that same window, including content newly visible after navigation. Turn off **Review once per task in the same window** to inspect each request. Changes of app or window end the previous grant. Screenshots require a separate opt-in in Reasoning and an image choice at review. Review text carefully even when images are off. It can include recognized text, controls, previous observations or selections. Audio stays local.

An interrupted request can still consume credit. The local usage database reserves a conservative amount before dispatch and keeps unresolved amounts reserved. Restarting or using another key does not reset the app’s rolling cap. A shared provider account can spend credits elsewhere.

## Local data and troubleshooting

- The helper starts on demand on an ephemeral IPv4 loopback port. A private launch pipe delivers a random secret scoped to that helper process. It accepts CSV comparison, workbook inspection and preview, saved message parsing, and opted-in model requests. It receives no desktop controls. It normally exits after 90 seconds idle or on cancellation.
- The [Mail tab](SkyDip-mail.md) uses Automation permission for Apple Mail only when you request access. Saved messages and the synthetic exercises need no mailbox account. The Mail tab uses only the local model.
- The app keeps user-defined bundle exclusions in its own preferences. Cloud accounting lives in `~/Library/Application Support/SkyDip/usage.sqlite3`. This can include provider generation IDs, account hashes, dates and amounts. It excludes prompts, audio, images and keys.
- Privacy pause clears the active task, local conversation, images, selections and file previews, and disables Direct Control. It cannot undo input already issued, retract an upload or delete an exported file. Hide and mute have different effects. Use privacy pause before opening sensitive content.
- Use `"$HOME/Applications/SkyDip.app/Contents/MacOS/SkyDip" --permissions` to check the calling process without a prompt. Permissions may differ when launched from Finder. If a microphone or screen prompt was declined, use System Settings → Privacy & Security. Restart the app after changing permissions.
- An unavailable model or an incomplete reply stops the decision. Try a shorter selection, use the whole-command shortcuts or enable a supported system model. If a browser exposes no selected tab, document or scrollbar through Accessibility, the action can be unverified. Inspect the window before retrying.
