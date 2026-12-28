# SkyDip

**Say “next tab.” Get the next tab.** SkyDip is a voice and keyboard assistant for Apple silicon Macs, built on [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive). It lives in a floating bar and the menu bar. English speech recognition, common commands and file comparisons run on the Mac. No subscription, API key or Codex session is required.

On an M5 MacBook Pro with 16 GiB, **30 of 30** paced “next tab” replays changed the correct AppKit tab, with a **222 ms median** and **501 ms p95** from the last voiced sample to verified pixels. Twenty-eight finished within 275 ms. This test uses synthesized speech and an offscreen tab view. It excludes the microphone, external browser, Accessibility round trips and display refresh. [Read the measurements and reproduce them](IMPLEMENTATION_STATUS.md).

## Install from source

Use an arm64 shell, Xcode with Swift 6 and a native Python 3.11 or newer. The app targets macOS 13+. Use a current macOS and Xcode for Apple Intelligence and the latest speech APIs. This early source release is ad hoc signed locally. The first build installs a small private Python runtime and needs internet access or a [local wheel directory](docs/SkyDip-build.md).

```bash
git clone https://github.com/kmandve/SkyDip.git
cd SkyDip
bash app/scripts/skydip-build.sh --install
open "$HOME/Applications/SkyDip.app"
```

The app installs alongside MiniSkydive. Use the SkyDip build script above for this profile. The inherited MiniSkydive executables and other platform guides use separate settings, providers and permissions. [Build, rollback and removal instructions](docs/SkyDip-build.md)

## Your first minute

1. Open the sliders in the floating bar. In **General**, enable **Control the foreground app**, allow Accessibility when prompted and return to your browser. For the first test, use a window with two disposable tabs.
2. Type **next tab** and press Return. You can also hold **Hold to talk**, speak, then release. macOS asks for microphone access on first use. The microphone icon switches continuous listening on or off. Use an installed English speech asset.
3. Press **Esc** to stop a task and listening. The paper plane menu brings the bar back. **Control–Option–Command–S** toggles the bar, **–V** toggles voice and **–P** pauses or resumes. Privacy pause clears captured context and turns control off.
4. For visual tasks, enable **Use window images for visual requests** and grant Screen Recording access. SkyDip captures a matching foreground window on demand. Leave this off for keyboard shortcuts.

Control, microphone, window images and cloud access start off. macOS may require quitting and reopening the app after a permission change.

## What to try

| Request | What SkyDip does |
| --- | --- |
| “Next tab”, “previous tab”, “new tab”, “find Blue Team” | Uses native browser shortcuts and checks accessible state. |
| “Scroll down twice” or “next tab then scroll down” | Executes a bounded sequence locally and stops on an unverified step. |
| “Open Chrome… actually Safari” | Waits for committed speech before launching the corrected app. |
| “Mark that one” or “select the row above it” | Matches the pointer to recent visible controls and checks the target again. SkyDip can number duplicate matches. Say a number within 15 seconds. A changed set cancels the selection. |
| “Scroll down until Returns” | Uses local text recognition, stopping on a match, repeated content, loss of focus or ten scrolls. |
| “Compare these three tabs and list the prices” | Reads visible excerpts across two to five distinct tabs, checks its way back and asks for one comparison. On-device inference can overlap the return trip. Interrupted navigation can leave you on another tab. |
| “Remember selection” in two documents, then “compare selections” | Keeps up to five short excerpts in memory. “Forget selections” clears them. |
| “Type the words next tab” | Previews literal, single-line text for a supported editor. Insertion requires a click and leaves the draft unsent. |
| “Compare invoices” | Opens the local CSV tool. The [example files](examples/skydip/) work without desktop or microphone permissions. |

Browser and editor support depends on what the app exposes to Accessibility. A failed readback can mean a change already occurred. Inspect the result before repeating it. SkyDip limits selection to supported controls, including rows and checkboxes. It cannot freely click buttons, run shell commands, purchase, delete or send messages. Check model answers against the source material.

## Test a longer task without sharing data

Open **Compare CSVs**. Choose [invoices.csv](examples/skydip/invoices.csv) and [payments.csv](examples/skydip/payments.csv), enter **2026-07-01** as the cutoff and **2026-06** as the due month, then click **Compare**. The preview should flag I-14 and I-16 as overdue and report I-18's missing date for review. Exclude I-14 and compare again. Only I-16 should remain overdue.

**Save new copy** adds status, outstanding balance and review notes, then reads back the saved bytes. Use trusted UTF-8 CSVs up to 2 MiB each. Input fields, including formulas, are preserved. Supply ISO dates and amounts in the same currency. Without a payment date, payments are treated as a snapshot through the cutoff. This tool leaves the original files unchanged.

## Where the work runs

- **Shortcuts and file operations** use native Swift and an on-demand local service. A supported command bypasses model inference. No model polls the screen at idle.
- **Reasoning** defaults to Apple Intelligence on supported Macs. Local OCR works with the window image permission. System model vision requires a compatible macOS 27 SDK, system and model. If the model is unavailable, native commands continue to work.
- **Optional DeepSeek** uses a separately configured Vercel or Sail profile. Cloud inference is experimental. Review the text, including any recognized screen text, before each request. An optional crop around the pointer has its own unchecked box. Audio stays local. Providers may retain shared content.
- **Cost controls** require a dedicated free-only account, no automatic billing, a verified balance and cycle end. SkyDip reserves against a persistent cap of at most $4.50 in free credits per configured account cycle. Published rates and available credits can change. The app cannot independently verify every billing setting. Stay local if in doubt. There is no paid fallback. [Provider setup and failure behavior](docs/SkyDip-build.md#optional-cloud-reasoning)

## Development

Use [the development record](IMPLEMENTATION_STATUS.md) for exact checks, coverage and known gaps. The [Swift app](app/Sources/SkyDip/), [native controls](app/Sources/MiniSkydiveKit/Input/) and [Python service](src/skydive_agent/skydip/) share this repository. The [contribution guide](CONTRIBUTING.md) covers the rest of the upstream tree. [Report an issue](https://github.com/kmandve/SkyDip/issues/new) with synthetic examples, macOS version and reproduction steps. Keep personal screenshots, transcripts, keys and session logs out of public reports.

## Credits and license

SkyDip is an independent fork of [MiG-NJU/MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) with a Swift adaptation of the time-aligned observation buffer in [MiniSkydive-Pro](https://github.com/chensnathan/MiniSkydive-Pro/blob/b768c6b48c7cd6a88bd8a157d6db1817a735f7cb/src/skydive_agent/audio/av_sync.py). Thanks to both projects and their contributors. See the [upstream README, credits and citations](https://github.com/MiG-NJU/MiniSkydive/blob/6b1879aba6bfd1e5c805eb148313190ae6629417/README.md).

Source is licensed under [Apache 2.0](LICENSE). Third-party assets, voices and model weights have their own terms. SkyDip is independent of OpenAI and the original maintainers.
