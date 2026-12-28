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

## Move between apps

Type **switch to Safari then next tab then switch to Notes** to work across two foreground windows. Each handoff waits for the requested bundle and binds subsequent steps to its active window. You can finish with a goal, for example **switch to Safari then task compare the visible prices**. The app list includes Safari, Chrome, Firefox, Brave, Arc, Edge, Finder, Mail, Notes, TextEdit, Calendar, Reminders, Preview, Messages, Maps, Calculator, Music, Numbers, Pages, Keynote, Word and Excel. Launching an app does not guarantee it exposes an editable window.

The user names each app. A page, model reply or email cannot add an app to the sequence. An unexpected change of app or a modal sheet interrupts control. Handle the dialog yourself, restore the intended window and use **Continue** when available. A named step can find controls again after a resize of the same Accessibility window. A coordinate from before a resize is no longer trusted.

## Edit and transfer text

- **Replace City with Montréal** previews the original and proposed single-line values.
- **Copy field Project name to Topic** reads one named field and previews the replacement in another. **Copy field City to Destination in Safari** adds an explicit handoff.
- The source is a snapshot. The destination must still have the same window, role, label, bounds, element and original text when SkyDip writes. SkyDip reads the result back. It uses no clipboard and never submits the form. The UI must expose a unique editable control, not just a piece of visible text. Source and destination must fit the 2,048 UTF-16-unit limit. A typed replacement is also limited to 512 characters.
- Check the destination app, document and actual values before accepting. Keep sensitive information out of these workflows. Existing-field changes always require a click on **Apply once**.

## Gestures and keyboard shortcuts

| Example | Scope |
| --- | --- |
| **Hover at 110, 170** | Move within the checked application window. |
| **Right click at 210, 180** | Request a context click. A menu can interrupt the next step. |
| **Double click at 265, 160** | Send two down/up pairs to the same target. |
| **Drag from 80, 200 to 280, 210** | Send intermediate drag events and release in the original window. |
| **Shortcut Command Shift T** | Reopen a tab in a supported browser. |
| **Press Cmd+S** or **press Cmd+W** | Save or close in TextEdit, Numbers, Pages, Keynote, Excel or Word. Inspect unsaved work first. |

Coordinates are macOS points from the top-left corner of the window. These actions always require review. A gesture receipt only establishes dispatch. Append **then wait for** and a distinct label to verify an application result. Without evidence, the sequence stops. Supported editors and browsers also allow Command with A, F, G, Shift-G and arrow keys. Browsers add T, Shift-T and 1–9. Editors add B, I, U, Z and Shift-Z. Arbitrary key sequences and plain-text “press Save” remain outside this route.

## Reviews and real clicks

The floating bar offers **Apply once** for button presses, field writes and pointer clicks. An individual user-requested shortcut or supported selection can run immediately. **Direct Control** skips per-step reviews for ordinary controls, including choices made by a model. It starts off. The orange **Direct** indicator turns it off. Insertion of a draft and each cloud request still require review.

A click sends a down and up event to the checked foreground process and window. This also works for some canvas controls with no separate Accessibility button. The executor checks focus, bounds and live target metadata. It refuses known sensitive controls, password managers and terminals. Visual clicks use a fresh comparison of the local pixels. These checks can miss harmful effects behind an ordinary label or a custom drawing. **Stay with the Mac and use trusted, reversible examples.** Do not test in a live checkout, payment, account, production or messaging window.

## Staying fast and recovering

- A sequence can contain up to **48** steps. Use **then** or **and then**. Common navigation and exact sequences skip model inference. Named fields and controls wait up to about four seconds. **Wait for Ready** checks for 15 seconds. **Wait up to 60 seconds for Ready** customizes the wait from 1 to 90 seconds.
- A title, focus change or disappeared button alone cannot prove a click worked. A verified control change establishes a local effect. For the final outcome, include a distinct expected label. If it was absent before dispatch, a paused check can wait for it again without repeating the input.
- **Task** can use up to 48 decisions with a 12-minute budget per run and a 96-entry progress ceiling. Each input depends on a fresh window check. A verified step count describes individual effects. The model can still misinterpret an unfamiliar goal or report a wrong answer.
- Press **Pause** during a resumable task. **Continue** restores a safe checkpoint for two minutes. For an explicit sequence, **continue task press Preview** replaces the paused step and preserves the rest. A replacement sequence supersedes the unfinished tail. A correction to a model goal becomes an additional instruction. Invalid corrections leave the checkpoint available.
- **Esc**, **Discard**, a new unrelated request or privacy pause clears the checkpoint. Physical takeover interrupts execution. Sound without a transcript no longer discards a task. Recognized overlapping words pause work, and only explicit corrections or continuation can resume it. Use push-to-talk around other people. An unconfirmed effect without a safe result check cannot be retried automatically.
- **Privacy pause** turns control off and clears temporary context. It cannot undo completed input or retrieve data already shared.
- During speech, pointer and Accessibility sampling can proceed while local OCR runs. With images enabled, local Task decisions can also observe foreground changes while waiting for the model, for about six seconds at most per decision. This extra sampling and model prewarming are disabled in Low Power Mode. There is no idle video stream. A rolling six-second change history and a recent image stay in memory. The assistant accepts up to eight local question and answer pairs for three minutes. **Clear conversation** forgets them.
- Image previews have a 960-pixel long-edge limit. Explicit captures can use up to 1,920 pixels at the display scale. SkyDip reuses detailed OCR only after an exact image comparison. Recognition uses supported preferred languages plus English. Voice commands still use English grammar.

For test conditions and timing boundaries, see the [measurement record](../IMPLEMENTATION_STATUS.md).
