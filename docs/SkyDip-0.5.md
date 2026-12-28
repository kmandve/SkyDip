# SkyDip 0.5 · Desktop control and reliability

These notes track the 34 requests reviewed for 0.5. See the [command guide](SkyDip-control.md) to use the features and [development record](../IMPLEMENTATION_STATUS.md) for measured results.

## What changed

| Request | Behavior in this build | Remaining limit |
| --- | --- | --- |
| 1, 12, 32 · Windows and apps | A sequence can name multiple apps, check activation, rebind to the focused window and finish with a model goal. A matching Accessibility window can be observed again after resizing. | App switches are user-directed. Coordinates remain tied to the earlier geometry. Unexpected windows and modal sheets stop input. |
| 2, 13 · Desktop actions | Reviewed hover, double-click, right-click, drag and selected Command combinations. Save and Close shortcuts work in supported document editors. | No arbitrary keyboard injection. A delivered gesture may have an unknown outcome. |
| 3, 31 · Editing | Reviewed replacement and cross-app field transfer check the exact original text, element and destination before writing. No clipboard. [Mail digests](SkyDip-mail.md) preserve source text and keep each excerpt attached to its sender. | Named single-line contents only. Excel operations work on file copies. Real inbox compatibility remains unmeasured. |
| 4, 17, 18, 19 · Verification | A title or focus change alone cannot confirm a click. Check state on the target, an exact link destination or a newly observed expected label. Follow-up observations can continue without a second press. | Accessible state can be absent. Label waits support 1–90 seconds. A control change alone cannot prove the business outcome. |
| 5, 6, 22 · Overlapping work | Pointer sampling can run during OCR. Local Task inference can overlap foreground change detection. Partial requests can prewarm an empty on-device session. Deterministic substeps skip inference. | No idle recording, parallel speculative inputs or persistent used model sessions. Dependent actions await evidence. |
| 7, 15, 24 · Interruptions | Noise alone leaves work running. Recognized speech can pause at a safe boundary. A valid explicit correction changes the next action or unfinished sequence. | Speech is not speaker-identified. An effect with no reliable way to check it cannot be resumed automatically. |
| 8, 33 · Evaluation | Separate Mac input fixtures, two eight-goal on-device sets, and a paced offscreen thermal and memory exercise. | Limited synthetic coverage. General desktop autonomy and battery life remain unmeasured. |
| 9–11, 16 · Task limits | 48 explicit steps, up to 48 model decisions, 96 recorded steps and a 12-minute per-run budget. Repeated named steps are distinct. Goal-directed pagination can repeat with changed evidence. | A run can stop earlier on ambiguity, unchanged evidence, exclusions or cancellation. |
| 14, 20, 21, 25 · Language and context | More phrasing for sequences and waiting, additional spatial references, eight recent local turns, up to 96 accessible text lines and relevance-based clipping. | Command grammar is English. Local conversation expires after three minutes. Pointer references need a recent aligned observation. |
| 23, 26, 27 · Speech and vision | On-device system-language dictation option, preferred-language OCR, 960-pixel previews and up to 1,920-pixel explicit observations. Closed commands use a 160 ms pause and clear question endings can use 320 ms. | Open or correctable phrases retain a 450 ms pause. These are silence thresholds, not latency measurements. Language support depends on installed assets. |
| 28–30 · Cloud | Explicit opt-in, per-request preview and free-credit checks remain in place. Local control and the evaluation need no key. | No cloud coordinate targeting, silent failover, repeated sharing consent or live provider qualification. |
| 34 · Setup | General settings show control, screen and microphone permissions with a manual refresh. Source installer preserves the previous app. | A local build still requires Xcode, Python and applicable macOS grants. |

## Reproduce the measurements

Use an Apple silicon Mac with the current Xcode selected. From the repository root, run each foreground test separately. The desktop tests require an unlocked console with existing Accessibility access. Wait for the helper to exit before starting another. A skipped opt-in is not a pass. Close private windows before experimenting. These tests use temporary data and never need a mailbox or API key.

```bash
cd app
swift test -c release
SKYDIP_GESTURE_TEST=1 swift test -c release --filter SkyDipAXGestureTests
SKYDIP_AX_TRANSFER_TEST=1 swift test -c release --filter SkyDipAXTransferTests
SKYDIP_AX_FORM_BENCHMARK=3 swift test -c release --filter SkyDipAXFormTests.confirmedForms
SKYDIP_DESK_BENCHMARK=30 SKYDIP_DESK_MODEL_TEST=1 swift test -c release --filter SkyDipAXFormTests.deskWorkflows
SKYDIP_INBOX_BENCHMARK=30 swift test -c release --filter SkyDipAXFormTests.inbox
SKYDIP_SPEECH_TAB_BENCHMARK=30 swift test -c release --filter SkyDipSpeechBenchmark.speechToVerifiedTab
SKYDIP_FRESH_GOALS=1 swift test -c release --filter SkyDipGoalEvaluation
SKYDIP_GOAL_EVALUATION=1 swift test -c release --filter SkyDipGoalEvaluation
.build/release/SkyDip --sustained-test 60
```

The [goal evaluation](../app/Tests/MiniSkydiveTests/SkyDipGoalEvaluation.swift) uses the real local controller, including its deterministic shortcuts and Apple model, with simulated controls and a separate expected sequence. Every case gets one attempt and an eight-second cooperative timeout. The harness can pass while the model fails. Read the per-case outcome and aggregate score. The set selected by `SKYDIP_FRESH_GOALS` was written independently after the first tuning pass. Both sets are now public regression cases. New accuracy claims need new tasks.

The [transfer exercise](../app/Tests/MiniSkydiveTests/SkyDipAXTransferTests.swift) launches two temporary apps with random labels and content. It substitutes the allowed destination and activation mechanism to keep the test isolated. The source activates its peer, the test accepts the exact proposed review, and actual AX controls perform the reads and write. The test checks both fields independently. A second review races an intervening edit and must fail.

The resource exercise schedules ten tab-and-scroll pairs per second for 10–600 seconds. The in-process fixture checks actual offscreen pixels. Its temperatures are macOS thermal states. It excludes speech, external windows, OCR, models, the Python service and time waiting on real sites.

The evaluation separates input delivery from the resulting app state and the final answer. This distinction is also discussed in [The Art of Building Verifiers for Computer Use Agents](https://arxiv.org/abs/2604.06240). SkyDip has no reported score on [OSWorld](https://osworld.ai/).
