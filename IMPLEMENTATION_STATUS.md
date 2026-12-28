# SkyDip development record

**Source build for Apple silicon · 2026-12-28.** The app is installable from source. Default interaction is local. Keep experimental cloud profiles disabled for ordinary regression tests. See [first run](README.md#your-first-minute) and [recovery](docs/SkyDip-build.md#restore-or-remove).

## What ships

1. **Isolation and control.** SkyDip has its own bundle identifier, preferences, Keychain namespace and runtime. Only the native executor can act. Cancellation invalidates queued work and stale replies. The Python service authenticates a private loopback session and exposes only reasoning and CSV comparison.
2. **Speech and reasoning.** Apple speech, typed input, caption previews, push-to-talk, continuous listening and optional speech output run on the Mac. Native commands bypass inference. For other requests the app uses an on-device model or an explicitly selected experimental route. A structured proposal is gated by the original request, current foreground app and evidence. Model-proposed changes require review.
3. **Execution.** The committed grammar, Accessibility checks, time-aligned pointer history, numbered disambiguation, window OCR and bounded sequences live in Swift. A comparison can collect two to five visible tab excerpts and start a single local inference while navigating back. Remembered selections and local CSV reconciliation handle larger inputs without a cloud loop. CSV export verifies a new copy.
4. **Packaging and recovery.** The source installer builds the arm64 app, checks signatures and preserves the prior SkyDip build. Two rollback swaps restored both bundles byte for byte on the test Mac. The restored build passed service startup, invoice preview, correction, process restart and readback.

The base is [MiniSkydive 6b1879a](https://github.com/MiG-NJU/MiniSkydive/commit/6b1879aba6bfd1e5c805eb148313190ae6629417). [MiniSkydive-Pro b768c6b](https://github.com/chensnathan/MiniSkydive-Pro/commit/b768c6b48c7cd6a88bd8a157d6db1817a735f7cb) informed the bounded timeline. These profiles share a Swift package and source tree. The SkyDip executable takes its own narrow execution path so running it cannot silently inherit upstream tools, provider credentials, capture settings or an existing backend registration.

## Measurement record

Test machine reported Apple M5, 16 GiB, macOS 27.3.1, Xcode 27.3 and Swift 6.4.4. English synthetic audio came from the installed Samantha voice. There was no microphone capture, cloud inference, external messaging or paid inference. The native measurements below use different start and end events. Do not add percentiles from separate runs.

| Measurement | Attempts | Median | p95 | Verification |
| --- | ---: | ---: | ---: | --- |
| End of “next tab” to final transcript | 30 | 218.816 ms | 226.716 ms | One correct final per trial |
| Same audio to AppKit tab bitmap | 30 | 219.183 ms | 227.099 ms | Selection and color matched, zero failures |
| Native Control-Tab to Accessibility confirmation | 30 | 8.084 ms | 19.761 ms | Separate disposable app, each change independently checked |
| Committed “next tab” to offscreen bitmap | 30 | 0.585 ms | 0.714 ms | Injected executor, zero failures |
| Committed “scroll down twice” to offscreen bitmap | 30 | 0.568 ms | 0.640 ms | Verified two steps, zero failures |
| Committed “stop” to local invalidation | 30 | 0.004 ms | 0.010 ms | All delayed proposals rejected |

**Method.** The [speech fixture](app/Tests/MiniSkydiveTests/SkyDipSpeechBenchmark.swift) at [877b351](https://github.com/kmandve/SkyDip/commit/877b351a6bba4813d00fb67e734e4c9e187ace5d) replayed 20 ms blocks in real time, with three warmups, on AC power. The reference is the last source sample above 0.005 absolute amplitude. The final callback runs the production parser and input queue with an injected AppKit executor. The worst verified time was 332.515 ms. Bitmap readback excludes an external browser, physical display refresh and Accessibility IPC. A separate ten-trial correction set, “Open Chrome … actually Safari” with a 240 ms gap, produced 10 correct commands, median 515 ms, provisional p95 706 ms to final text. No apps were launched by that correction test.

**Native fixture.** The separate opt-in Accessibility test posted Control-Tab to a temporary AppKit helper with a known PID, window and tab view. It checked the selected tab in the helper, with three warmups and a measured maximum of 19.812 ms. It exercised the lower-level native posting and AX verification path. The in-process bitmap and stop measurements use the installed release executable and exclude speech and external input. The stop number excludes spoken detection and output teardown.

**Idle sample.** The hidden-bar smoke test at 877b351 used 45.39 MiB RSS. CPU time did not increase at 0.01 s resolution over a 3.5 s sample. This exercise excludes global monitors and an active helper. Sustained idle, heat, power and battery drain still need measurement.

## Reproduce

Run from the repository root. These commands use synthetic inputs. The default Swift tests leave hardware-dependent benchmarks disabled. Set `DEVELOPER_DIR` to the Xcode developer directory when command-line tools alone are selected.

```bash
git rev-parse HEAD
python3.12 -m venv .venv
.venv/bin/python -m pip install -e '.[dev]'
.venv/bin/python -m pip install --no-deps silero-vad
.venv/bin/python -m pytest -q -rs --tb=short
.venv/bin/python scripts/benchmark.py replay --suite release --seed 42 --trials 30
(cd app && xcrun swift build && xcrun swift test)
bash app/scripts/skydip-build.sh --install
app="$HOME/Applications/SkyDip.app/Contents/MacOS/SkyDip"
"$app" --permissions
"$app" --self-test
"$app" --idle-test
"$app" --benchmark 30
"$app" --model-test
(cd app && SKYDIP_SPEECH_BENCHMARK=10 xcrun swift test --filter SkyDipSpeechBenchmark.pacedCommands)
(cd app && SKYDIP_SPEECH_TAB_BENCHMARK=30 xcrun swift test -c release --filter SkyDipSpeechBenchmark.speechToVerifiedTab)
```

The model check needs a ready system model. The speech checks need an installed English transcription asset. The following additional test briefly activates a disposable helper window and sends it real Control-Tab events. Run only in an unlocked test session with existing Accessibility and event posting rights. Leave the keyboard and pointer alone until the test exits.

```bash
(cd app && SKYDIP_AX_TAB_BENCHMARK=30 xcrun swift test -c release --filter SkyDipAXTabTests)
```

For Linux, use CPython 3.12 and the [desktop libraries from CI](.github/workflows/ci.yml), including Xvfb, Tk, xauth, xdotool and PortAudio. Install `mss` in the virtual environment and run `xvfb-run -a .venv/bin/python -m pytest -q -rs --tb=short`. Run Graphify locally with `graphify update .` and `graphify explain SkyDipInput`.

## Boundaries and next tests

- Only English synthetic speech has been timed. Live microphone performance, room noise, device changes, permission recovery, multi-display use and latency in actual browsers remain open. The installed app is ad hoc signed. There is no notarized binary.
- Re-check live tab, selection, scroll, interruption and unsent-draft tasks on disposable content in each supported app. The app verifies only the evidence that macOS exposes. A permission failure or unknown state can interrupt a sequence after some steps have already completed.
- Comparisons read bounded visible excerpts. They can miss clipped, hidden or misrecognized content. Source matching can be wrong. Arbitrary unattended desktop jobs, editing a live spreadsheet in place, account changes and sending messages are outside the available operations. The larger task simulator tests recovery logic separately from the actual Mac UI.
- No provider has passed a funded or free-account comparison. The Vercel metadata probe checked public endpoint fields with synthetic eligibility. Authentication, private eligibility, provider-side billing, sustained power tests and a matched Skydive comparison remain unverified. Keep cloud optional. Never infer a price saving or head-to-head score from these fixtures.
