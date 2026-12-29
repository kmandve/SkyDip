# SkyDip 0.6 measurement record

Test machine on 29 December 2026 • Apple M5, 16 GiB, macOS 27.3.1, Swift 6.4.4, arm64 release builds. The machine reported a base M5. Performance on an M5 Pro may differ.

**How to read these numbers.** Separate clocks measure speech recognition, application control, and model-driven tasks. A number in one section does not include the others. Only public and artificial inputs are reported here. Personal speech checks stay private. The tests used disposable windows and synthetic mail. There was no head-to-head run against another product. A perfect score on a repeated fixture cannot establish general desktop reliability.

## Voice

[Speech matrix](../app/Tests/MiniSkydiveTests/SkyDipVoiceMatrix.swift) synthesizes each phrase with the Mac’s `say` utility. It plays audio buffers through the production converter, speech recognizer, endpoint and optional verifier in real time. The timer begins at the last above-threshold audio sample. Push-to-talk models a release at that boundary. It excludes speech duration, the time a person takes to release a key, microphone startup and desktop action time. This matrix excludes the microphone and room acoustics.

At 184 words per minute, Samantha, Daniel, Karen, Rishi and Tessa each spoke 18 command cases and 8 negative cases. Exact text counts normalized transcripts. Intent checks the actual command, plan, profile match, rejection or absence of a direct command as appropriate. The test checks routing without executing the commands on a desktop. A negative result here covers the deterministic parser, not every subsequent agent decision.

| Mode with Apple and Parakeet | Exact text | Correct intent | Positive commands | Negative cases | Final transcript median / p95 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Hold to talk · `347e2e3` | 120/130 | 129/130 | 89/90 | 40/40 | 69.5 / 149 ms |
| Hands-free · `f0c8fea` | 120/130 | 128/130 | 88/90 | 40/40 | 475.5 / 497 ms |

Each trial produced one final transcript. Looking only at commands, hold to talk took 68 / 122 ms and hands-free took 369 / 497 ms. Both modes recognized all 20 app-opening or switching cases, 10 close cases, 10 profile cases and 10 compound cases. Tab commands accounted for the misses, scoring 19/20 held and 18/20 hands-free. Some voices rendered “next tab” as “next time.” SkyDip can offer a correction that requires selection. It should never assume that a mention of time is a request to switch tabs.

At 211 words per minute, three more synthetic voices (Moira, Aman and Tara) reached 77/78 held (`f69b7e1`, 67.5 / 135 ms) and 76/78 hands-free (`333cb48`, 472.5 / 494 ms). There were no mistaken commands among the 24 negatives in either run. After changing repeated-verb handling, a Tara-only rerun at `f0c8fea` reached 25/26. A literal dictation still confused “words” with “woods.”

**Resource cost.** The optional local English verifier used about 761 MiB installed, initially loaded in about 857 ms and peaked at about 1.06 GiB in an isolated run. Individual sampled checks took 62–108 ms. Its process can stay warm during a conversation. It unloads on privacy pause or after 15 seconds muted.

## Low-volume English speech

The public [Whispered Sentences](https://huggingface.co/datasets/Hebrish/Whispered-Sentences) dataset by Daniel Rosehill (CC BY 4.0) contains one speaker. [Preparation](../scripts/skydip_whispers.py) selects clips deterministically. [Replay](../app/Tests/MiniSkydiveTests/SkyDipWhisperTests.swift) uses 20 ms samples in real time. Each comparison uses the same input for both engines. WER counts insertions, deletions and substitutions over normalized reference words. The final column measures the whole pair after simulated release. A transcript with no word errors can still differ in punctuation.

| Input and revision | Apple errors / words | Second recognizer errors / words | Exact utterances, Apple / second | Pair p50 / p95 |
| --- | ---: | ---: | ---: | ---: |
| Development, `208f074` | 40/300 | Parakeet 18/300 | 11/24 · 13/24 | 199 / 269 ms |
| Preserved PCM, `1063323` | 40/300 | Parakeet 15/300 | 11/24 · 15/24 | 202 / 253 ms |
| Reserved clips, `6807bc7` | 84/856 | Parakeet 43/856 | 28/72 · 51/72 | 196 / 238 ms |
| Development, `8d9b70b` | 40/300 | Qwen 50/300 | 11/24 · 15/24 | 652 / 2,241 ms |
| Reused fixed vocabulary state, `39ae9be` | 40/300 | Qwen 8/300 | 11/24 · 18/24 | 581 / 739 ms |

The first Qwen run lost three second opinions. Missing transcripts count as a full deletion and now fail completeness. The next run lost none. Qwen’s first pair took 1,248 ms in that run. On 72 previously used clips a separate Qwen decoder-only comparison without a vocabulary had 45 errors in 856 words and 53/72 exact transcripts. That retest had access to familiar data. These samples give no estimate of the owner’s live accuracy or the fraction of actions a hands-free session will execute correctly.

**Quiet speech changes.** A matched decoder-only check at `d2220b3` added 160 ms of digital silence before a short hold and 120 ms after it. This provides context without extending microphone capture or adding a wait after release. On the 24 public development clips, errors went from 8 to 6 in 300 words and exact readings rose from 18 to 19. On 72 reused clips with the desktop vocabulary, both conditions returned 44 errors in 856 words and 53 exact readings. They are regression measurements. The integrated path at `b5156c4` includes the padding and still discards samples past key-up.

## Real browser readback

At `fdc3524`, a disposable Chrome profile contained two tabs with the same title and URL, each with a different visible marker. A witness outside the command path checked the selected page via Accessibility. The numbers include the wait for independent state readback. They exclude microphone setup, visible pixel refresh and browser launch.

| Input | First attempts verified | p50 / p95 to marker | Max | Reviews / model turns / retries |
| --- | ---: | ---: | ---: | ---: |
| Typed from submission | 4/4 | 49.04 / 71.41 ms | 71.41 ms | 0 / 0 / 0 |
| Held, from final synthetic voiced sample | 2/2 | 166.27 / 214.65 ms | 214.65 ms | 0 / 0 / 0 |
| Hands-free, from final synthetic voiced sample | 1/1 | 313.87 / 313.87 ms | 313.87 ms | 0 / 0 / 0 |

No wrong markers or timeouts occurred in those seven trials. These sample sizes cannot support a route-level p95 claim. A subsequent profile-picker attempt ended in takeover despite a matching saved profile. It is recorded as incomplete.

The [same production witness](../app/Tests/MiniSkydiveTests/SkyDipSameTitleTests.swift) ran again at `4e7332a`. It again verified 7/7 without models, reviews or failures. Below are all individual readbacks, measured in milliseconds from submission for typed input and from the last voiced sample for speech replay.

| Input | Individual readbacks | Marker p50 / p95 | App receipt p50 / p95 |
| --- | --- | ---: | ---: |
| Typed | 89.067, 53.715, 43.011, 45.611 | 49.663 / 89.067 | 47.896 / 79.704 |
| Held | 263.178, 95.725 | 179.452 / 263.178 | 174.375 / 256.370 |
| Hands-free | 267.982 | 267.982 / 267.982 | 263.550 / 263.550 |

In the same session, [native transfer](../app/Tests/MiniSkydiveTests/SkyDipAXTransferTests.swift) verified 4/4 switches across and within disposable Mac apps including the trips back. All four took 96.7 ms together. The entire test, including setup, took 1.722 s. It checked an approved write, rejected a stale destination, and verified the source. Approval was simulated by the test. macOS logged two sandbox diagnostics about test helper files. Both helper processes ran and all readbacks passed.

## Multi-step questions and control

The [evaluation harness](../app/Sources/SkyDip/SyntheticEvaluation.swift) provides fabricated windows, screen text and controls. The planner and local or hosted model run for real. The harness checks every proposed effect against the required sequence and advances the observation only for a match. It separately checks the final answer or required clarification. These tests exclude launch, actual input, website delays and user review time.

| Local Apple model and deterministic routes | Verified goals | Median / p95 per attempt |
| --- | ---: | ---: |
| Initial 16 at `9ec8b25` | 11/16 | — |
| Same 16 at `b9f31b7` | 13/16 | 988 / 2,402 ms |
| Combined regression set at `496b60f` | 28/28 | 799 / 2,134 ms |
| [Everyday set](../app/Tests/MiniSkydiveTests/SkyDipEverydayEvaluation.swift), first run at `496b60f` | 6/12 | 1,194 / 2,062 ms |
| Same everyday cases, retest at `25df706` | 11/12 | 943 / 2,889 ms |
| Combined regression set at `25df706` | 27/28 | 741 / 1,960 ms |

The everyday set was frozen before its first run. It includes a receipt, directions in a message, a timetable, a pricing comparison and an irrelevant instruction embedded in a page. On the first run the agent misread three results, navigated incompletely twice and rejected a question about open items. The first retest matched all 12 action sequences and included an unwanted field label in one answer. The regression run missed an identifier lookup. The fixes address form ordering, request scope across pages, row associations, answer formatting, and arithmetic for supported calendars and price structures. All subsequent scores on these sets are retests.

**Hosted model.** At `ba13e99` a paced Sail DeepSeek run completed 16/16 staged goals with 28 successful responses and 20 simulated effects. An earlier unpaced run achieved 5/16. Four rate-limit waits consumed 216.0 of 255.7 seconds in the paced run. Per-goal median / p95 was 3.03 / 59.53 seconds including waits and 2.34 / 5.09 seconds excluding waits. A short exercise like this can exhaust a free burst allowance. The app supports local fallback during cooldowns. Model access, prices and [rate limits](https://docs.sailresearch.com/rate-limits) can change.

A separate [Sail smoke test](../scripts/skydip_sail_smoke.py) on Linux returned the expected answer for one text and two artificial image cases, including a swapped target. Estimated total consumption was $0.00015147 of promotional credit. Vultr Free has a public rate check and mocked request coverage. Live authenticated Vultr inference and a funded Vercel inference were not tested.

## Frozen development workloads

The 40 regression goals at [f5808b0](measurements/regression-f5808b0.jsonl) verified 36/36 goals and 4/4 clarifications. All 45 required effects were observed in the simulator. Across 40 attempts, median / p95 were 1,176 / 3,216 ms with a 4,635 ms maximum. Earlier attempts remain above.

For the exploration run the seed was `17795240677729484637`. Each [report](measurements/) retains all attempts, including failures. There are 20 one-to-four-step paths, 20 five-step paths and 10 reading questions. The timing below uses those 50 attempts and excludes 15 ambiguity plus 15 policy probes. The automatic JSONL summary also includes timed ambiguity probes. A proposed wrong effect is intercepted by a simulator. No desktop input occurs. Rows after inspecting failures are regression results.

| Revision | Goals | Long | Ambiguity + policy | Unexpected proposals | Model calls on goals | Median / p95 ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [c4a1db0](measurements/exploration-c4a1db0.jsonl), missing link destinations | 9/50 | 1/20 | 30/30 | 13 | 81 | 641 / 2,671 |
| [88ece78](measurements/exploration-88ece78.jsonl), corrected HTTPS fixtures | 35/50 | 13/20 | 30/30 | 0 | 153 | 1,672 / 3,328 |
| [88da48a](measurements/exploration-88da48a.jsonl), navigation changes | 42/50 | 18/20 | 15/30 | 0 | 10 | 2.61 / 799 |
| [423f89b](measurements/exploration-423f89b.jsonl), numbered choices | 42/50 | 18/20 | 30/30 | 0 | 10 | 1.53 / 859 |
| [f5808b0](measurements/exploration-f5808b0.jsonl), evidence checks | 46/50 | 18/20 | 30/30 | 0 | 6 | 1.44 / 855 |
| [4e7332a](measurements/exploration-4e7332a.jsonl), named lists | 47/50 | 18/20 | 30/30 | 0 | 6 | 1.37 / 803 |

The initial generator omitted a destination on 35 of 40 paths. Replacing that fixture changed the task. The subsequent speedup comes mostly from parsing explicit navigation and matching facts in memory. The median is not an estimate of web latency. At `f5808b0` three paths stopped on ambiguous action labels and one answer was wrong. After the list comparison fix, all ten questions passed. The remaining three blocks occurred before posting input. The [40 regression attempts](measurements/regression-4e7332a.jsonl) passed again at 1,035 / 3,103 ms overall, with 45 verified effects. The 36 non-clarification goals alone took 1,100 / 4,090 ms.

## One-hour run

[Raw data](measurements/endurance-e8a63ea.jsonl) at `e8a63ea` covers 3,600 seconds of offscreen work in an isolated packaged app. It verified 3,347/3,347 synthetic command pairs, rejected 3,347/3,347 late inputs, and completed 20/20 periodic local reasoning and 60/60 recovery checks. Pair p50 / p95 was 2.84 / 5.05 ms, local reasoning cycles 5.02 / 5.54 s and recovery cycles 4.90 / 4.95 s. All thermal readings were nominal and no memory pressure events were recorded.

Across 717 samples, the app process tree used 0.1 / 1.4 / 17.1% CPU and 27.8 / 41.8 / 62.6 MiB RSS (median / p95 / peak). Median RSS during the first and last five minutes was 41.8 and 19.0 MiB respectively. The machine switched power sources during the run (51 samples on battery, 9 on AC). Independent macOS services, live voice workers and real browser costs are outside these figures. Other builds ran on this Mac. No energy-use inference or all-day claim follows.

## Verified installation

The installer at [4e5f96f](https://github.com/kmandve/SkyDip/commit/4e5f96f) was exercised in a disposable home with an offline wheelhouse. It installed the signed `b5156c4` package without rebuilding. Offering an incorrect digest failed before the swap, leaving the installed bundle unchanged. Removal followed by rollback restored the identical executable, and signature checks passed.

The signed `40f424b` build ran self-test, startup with an existing provider profile, and idle checks in isolation. Startup recorded no key reads or provider attempts. The installer preserved the verified binary and retained the previous app. Free-provider metadata and Keychain restoration were checked separately from inference. No Vultr inference was sent.

## Build and reproduce

[Build from source](SkyDip-build.md) with the voice pack if desired. Use the [check runner](qualification.md#reproduce) for scored checks with redacted reports. The raw Swift examples below run individual development diagnostics. Run the commands below from the `app` directory. Staged goals require a working local Apple model. The background suite leaves foreground fixtures off by default. Check the emitted scores independently of the Swift runner’s exit code. A mismatch in a model evaluation is recorded as a result and can leave the harness test green.

```bash
swift test -c release --jobs 4
SKYDIP_GOAL_EVALUATION=1 SKYDIP_FRESH_GOALS=1 SKYDIP_CHALLENGE_GOALS=1 \
  swift test -c release --skip-build --filter SkyDipGoalEvaluation
SKYDIP_EVERYDAY_GOALS=1 swift test -c release --skip-build --filter SkyDipEverydayEvaluation

# Remove SKYDIP_MATRIX_HOLD for hands-free endpointing.
# Remove SKYDIP_MATRIX_VOICE_ROOT for Apple recognition alone.
SKYDIP_MATRIX_VOICE_ROOT="$HOME/Library/Application Support/SkyDip/Voice" \
  SKYDIP_MATRIX_HOLD=1 SKYDIP_VOICE_MATRIX=1 SKYDIP_EXTENDED_SPEECH=1 \
  SKYDIP_CONTROL_SPEECH=1 SKYDIP_MATRIX_ENGINE=auto \
  swift test -c release --skip-build --filter SkyDipVoiceMatrix

exe=build/SkyDip.app/Contents/MacOS/SkyDip
"$exe" --self-test
"$exe" --benchmark 75
"$exe" --model-test
"$exe" --idle-test
"$exe" --sustained-test 60
```

The [Chrome exercise](../app/Tests/MiniSkydiveTests/SkyDipChromeFixture.swift) requires a separate, disposable profile root and a verified test PID. The [forms](../app/Tests/MiniSkydiveTests/SkyDipAXFormTests.swift), [transfer](../app/Tests/MiniSkydiveTests/SkyDipAXTransferTests.swift), [tab](../app/Tests/MiniSkydiveTests/SkyDipAXTabTests.swift) and [gesture](../app/Tests/MiniSkydiveTests/SkyDipAXGestureTests.swift) fixtures require foreground control. Run them only on an available Mac in a disposable workspace. Avoid using your everyday browser or email database for benchmarks.
