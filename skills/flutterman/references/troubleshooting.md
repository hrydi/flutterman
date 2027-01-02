# Troubleshooting

Errors thrown by the SDK have a `code`. The message text is in Indonesian, so branch
on `code` and show your own wording.

| Code | Meaning | Check |
|---|---|---|
| `NOT_RUNNING` | No Flutterman found on ports 28181, 28282, 28383 | The app is running. Chrome and Edge ask for local network access the first time; if it was refused, change it in the site's permissions. A Content-Security-Policy needs `connect-src ws://127.0.0.1:28181 ws://127.0.0.1:28282 ws://127.0.0.1:28383` |
| `INSECURE_CONTEXT` | Page is plain HTTP and not `localhost` | Serve it over HTTPS |
| `CERTIFICATE_INVALID` | Not one PEM certificate, expired, not RSA, or shorter than 2048 bits | What the certificate route returns: often a login page or an error in HTML |
| `CERTIFICATE_UNTRUSTED` | The app only accepts imported certificates | Import `certificate.pem` on that computer |
| `ACCESS_DENIED` | The user refused, or blocked the site | Wait 30 seconds and retry; a blocked site is removed on the app's sites page |
| `SIGNATURE_INVALID` | Signature does not match | Key and certificate are a pair; RSA PKCS#1 v1.5 with SHA-256 (not PSS); the raw body was signed, not a trimmed or re-encoded copy; the response is base64 only |
| `MESSAGE_EXPIRED` | Signed message older than 60 seconds | Clock of the user's computer, or a slow signing route |
| `REPLAY_DETECTED` | Message reused or out of order | Create one `Flutterman` instance and let the SDK send the messages |
| `DIGEST_MISMATCH` | Document changed after signing | Custom clients only |
| `PRINTER_NOT_FOUND` | No printer with that exact name | Use a name from `printers()` on that computer |
| `PRINT_FAILED` | The spooler or driver refused the job | Printer state in the OS |
| `BUSY` | Too many jobs in progress | Wait for earlier jobs |
| `PAYLOAD_TOO_LARGE` | Over 48 MB per message, about 36 MB of documents | Split the job |
| `DISCONNECTED` | Connection closed | If it happened while printing, check the paper before retrying |

## The signing route answers 403

- `origin` in the configuration differs from the page: `localhost` against `127.0.0.1`,
  a missing port, `http` against `https`, or a trailing slash.
- The CSRF token or login cookie is not sent, or the session has expired.
- `allowedHashes` is used, but the bytes changed after hashing, or belong to another session.

This error comes from your own `sign` function, so it has no `code`.

## Accepted, but nothing prints

- **Virtual printers.** OneNote, fax and PDF printers discard raw commands silently.
  Send `pdf` to those.
- **Wrong language.** An ESC/POS printer ignores ZPL and the other way round.
- **Printers with `interactive: true`** open their own dialog, so they are not silent.

## Asked for permission every time

The certificate is not imported, or the page is plain HTTP. Permission is remembered
only for imported certificates on HTTPS or `localhost`. Changing the certificate asks
again.

## Safari

Safari blocks `ws://` from an HTTPS page. Configure a TLS certificate in Flutterman's
settings and pass `secure: true` to the constructor.
