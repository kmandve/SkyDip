# Edit an Excel workbook on your Mac

Open **Settings → Workbook → Open workbook…** and choose a trusted Excel `.xlsx` file. Choose a visible sheet, describe the edits, then click **Preview changes**. Check the sheet, every address and each new value before choosing **Save new copy…**. Pick a new filename. SkyDip leaves the source untouched and compares the saved bytes with the preview.

## Try it

Open the [sample workbook](../examples/skydip/Sales.xlsx) and select **Sales**. Paste this command into the Workbook tab.

```text
Set A2 to Blue; set B2 to 15; highlight A3:C3
```

The preview covers five cells. A2 changes from “Part A” to “Blue” and B2 changes from 10.5 to 15. The three existing cells A3 through C3 get a yellow fill. The total formula in C2, the number format and alignment in B3, and the hidden Archive sheet remain in the copy. Verify in your spreadsheet app after recalculation.

## Choosing an instruction

- **Exact commands** run offline without a model. Use `set B2 to 45`, `set A2 to "0045"` for a text identifier, or `highlight A2:B3`. Separate edits with a semicolon or line break. Every target must already exist in the file. A blank-looking cell may have no stored entry.
- **Numeric conditions** run across the whole named range offline. Try `highlight B2:B3 above 15` on the original sample. Only B3 should turn yellow. Use `above` or `below` for a strict comparison of stored numbers. Equality never matches. Use complete numeric ranges without formulas, blanks, hidden rows or text. Check up to 20,000 cells per request with at most 500 changes. A condition with no matches stops the preview.
- **Natural instructions** use Apple Intelligence on a limited local sample. Try “Mark the price of Part B in yellow.” Check every result. The sample can omit data, and the model can misunderstand a condition. Use exact addresses for edits beyond the sample.
- The preview shows stored values, which can differ from formatted dates, currency or other display values. Formulas appear as `[formula]`. SkyDip does not execute formulas or refresh their stored results. Recalculate in your spreadsheet app before relying on totals.

## Scope and safeguards

This editor makes a new file from a snapshot. Save any edits in Excel or Numbers before opening the file here. Reopen it in SkyDip after subsequent changes. The source file, model sample and proposed edits stay on the Mac. **Clear** or privacy pause discards the in-memory preview.

- Each preview applies to one worksheet and supports 1–50 operations covering at most 500 distinct cells. A value edit affects one cell. A highlight can cover a rectangular range. Touching a cell twice, targeting a formula, or including a missing, merged, hidden or protected cell cancels the whole preview.
- Values must be plain single-line text of at most 512 printable characters or finite numbers of at most 15 digits of precision. Prefixes that could start a formula are blocked in text. The editor rejects macros, external relationships, linked data and unsupported package features. Use only files from trusted sources. This editor does not sanitize workbooks or securely erase old data such as shared strings.
- Input is capped at 2 MiB compressed, 12 MiB expanded, 6 MiB per part, 256 parts and 12 visible worksheets. XML complexity and depth are bounded. The verified copy may be up to 4 MiB. The preview samples at most 30 visible rows with up to 16 cells each per sheet and a shared text budget of about 10 KiB. The local model sees at most 5,000 bytes of serialized row data from the selected sample.
- Highlighting creates a fill and clones the relevant cell styles. The verifier reopens the package, compares unaffected part contents byte for byte, checks the edited XML trees and reads each edited cell back. Unsupported workbooks or inconclusive checks stop before save.

Run the isolated workbook checks with `.venv/bin/python -m pytest -q tests/test_skydip_sheets.py`. The workbook logic uses Python's standard library.
