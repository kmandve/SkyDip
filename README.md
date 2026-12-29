# SkyDip

**Say “next tab.” Get the next tab.** SkyDip is a voice and keyboard assistant for Apple silicon Macs, built on [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive). It lives in a floating bar and the menu bar. It can switch apps, search mail, follow links, edit fields across windows, drag on a canvas and update a copy of an Excel workbook. English speech recognition, common commands and file operations run on the Mac. No subscription, API key or Codex session is required.

**New in 0.5.1** · [Connect DeepSeek with one Vercel AI Gateway key](docs/SkyDip-build.md#connect-deepseek-through-vercel). Check access without sending a prompt, then review a synthetic sample. The Vercel spending limit works across restarts without entering a renewal date.

**Desktop control** · Try a sequence across named apps, review a field transfer or drag within a window. Pause and correct the next step without repeating completed work. [Changes, limits and test commands](docs/SkyDip-0.5.md) · [Measured performance and reasoning results](IMPLEMENTATION_STATUS.md)

**Reliability** · Four explicit workflows passed 30/30 trials each in disposable Mac apps. On eight unfamiliar goals with simulated screens, the local controller solved three, stopped on four and gave one wrong answer. Supervise open-ended tasks.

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
2. Type **next tab** and press Return. You can also hold **Hold to talk**, speak, then release. macOS asks for microphone access on first use. The microphone icon switches continuous listening on or off. Use an installed English speech asset, or choose **Use the Mac’s language for dictation** for a supported local language. Command phrases use English. **General → Permissions on this Mac** shows which permissions are available.
3. Press **Esc** to stop a task and listening. The paper plane menu brings the bar back. **Control–Option–Command–S** toggles the bar, **–V** toggles voice and **–P** pauses or resumes. Privacy pause clears captured context and turns control off.
4. For visual tasks, enable **Use window images for visual requests** and grant Screen Recording access. During speech and visual requests SkyDip samples the matching foreground window and reduces sampling when the image is still. Leave images off for keyboard shortcuts or named controls.
5. Leave **Direct Control** off to review new button presses, field entries and pointer clicks. To run them without a prompt in a trusted window, turn it on in **General**. Click the orange **Direct** indicator to turn it off.

Control, Direct Control, microphone, window images and cloud access start off. macOS may require quitting and reopening the app after a permission change.

## Try a task in a disposable window

Open [the offline practice page](examples/skydip/controls.html) from your checkout in a browser. Leave the browser in front and use the floating bar. Type **Fill City with Denver then click Filter then wait for Denver results** and press Return. SkyDip looks for the field, writes and checks the text, presses the button and waits for the result. This route uses no model. If the browser hides page controls, SkyDip may stop before the task finishes.

To try a real mouse click, type **click here**, move the pointer over the orange circle and press Return. Keep the pointer still while the command runs. You can also use **click at 240, 180** for a point measured from the top left of the active window in macOS points. Keep SkyDip's bar clear of the target. The circle turns green on a hit.

For a goal that needs interpretation, reset the example manually, describe the goal and click **Task**, or start with **task**. Try **Task put Denver in the city field, apply the filter and tell me which results are showing**. For a workflow spanning apps, name the handoff explicitly, as in **switch to Safari then task compare the visible offers**. The model stays in the chosen window. It shows verified steps separately from the model's answer. Use **Continue** for a paused step or type **continue task** followed by a correction. A checkpoint lasts two minutes. Esc cancels it.

## What to try

| Request | What SkyDip does |
| --- | --- |
| “Next tab”, “previous tab”, “new tab”, “find Blue Team” | Uses native browser shortcuts and checks accessible state. |
| “Scroll down twice” or “next tab then scroll down” | Executes a bounded sequence locally and stops on an unverified step. |
| “Switch to Safari then next tab then switch to Notes” | Activates the apps you named and checks each change. Keep a window ready in each app. |
| “Replace City with Valencia” | Shows the existing and proposed text. Preserves an edit that arrived during review. |
| “Copy field Title to Subject in Mail” | Reads one accessible source field, switches to the named app and previews the change to an accessible destination. Use a disposable draft. This never sends mail. |
| “Drag from 120, 180 to 340, 180” | Reviews and drags within the same window. Hover, right-click, double-click and selected keyboard shortcuts are also available. |
| “Press Refresh then wait up to 40 seconds for Ready” | Waits for an exact label. A slow result never causes a second press. |
| “Open Chrome… actually Safari” | Waits for committed speech before launching the corrected app. |
| “Mark that one” or “select the row above it” | Matches the pointer to recent visible controls and checks the target again. SkyDip can number duplicate matches. Say a number within 15 seconds. A changed set cancels the selection. |
| “Scroll down until Returns” | Uses local text recognition, stopping on a match, repeated content, loss of focus or ten scrolls. |
| “Compare these three tabs and list the prices” | Reads visible excerpts across two to five distinct tabs, checks its way back and asks for one comparison. On-device inference can overlap the return trip. Interrupted navigation can leave you on another tab. |
| “Remember selection” in two documents, then “compare selections” | Keeps up to five short excerpts in memory. “Forget selections” clears them. |
| “Type the words next tab” | Previews literal, single-line text for a supported editor. Insertion requires a click and leaves the draft unsent. |
| “Search mail from Mira about briefing” | Opens [Mail](docs/SkyDip-mail.md) with a filter. Load Apple Mail headers or select [saved example messages](examples/skydip/mail/). Read a message, check the real destination of a link or summarize up to five matching excerpts locally. |
| “Open email from Mira Chen about Project briefing then click link View agenda” | Uses visible webmail controls and a uniquely named link. Keep the inbox in front. |
| “Edit workbook” | Opens the [Excel editor](docs/SkyDip-sheets.md). Try `set A2 to Blue; highlight B2:B3 above 15` on [Sales.xlsx](examples/skydip/Sales.xlsx), preview it and save a new copy. |
| “Compare invoices” | Opens the local CSV tool. The [example files](examples/skydip/) work without desktop or microphone permissions. |

**Use Direct Control only where a mistaken click is acceptable.** A real click can trigger an immediate action. SkyDip blocks known sensitive fields, apps and action labels. A custom control or misleading label can conceal the effect. Use **fill** for empty fields. **Replace** and **copy field** always require review, even with Direct Control enabled. There is no shell tool. A failed readback can mean a change already occurred. Inspect the window before repeating an action. [Control modes, recovery and limits](docs/SkyDip-control.md)

## Test a longer task without sharing data

Open **Compare CSVs**. Choose [invoices.csv](examples/skydip/invoices.csv) and [payments.csv](examples/skydip/payments.csv), enter **2026-07-01** as the cutoff and **2026-06** as the due month, then click **Compare**. The preview should flag I-14 and I-16 as overdue and report I-18's missing date for review. Exclude I-14 and compare again. Only I-16 should remain overdue.

**Save new copy** adds status, outstanding balance and review notes, then reads back the saved bytes. Use trusted UTF-8 CSVs up to 2 MiB each. Input fields, including formulas, are preserved. Supply ISO dates and amounts in the same currency. Without a payment date, payments are treated as a snapshot through the cutoff. This tool leaves the original files unchanged.

## Where the work runs

- **Shortcuts and file operations** use native Swift and an on-demand local service. A supported command bypasses model inference. No model polls the screen at idle.
- **Reasoning** defaults to Apple Intelligence on supported Macs. Short local follow-ups can use up to eight recent question and answer pairs for three minutes. Say **clear conversation** to forget them. Local OCR works with the window image permission. System model vision requires a compatible macOS 27 SDK, system and model. If the model is unavailable, native commands continue to work.
- **Optional DeepSeek** uses a separately configured Vercel or Sail profile. Cloud inference is experimental. Review the text, including any recognized screen text, before each request. An optional crop around the pointer has its own unchecked box. Audio stays local. Providers may retain shared content.
- **Cost controls** require a dedicated free-only account with auto top-up off. The Mac app checks available credit before each attempt and limits Vercel to $4.50 over the trailing 32 days. Sail retains a separate cap per verified cycle. Published rates and available credits can change. The app cannot independently verify every billing setting. Stay local if in doubt. There is no paid fallback. [Provider setup and failure behavior](docs/SkyDip-build.md#optional-cloud-reasoning)

## Development

Use [the development record](IMPLEMENTATION_STATUS.md) for exact checks, coverage and known gaps. The [Swift app](app/Sources/SkyDip/), [native controls](app/Sources/MiniSkydiveKit/Input/) and [Python service](src/skydive_agent/skydip/) share this repository. The [contribution guide](CONTRIBUTING.md) covers the rest of the upstream tree. [Report an issue](https://github.com/kmandve/SkyDip/issues/new) with synthetic examples, macOS version and reproduction steps. Keep personal screenshots, transcripts, keys and session logs out of public reports.

## Credits and license

SkyDip is an independent fork of [MiG-NJU/MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) with a Swift adaptation of the time-aligned observation buffer in [MiniSkydive-Pro](https://github.com/chensnathan/MiniSkydive-Pro/blob/b768c6b48c7cd6a88bd8a157d6db1817a735f7cb/src/skydive_agent/audio/av_sync.py). Thanks to both projects and their contributors. See the [upstream README, credits and citations](https://github.com/MiG-NJU/MiniSkydive/blob/6b1879aba6bfd1e5c805eb148313190ae6629417/README.md).

Source is licensed under [Apache 2.0](LICENSE). Third-party assets, voices and model weights have their own terms. SkyDip is independent of OpenAI and the original maintainers.
