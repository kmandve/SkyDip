# Control apps and windows with SkyDip

Start with [the offline practice page](../examples/skydip/controls.html). Open it from your checkout, put the browser in front, and keep the floating bar away from the form. In **General**, enable **Control apps and windows**. macOS requires Accessibility permission for desktop actions. **Read images of the active window** is optional for named controls. It requires Screen Recording permission.

## Choose how to act

| Request | How SkyDip handles it |
| --- | --- |
| **Next tab** | Dispatch the native shortcut and check the result. No model, OCR or network request. |
| **Show me where the Filter button is** | Highlight the live control without acting. Numbered alternatives are for pointing only. If image reading is enabled, a text-only match can be highlighted too. |
| **Do it** | Use a single, verified control within 12 seconds of highlighting it. This rechecks the exact window, visible text, control list, location and link destination. The usual safety rules apply. A changed page, ambiguous target or text-only marker needs a new request. |
| **Scroll up a bit** | Use one scroll. “A lot” requests three. To specify a count, try “scroll down twice” or “scroll up four times”. |
| **Click Filter** | Try the exact accessible name first. For an ambiguous name, use the displayed numbers. For an absent name, enabled window images allow local text recognition, then a model may help. |
| **Click here** | Click at the pointer in the active window. With typed input, put the pointer over the intended target before pressing Return. With voice, keep it still until the utterance ends. |
| **Click at 240, 180** | Click at that offset in macOS points, measured right and down from the window's top left, including the title bar. |
| **Fill City with Denver** | Find a uniquely labeled, editable, empty field, write a single line and verify the text. Phone, password, login and payment forms are poor places to experiment. |
| **Fill City with Denver then click Filter then wait for Denver results** | Parse the full sequence, execute it in order, then look for the expected result. Use an exact, distinct visible label. |
| **Task find the lowest price in stock and select the matching row** | Repeatedly read the foreground window and ask the chosen model for one next action. Results depend on the visible context and the model. |
| **Continue task use the second column** | Resume a paused goal with a correction in the original window. Check what has already changed. |
| **Show windows** | Choose a live window by number or click its name. |
| **Compare these windows** | Select two to five windows for a read-only comparison. |
| **Switch to tab three** | Select by position. Try **go to the Calendar tab** to match a label. |

Speak or type requests into the same bar. Most do not need a prefix. **Task** explicitly asks for planning if SkyDip has no direct route. Try **next tab then summarize the visible terms**. Only the summary needs a model.

## Move between apps

In **Settings → Shortcuts → App nicknames**, enter a nickname and the exact app name, for example **Work browser** and **Google Chrome**. **Open Work browser**, **Launch Work browser** and **Switch to Work browser** now address that app. This applies to standalone launches. A nickname cannot override an app name or change dictated text. Use the minus button to remove it. These mappings stay in local preferences and do not grant an app access to your screen.

**Open Chrome** uses the installed app. **Open Chrome and choose my profile** uses the name under General when the profile chooser is visible. **Close Chrome** closes a window, including its tabs. **Quit Chrome** asks separately before quitting the entire app. Closing a window or quitting may still leave a system dialog for you to handle.

Try **switch to Safari then next tab then switch to Notes**. Each move waits for the requested app or window. SkyDip indexes apps in the standard local, system and user Applications folders. The window list also includes running eligible apps. Apps with custom accessibility controls, missing titles and windows in other macOS Spaces can be unavailable.

- **Show windows** lists available windows on connected displays, including eligible minimized windows. Say **number two** while the chooser is visible. Numbers expire after 30 seconds.
- **Switch to the other Chrome window**, **move to the window on my left**, **go to the window named Planning** and **switch to the Planning window in TextEdit** use live window information. The app checks the window after activation before continuing. If the name is ambiguous, pick a numbered choice.
- **Compare these windows and tell me which option costs less** opens a selector for two to five windows. Only the selected windows are visited. SkyDip tries to restore the starting window before answering. It can miss content below the fold or in an inaccessible view.
- A complex goal can ask the model to choose an offered window from a short, filtered list. Window names stay on the Mac for ranking. The background list sent in a reviewed cloud request contains application names. Screen excerpts can still contain titles and sensitive content. Switching windows cancels a previous sharing grant. A model cannot supply an arbitrary PID or launch command.
- A system sheet or an unexpected focus change can interrupt the task. Handle the dialog, restore the intended window and continue if offered. A named step can find controls again after a resize. Old coordinates stop working after a resize.

## Edit and transfer text

- **Type the words open Chrome** previews the literal phrase. You can edit the text and click **Insert**. It never presses Return.
- **Summarize this and put it in Notes** or **take that to the Planning window in TextEdit** brings a short answer into an existing editor. Focus an editable destination first. You can refer to a recent answer for three minutes. The answer is treated as text, including when it resembles a command.
- **Replace City with Montréal** previews the original and proposed single-line values.
- **Copy field Project name to Topic** reads one named field and previews the replacement in another. **Copy field City to Destination in Safari** adds an explicit handoff.
- The source is a snapshot. The destination must still have the same window, role, label, bounds, element and original text when SkyDip writes. SkyDip reads the result back. It uses no clipboard and never submits the form. The UI must expose a unique editable control. A visible label alone may be insufficient. Source and destination must fit the 2,048 UTF-16-unit limit. A typed replacement is also limited to 512 characters.
- Check the destination app, document and actual values before accepting. Keep sensitive information out of these workflows. Existing-field changes always require review.

<p align="center"><img src="media/writing-dark.png" width="560" alt="An editable draft with the destination app, original and replacement text"></p>

## Gestures and keyboard shortcuts

| Example | Scope |
| --- | --- |
| **Hover over Roadmap** or **right-click Roadmap** | A unique visible control, rechecked after review. |
| **Double-click here** | A single identifiable control at the original pointer location. |
| **Drag Roadmap to Next week** | Two separate ordinary controls in the same window. |
| **Hover at 110, 170** | Move within the checked application window. |
| **Right click at 210, 180** | Request a context click. A menu can interrupt the next step. |
| **Double click at 265, 160** | Send two down/up pairs to the same target. |
| **Drag from 80, 200 to 280, 210** | Send intermediate drag events and release in the original window. |
| **Shortcut Command Shift T** | Reopen a tab in a supported browser. |
| **Press Cmd+S** or **press Cmd+W** | Save or close in TextEdit, Numbers, Pages, Keynote, Excel or Word. Inspect unsaved work first. |

Coordinates are macOS points from the top-left corner of the window. These actions always require review. A gesture receipt only establishes dispatch. Append **then wait for** and a distinct label to verify an application result. Without evidence, the sequence stops. Supported editors and browsers also allow Command with A, F, G, Shift-G and arrow keys. Browsers add T, Shift-T and 1–9. Editors add B, I, U, Z and Shift-Z. For a named menu action, try **Choose Rebuild from the Index menu** or **Save as**. The app verifies an enabled item and asks before selecting it. Arbitrary key sequences, shell commands and unreviewed submission shortcuts are excluded.

## Reviews and real clicks

In normal mode, the bar asks before ordinary button presses, writes and pointer clicks. **Direct control** lets ordinary actions proceed without review, including a model’s choices. It starts off. Replacements, gestures, draft insertion, website launches and cloud sharing still need review.

A request to empty Finder’s Trash, delete a selection, publish externally or make a purchase is sensitive. SkyDip can offer a single identified action for physical confirmation. Only a click in the matching review can approve it. A protected button requires an unambiguous ordinary button role, the original live control, an unchanged window image and a timely response. An unsupported request stops. The user handles follow-up dialogs. Never assume a control is harmless because a model recognized it.

<p align="center"><img src="media/protect-light.png" width="560" alt="SkyDip asks for one physical confirmation before a destructive operation"></p>

A click sends a down and up event to the checked foreground process and window. This also works for some canvas controls with no separate Accessibility button. The executor checks focus, bounds and live target metadata. It refuses known sensitive controls, password managers and terminals. Visual clicks use a fresh comparison of the local pixels. These checks can miss harmful effects behind an ordinary label or a custom drawing. **Stay with the Mac and use trusted, reversible examples.** Do not test in a live checkout, payment, account, production or messaging window.

## Staying fast and recovering

- A sequence can contain up to **48** explicit steps. Use **then** or **and then**. Common navigation and exact sequences skip model inference. Named fields and controls wait up to about four seconds. **Wait for Ready** checks for 15 seconds. **Wait up to 60 seconds for Ready** customizes the wait from 1 to 90 seconds.
- A title, focus change or disappeared button alone cannot prove a click worked. A verified control change establishes a local effect. For the final outcome, include a distinct expected label. If it was absent before dispatch, a paused check can wait for it again without repeating the input.
- **Task** can use up to 48 decisions with a 12-minute budget per run and a 96-entry progress ceiling. Each input depends on a fresh window check. A verified step count describes individual effects. The model can still misinterpret an unfamiliar goal or report a wrong answer.
- Press **Pause** during a resumable task. **Continue** restores a safe checkpoint for two minutes. For an explicit sequence, **continue task press Preview** replaces the paused step and preserves the rest. A replacement sequence supersedes the unfinished tail. A correction to a model goal becomes an additional instruction. Invalid corrections leave the checkpoint available.
- **Esc**, **Discard**, a new unrelated request or privacy pause clears the checkpoint. Physical takeover interrupts execution. Sound without a transcript no longer discards a task. Recognized overlapping words pause work, and only explicit corrections or continuation can resume it. Use push-to-talk around other people. An unconfirmed effect without a safe result check cannot be retried automatically.
- **Privacy pause** turns control off and clears temporary context. It cannot undo completed input or retrieve data already shared.
- During speech, pointer and Accessibility sampling can proceed while local OCR runs. With images enabled, local Task decisions can also observe foreground changes while waiting for the model, for about six seconds at most per decision. This extra sampling and model prewarming are disabled in Low Power Mode. There is no idle video stream. A rolling six-second change history and a recent image stay in memory. The assistant accepts up to eight local question and answer pairs for three minutes. Say **clear conversation** to forget them.
- Image previews have a 960-pixel long-edge limit. Explicit captures can use up to 1,920 pixels at the display scale. SkyDip reuses detailed OCR only after an exact image comparison. Recognition uses supported preferred languages plus English. Voice commands still use English grammar.

For test conditions and timing boundaries, see the [measurement record](SkyDip-0.6.md).
