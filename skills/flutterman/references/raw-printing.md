# Raw printing: receipts, labels and dot matrix

Raw jobs are fast and sharp, but the bytes must be in the printer's own language:

| Language | Printers |
|---|---|
| ESC/POS | most thermal receipt printers |
| ESC/P | dot matrix, such as the Epson LX series |
| ZPL, TSPL, EPL | label printers |

## Prefer a template to hand-written bytes

[Raw Print Visual Editor](https://hrydi.github.io/raw-print-visual-editor/) is a free
drag-and-drop designer for ESC/POS receipts (58 and 80 mm) and ESC/P invoices. It
handles column widths, wrapping, page breaks, repeated headers and character encoding,
which are the parts that usually go wrong by hand.

1. Start from a ready-made template, so the feature works before anyone designs anything:
   `https://github.com/hrydi/raw-print-visual-editor/tree/main/app/site/templates` has
   `pos-80.json`, `pos-80-42.json`, `pos-58.json` and `lx-310.json`. The user can open the
   same file in the editor later to change the layout.
2. Copy `app/site/lib` from `https://github.com/hrydi/raw-print-visual-editor` into the
   web app, and serve the template next to it.
3. Combine template and data in the browser:

```js
import { render } from '/js/raw-print/render.js';

const { bytes, warnings } = render(template, data); // Uint8Array
await fm.print({ printer, items: [{ type: 'raw', data: bytes }] });
```

`data` must use the technical names listed in the template's `fields`. Templates do no
arithmetic: send subtotal, tax and total from the backend. `render` throws when a
number does not fit its column, rather than printing a shortened amount.

On a Node backend the same modules run on the server, which allows `allowedHashes`. Save
them with a `package.json` containing `"type": "module"`. For other backends, the same repository has a Docker service with
`POST /render`, which returns them as base64 in `raw`.

To check any raw job without a printer, paste its base64 into
`https://hrydi.github.io/raw-print-visual-editor/preview.html`. It draws the paper and warns
about unknown commands and lines that are too wide. Everything stays in the browser.

## When writing bytes yourself

- Build a byte string on the server, send it as base64, and decode it to a
  `Uint8Array` in the browser.
- Start with reset (`ESC @`, `1B 40`), which also clears settings left by the previous job.
- Remove control characters from all user data.
- Money that does not fit must be an error, never cut off.

- Text outside ASCII needs the printer's code page, not UTF-8. Either write accents as
  plain letters (é to e), which works everywhere, or encode to code page 437 and select it.

| ESC/POS | Bytes |
|---|---|
| Bold on, off | `1B 45 01`, `1B 45 00` |
| Align left, centre, right | `1B 61 00`, `1B 61 01`, `1B 61 02` |
| Double width and height on, off | `1D 21 11`, `1D 21 00` |
| Code page 437 | `1B 74 00` |
| New line | `0A` |

**ESC/POS:** 80 mm paper usually holds 48 characters per line (42 on Epson TM-T88), and
58 mm holds 32. End with a few empty lines before cutting (`1D 56 42 00`), because the
cutter is above the print head. Plain `-` and `=` are safer than line-drawing characters
on inexpensive printers.

**ESC/P, LX series:** 80 characters per line at 10 cpi, about 137 condensed (`0F`, cancel
with `12`). Set the page length in lines (`1B 43 21` is 33 lines, half a page of 11 inch
paper) and finish every page with a form feed (`0C`), or the next job starts in the
middle of the form. Send `1B 74 01` before using line-drawing characters.
