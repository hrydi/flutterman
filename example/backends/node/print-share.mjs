// Logika server berbagi printer untuk Node.js, tanpa paket tambahan.
// Kontraknya: docs/SHARE.md. Salin berkas ini dan ../schema.sql ke aplikasi Anda.
//
// Setiap permintaan berjalan dalam satu transaksi. BEGIN IMMEDIATE mengunci
// seluruh database SQLite. Di MySQL/PostgreSQL pakai transaksi biasa, kunci
// baris stasiun dengan SELECT ... FOR UPDATE, dan bila indeks unik requestId
// dilanggar, jawab dengan pekerjaan yang sudah ada.
import { randomBytes } from 'node:crypto';
import { EventEmitter, once } from 'node:events';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';

class ShareError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

const newId = () => randomBytes(18).toString('base64url');
const sleepLimit = 2000;

export class PrintShare {
  /**
   * render(user, document) membuat isi cetakan: {title, content: {items, paper?}},
   * atau null bila dokumen tidak ada atau user tidak berhak.
   */
  constructor({
    file,
    render,
    onlineWindow = 45_000,
    jobExpiry = 15 * 60_000,
    reportTimeout = 2 * 60_000,
  }) {
    this.render = render;
    this.onlineWindow = onlineWindow;
    this.jobExpiry = jobExpiry;
    this.reportTimeout = reportTimeout;
    this.db = new DatabaseSync(file);
    this.db.exec('PRAGMA busy_timeout = 5000');
    this.db.exec(readFileSync(new URL('../schema.sql', import.meta.url), 'utf8'));
    this.events = new EventEmitter().setMaxListeners(0);
  }

  /**
   * user: {id, name, office} dari sesi login. path: bagian alamat setelah
   * baseUrl, mis. ['jobs', id]. signal: dibatalkan saat klien pergi.
   * Mengembalikan {status, body?}.
   */
  async handle(user, method, path, body, signal) {
    const [resource, id, action] = path;
    const route = [method, resource, ...(path.length > 1 ? [':id'] : []), ...path.slice(2)].join(' ');
    const run = (work) => this.#transaction(work);
    try {
      switch (route) {
        case 'GET stations': return run(() => this.#list(user));
        case 'POST stations': return run(() => this.#activate(user, body));
        case 'DELETE stations :id': return run(() => this.#deactivate(user, id));
        case 'POST stations :id claim': return await this.#claim(user, id, body, signal);
        case 'POST stations :id pause': return run(() => this.#pause(user, id, body));
        case 'POST stations :id block': return run(() => this.#block(user, id, body));
        case 'GET stations :id jobs': return run(() => this.#stationJobs(user, id));
        case 'POST jobs': return run(() => this.#submit(user, body));
        case 'GET jobs :id': return run(() => this.#reply(user, id));
        case 'POST jobs :id cancel': return run(() => this.#cancel(user, id));
        case 'POST jobs :id report': return run(() => this.#report(user, id, body));
        case 'POST jobs :id resolve': return run(() => this.#resolve(user, id, body));
        default: throw new ShareError(404, 'NOT_FOUND', 'Alamat tidak dikenal.');
      }
    } catch (error) {
      if (!(error instanceof ShareError)) throw error;
      return { status: error.status, body: { code: error.code, message: error.message } };
    }
  }

  close() {
    this.db.close();
  }

  // --- Stasiun -------------------------------------------------------------

  #list(user) {
    const stations = this.#all(
      `SELECT * FROM share_stations s WHERE office = ? AND token <> ''
       AND NOT EXISTS (SELECT 1 FROM share_blocks b WHERE b.station_id = s.id AND b.user_id = ?)
       ORDER BY name`,
      user.office, user.id,
    );
    return {
      status: 200,
      body: stations.map((s) => ({
        id: s.id,
        name: s.name,
        printer: s.printer,
        owner: s.owner_name,
        online: this.#online(s),
        mine: s.owner_id === user.id,
      })),
    };
  }

  #activate(user, body) {
    const printer = text(body, 'printer');
    const name = text(body, 'name');
    const token = newId();
    // Printer yang sama milik orang yang sama memakai stasiun yang sama, jadi
    // blokir dan riwayatnya tidak hilang saat halaman dibuka ulang.
    const old = this.#get(
      'SELECT id FROM share_stations WHERE owner_id = ? AND printer = ?', user.id, printer);
    const id = old?.id ?? newId();
    if (old) {
      // Tab lama kehilangan haknya; pekerjaan yang ia pegang tidak jelas nasibnya.
      this.#abandon(id);
      this.#run(
        `UPDATE share_stations SET owner_name = ?, office = ?, name = ?, token = ?, last_seen = ?
         WHERE id = ?`,
        user.name, user.office, name, token, Date.now(), id,
      );
    } else {
      this.#run(
        `INSERT INTO share_stations (id, owner_id, owner_name, office, name, printer, token, last_seen)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
        id, user.id, user.name, user.office, name, printer, token, Date.now(),
      );
    }
    this.events.emit(id);
    return { status: 200, body: { id, token } };
  }

  #deactivate(user, id) {
    this.#owned(user, id);
    this.#abandon(id);
    this.#run(
      `UPDATE share_jobs SET status = 'cancelled', message = ? WHERE station_id = ? AND status = 'waiting'`,
      'Berbagi printer dihentikan.', id,
    );
    this.#run(`UPDATE share_stations SET token = '' WHERE id = ?`, id);
    this.events.emit(id);
    return { status: 204 };
  }

  /** Langsung terlihat offline sampai permintaan pekerjaan berikutnya. */
  #pause(user, id, body) {
    requireToken(this.#owned(user, id), body.token);
    this.#run('UPDATE share_stations SET last_seen = 0 WHERE id = ?', id);
    return { status: 204 };
  }

  #block(user, id, body) {
    this.#owned(user, id);
    const target = text(body, 'userId');
    this.#run('DELETE FROM share_blocks WHERE station_id = ? AND user_id = ?', id, target);
    if (body.blocked === true) {
      this.#run('INSERT INTO share_blocks (station_id, user_id) VALUES (?, ?)', id, target);
      this.#run(
        `UPDATE share_jobs SET status = 'cancelled', message = ?
         WHERE station_id = ? AND sender_id = ? AND status = 'waiting'`,
        'Tidak diizinkan pemilik printer.', id, target,
      );
    }
    return { status: 204 };
  }

  #stationJobs(user, id) {
    this.#owned(user, id);
    const jobs = this.#all(
      'SELECT * FROM share_jobs WHERE station_id = ? ORDER BY seq DESC LIMIT 50', id);
    return { status: 200, body: jobs.map(view) };
  }

  /** Ambil satu pekerjaan. Menahan jawaban sampai `wait` detik. */
  async #claim(user, id, body, signal) {
    const wait = Number.isInteger(body.wait) ? Math.min(Math.max(body.wait, 0), 25) : 0;
    const deadline = Date.now() + wait * 1000;
    this.#transaction(() => {
      requireToken(this.#owned(user, id), body.token);
      // Stasiun hanya meminta saat menganggur, jadi pekerjaan yang belum
      // dilaporkan tidak diketahui nasibnya. JANGAN dikirim ulang.
      this.#abandon(id);
      this.#run('UPDATE share_stations SET last_seen = ? WHERE id = ?', Date.now(), id);
    });
    // Klien yang sudah pergi tidak boleh mengambil pekerjaan.
    while (!signal?.aborted) {
      const job = this.#transaction(() => {
        requireToken(this.#owned(user, id), body.token);
        return this.#take(id, body.token);
      });
      if (job) return { status: 200, body: job };
      const left = deadline - Date.now();
      if (left <= 0) break;
      await this.#change(id, Math.min(left, sleepLimit), signal);
    }
    return { status: 204 };
  }

  #take(id, token) {
    const job = this.#get(
      `SELECT * FROM share_jobs WHERE station_id = ? AND status = 'waiting' ORDER BY seq LIMIT 1`, id);
    if (!job) return null;
    // Syarat status dan jumlah baris memastikan hanya satu yang mendapatkannya.
    const { changes } = this.#run(
      `UPDATE share_jobs SET status = 'claimed', claim_token = ?, claimed_at = ?
       WHERE id = ? AND status = 'waiting'`,
      token, Date.now(), job.id,
    );
    if (changes !== 1) return null;
    return {
      ...JSON.parse(job.content),
      id: job.id,
      title: job.title,
      sender: { id: job.sender_id, name: job.sender_name },
      copies: job.copies,
    };
  }

  /** Menunggu kabar stasiun. Batas 2 detik agar kiriman lewat proses lain terlihat. */
  async #change(id, ms, signal) {
    const signals = [AbortSignal.timeout(ms), ...(signal ? [signal] : [])];
    try {
      await once(this.events, id, { signal: AbortSignal.any(signals) });
    } catch (error) {
      if (error.name !== 'AbortError') throw error;
    }
  }

  // --- Pekerjaan -----------------------------------------------------------

  #submit(user, body) {
    const requestId = text(body, 'requestId');
    const previous = this.#get(
      'SELECT * FROM share_jobs WHERE sender_id = ? AND request_id = ?', user.id, requestId);
    if (previous) return { status: 200, body: view(previous) };

    const station = typeof body.stationId === 'string' ? this.#station(body.stationId) : null;
    if (!station || station.office !== user.office) {
      throw new ShareError(404, 'NOT_FOUND', 'Printer tidak ditemukan.');
    }
    if (this.#get('SELECT 1 FROM share_blocks WHERE station_id = ? AND user_id = ?', station.id, user.id)) {
      throw new ShareError(403, 'NOT_ALLOWED', 'Pemilik tidak mengizinkan Anda.');
    }
    if (!this.#online(station)) {
      throw new ShareError(409, 'STATION_OFFLINE', 'Printer sedang tidak aktif.');
    }
    const copies = body.copies ?? 1;
    if (!Number.isInteger(copies) || copies < 1 || copies > 20) {
      throw new ShareError(400, 'BAD_REQUEST', 'Jumlah salinan 1 sampai 20.');
    }
    // Hak akses diperiksa dengan akun pengirim, dan isinya dibekukan sekarang.
    const document = this.render(user, body.document);
    if (!document) {
      throw new ShareError(404, 'DOCUMENT_NOT_FOUND', 'Dokumen tidak ditemukan.');
    }
    const id = newId();
    this.#run(
      `INSERT INTO share_jobs
       (id, station_id, sender_id, sender_name, request_id, title, content, copies, status, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'waiting', ?)`,
      id, station.id, user.id, user.name, requestId, document.title,
      JSON.stringify(document.content), copies, Date.now(),
    );
    this.events.emit(station.id);
    return { ...this.#reply(user, id), status: 201 };
  }

  #cancel(user, id) {
    if (this.#job(user, id).status !== 'waiting') {
      throw new ShareError(409, 'NOT_CANCELLABLE', 'Pekerjaan sudah diambil stasiun.');
    }
    this.#run(`UPDATE share_jobs SET status = 'cancelled' WHERE id = ?`, id);
    return this.#reply(user, id);
  }

  #report(user, id, body) {
    const job = this.#job(user, id);
    if (!['spooled', 'failed', 'uncertain'].includes(body.status)) {
      throw new ShareError(400, 'BAD_REQUEST', 'Status tidak dikenal.');
    }
    if (job.owner_id !== user.id || !job.claim_token || job.claim_token !== body.token) {
      throw new ShareError(403, 'NOT_ALLOWED', 'Bukan pekerjaan stasiun ini.');
    }
    // Hanya tab yang masih memegang stasiun yang membuatnya tampak aktif.
    this.#run('UPDATE share_stations SET last_seen = ? WHERE id = ? AND token = ?',
      Date.now(), job.station_id, body.token);
    // Laporan terlambat tetap berguna untuk pekerjaan yang "perlu dicek".
    this.#run(
      `UPDATE share_jobs SET status = ?, message = ? WHERE id = ? AND status IN ('claimed', 'uncertain')`,
      body.status, typeof body.message === 'string' ? body.message : null, id,
    );
    return this.#reply(user, id);
  }

  /** Pemilik melihat kertasnya dan memutuskan pekerjaan yang tidak jelas. */
  #resolve(user, id, body) {
    const job = this.#job(user, id);
    if (job.owner_id !== user.id) {
      throw new ShareError(403, 'NOT_ALLOWED', 'Hanya pemilik printer.');
    }
    if (job.status !== 'uncertain' || typeof body.printed !== 'boolean') {
      throw new ShareError(409, 'NOT_UNCERTAIN', 'Pekerjaan tidak perlu dicek.');
    }
    this.#run(
      'UPDATE share_jobs SET status = ?, message = ? WHERE id = ?',
      body.printed ? 'spooled' : 'failed',
      body.printed ? null : 'Tidak tercetak. Silakan kirim ulang.', id,
    );
    return this.#reply(user, id);
  }

  // --- Bantuan -------------------------------------------------------------

  #transaction(work) {
    this.db.exec('BEGIN IMMEDIATE');
    try {
      this.#sweep();
      const result = work();
      this.db.exec('COMMIT');
      return result;
    } catch (error) {
      if (this.db.isTransaction) this.db.exec('ROLLBACK');
      throw error;
    }
  }

  /** Dihitung saat ada permintaan, jadi tidak perlu cron. */
  #sweep() {
    const now = Date.now();
    this.#run(
      `UPDATE share_jobs SET status = 'expired', message = ? WHERE status = 'waiting' AND created_at < ?`,
      'Stasiun tidak mengambilnya tepat waktu.', now - this.jobExpiry,
    );
    this.#run(
      `UPDATE share_jobs SET status = 'uncertain', message = ? WHERE status = 'claimed' AND claimed_at < ?`,
      'Stasiun terputus. Cek kertas di printer.', now - this.reportTimeout,
    );
  }

  #abandon(stationId) {
    this.#run(
      `UPDATE share_jobs SET status = 'uncertain', message = ? WHERE station_id = ? AND status = 'claimed'`,
      'Stasiun terputus. Cek kertas di printer.', stationId,
    );
  }

  #online(station) {
    return Date.now() - station.last_seen < this.onlineWindow;
  }

  #station(id) {
    return this.#get(`SELECT * FROM share_stations WHERE id = ? AND token <> ''`, id);
  }

  /** 404, bukan 403, agar orang luar tidak tahu stasiun atau pekerjaan itu ada. */
  #owned(user, id) {
    const station = this.#station(id);
    if (station?.owner_id !== user.id) {
      throw new ShareError(404, 'NOT_FOUND', 'Stasiun tidak ditemukan.');
    }
    return station;
  }

  #job(user, id) {
    const job = this.#get(
      `SELECT j.*, s.owner_id FROM share_jobs j JOIN share_stations s ON s.id = j.station_id WHERE j.id = ?`, id);
    if (!job || (job.sender_id !== user.id && job.owner_id !== user.id)) {
      throw new ShareError(404, 'NOT_FOUND', 'Pekerjaan tidak ditemukan.');
    }
    return job;
  }

  #reply(user, id) {
    return { status: 200, body: view(this.#job(user, id)) };
  }

  #get(sql, ...values) {
    return this.db.prepare(sql).get(...values);
  }

  #all(sql, ...values) {
    return this.db.prepare(sql).all(...values);
  }

  #run(sql, ...values) {
    return this.db.prepare(sql).run(...values);
  }
}

function view(job) {
  return {
    id: job.id,
    stationId: job.station_id,
    title: job.title,
    sender: { id: job.sender_id, name: job.sender_name },
    copies: job.copies,
    status: job.status,
    message: job.message,
    createdAt: new Date(job.created_at).toISOString(),
  };
}

function requireToken(station, token) {
  if (typeof token !== 'string' || token !== station.token) {
    throw new ShareError(409, 'STATION_TAKEN_OVER', 'Stasiun ini dibuka di tempat lain atau sudah dihentikan.');
  }
}

function text(body, key) {
  const value = typeof body[key] === 'string' ? body[key].trim() : '';
  if (!value || value.length > 200) {
    throw new ShareError(400, 'BAD_REQUEST', `Kolom "${key}" tidak ada atau salah.`);
  }
  return value;
}
