# Control a Mac window with SkyDip

Start with [the offline practice page](../examples/skydip/controls.html). Open it from your checkout, put the browser in front, and keep the floating bar away from the form. In **General**, enable **Control the foreground app**. macOS requires Accessibility permission for desktop actions. **Use window images** is optional for named controls. It requires Screen Recording permission.

## Choose how to act

| Request | How SkyDip handles it |
| --- | --- |
| **Next tab** | Dispatch the native shortcut and check the result. No model, OCR or network request. |
| **Click Filter** | Try the exact accessible name first. For an ambiguous name, use the displayed numbers. For an absent name, enabled window images allow local text recognition, then a model may help. |
| **Click here** | Click at the pointer in the active window. With typed input, put the pointer over the intended target before pressing Return. With voice, keep it still until the utterance ends. |
| **Click at 240, 180** | Click at that offset in macOS points, measured right and down from the window's top left, including the title bar. |
| **Fill City with Denver** | Find a uniquely labeled, editable, empty field, write a single line and verify the text. Phone, password, login and payment forms are poor places to experiment. |
| **Fill City with Denver then click Filter then wait for Denver results** | Parse the full sequence, execute it in order, then look for the expected result. Use an exact, distinct visible label. |
| **Task find the lowest price in stock and select the matching row** | Repeatedly read the foreground window and ask the chosen model for one next action. Results depend on the visible context and the model. |
| **Continue task use the second column** | Resume a paused goal with a correction in the original window. Check what has already changed. |
| **Edit workbook** | Pick a saved file for [local Excel editing](SkyDip-sheets.md). Preview changes and verify the exported copy. |

Prefer Return for a command or a series of named steps. Use **Task** to ask the model to decide what to do next. A shortcut like **next tab** also works through **Task**. To combine navigation and reading, try **next tab then summarize the visible terms**. Only the summary needs a model.

## Reviews and real clicks

The floating bar offers **Apply once** for button presses, field writes and pointer clicks. An individual user-requested shortcut or supported selection can run immediately. **Direct Control** skips per-step reviews for ordinary controls, including choices made by a model. It starts off. The orange **Direct** indicator turns it off. Insertion of a draft and each cloud request still require review.

A click sends a down and up event to the checked foreground process and window. This also works for some canvas controls with no separate Accessibility button. The executor checks focus, bounds and live target metadata. It refuses known sensitive controls, password managers and terminals. Visual clicks use a fresh comparison of the local pixels. These checks can miss harmful effects behind an ordinary label or a custom drawing. **Stay with the Mac and use trusted, reversible examples.** Do not test in a live checkout, payment, account, production or messaging window.

## Staying fast and recovering

- A named sequence supports up to 12 steps. SkyDip waits briefly for late controls and up to about five seconds for an explicit result. If a press cannot be confirmed, the runner can use a following **wait for** assertion when the expected text was absent before dispatch. It never repeats an uncertain press just because the result was late.
- **Task** works in one foreground window. It has a budget of 16 decisions, repeated-action checks and a three-minute limit per run. It can choose a visible control, fill user-supplied text, navigate, wait, ask a question or report an answer. Visual point proposals require a local model with vision and enabled window images. A model response can still be mistaken. The verified count covers the individual effects that SkyDip could check.
- **Continue** appears when SkyDip can pause before an action. A checkpoint expires after two minutes. It is discarded on cancellation, a new unrelated request or privacy pause. An unverified change may already have occurred. Inspect the app before starting again.
- **Esc** stops pending work and listening. Physical keyboard or mouse takeover also interrupts work. **Privacy pause** additionally disables control, clears temporary context, and stops capture. Neither operation undoes completed actions.
- During speech, SkyDip can follow short-lived changes in the foreground window. It keeps one recent image for context and a bounded six-second history of text changes. A still image reduces the sampling rate. It does not record desktop video at idle. Local follow-ups can use the last three recent exchanges for up to three minutes. Use **clear conversation** to forget them.
- If you see a changed-target warning, restore focus, check the window and issue a fresh request. A window move, display change, overlay or changing page can invalidate an earlier observation. An app can ignore the event, hide a field from Accessibility or change something that SkyDip cannot verify. A focused control alone does not prove that an entire task succeeded.

For test conditions and timing boundaries, see the [measurement record](../IMPLEMENTATION_STATUS.md).
