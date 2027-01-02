---
name: flutterman
description: Add silent printing (no print dialog) to a web app with Flutterman, the free desktop bridge that connects a browser page to local printers over a signed WebSocket, similar to QZ Tray. Use this skill whenever the user mentions Flutterman, flutterman.js, silent or direct printing from a browser, "cetak langsung" or "cetak tanpa dialog", replacing QZ Tray, or wants a web app in any language (PHP, Laravel, Node, Python, ...) to print receipts, labels, invoices or PDFs to thermal, ESC/POS, ZPL or dot matrix (ESC/P, Epson LX) printers, share a USB-only printer with colleagues through the web app, or debug errors such as SIGNATURE_INVALID, CERTIFICATE_UNTRUSTED, ACCESS_DENIED or NOT_RUNNING.
license: MIT
---

# Printing from a web app with Flutterman

Flutterman runs on the user's computer and listens on `127.0.0.1`. The page sends
it print jobs; the web app's backend signs every message. The user approves the
site once in Flutterman.

```
page ──ws://127.0.0.1──> Flutterman ──> OS spooler ──> printer
  └── asks for a signature ──> your backend (holds the private key)
```

An integration is four pieces: a key pair, a signing endpoint, the browser SDK, and
the certificate imported on users' computers. Look at the project first (framework,
how login and CSRF work, how documents are authorised), then fit these pieces into
its existing conventions.

## 1. Key and certificate

```
openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 825 \
  -keyout private-key.pem -out certificate.pem -subj "/CN=Your App Name"
```

The common name is what users see in the approval dialog, so use the app's real
name. Keep `private-key.pem` outside the web root, out of git, and readable only by
the backend: whoever has it can print as this app on every computer that trusts it.
`certificate.pem` is public.

Note the expiry date (825 days here) somewhere the team will see it. A new certificate
has to be imported on every computer again, so hand it out before the old one expires.

## 2. Signing endpoint

Copy the signer for the backend's language. Each one validates the message before
signing, and returns nothing when it should be refused:

| Backend | File |
|---|---|
| PHP 5.6+ | `assets/flutterman_sign.php` |
| Node.js 18+ | `assets/flutterman-sign.mjs` |
| Python 3.8+ (`cryptography`) | `assets/flutterman_sign.py` |
| Anything else | port one of these; the algorithm is RSASSA-PKCS1-v1_5 with SHA-256, base64 |

Then expose two routes:

- `GET /print/certificate` returns `certificate.pem` as text.
- `POST /print/sign` takes the raw request body, and returns the signature as plain
  text, or 403.

The signing route is the security boundary of the whole integration, so give it:

- **Login, and the permission check** if only some roles may print. Apply the same check
  to the route that returns the document; the certificate itself is not secret.
- **CSRF protection** as the project does elsewhere. If it has none, refuse requests
  whose `Origin` header is not the app itself.
- **The validating signer, unmodified in spirit.** An endpoint that signs whatever
  it receives lets any page that can reach it act as this app.
- **Raw body handling.** The signature covers the exact bytes. Frameworks that trim
  strings or parse JSON first break it (in Laravel use `$request->getContent()`). In
  Node, join the chunks as Buffers before decoding: `text += chunk` corrupts a
  non-ASCII character that falls on a chunk boundary.

`origin` must be exactly what the browser shows: scheme, host and port. `localhost` and
`127.0.0.1` are different origins. Take it from configuration, not from the request's
`Host` header.

`allowedCalls` defaults to `printers.list` and `print`. When the backend makes the
documents, also pass `allowedHashes`, so that a tampered page cannot print anything else:
when returning a document, store the lowercase hex SHA-256 of its exact bytes in the
user's session (the last 20 or so are enough), and pass that list when signing. This only
works for bytes made on the server, not for those rendered in the browser.

Check the running endpoint before moving on. This catches the mistakes that are easy
to miss by eye, including signers that accept anything:

```
node scripts/check-signing.mjs --certificate https://app.test/print/certificate \
  --sign https://app.test/print/sign --origin https://app.test \
  --header "Cookie: session=..." --header "X-CSRF-Token: ..."
```

Pass whatever headers a logged-in page would send. Use a test account.

## 3. Browser

Get `flutterman.js` from
`https://github.com/hrydi/flutterman/releases/latest/download/flutterman.js` and
serve it from the app itself. It has no dependencies, defines `window.Flutterman`,
and also works with `require`.

```js
const fm = new Flutterman({
  certificate: async () => {
    const r = await fetch('/print/certificate');
    if (!r.ok) throw new Error('Certificate unavailable');
    return r.text();
  },
  sign: async (message) => {
    const r = await fetch('/print/sign', { method: 'POST', body: message, headers: { 'X-CSRF-Token': csrf } });
    if (!r.ok) throw new Error('The server refused to sign');
    return r.text();
  },
});

const printers = await fm.printers(); // [{name, driver, isDefault, state, interactive}]
await fm.print({
  printer: 'Kasir',          // exact name; omit for the default printer
  jobName: 'Invoice INV-001',
  copies: 1,
  items: [{ type: 'pdf', data: pdfBlob }],
});
```

Create one `Flutterman` per page and reuse it: it connects on first use, and each new
connection may ask the user again. The first call, including `printers()`, is what opens
the approval dialog in Flutterman, so make it in response to a click rather than on page
load. An error thrown by your own `certificate` or `sign` function reaches the caller
unchanged, without a `code`.

Printer names differ per computer, so let the user pick one and remember it in
`localStorage` rather than hard-coding it. Leave out printers with `interactive: true`:
their driver opens a dialog of its own, such as "save as PDF".

`print` resolves when the OS spooler accepts the job, not when paper comes out. If it
fails with `DISCONNECTED`, the job may already have printed: tell the user to check
the paper instead of retrying automatically.

### What to send

| `type` | `data` | Use for |
|---|---|---|
| `raw` | `Uint8Array` of printer commands | receipts, labels, dot matrix: fast, needs a matching printer |
| `pdf` | `Blob`, `ArrayBuffer` or `Uint8Array` | any normal printer; optional `paper: { widthMm, heightMm }` |
| `image` | PNG or JPEG bytes | same, up to 40 megapixels |

HTML is not supported; render it to PDF on the server.

Two traps with `raw`:

- **Strings are sent as UTF-8.** Any byte above 127 becomes two bytes, which corrupts
  line drawing and graphics. Send a `Uint8Array`. If the backend returns base64,
  decode it first, otherwise the base64 text itself is printed:
  `Uint8Array.from(atob(s), (c) => c.charCodeAt(0))`.
- **Strip control characters from user data** (`/[\x00-\x1F\x7F]/`). An `ESC` inside a
  customer name is executed by the printer.

For receipts and dot matrix invoices, read `references/raw-printing.md` first. It has
ready-made templates to start from, so there is rarely a reason to write command bytes by
hand.

## 4. Users' computers

1. Install Flutterman from `https://github.com/hrydi/flutterman/releases/latest`.
   On Windows `flutterman-setup.exe` needs no administrator rights, and
   `flutterman-setup.exe /VERYSILENT` installs it unattended.
2. Import `certificate.pem` on the **Sertifikat** (certificates) page. Without this the
   site still works, but the user is asked on every connection and cannot choose
   "always allow".
3. Open the app, print once, and choose **Selalu izinkan** (always allow).

Tell the user about these steps: no code can do them, and the integration looks broken
until they are done. The page must be served over HTTPS or from `localhost`.

## Testing without a printer

With the Flutterman repository and Dart installed, `dart run tool/dev_bridge.dart`
behaves like the app but approves every site and writes jobs to `build/dev_prints`.
Quit the real app first, as both use the same port.

Without them, test the signing with the script above, check the generated bytes in the
visual editor's `preview.html` (see `references/raw-printing.md`), and ask the user for the
first real print. Say clearly that this part is untested.

Prefer these, or a printer the user names, over the default printer. Raw commands sent
to an ordinary office printer can come out as many pages of garbage.

## Further reading

- `references/troubleshooting.md`: error codes, and what to check for each.
- `references/raw-printing.md`: ESC/POS, ESC/P and ZPL, and the visual designer.
- `references/printer-sharing.md`: letting colleagues print to a printer that is
  connected to one computer, through the web app.
- Wire protocol, for writing a client without the SDK:
  `https://github.com/hrydi/flutterman/blob/main/docs/PROTOCOL.md`
