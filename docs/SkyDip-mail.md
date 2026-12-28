# Search mail and check links

SkyDip supports three ways to work with mail. The **Mail** tab handles Apple Mail and saved messages on the Mac. To interact with webmail in the foreground, use the floating bar.

## Try it without a mailbox

1. Open **Settings → Mail → Open .eml files…** and choose the three [example messages](../examples/skydip/mail/). They are fictional and deliberately share names and subjects.
2. Enter **from Mira**. Two messages should match. Choose **Summarize first 2** to see a numbered excerpt for each sender. Short excerpts need no model. Longer messages with multiple sentences use Apple Intelligence when available.
3. Narrow the filter to **from Mira about briefing**. Open the matching message and ask **What is the new meeting day?** The message says Thursday at 9 am in Boston.
4. Select **View agenda**. Check that the floating bar shows `example.org` and the full address ending in `/agenda?day=thursday`. Choose **Cancel** for this example. The sample uses a placeholder address.
5. Return to **Results** or use **Clear** to discard the loaded messages. Leaving this tab or starting privacy pause clears the Mail workspace.

Saved messages can include plain text or HTML. SkyDip extracts text and link targets without rendering the HTML or fetching remote images. For alternative versions it prefers the plain text and also extracts HTML links. The parser skips attachments. It cannot reproduce every CSS visibility rule. Choose up to 30 files, each up to 2 MiB and together up to 12 MiB.

## Use Apple Mail

Open Mail first. Say **search mail from Mira about briefing** or open the Mail tab. The command fills in a filter. Select **Load Apple Mail** to initiate access. macOS may request Automation permission. The adapter uses read-only Apple events addressed to the running Mail process. The app does not ask for an email password or a Gmail token.

- SkyDip reads sender and subject information for up to the first 150 items in the combined inbox in the order Mail supplies them. Search is local to those headers. Use `from Mira`, `subject:briefing`, `from Mira about briefing` or a few words across both fields. A missing result can be outside the loaded range.
- Opening a result requests that message. **Summarize first N** requests up to five matching messages. If Mail reordered or changed the selection, reload the inbox. Mail itself may need to retrieve a message from its server.
- The Mail tab displays up to 12,000 characters from each selected message. Questions about a message use Apple Intelligence and the beginning of its text.
- For a digest, SkyDip divides a 6,100-byte source budget between the selected messages. It keeps short text up to 220 characters together. For a longer excerpt it considers the first 24 sentences, each limited to 260 characters. The on-device model can select one sentence per message. SkyDip checks the indices and displays source text under its original sender. It normalizes whitespace and masks common link formats. If the model cannot select valid sentences, the **Local fallback excerpts** option favors dates, deadlines, changes and subject matches. Fallback uses no network. Either method can miss a later correction or omit important context. Check the source before relying on a date or instruction.
- Apple Mail supplies plain text. A button whose destination is hidden behind HTML may require opening a saved `.eml` copy or using webmail. The live mailbox adapter still needs an owner-approved test with an actual inbox. The synthetic checks use Apple's installed Mail dictionary and generated descriptors.

**Mail tab privacy.** Message questions and summaries stay on the Mac, even with a cloud profile selected. Only explicitly reviewed HTTPS addresses can be handed off from this tab. A link label can be misleading. Always inspect the host and full address. The destination can track a visit, redirect or cause an immediate action. Direct Control does not bypass this review. An accepted handoff means the browser received the request. SkyDip does not assert that the page loaded.

## Work in visible webmail

Keep the inbox in front, enable **Control the foreground app** and try a command in the floating bar.

- **Open email from Mira Chen about Project briefing**
- **Click link View agenda**
- **Open email from Mira Chen about Project briefing then click link View agenda**

SkyDip uses the names and roles that the current window exposes to Accessibility. It expects the sender and subject in a single accessible row, link or button label separated by `·`, `•`, `—` or `|`. Use the full sender, subject and link text. A link must expose an HTTP or HTTPS destination. With Direct Control off, the review shows the host. SkyDip checks the exact destination again before pressing. Large inboxes can exceed the scan limit, and an app that exposes separate sender and subject controls will need a manual search or a saved message. Ambiguous or missing matches require a more specific request or a manual search. Bring the right messages into view before asking. Opening a message in webmail may mark it read. A link can open a new tab or switch applications. Check the resulting window if SkyDip cannot confirm the transition.

The [practice inbox](../examples/skydip/inbox.html) is an offline HTML fixture. The Mac integration test supplies a synthetic web origin and uses a same-document fragment. With a local `file:` address SkyDip can refuse the link. Do not disable the URL checks. Ordinary webmail tasks follow the foreground control and cloud review settings. Keep Direct Control off when a click could have consequences.
