# SkyDip

**A voice and keyboard assistant for your Mac.** Click the mic once to work hands-free, or hold a shortcut for a single request. Switch to a window by name, ask about what you see, or bring an answer into another app. SkyDip runs common commands on your Mac and can ask a model for help with longer requests.

<p align="center"><img width="560" src="docs/media/answer-light.png" alt="SkyDip answers a question about train times in the floating bar"></p>

[Install](#install-from-source) · [Everyday controls](docs/SkyDip-control.md) · [Sail and other providers](docs/SkyDip-build.md#optional-cloud-reasoning) · [Measurements](docs/SkyDip-0.6.md) · [Source and credits](#credits-and-license)

## Your first minute

1. Open **SkyDip**. Choose **… → Settings → General**. Allow Accessibility in macOS and turn on **Control apps and windows**. Leave **Direct control** off while you get familiar with the app. Switch on **Show SkyDip’s cursor** to follow the target of an action.
2. Try typing **show windows** and press Return. Choose a window by number or click its name. You can also use **… → Show windows**.
3. **For hands-free control, click the microphone once.** Grant access if macOS asks. When the bar says **Listening**, say **next tab**, pause, and give your next request. Click the mic again to mute. There is no wake word. To send just one request, hold **⌃ ⌥ ⌘ Space** (Control, Option, Command and Space) and release when finished. Change that shortcut in **Settings → Shortcuts**.
4. In **Privacy**, enable **Read images of the active window** and grant Screen Recording for visual questions, OCR and more precise visual targeting. The microphone and screen have separate switches.
5. Press **Esc** to stop. **⌃ ⌥ ⌘ P** pauses privately and clears transient context. **⌃ ⌥ ⌘ S** brings up the bar for typing. Press it again while the bar has focus to hide it. Hiding it stops the current task and mutes the microphone.

### What to say

| Try saying | What happens |
| --- | --- |
| “Open Chrome and choose my profile” | Uses the profile name in General, initially your Mac account name. Requires a visible Chrome picker. |
| “Open work browser” | Define **Work browser** in **Settings → Shortcuts → App nicknames** first. |
| “Close Chrome” | Closes a Chrome window. “Quit Chrome” requests a separate review for the whole app. |
| “Switch to the other Safari window” | Checks the actual window that came forward. Ambiguous choices stay visible. |
| “Switch to the window with my itinerary” | Looks for matching title words across apps. |
| “Show me where the Filter button is” | Highlights a visible match without clicking. For a single verified control, follow with “do it” within 12 seconds. |
| “Scroll down a little” | Uses one measured scroll. You can also ask for up to five scrolls at a time. |
| “Compare these windows and tell me which train gets in first” | Lets you select two to five windows, reads visible excerpts and attempts to return to the original window. |
| “Right-click Roadmap” or “drag Roadmap to Next week” | Resolves named controls and offers a review. The app must expose both drag endpoints. |
| “Summarize this and put it in the Planning window in TextEdit” | Checks the destination and opens an editable draft for your approval. |
| “Fill City with Denver then click Filter then wait for Denver results” | Follows a sequence and looks for a specific result. Try the [offline practice page](examples/skydip/controls.html). |
| “Search mail from Mira about briefing” | Opens a [local Mail filter](docs/SkyDip-mail.md). Loading an inbox takes an explicit click. |
| “Wait” followed by “continue task” | Pauses a resumable sequence. Add a correction after “continue task” to change what happens next. |

<p align="center"><img width="560" src="docs/media/windows-dark.png" alt="Four windows from three apps in SkyDip’s window chooser"></p>

## How it works

- **Voice.** SkyDip starts muted. Hands-free listening stays on across requests. Mute it before a conversation or playing a video, since it can mistake background speech for commands. Apple’s local recognition handles live speech. An optional local Parakeet pass checks short, ambiguous English phrases. Hold to talk ends the request on release. Hands-free waits for a pause so you can finish a thought. **Whisper mode** uses the optional local Qwen3-ASR pack for a second reading on short English holds. Parakeet can stand in if Qwen is unavailable. Clear commands run automatically. For a conflicting target, repeat the request or edit a reading. The optional rating exercise lives in **Voice → Check my voice**.
- **Desktop.** Swift resolves common commands and reads Accessibility controls across native apps and browsers. It can raise, restore and verify eligible application windows. Visual tasks can also use a short history of the active window. Background windows are brought forward deliberately when a task needs them.
- **Reasoning.** Apple Intelligence handles local questions and planning on supported systems. The optional DeepSeek routes are Sail, Vultr Free (text only) and Vercel AI Gateway. You choose the provider and review what leaves your Mac. No cloud service is required for everyday commands.
- **Control.** A task can observe, act, check an outcome and decide again. The app tracks what it has verified. If it cannot tell whether input took effect, it stops or checks an expected result again. Inspect the actual app before retrying.

**Keep control of sensitive actions.** Known destructive, account, financial and external actions require a separate physical click or are refused. You can review the target and cancel. Direct control lets ordinary clicks, tab and window closes and some empty-field writes skip review. Misleading labels and custom controls can hide side effects. Keep Direct control off around sensitive content. Terminals, credential prompts and several system apps are excluded.

## Install from source

Use an Apple silicon Mac, Xcode with Swift 6 and arm64 Python 3.11 or later. The deployment target is macOS 13. For the local speech and reasoning features use current macOS, current Xcode and installed Apple Intelligence models. This is a locally ad hoc signed build. macOS can require renewed permissions after an update.

```bash
git clone https://github.com/kmandve/SkyDip.git
cd SkyDip
bash app/scripts/skydip-build.sh --install
open "$HOME/Applications/SkyDip.app"
```

[Choose a microphone or voice pack](docs/SkyDip-build.md#voice-and-quiet-rooms) · [Set up DeepSeek](docs/SkyDip-build.md#connect-sail) · [Roll back or remove](docs/SkyDip-build.md#restore-or-remove)

The first build installs a private Python environment. SkyDip can live alongside MiniSkydive. The inherited platform apps have their own build and provider instructions. This guide describes the SkyDip target only.

## Evidence and limitations

The [0.6 measurements](docs/SkyDip-0.6.md) distinguish synthetic speech, model decisions on staged observations, native input and real browser exercises. Synthetic success cannot predict performance on your voice or unseen tasks. Complex websites, unlabeled canvases, custom editors and system dialogs can still require manual help. Long tasks need supervision.

[Qualification checklist](docs/qualification.md) · [Implementation record](IMPLEMENTATION_STATUS.md) · [Swift app](app/Sources/SkyDip/) · [Native controls](app/Sources/MiniSkydiveKit/Input/) · [Local service](src/skydive_agent/skydip/) · [Contributing](CONTRIBUTING.md). Please use fabricated examples in [issue reports](https://github.com/kmandve/SkyDip/issues/new). Keep private screenshots, transcripts and keys off GitHub.

## Credits and license

SkyDip is an independent [Apache 2.0](LICENSE) fork of [MiG-NJU/MiniSkydive](https://github.com/MiG-NJU/MiniSkydive/tree/6b1879aba6bfd1e5c805eb148313190ae6629417). It builds on the native floating bar, hotkeys, capture and input libraries. It adapts [MiniSkydive-Pro’s time-aligned observation buffer](https://github.com/chensnathan/MiniSkydive-Pro/blob/b768c6b48c7cd6a88bd8a157d6db1817a735f7cb/src/skydive_agent/audio/av_sync.py) and draws on its audio recovery design. See the [upstream citations](https://github.com/MiG-NJU/MiniSkydive/blob/6b1879aba6bfd1e5c805eb148313190ae6629417/README.md).

The lighter English model is [NVIDIA Parakeet TDT 0.6B v2](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), converted to quantized ONNX by [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx). The optional quiet-speech pack uses [Qwen3-ASR-0.6B](https://huggingface.co/Qwen/Qwen3-ASR-0.6B) and [Salvatore Sanfilippo’s MIT-licensed qwen-asr](https://github.com/antirez/qwen-asr/tree/924694251d9e0f18e5d86bbd06aa3ab5f870002d). Weights are downloaded separately. The images above are native renders with fictional content. SkyDip is independent of OpenAI and the original maintainers.
