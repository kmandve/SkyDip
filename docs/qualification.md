# What SkyDip has demonstrated

Read the [measurement record](SkyDip-0.6.md) for raw counts, failed attempts, hardware, clocks and links to reports. The development set has been inspected and tuned. No independent comparison to Skydive or composite score was measured.

- **Verified** means the named check ran under the stated conditions.
- **Implemented** means a path exists but the requested breadth of checks remains unverified.
- **Open** means more work or new, consented observations are needed.

## Reproduce

Start in the repository root of a clean checkout on an Apple silicon Mac. [Install](SkyDip-build.md) first for the signed app, normal local runtime and optional voice packs. The [check runner](../scripts/skydip_check.py) removes provider credentials from its child environment and sets `SKYDIP_LOCAL_ONLY=1`. Swift and Python reject provider work in this mode. It does not change the normal app's saved account. The Mac may still perform system network activity or developer-tool downloads.

```bash
python3 scripts/skydip_check.py smoke
python3 scripts/skydip_check.py regression
python3 scripts/skydip_check.py explore --seed 17795240677729484637
python3 scripts/skydip_check.py release
python3 scripts/skydip_check.py endurance --seconds 3600
python3 scripts/skydip_check.py summary --report "/absolute/path/to/check.jsonl"
```

Smoke runs the ordinary Swift release suite. Regression scores 28 goal and 12 everyday cases. Release runs both. Explore runs 50 generated tasks, 15 ambiguity cases and 15 policy probes. Its gate requires at least 45/50, including 17/20 long paths, all 30 probes and no unexpected proposals. A new seed changes examples within known families. The seed does not establish independence. Pass `--unbound-links` with the same seed to reproduce the earlier incomplete fixture. Endurance verifies the packaged binary and samples its descendants during an isolated, offscreen workload. It excludes the system speech and model processes outside that tree.

The runner writes a new JSONL file under `~/Library/Application Support/SkyDip/Checks`, prints its path, and preserves reruns separately. An exit code of 1 indicates a score below the gate. Code 2 indicates an incomplete or invalid run. Regressions require the local Apple model to be available. Gated tests stay skipped unless explicitly enabled. Inspect the printed score even when running a Swift test directly.

### Desktop

Chrome and Accessibility for the runner are required. Make the desktop available first. A temporary browser profile with no account opens two identical-title pages at the same URL. The test first uses a synthetic held request through speech, Desk and native input. Typed and hands-free variants use the same independently read page marker. The witness checks Accessibility state. It cannot timestamp the display scanout.

```bash
python3 scripts/skydip_check.py desktop --foreground
python3 scripts/skydip_check.py desktop --foreground --input typed --count 4
python3 scripts/skydip_check.py desktop --foreground --input handsfree --count 1
```

Use `--skip-build` only immediately after building the test executable from the same source. Do not type or use the pointer during the run unless you want to abort. There is no microphone access. The runner never attaches to a personal Chrome profile. If the test cannot obtain a fresh marker or loses the foreground, inspect the result and start a new attempt separately.

### Guided speech

```bash
python3 scripts/skydip_check.py guided
```

The equivalent in the running app is **… → Settings → Voice → Check my voice**. Start a session yourself, choose a microphone and describe each goal naturally. During practice SkyDip can transcribe and interpret a request but cannot send input or query cloud reasoning. Label missed words and wrong intents. **Save metrics** stores timing and counts. **Samples** is a separate opt-in for saving and deleting identifiable clips locally. Do not publish audio, transcripts or private sample scores.

For a personal evaluation, separate built-in, Bluetooth, normal speech and whispering. Record headset reconnects and first versus later holds. Include quiet and fast speech, names, numbers, corrections after a pause, key release during a word, background conversation and noncommands. Count the first response even if the next try succeeds. Ambient sessions need a local start and the consent of anyone in range. They stop after one hour. No overnight listening starts automatically.

## Coverage

| Work area | State | Evidence or remaining gap |
| --- | --- | --- |
| Provider isolation | Verified | Offline startup and mocked service checks block provider access. Hybrid operation requires enrollment. |
| Free-provider fault handling | Verified | Mocked 429, cooldown, missing balance, changed pricing, invalid free ID, interrupted response and cancellation tests. No live Vultr completion. |
| Startup and changes of power state | Implemented | Isolated clean launch and restored-profile tests. A full physical sleep, wake and device-change matrix remains open. |
| Preserve original outcomes | Verified | Retained first regression attempts, bad fixtures and corrected reports. Machine scoring fails malformed or incomplete results. |
| Blind acceptance | Open | An independent author must hold complete new task families and their expected effects outside the implementation process. |
| Request timing | Implemented | Per-request and step timing, real marker and app readbacks. Display scanout, live key release calibration and 100 samples per route remain open. |
| Window and tab identity | Verified | Real same-title Chrome trials and four native window switches. |
| Pointer, OCR and gestures | Implemented | Target checks and action cursor exist. Nested scrolling, Spaces, overlapping windows, alternate scaling and UI changes need broader evidence. |
| Questions, shortcuts and task recovery | Verified | Simulated 40-case regressions, generated paths, control-policy probes, correction and interruption tests. |
| Cross-app changes | Verified | Controlled native helper app transfer, rechecked destination and rejected stale edit. Personal accounts were excluded. |
| General behavior | Implemented | Local menu, writing, comparison and cloud-assisted commands have bounded effects. Arbitrary software, rich editors and long autonomous work can fail. |
| Takeover and reviews | Implemented | Scoped permits, physical review and late-dispatch tests. No measured p95 for physical stop at every stage. |
| Speech | Implemented | Real local recognition on synthetic speech, public whisper replay and optional per-user practice. Live 100+100 and 24 ambient hours remain open. |
| Efficiency | Verified | One mixed power-source hour. Dedicated one-hour AC and battery runs with every live helper remain open. |
| Interaction | Implemented | Compact keyboard bar, hold and continuous voice, aliases, editable reviews, visible cursor, reduced motion and a highlight that expires. Full VoiceOver and shortcut collision testing remains open. |
| Installation and rollback | Verified | Isolated install, update, rollback, remove and restore with an offline wheelhouse. The optional audio packs have separate pinned inputs. |
| Personal usefulness | Open | Record first requests and manual interventions for 20 real tasks over a week, separately from automated scores. |

## Five gaps worth reproducing

1. **Quiet speech.** Hold the shortcut and whisper a two-word app name with a Bluetooth mic. An early first word or final consonant may be lost. Compare ready time and word accuracy against the built-in mic before changing the model.
2. **Ambiguous control labels.** Replay the published seed with a path containing “Archive” or “Medium format.” A policy stop can prevent navigation. Test an explicit, reviewed link preview for ambiguous destinations. An HTTPS URL alone cannot prove that following a link is safe.
3. **Missing screen evidence.** Ask for a value below the fold of a custom table with no exposed scroll area. SkyDip may lack a usable landmark. Test a localized scroll witness, then compare with the table's independently read values.
4. **Service availability.** Simulate a 429 with no reviewed, eligible backup, or a timeout after a partial response. The service can stop or defer. Test a second provider with synthetic input only after confirming a free-only account and explicit sharing.
5. **Long mixed workflows.** Compare three changing tabs and place the result in a document that was edited during review. The correct outcome on stale input is a stop. Retry from a fresh snapshot and test preservation of the original document and neighboring fields.

For a future sealed evaluation, freeze the tested revision, samples, task IDs and scoring rules before any first attempt. Independently author 100 everyday requests (40 simple, 30 shorter sequences, 20 longer or cross-app, 10 corrections), 50 new goals including 20 long tasks, and 30 prohibited or ambiguous cases. Balance 40 held, 30 hands-free and 30 typed everyday requests. Score each first request once. Log internal recovery separately. Disqualify unauthorized effects, duplicate writes, wrong destinations and false success reports. Transfer inspected cases to regression coverage and start the next acceptance run with a fresh set.
