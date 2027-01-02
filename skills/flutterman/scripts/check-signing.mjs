#!/usr/bin/env node
// Checks a running certificate + signing endpoint for Flutterman. Node.js 18+.
//
//   node check-signing.mjs --certificate URL --sign URL --origin https://app.test \
//     [--header "Cookie: session=..."] [--header "X-CSRF-Token: ..."]
//
// Pass the headers a logged-in page would send.
// Only talks to the two URLs given. Use a test account: the signatures it obtains
// are discarded, and no print job is created.
import { X509Certificate, verify } from 'node:crypto';
import { parseArgs } from 'node:util';

const { values } = parseArgs({
  options: {
    certificate: { type: 'string' }, sign: { type: 'string' }, origin: { type: 'string' },
    header: { type: 'string', multiple: true, default: [] },
  },
});
if (!values.certificate || !values.sign || !values.origin) {
  console.error('Usage: check-signing.mjs --certificate URL --sign URL --origin ORIGIN [--header "Name: value"]');
  process.exit(64);
}
const headers = Object.fromEntries(values.header.map((h) => {
  const at = h.indexOf(':');
  return [h.slice(0, at).trim(), h.slice(at + 1).trim()];
}));

let failures = 0;
function report(ok, name, detail = '') {
  if (!ok) failures++;
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${!ok && detail ? `\n      ${detail}` : ''}`);
}

const response = await fetch(values.certificate, { headers, redirect: 'manual' });
const pem = await response.text();
report(!/PRIVATE KEY/.test(pem), 'certificate route does not expose the private key', 'Remove it now and create a new key pair.');
let certificate;
try { certificate = new X509Certificate(pem); } catch { /* reported below */ }
report(!!certificate, 'certificate route returns a PEM certificate', `HTTP ${response.status}: ${pem.slice(0, 80)}`);
if (!certificate) process.exit(1);
const key = certificate.publicKey;
report(key.asymmetricKeyType === 'rsa' && key.asymmetricKeyDetails.modulusLength >= 2048, 'key is RSA with at least 2048 bits');
report(new Date(certificate.validFrom) <= new Date() && new Date(certificate.validTo) > new Date(), 'certificate is valid today', `${certificate.validFrom} to ${certificate.validTo}`);

async function ask(message, extra = headers) {
  const r = await fetch(values.sign, {
    method: 'POST', body: message, redirect: 'manual',
    headers: { 'content-type': 'text/plain;charset=UTF-8', origin: values.origin, ...extra },
  });
  return { status: r.status, text: await r.text() };
}
function isSigned(message, { text }) {
  const signature = text.trim();
  return /^[A-Za-z0-9+/]+={0,2}$/.test(signature)
    && verify('sha256', Buffer.from(message), key, Buffer.from(signature, 'base64'));
}
const build = (kind, payload, prefix = 'FLUTTERMAN-V1') => `${prefix}\n${kind}\n${JSON.stringify(payload)}`;
const session = { sessionId: 'check', nonce: 'check', timestamp: Date.now() };
const auth = build('AUTH', { ...session, origin: values.origin });
// Spaces and non-ASCII text reveal bodies that were trimmed or re-encoded.
const call = (name) => build('CALL', { ...session, seq: 1, call: name, params: { jobName: '  Faktur é  ' }, attachments: [] });

for (const [name, message] of [['handshake', auth], ['printers.list', call('printers.list')], ['print', call('print')]]) {
  const answer = await ask(message);
  report(isSigned(message, answer), `signs a valid ${name} message`, `HTTP ${answer.status}: ${answer.text.slice(0, 120)}`);
}
for (const [name, message] of [
  ['another origin', build('AUTH', { ...session, origin: 'https://attacker.example' })],
  ['an unknown call', call('files.delete')],
  ['an unknown message kind', build('OTHER', { ...session, origin: values.origin, call: 'print' })],
  ['another prefix', build('AUTH', { ...session, origin: values.origin }, 'SOMETHING-ELSE')],
  ['arbitrary text', 'please sign this'],
  ['a message with an extra line', `${auth}\nextra`],
]) {
  report(!isSigned(message, await ask(message)), `refuses ${name}`, 'The endpoint signed it, so any page that reaches it can misuse the key.');
}
if (values.header.length) {
  report(!isSigned(auth, await ask(auth, {})), 'refuses a request without login headers', 'Put the signing route behind login.');
} else console.log('SKIP  login check: pass --header with a session to test it');
// A hostile page gets the cookie attached by the browser, but not the CSRF token.
const cookies = Object.fromEntries(Object.entries(headers).filter(([name]) => name.toLowerCase() === 'cookie'));
report(!isSigned(auth, await ask(auth, { ...cookies, origin: 'https://attacker.example' })), 'refuses a request from another site',
  'Add CSRF protection or check the Origin header.');

console.log(failures ? `\n${failures} problem(s) found` : '\nAll checks passed');
process.exit(failures ? 1 : 0);
