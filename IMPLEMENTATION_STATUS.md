# SkyDip development record

## SkyDip 0.6.0 for Apple silicon · 2026-12-29

The [release measurements](docs/SkyDip-0.6.md) separate native desktop effects from replayed speech and staged model work. See the [qualification record](docs/qualification.md) for current gaps and the [build guide](docs/SkyDip-build.md) for installation, permissions, optional local voice packs, free-provider requirements and rollback. Keep credentials, recordings and private documents out of issue reports.

The production source is [40f424b](https://github.com/kmandve/SkyDip/commit/40f424b). It includes a compact cross-app controller, a visible click-through cursor, hold and hands-free speech, a separate quiet-speech decoder, guided input checks, protected-action reviews, and optional DeepSeek routing. Everyday commands work without an account. Setup and ratings are separate from the normal command bar.

**Release checks** ran on an Apple M5 with 16 GiB, macOS 27.3.1 and Swift 6.4.4. The arm64 release suite ran 269 tests successfully and skipped 19 opt-in tests across 57 suites. No compiler warnings were reported. The Python suite on Linux passed 736 tests with 3 skips. A focused run passed 35 provider, cancellation and fallback checks. The [desktop measurements](docs/SkyDip-0.6.md#real-browser-readback) use the earlier, named revisions. The final speech changes did not have fresh foreground or independent generalization trials.

The 0.6.0 (6) package was installed from the verified local build of `40f424b` on the evaluation Mac. The checks compared the signed binary before and after installation. The verified 0.5.1 bundle remained available in the rollback slot. The subsequent speech measurement harness is test-only. No two machines need to have identical ad hoc signatures.

### Rebuild history

These notes describe specific intermediate revisions. The release measurements supersede their counts and limits.

- Baseline on Apple M5, 16 GiB, macOS 27.3.1. The [voice matrix](app/Tests/MiniSkydiveTests/SkyDipVoiceMatrix.swift) at 2a89c33 returned 40/40 single finals, 31/40 exact normalized transcripts. End of speech to final was 516.5 ms median and 537 ms p95. These are transcription measurements. Every voice transcribed “Close Chrome” correctly while the app lacked an action for it.
- ccc56e1 accepts a verified Sail promotional balance including starter bonuses. A single key replaces the manual account, price and date form. Release Swift tests passed 113 enabled and 11 skipped. The 125 targeted Python tests passed. Three live [synthetic checks](scripts/skydip_sail_smoke.py) from Linux answered text, identified an item from one frame and located it after a swap in a second frame. The estimated total cost was $0.00015147 in promotional credit.
- The current upstream commit is in the Git ancestry. The two native targets share MiniSkydive’s voice pill, floating capsule, drag affordance, menu shortcuts and monitor. Pro’s bounded visual history and microphone recovery patterns inform the new path. The default companion has no spreadsheet import step.
- At f7706fd an isolated real Chrome picker with forced renderer accessibility selected the artificial profile and closed the fixture window on two synthetic spoken requests. Only that case used the real browser. Repeat with normal Chrome accessibility and capture end-to-result measurements before advertising routine reliability.
- The five-voice 100-prompt file replay at 6f16e2b reached 89 expected interpretations, with 86 normalized exact transcripts. Median and p95 from last voiced sample to final were 474 and 503 ms. The harder diagnostic subset is 40 trials and includes similar-sounding controls. At 9625a47 Apple Dictation got 14/20 tab commands, both Apple Speech locales got 9/20, and all three correctly left 15/15 negative controls alone. Keep “next time” distinct from “next tab”. Apple custom vocabulary construction failed on this machine and was removed.
- Apple Intelligence verified 11/16 at 9ec8b25 and 13/16 at b9f31b7. The latter took 988 ms median and 2402 ms p95. These are staged goals with fixed synthetic pages, model decisions and an independent expected-action checker. The controller missed a capacity constraint, delivered price and pickup branch. Separate subsequent iterations on these cases from unseen tasks.
- At ba13e99, Sail reached 16/16 in a paced synthetic run with 28 successful responses, 20 simulated effects and four rate-limit waits. Total elapsed was 255.74 s, of which 216.01 s was waiting. The earlier unpaced run scored only 5/16. The app can use Apple locally during a cooldown. Vultr Free has separate text-only enrollment, a public zero-price check and mock request tests. An authenticated Vultr inference has not been exercised.
- b9f31b7 passed 149 active release Swift tests on the Mac with 13 opt-in tests skipped. The Python provider and session suite passed 107 tests. The UI at 97a9c1c adds compact receipts, copy and edit, clearer provider state and a separate shortcut list.
- With the optional Parakeet TDT second pass and Apple Dictation, 5179aa5 recognized 128/130 intents in the real-time synthetic five-voice replay, 120/130 exact. It left all 40 negatives alone. Both errors were “Next tab” sounding like “Next time”. Automatic endpoint latency to final was 478 ms median and 499 ms p95. Push-to-talk at f69b7e1 delivered 39/40 on the diagnostic subset and 77/78 on three additional voices at 211 wpm. The faster set took 67.5 ms median and 135 ms p95 and missed one literal draft.
- On bd5d976 the unforced Chrome profile picker persisted the expected disposable profile before a user takeover interrupted further testing. At 5179aa5 Linux pytest passed 702 tests with 3 skips. At 347e2e3 the Mac passed 177 enabled release tests with 14 opt-in skips. The second set of 12 artificial goals was frozen before first evaluation. Record its first score separately from reruns.
- At that stage the remaining checks included the full held speech replay, new browser and adaptive screen paths, foreground fixtures, signed packaging, installation and Keychain readback. Run foreground exercises only when the Mac is available. Keep staged timing separate from cold launch and from real desktop completion. No live microphone or personal email is used in these tests.

## Historical 0.5.x notes

**SkyDip 0.5.1 for Apple silicon · 2026-12-29.** The app is installable from source. Default interaction is local. Keep experimental cloud profiles disabled for ordinary regression tests. See [first run](README.md#your-first-minute) and [recovery](docs/SkyDip-build.md#restore-or-remove). Check the [desktop exercise](examples/skydip/controls.html) and [workbook example](docs/SkyDip-sheets.md) when resuming work.

### What shipped in 0.5.x

1. **Isolation and control.** SkyDip has its own bundle identifier, preferences, Keychain namespace and runtime. Only the native executor can act. Cancellation invalidates queued work and stale replies. The Python service authenticates a private loopback session and handles reasoning, CSV reconciliation, saved email parsing and Excel workbook processing.
2. **Speech and reasoning.** Apple speech, typed input, caption previews, push-to-talk, continuous listening and optional speech output run on the Mac. Native commands bypass inference. For other requests the app uses an on-device model or an explicitly selected experimental route. A structured proposal is gated by the original request, current foreground app and evidence. Model-proposed changes normally require review. Direct Control allows ordinary clicks and empty-field entries without a per-action prompt. Draft insertions and each cloud request still need review.
3. **Execution.** The committed grammar, Accessibility checks, time-aligned pointer history, numbered disambiguation, window OCR and bounded sequences live in Swift. A comparison can collect two to five visible tab excerpts and start a single local inference while navigating back. Remembered selections and local CSV reconciliation handle larger inputs without a cloud loop. Both file tools verify new copies. See [window control and recovery](docs/SkyDip-control.md) and [workbook commands](docs/SkyDip-sheets.md).
4. **Packaging and recovery.** The source installer builds the arm64 app, checks signatures and preserves the prior SkyDip build. Two rollback swaps restored both bundles byte for byte on the test Mac. The restored build passed service startup, invoice preview, correction, process restart and readback. The actual remove and restore scripts were also tested on a copy in a disposable home directory. The restored copy matched byte for byte and passed signature verification.

The base is [MiniSkydive 6b1879a](https://github.com/MiG-NJU/MiniSkydive/commit/6b1879aba6bfd1e5c805eb148313190ae6629417). [MiniSkydive-Pro b768c6b](https://github.com/chensnathan/MiniSkydive-Pro/commit/b768c6b48c7cd6a88bd8a157d6db1817a735f7cb) informed the bounded timeline. These profiles share a Swift package and source tree. The SkyDip executable takes its own narrow execution path so running it cannot silently inherit upstream tools, provider credentials, capture settings or an existing backend registration.

## SkyDip 0.5.1 · Vercel setup

[Connect DeepSeek through Vercel](docs/SkyDip-build.md#other-routes) with one AI Gateway key. The [access check](https://github.com/kmandve/SkyDip/blob/475766f846d0df853304460cd7f3f87803d068cc/app/Sources/SkyDip/VercelSetup.swift) sends only authenticated metadata requests. Enrollment requires a separate confirmation of free billing conditions. **Test with sample** requests review before sharing a fixed question. The app starts locally and does not switch to another cloud provider on failure.

The automatic profile uses the same local [credit ledger](src/skydive_agent/skydip/ledger.py) across key rotations. It limits confirmed and estimated charges to $4.50 in a rolling 32-day window, reserves for unresolved attempts and checks available credit before each attempt. The credits API cannot distinguish every source of funds. Keep the team on the free tier with auto top-up off.

- Build 5 for arm64 passed the installed self-test and idle shutdown check with external networking, microphone and camera blocked. Its executable matched the tested package. The bundled Python modules matched [999da6c](https://github.com/kmandve/SkyDip/commit/999da6cb8f73a7e9b8b766cf990ace0dec063924). The installed 0.5.1 app and the 0.5.0 rollback both passed ad hoc signature verification.
- The packaged service made three simulated metadata requests and no inference during the access check. A simulated stream recorded its expected charge. A zero balance prevented a second inference.
- The Mac release run passed 111 enabled Swift tests in 25 suites, including four [Vercel setup tests](https://github.com/kmandve/SkyDip/blob/475766f846d0df853304460cd7f3f87803d068cc/app/Tests/MiniSkydiveTests/SkyDipVercelTests.swift). Ten opt-ins were gated. The existing weak capture warning in the upstream view model remains.
- Linux under Xvfb passed 675 Python tests with three skips and 44 warnings in 53.04 s. The 114 targeted provider, session and ledger checks used synthetic responses. They exercised malformed credentials, unavailable models, changing rates, exhausted credit, delayed balances, concurrent requests, replay across restarts and a streamed answer.
- Public [Particle endpoint metadata](https://ai-gateway.vercel.sh/v1/models/deepseek/deepseek-v4.1-flash-1214/endpoints) matched the configured rates, privacy flag and three reasoning settings on 2026-12-29. The account fields were simulated. No live key, private account or paid inference was used. Real team eligibility and the end-to-end cloud sample remain unverified.

## SkyDip 0.5.0 results

The [0.5.0 release](https://github.com/kmandve/SkyDip/commit/a00c8493c7ca42029f47fb707d326f7571e2e63a) was arm64 build 4. Its executable matched the tested package byte for byte. Both the installed app and the preserved 0.4.0 rollback passed strict local signature verification. The installed service self-test and idle shutdown check passed. The build is ad hoc signed. The app and service were left closed.

The [desktop, speech and reasoning benchmarks](https://github.com/kmandve/SkyDip/commit/975632ade56f61d63cfb432c6968f11e4eb469d8) ran on an Apple M5 with 16 GiB of memory and macOS 27.3.1. See the [34 requests, tradeoffs and reproduction steps](docs/SkyDip-0.5.md). Common commands use local shortcuts. User-directed app switches, reviewed field transfers and gestures expand the kinds of tasks that can run. A change to a window title or focus alone no longer confirms a button press.

**Use explicit steps for dependable workflows.** SkyDip passed 30 trials each of four known workflows with real Mac input. It solved three of eight independently written unfamiliar goals with simulated controls. Neither figure estimates reliability on arbitrary desktop work. Keep Task mode supervised.

### Unfamiliar goals

The [evaluation](app/Tests/MiniSkydiveTests/SkyDipGoalEvaluation.swift) ran the local controller with its normal shortcuts, Apple model and simulated screens. It required the intended sequence and a matching final answer, or an appropriate clarification with no input. One attempt per case, eight seconds per attempt with cooperative cancellation. Elapsed time includes failed attempts. A blocked run may already have attempted an action. A passing test harness only establishes that it ran in isolation.

| Independent set, run once before the development set | Outcome | Inputs attempted | Elapsed |
| --- | --- | ---: | ---: |
| Look up the person on duty at a given time | Verified | 0 | 926 ms |
| Identify a receipt by merchant, date and amount and report its category | Verified | 1 | 1,060 ms |
| Ask which of two reminders to dismiss | Verified | 0 | <1 ms |
| Show unread mail and name the newest sender | Wrong answer | 1 | 958 ms |
| Match a passenger to a seat across tabs | Blocked | 1 | 387 ms |
| Use a visible asset tag to look up an office | Blocked | 0 | 696 ms |
| Find a document owner’s phone extension | Blocked | 2 | 969 ms |
| Find the Sunday closing time of a pickup branch | Blocked | 1 | 404 ms |

The four blocked attempts ended with `SkyError`. The harness reports error type and attempted input count, so those rows cannot be attributed to a particular failure mechanism. The exact answer check can also reject a correct fact in the wrong format. Both sets are now public. Use new tasks for another independent evaluation.

The separate **development set scored 6/8**. Train schedule, book search, travel form, next-tab parcel lookup, footer and clarification passed. Room selection stopped with `SkyError` after one attempted input and inventory ranking stopped with `SkyDipBlock` before input. This set was used to improve action selection, direct navigation and answer extraction. Keep its score separate from the independent set.

### Typed desktop commands

The production controller sent real Accessibility or pointer input to an isolated app with Direct Control enabled. A separate check in that app read back the state. The table includes dispatch through readback. It excludes startup, typing, human review, speech, network and display refresh. The web cases used a local WKWebView. The mail link opened a section of the offline practice page.

| Workflow | Verified | Median | p95 |
| --- | ---: | ---: | ---: |
| Click a specified canvas point | 30/30 | 13.02 ms | 15.34 ms |
| Fill, press and wait in WebKit | 30/30 | 83.79 ms | 91.57 ms |
| Fill, press and wait in AppKit | 30/30 | 119.67 ms | 133.29 ms |
| Open the intended message and follow its link | 30/30 | 124.52 ms | 127.81 ms |

One known local model goal in the same web form verified two effects and the answer in 2.071 s. A separate event receiver confirmed hover, right-click, double-click and drag. Two disposable apps exercised transfer of a random field value and refusal after an intervening edit. The harness supplied a test-only app destination and automated the review. macOS logged sandbox-extension warnings for temporary helpers. The independent checks passed.

### Speech and command latency

Thirty paced replays of synthetic “next tab” after three warmups all finished correctly. From the last voiced sample, median and p95 were 230.89 and 232.46 ms to a final transcript, and 231.63 and 233.38 ms to a verified offscreen AppKit tab. The speech analyzer was real. The test excluded a live microphone, external browser, Accessibility round trips and display refresh.

The packaged offscreen command benchmark used three warmups and 30 trials each. Median and p95 were 0.590 and 0.683 ms from committed text to the tab bitmap, 0.563 and 0.809 ms for two scrolls, and 0.011 and 0.019 ms for local stop invalidation. All late proposals were refused. The offscreen executor excludes speech and external app input.

### Release checks and resources

The final Swift release suite passed **107 enabled tests in 24 suites** including five digest checks. Ten opt-in tests were gated in the default run. The separate desktop and speech trials used `975632a`, before the Mail tab changes. An existing Swift weak ownership warning remains in the upstream view model. The Linux Python suite under Xvfb passed 635 tests with three skips and 44 warnings in 52.94 s. A separate scripted simulation passed 120/120 runs across four scenarios. Those simulations did not interact with the desktop.

At [2810414](https://github.com/kmandve/SkyDip/commit/2810414), a 60-second paced test verified 600/600 tab-and-scroll pairs in an offscreen window. The median was 4.29 ms and p95 was 5.98 ms per pair. Thirty process samples at two-second intervals averaged 4.74% CPU with 27.78–27.86 MiB resident memory. All 600 thermal state samples were nominal. The test excludes actual desktop input, the service, transcription and model inference. Battery life under sustained workload remains unmeasured.

### Packaged mail and reasoning checks

At `975632a`, the packaged model check passed OCR, a synthetic visual choice (1.187 s), cancellation, a two-selection comparison (1.305 s) and a simulated form (1.670 s). It then failed because the two-message summary did not contain all four required day and location facts. This was a separate Mail tab failure from the unread-sender goal above. The weekday follow-up did not run on that build.

At [096b7a2](https://github.com/kmandve/SkyDip/commit/096b7a23cca9348523eeab71d9fc031a1289be0c), short messages kept their original text and passed the same check without inference. A separate, longer pair of synthetic newsletters triggered a refusal by the system model. The revised [digest](app/Sources/SkyDip/MailDigest.swift) checks sentence numbers independently within each message. If no valid selection is available, it labels locally ranked source excerpts. Cancellation discards the operation.

The final packaged checks at `a00c849` passed with external TCP and UDP, microphone and camera access blocked. One known visual example took 1.038 s, a comparison across two selections took 1.299 s and the simulated form took 1.659 s. The short pair kept all four facts without inference. The long pair showed the correct sentence under each sender in 139 ms **using the labeled fallback**. On-device ranking of those two messages remains unverified. The separate on-device question about the changed meeting day returned the new weekday and excluded the old one. All messages were synthetic. Neither mail test used an account or opened an external link.

## Historical measurements for 0.4.0

The installed arm64 build at [f48a760](https://github.com/kmandve/SkyDip/commit/f48a7605c0a1b3e0123c539a17a454b38e879084) passed local signature verification on the Apple M5 with 16 GiB and macOS 27.3.1. The packaged checks ran with external networking blocked. The self-test verified delayed feedback without another press, a missing-control checkpoint, cancellation, data clearing, a filtered and a direct workbook edit, CSV correction and reconnection. It parsed a synthetic email, confirmed the previewed destination with an injected browser handoff, cancelled another handoff, and tested generated Mail descriptors. No actual mailbox, microphone or external link was used.

In a single run, the on-device model selected a row from a generated price image in 1.289 s, compared two excerpts in 1.279 s, completed a simulated three-decision form in 1.634 s, summarized two synthetic emails in 0.624 s and answered the revised weekday correctly. The question and answer check is separate from the summary timing. These are observations on known inputs.

The packaged offscreen benchmark completed 30 of 30 trials per case with no errors. Median and p95 were 0.629 and 0.751 ms for typed tab switching, 0.606 and 0.741 ms for scrolling twice, and 0.0135 and 0.016 ms for local stop invalidation. All 30 delayed proposals were rejected. These microbenchmarks exclude speech, real app input and display refresh. The hidden-bar smoke test showed 45.22 MiB resident memory and 0.0% sampled CPU during seconds two through four. The test excludes global input monitors and a running helper. It does not establish battery life.

**Speech.** Three warmups and 30 paced replays of synthetic “next tab” all reached the correct offscreen AppKit tab. The release Swift test used the installed speech analyzer. From the last voiced sample, median and p95 were 230.42 and 231.49 ms to the final transcript, and 231.14 and 232.36 ms to a verified bitmap. This test excludes microphone capture, a real browser, Accessibility round trips and display refresh. The earlier build had much slower outliers, so the latest sample is no guarantee about the tail.

**Mail.** The installed Python runtime and service parsed the three [example messages](examples/skydip/mail/). Independent checks found two matches for the sender, two for the subject, one for both, and the expected Thursday time and exact link. An existing Swift capture warning in the upstream view model and a nonfatal WebKit sandbox-extension warning for the disposable helper did not prevent the checks from completing.

### Standalone release trials on the Mac

Each typed request ran through the production controller and real Accessibility or pointer input into a disposable app. An independent check in that app verified the effect. All four sets used Direct Control, synthetic content and no screenshots, speech or network. The figures exclude time for a human to type, approve an action or wait for an external site. WKWebView is an embedded browser engine. The tests did not use a user's browser or a live mailbox.

| Typed request through independent readback | Passed | Median | p95 |
| --- | ---: | ---: | ---: |
| Open the intended email and follow its link in WKWebView | 30/30 | 139.84 ms | 150.12 ms |
| Fill the field, press the button and check the result in AppKit | 30/30 | 125.39 ms | 156.47 ms |
| Fill the field, press the button and check the result in WKWebView | 30/30 | 89.35 ms | 96.10 ms |
| Click a WebKit canvas at specified coordinates | 30/30 | 14.22 ms | 29.37 ms |

A separate on-device model goal used the web field, pressed its matching button and reported the result in 2.095 s. This is one successful repetition of a known task. The specific cases and earlier test runs are described below.

## Window control and workbook measurements

A disposable test app displayed native AppKit controls and a local WKWebView. Each form trial set a Unicode string, pressed a specific button and checked a reply from the helper. The canvas had no separate button at the requested coordinates. Its script checked the trusted pointer events at the expected local position and changed the window title. There was no external site, microphone or account.

| Release run at [9fcca9b](https://github.com/kmandve/SkyDip/commit/9fcca9b46d778a721d7fcbbd537ffc8e26f8e7aa) | Verified | Median | p95 |
| --- | ---: | ---: | ---: |
| Native field and button | 30/30 | 34.14 ms | 54.94 ms |
| WebKit field and button | 30/30 | 16.60 ms | 20.96 ms |
| WebKit pointer click on canvas | 30/30 | 10.63 ms | 23.71 ms |

These numbers include input queueing, target checks, Accessibility traversal for forms, native dispatch, verification and helper readback. They exclude the task controller, model, approval, speech, app startup and display refresh. Separate checks covered stale targets, protected fields, a Send button, a nonempty field, repeated action IDs and an inert control. The WebKit helper uses ephemeral page data.

### Through the task controller

In the standalone release run at [bdd242e](https://github.com/kmandve/SkyDip/commit/bdd242eb9c2760c63320c98f0f21bf5975840560), the test passed a typed command to `Desk.run` with Direct Control on. It used a real separate app, live Accessibility, no screen images, no speech, no human approval time and no network. The helper independently checked the result. These figures measure elapsed time through readback and exclude display refresh.

| Command in a disposable window | Correct | Standalone median / p95 | Median / p95 after a separate native test |
| --- | ---: | ---: | ---: |
| Fill, press and wait for the result in AppKit | 30/30 per run | 120.78 / 133.37 ms | 43.29 / 50.84 ms |
| Fill, press and wait for the result in WKWebView | 30/30 per run | 87.90 / 91.53 ms | 10.34 / 13.79 ms |
| Click a custom WebKit canvas | 30/30 per run | 13.54 / 26.25 ms | 13.28 / 25.37 ms |

The difference between runs depended on test order. Use the standalone figures for planning. Test order also affected app startup and Accessibility state, so these results do not establish an improvement factor over the lower-level input test.

**On-device goal.** An early version passed the single-field simulation yet tried refilling a completed field and chose an unrelated form in a real two-form window. The controller now restricts choices to offered IDs and compatible roles, filters completed controls and gives explicitly named targets priority. With four controls visible, the model filled the web field with Oslo, chose the matching button and reported the updated result. Independent WebKit readback passed. The two single attempts took 1.979 s standalone and 2.103 s after the native test. These are development fixtures used to tune the implementation. They do not estimate performance on new goals.

**Webmail.** A standalone M5 release run at [d3d668e](https://github.com/kmandve/SkyDip/commit/d3d668e95a254aa1a86d4df54a92c04db345fcc6) tested **open email from Mira Chen about Project briefing then click link View agenda** on the [practice inbox](examples/skydip/inbox.html) in a separate, nonpersistent WKWebView. The complete typed request with Direct Control enabled passed 30/30 times with a median of 149.09 ms and p95 of 158.67 ms. Each trial started with the preview hidden. The helper independently checked the sender, subject, body and resulting Thursday agenda. Reset, speech, approval, external navigation and network time were excluded. The page handled the click locally. Ambiguous senders, ambiguous subjects and missing links stopped without a model call. A separate test changed only the fragment of the link while the host review was displayed. Both the approval path and a separate direct native press refused the changed URL. This exercise does not demonstrate compatibility with a particular webmail provider.

**Workbook processing.** The [local benchmark](scripts/benchmark_workbook.py) highlights 500 cells in a generated 10,000-cell file. It times the edit through reopening and verifying the output. Outside the timer an independent XML check verifies the exact highlights and all 1,000 unaffected formulas with cached values. On Linux x86-64 with Python 3.12, two warmups and 30 measured previews per version, the original editor took 275.99 ms median and 282.73 ms p95. Comparing the reopened XML trees directly and caching namespace lookups reduced them to 182.83 ms and 190.72 ms. A repeat after adding full-range conditions measured 184.57 ms median and 188.02 ms p95. On the M5, 30 verified previews after two warmups took 64.06 ms median and 74.38 ms p95. A separate openpyxl readback of a conditional highlight verified all 500 matches and all 1,000 formulas. This excludes local service transport, file pickers, disk access and spreadsheet recalculation. Separately, openpyxl read back 500 highlights and 100 unchanged formulas in each of two files generated with openpyxl and XlsxWriter.

## Earlier release measurements

Test machine reported Apple M5, 16 GiB, macOS 27.3.1, Xcode 27.3 and Swift 6.4.4. English synthetic audio came from the installed Samantha voice. There was no microphone capture, cloud inference, external messaging or paid inference. The packaged executable was built from the code at [952a73b](https://github.com/kmandve/SkyDip/commit/952a73bd9915402fcccd539c55cdd9a6b1b2601f). Its arm64 signature and installed runtime dependency checks passed. The native measurements below use different start and end events. Do not add percentiles from separate runs.

| Measurement | Attempts | Median | p95 | Verification |
| --- | ---: | ---: | ---: | --- |
| End of “next tab” to final transcript | 30 | 221.61 ms | 500.34 ms | One correct final per trial |
| Same audio to AppKit tab bitmap | 30 | 222.06 ms | 500.72 ms | Selection and color matched, zero failures |
| Native Control-Tab to Accessibility confirmation | 30 | 8.084 ms | 19.761 ms | Separate disposable app, each change independently checked |
| Committed “next tab” to offscreen bitmap | 30 | 0.573 ms | 0.655 ms | Injected executor, zero failures |
| Committed “scroll down twice” to offscreen bitmap | 30 | 0.565 ms | 0.612 ms | Verified two steps, zero failures |
| Committed “stop” to local invalidation | 30 | 0.00367 ms | 0.00821 ms | All delayed proposals rejected |

**Method.** The [speech fixture](app/Tests/MiniSkydiveTests/SkyDipSpeechBenchmark.swift) replayed 20 ms blocks in real time with three warmups. The reference is the last source sample above 0.005 absolute amplitude. The final callback runs the production parser and input queue with an injected AppKit executor. In the final run, 28 of 30 finished within 275 ms. Two slow speech finals raised the p95 to 500.72 ms, with a maximum of 500.84 ms. The earlier run on AC power at [877b351](https://github.com/kmandve/SkyDip/commit/877b351a6bba4813d00fb67e734e4c9e187ace5d) had 30 of 30 correct, median 219.183 ms, p95 227.099 ms and maximum 332.515 ms. More varied recordings are needed to characterize these tails. Bitmap readback excludes an external browser, physical display refresh and Accessibility IPC. A separate ten-trial correction set, “Open Chrome … actually Safari” with a 240 ms gap, produced 10 correct commands, median 515 ms, provisional p95 706 ms to final text. No apps were launched by that correction test.

**Pointing.** A separate file-only “Select that one” replay offset the audio clock to detect accidental use of the decoder arrival time. Exactly one reference arrived before the final callback at 590 ms within the voiced interval of 6–996 ms. This is a timing sanity check. The [speech recognizer preset](https://developer.apple.com/documentation/speech/speechtranscriber/preset) provides audio time ranges. Pointer resolution still depends on an available, recent, unique match.

**Native fixture.** At [84cf991](https://github.com/kmandve/SkyDip/commit/84cf99117765fa763590be708766e114e4a5b5c3), the separate opt-in Accessibility test posted Control-Tab to a temporary AppKit helper with a known PID, window and tab view. It checked the selected tab in the helper, with three warmups and a measured maximum of 19.812 ms. It exercised the lower-level native posting and AX verification path. The in-process bitmap and stop measurements use the installed release executable and exclude speech and external input. The stop number excludes spoken detection and output teardown.

**Idle sample.** The hidden-bar smoke test at 877b351 used 45.39 MiB RSS. CPU time did not increase at 0.01 s resolution over a 3.5 s sample. This exercise excludes global monitors and an active helper. Sustained idle, heat, power and battery drain still need measurement.

## Earlier correctness and comparison results

| Check | Baseline | SkyDip result |
| --- | --- | --- |
| Python, Linux x86-64 and Xvfb | 353 passed, 3 skipped | 635 passed, 3 skipped, 44 warnings in 55.45 s |
| Python, macOS arm64 | 349 passed, 7 skipped | 631 passed, 7 skipped, two deprecation warnings in 45.98 s with Python 3.11.15 and Node 22.22.3. |
| Swift, macOS | 18 passed | 74 regular tests passed. Six opt-in checks are gated separately. |
| Long-task simulation | New harness | 120/120 passed, 30 seeds per case, zero network requests |
| Arena | Harness smoke only | Source and bundled HTML passed the upstream checker. No agent score was measured. |

The Linux skips require a cached SenseVoice model, prebuilt Windows installers or Windows command execution. The macOS environment also omits platform-specific checks. Warnings include upstream deprecated test clients, screen capture and locale APIs. Test counts describe coverage. Suite runtime is not a measure of interaction latency.

**Local model.** The first on-device cross-source fixture chose the right name but included the rejected candidates. A formatting-only change then failed to consider stock availability. At [84cf991](https://github.com/kmandve/SkyDip/commit/84cf99117765fa763590be708766e114e4a5b5c3), one request aligns attributes from the two excerpts before producing a display-only answer. The unchanged test passed twice, taking 1.368 s and 1.350 s for the comparison. On the same two runs a generated three-row price image led to a correct AppKit selection in 1.240 s and 0.427 s. The check also rejected a stale proposal after cancellation. On the final installed executable, visual selection took 1.311 s and the two-source answer took 1.322 s in one more successful run with external networking blocked. These development fixtures were used during tuning. They do not establish accuracy on unseen tasks.

**Larger jobs.** The seeded simulations cover 10- and 100-row invoices with one scripted decision each, a cross-window unsent draft and an interrupted save. They test state transitions, exceptions, stale responses, selection and readback. Simulated waits, live application I/O and network inference are outside the timings. The installed CSV flow uses an indexed local join and no model. The public [example](examples/skydip/) also has an automated preview and correction test.

**Upstream behavior.** The inherited parser could match the first app name in a partial request such as “Open Chrome … actually Safari.” The SkyDip path waits for committed text and tests that only the last app can be launched. In a scripted stock loop, eight clicks produced ten model requests with 54 cumulative image attachments. SkyDip shortcuts skip the decision model. The tab comparison route batches visible excerpts into one request. The workloads differ, so no latency or cost reduction percentage is inferred.

## Reproduce earlier measurements

Run from the repository root. These commands use synthetic inputs. The default Swift tests leave hardware-dependent benchmarks disabled. Set `DEVELOPER_DIR` to the Xcode developer directory when command-line tools alone are selected.

```bash
git rev-parse HEAD
python3.12 -m venv .venv
.venv/bin/python -m pip install -e '.[dev]'
.venv/bin/python -m pip install --no-deps silero-vad
.venv/bin/python -m pytest -q -rs --tb=short
.venv/bin/python scripts/benchmark.py replay --suite release --seed 42 --trials 30
.venv/bin/python scripts/benchmark_workbook.py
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

The model check needs a ready system model. The speech checks need an installed English transcription asset. The following opt-in tests activate disposable helper windows. They post real keyboard and pointer events and write to synthetic fields. Run only in an unlocked test session with existing Accessibility and event posting rights. Leave the keyboard and pointer alone until the test exits.

```bash
(cd app && SKYDIP_AX_TAB_BENCHMARK=30 xcrun swift test -c release --filter SkyDipAXTabTests)
(cd app && SKYDIP_AX_FORM_BENCHMARK=30 xcrun swift test -c release --filter SkyDipAXFormTests)
(cd app && SKYDIP_DESK_BENCHMARK=30 SKYDIP_DESK_MODEL_TEST=1 xcrun swift test -c release --filter SkyDipAXFormTests.deskWorkflows)
(cd app && SKYDIP_INBOX_BENCHMARK=30 xcrun swift test -c release --filter SkyDipAXFormTests.inbox)
```

For Linux, use CPython 3.12 and the [desktop libraries from CI](.github/workflows/ci.yml), including Xvfb, Tk, xauth, xdotool and PortAudio. Install `mss` in the virtual environment and run `xvfb-run -a .venv/bin/python -m pytest -q -rs --tb=short`. Run Graphify locally with `graphify update .` and `graphify explain SkyDipInput`.

## Historical boundaries and follow-up tests

- [Mail search](docs/SkyDip-mail.md) has three distinct paths. The native adapter uses the installed Mail dictionary and synthetic Apple Event tests. No live inbox was read. The HTML and MIME parser was tested with synthetic files. The webmail runner needs one matching accessible label and an exposed link destination. Real Gmail, Outlook and Apple Mail accounts have not been tested.
- Only English synthetic speech has been timed. Live microphone performance, room noise, device changes, permission recovery, multi-display use and latency in actual browsers remain open. The installed app is ad hoc signed. There is no notarized binary.
- Re-check live tab, selection, scroll, interruption and unsent-draft tasks on disposable content in each supported app. The app verifies only the evidence that macOS exposes. A permission failure or unknown state can interrupt a sequence after some steps have already completed.
- Comparisons read bounded visible excerpts. They can miss clipped, hidden or misrecognized content. Source matching can be wrong. Arbitrary unattended desktop jobs, editing a live spreadsheet in place, account changes and sending messages are outside the available operations. The larger task simulator tests recovery logic separately from the actual Mac UI.
- No provider has passed a funded or free-account comparison. The Vercel metadata probe checked public endpoint fields with synthetic eligibility. Authentication, private eligibility, provider-side billing, sustained power tests and a matched Skydive comparison remain unverified. Keep cloud optional. Never infer a price saving or head-to-head score from these fixtures.
