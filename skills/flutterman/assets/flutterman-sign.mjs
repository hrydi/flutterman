import { createSign } from 'node:crypto';

/**
 * Signs a Flutterman message after checking it. Node.js 18 or newer.
 *
 * Returns the base64 signature, or null when the message must be refused.
 * `message` is the raw request body as text; do not let a JSON parser touch it.
 *
 * origin         this web app, e.g. "https://app.example.com" (no trailing slash)
 * privateKey     PEM text
 * allowedHashes  optional: lowercase SHA-256 of the documents this user may print
 */
export function signFlutterman(message, {
  origin, privateKey, allowedCalls = ['printers.list', 'print'], allowedHashes,
}) {
  const parts = typeof message === 'string' ? message.split('\n') : [];
  if (parts.length !== 3 || parts[0] !== 'FLUTTERMAN-V1') return null;
  let payload;
  try { payload = JSON.parse(parts[2]); } catch { return null; }
  if (payload === null || typeof payload !== 'object') return null;

  if (parts[1] === 'AUTH') {
    if (!origin || payload.origin !== origin) return null;
  } else if (parts[1] === 'CALL') {
    if (!allowedCalls.includes(payload.call)) return null;
    if (allowedHashes) {
      const hashes = payload.attachments ?? [];
      if (!Array.isArray(hashes) || !hashes.every((h) => allowedHashes.includes(h))) return null;
    }
  } else return null;

  return createSign('RSA-SHA256').update(message, 'utf8').sign(privateKey, 'base64');
}
