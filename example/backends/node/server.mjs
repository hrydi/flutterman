// Server contoh: API berbagi printer saja, tanpa halaman.
// Jalankan: node example/backends/node/server.mjs   (Node.js 22.13 atau lebih baru)
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { PrintShare } from './print-share.mjs';

const base = '/api/print-share/';
const env = process.env;
const port = Number(env.PORT ?? 8081);
const ms = (key, fallback) => Number(env[key] ?? fallback) * 1000;

// HANYA CONTOH. Di aplikasi nyata ambil pengguna dari sesi login: header ini
// bisa diisi siapa saja. Bila sesi memakai cookie, periksa juga token CSRF.
const demoUsers = new Map([
  ['ani', { id: 'ani', name: 'Ani', office: 'kantor-pusat' }],
  ['budi', { id: 'budi', name: 'Budi', office: 'kantor-pusat' }],
  ['citra', { id: 'citra', name: 'Citra', office: 'kantor-pusat' }],
  ['dodi', { id: 'dodi', name: 'Dodi', office: 'kantor-cabang' }],
]);
const currentUser = (request) => demoUsers.get(request.headers['x-demo-user']);

const invoices = new Map([
  ['INV-001', { office: 'kantor-pusat', customer: 'PT Maju Jaya', total: 1250000 }],
  ['INV-900', { office: 'kantor-cabang', customer: 'UD Cabang', total: 99000 }],
]);

/** Isi cetakan dibuat di sini, setelah memastikan pengirim berhak. */
function render(user, document) {
  const id = document?.id;
  const invoice = invoices.get(id);
  if (!invoice || invoice.office !== user.office) return null;
  const escp = [
    '\x1b@\x1bC\x21', // reset; panjang halaman 33 baris
    `FAKTUR ${id}\r\n`,
    `Kepada : ${invoice.customer}\r\n`,
    `Total  : Rp ${invoice.total}\r\n`,
    '\x0c', // maju ke awal formulir berikutnya
  ].join('');
  return {
    title: `Faktur ${id}`,
    content: { items: [{ type: 'raw', data: Buffer.from(escp, 'latin1').toString('base64') }] },
  };
}

const share = new PrintShare({
  file: env.SHARE_DB ?? join(tmpdir(), 'flutterman-share-node.sqlite'),
  render,
  onlineWindow: ms('SHARE_ONLINE_SECONDS', 45),
  jobExpiry: ms('SHARE_EXPIRY_SECONDS', 15 * 60),
  reportTimeout: ms('SHARE_REPORT_SECONDS', 2 * 60),
});

async function readJson(request) {
  const chunks = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > 65536) return null;
    chunks.push(chunk);
  }
  const text = Buffer.concat(chunks).toString('utf8');
  if (!text) return {};
  try {
    const value = JSON.parse(text);
    return value && typeof value === 'object' && !Array.isArray(value) ? value : null;
  } catch {
    return null;
  }
}

async function answer(request, signal) {
  const user = currentUser(request);
  if (!user) return { status: 401, body: { code: 'LOGIN_REQUIRED', message: 'Silakan login.' } };
  const { pathname } = new URL(request.url, 'http://localhost');
  if (!pathname.startsWith(base)) {
    return { status: 404, body: { code: 'NOT_FOUND', message: 'Alamat tidak dikenal.' } };
  }
  const body = await readJson(request);
  if (!body) {
    return { status: 400, body: { code: 'BAD_REQUEST', message: 'Isi permintaan harus objek JSON.' } };
  }
  return share.handle(user, request.method, pathname.slice(base.length).split('/'), body, signal);
}

const server = createServer(async (request, response) => {
  const gone = new AbortController();
  response.on('close', () => gone.abort());
  let reply;
  try {
    reply = await answer(request, gone.signal);
  } catch (error) {
    console.error(error);
    reply = { status: 500, body: { code: 'SERVER_ERROR', message: 'Terjadi kesalahan di server.' } };
  }
  response.writeHead(reply.status, { 'content-type': 'application/json', 'cache-control': 'no-store' });
  response.end(reply.body === undefined ? undefined : JSON.stringify(reply.body));
});
server.listen(port, '127.0.0.1', () => console.log(`API: http://127.0.0.1:${port}${base}`));
