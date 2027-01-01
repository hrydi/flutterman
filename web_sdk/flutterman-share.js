/*! Flutterman Share v1: berbagi printer lewat web app. Kontrak: docs/SHARE.md */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.FluttermanShare = factory();
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  const WAIT_SECONDS = 25;
  const POLL_MS = 4000;
  const FINAL = ['spooled', 'failed', 'uncertain', 'expired', 'cancelled'];
  const SEEN_KEY = 'flutterman-share:seen';

  class ShareError extends Error {
    constructor(code, message, status) {
      super(message);
      this.name = 'ShareError';
      this.code = code;
      this.status = status;
    }
  }

  /**
   * Jeda yang tetap tepat di tab latar belakang. Browser memperlambat setTimeout
   * halaman tersembunyi sampai sekali semenit; timer di Worker tidak.
   */
  const sleep = (() => {
    let worker;
    let nextId = 1;
    const waiting = new Map();
    try {
      const source = 'onmessage=(e)=>setTimeout(()=>postMessage(e.data.id),e.data.ms)';
      worker = new Worker(URL.createObjectURL(new Blob([source], { type: 'text/javascript' })));
      worker.onmessage = (event) => {
        const done = waiting.get(event.data);
        waiting.delete(event.data);
        if (done) done();
      };
      // Diblokir CSP: kembali ke timer biasa, termasuk yang sedang menunggu.
      worker.onerror = () => {
        worker = null;
        waiting.forEach((done) => done());
        waiting.clear();
      };
    } catch (_) {
      worker = null;
    }
    return (ms) =>
      new Promise((resolve) => {
        if (!worker) {
          setTimeout(resolve, ms);
          return;
        }
        const id = nextId++;
        waiting.set(id, resolve);
        worker.postMessage({ id, ms });
      });
  })();

  function randomId() {
    return Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, '0')).join('');
  }

  function fromBase64(text) {
    return Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
  }

  class Api {
    constructor({ baseUrl, headers }) {
      if (!baseUrl) throw new TypeError('"baseUrl" wajib diisi.');
      this._baseUrl = baseUrl.replace(/\/$/, '');
      this._headers = headers || (() => ({}));
    }

    async call(method, path, body, signal, keepalive) {
      const init = {
        method,
        signal,
        // Tetap terkirim walau halaman sedang ditutup.
        keepalive: keepalive === true,
        credentials: 'same-origin',
        cache: 'no-store',
        headers: Object.assign({ accept: 'application/json' }, await this._headers()),
      };
      if (body !== undefined) {
        init.headers['content-type'] = 'application/json';
        init.body = JSON.stringify(body);
      }
      let response;
      try {
        response = await fetch(this._baseUrl + path, init);
      } catch (error) {
        if (signal && signal.aborted) throw error;
        throw new ShareError('SERVER_UNREACHABLE', 'Server tidak bisa dihubungi.', 0);
      }
      if (response.status === 204) return null;
      const data = await response.json().catch(() => null);
      if (!response.ok) {
        throw new ShareError(
          (data && data.code) || 'SERVER_ERROR',
          (data && data.message) || `Server menjawab ${response.status}.`,
          response.status
        );
      }
      return data;
    }
  }

  const path = (...parts) => '/' + parts.map(encodeURIComponent).join('/');

  /**
   * PC yang printernya dibagikan. Halaman harus tetap terbuka.
   *
   * state: 'stopped' | 'starting' | 'ready' | 'printing' |
   *        'printer-unavailable' | 'server-unavailable' | 'taken-over'
   */
  class Station {
    /**
     * @param {object} options
     * @param {string} options.baseUrl       mis. '/api/print-share'
     * @param {Flutterman} options.flutterman
     * @param {() => object} [options.headers]  mis. token CSRF
     * @param {(state: string, message?: string) => void} [options.onState]
     * @param {(job: object, result: {status, message}) => void} [options.onJob]
     */
    constructor(options) {
      this._api = new Api(options);
      this._flutterman = options.flutterman;
      this._onState = options.onState || (() => {});
      this._onJob = options.onJob || (() => {});
      this._run = null;
      this.state = 'stopped';
      // Tab ditutup: rekan kerja langsung melihat printer tidak aktif.
      addEventListener('pagehide', () => this._run && this._pause(this._run));
    }

    get id() {
      return this._run ? this._run.id : null;
    }

    /** Mulai membagikan `printer`. Selesai setelah stasiun terdaftar. */
    async start({ name, printer }) {
      if (this._run) throw new ShareError('ALREADY_STARTED', 'Stasiun sudah aktif.');
      const run = { abort: new AbortController(), printer, name, id: null, token: null, checked: false };
      this._run = run;
      this._setState('starting');
      try {
        await this._checkPrinter(run);
        const station = await this._api.call('POST', '/stations', { name, printer });
        run.id = station.id;
        run.token = station.token;
      } catch (error) {
        if (this._run === run) this._run = null;
        this._setState('stopped');
        throw error;
      }
      run.loop = this._loop(run);
    }

    /** Berhenti berbagi; pekerjaan yang masih antre dibatalkan server. */
    async stop() {
      const run = this._run;
      if (!run) return;
      this._run = null;
      run.abort.abort();
      // Biarkan cetakan yang sedang berjalan selesai dan dilaporkan dulu.
      await run.loop;
      this._setState('stopped');
      await this._api.call('DELETE', path('stations', run.id));
    }

    /** Pekerjaan terakhir di stasiun ini, termasuk yang perlu dicek. */
    jobs() {
      return this._api.call('GET', path('stations', this._requireId(), 'jobs'));
    }

    /** Putuskan pekerjaan "uncertain" setelah melihat kertasnya. */
    resolve(jobId, printed) {
      return this._api.call('POST', path('jobs', jobId, 'resolve'), { printed });
    }

    setBlocked(userId, blocked) {
      return this._api.call('POST', path('stations', this._requireId(), 'block'), { userId, blocked });
    }

    _requireId() {
      if (!this.id) throw new ShareError('NOT_STARTED', 'Stasiun belum aktif.');
      return this.id;
    }

    _setState(state, message) {
      if (this.state === state) return;
      this.state = state;
      this._onState(state, message);
    }

    /** Daftar printer hanya dibaca ulang setelah koneksi Flutterman putus. */
    async _checkPrinter(run) {
      if (run.checked && this._flutterman.connected) return;
      run.checked = false;
      const printers = await this._flutterman.printers();
      if (!printers.some((p) => p.name === run.printer)) {
        throw new ShareError('PRINTER_NOT_FOUND', `Printer "${run.printer}" tidak ada di komputer ini.`);
      }
      run.checked = true;
    }

    /** Gagal pun tidak apa-apa: server menganggap stasiun diam sebagai offline. */
    _pause(run) {
      if (!run.id) return;
      this._api
        .call('POST', path('stations', run.id, 'pause'), { token: run.token }, undefined, true)
        .catch(() => {});
    }

    async _loop(run) {
      const active = () => this._run === run;
      let failures = 0;
      while (active()) {
        // Jangan mengambil pekerjaan yang tidak bisa dicetak.
        try {
          await this._checkPrinter(run);
        } catch (error) {
          if (!active()) return;
          if (this.state !== 'printer-unavailable') this._pause(run);
          this._setState('printer-unavailable', error.message);
          await sleep(POLL_MS);
          continue;
        }
        // Server baru saja menjawab start(), atau printer baru kembali tersedia.
        if (['starting', 'printer-unavailable'].includes(this.state)) this._setState('ready');

        let job;
        const askedAt = Date.now();
        try {
          job = await this._api.call(
            'POST',
            path('stations', run.id, 'claim'),
            { token: run.token, wait: WAIT_SECONDS },
            run.abort.signal
          );
          failures = 0;
        } catch (error) {
          if (!active()) return;
          if (error.code === 'STATION_TAKEN_OVER' || error.status === 404) {
            this._run = null;
            this._setState('taken-over', error.message);
            return;
          }
          this._setState('server-unavailable', error.message);
          await sleep(Math.min(30000, 1000 * 2 ** failures++));
          continue;
        }
        this._setState('ready');
        if (job) {
          // Tetap dicetak walau stop() dipanggil barusan: server sudah
          // menyerahkannya ke stasiun ini.
          this._setState('printing', job.title);
          const result = await this._print(run, job);
          this._onJob(job, result);
          await this._report(run, job, result);
          if (active()) this._setState('ready');
        } else if (active() && Date.now() - askedAt < 2000) {
          // Server tidak menahan jawaban; beri jeda.
          await sleep(POLL_MS);
        }
      }
    }

    async _print(run, job) {
      // Lapis kedua bila backend keliru mengirim pekerjaan yang sama dua kali.
      if (!markSeen(job.id)) {
        return { status: 'uncertain', message: 'Pekerjaan ini sudah pernah diterima. Cek kertas di printer.' };
      }
      try {
        await this._flutterman.print({
          printer: run.printer,
          jobName: job.sender ? `${job.title} (${job.sender.name})` : job.title,
          copies: job.copies || 1,
          paper: job.paper,
          items: job.items.map((item) => ({ type: item.type, data: fromBase64(item.data) })),
        });
        return { status: 'spooled' };
      } catch (error) {
        // "failed" hanya bila pasti belum ada yang tercetak.
        const certain =
          ['BAD_REQUEST', 'PRINTER_NOT_FOUND', 'BUSY', 'NOT_RUNNING'].includes(error.code) ||
          (error.code === 'PRINT_FAILED' && job.items.length === 1 && (job.copies || 1) === 1);
        return { status: certain ? 'failed' : 'uncertain', message: error.message };
      }
    }

    async _report(run, job, result) {
      // Cukup lama untuk melewati gangguan jaringan singkat. Setelah itu server
      // menandainya "uncertain" sendiri.
      for (let attempt = 0; attempt < 8; attempt++) {
        try {
          await this._api.call('POST', path('jobs', job.id, 'report'), Object.assign({ token: run.token }, result));
          return;
        } catch (error) {
          if (error.status >= 400 && error.status < 500) return;
          await sleep(Math.min(15000, 1000 * 2 ** attempt));
        }
      }
    }
  }

  /** True bila id baru. Diingat lewat localStorage agar tahan muat ulang. */
  function markSeen(id) {
    try {
      const seen = JSON.parse(localStorage.getItem(SEEN_KEY) || '[]');
      if (seen.includes(id)) return false;
      localStorage.setItem(SEEN_KEY, JSON.stringify(seen.concat(id).slice(-200)));
    } catch (_) {
      // Penyimpanan tidak tersedia: andalkan server.
    }
    return true;
  }

  /** Pengguna yang mencetak ke printer orang lain. Tidak butuh Flutterman. */
  class Sender {
    /** @param {{baseUrl: string, headers?: () => object}} options */
    constructor(options) {
      this._api = new Api(options);
    }

    /** @returns {Promise<Array<{id, name, printer, owner, online, mine}>>} */
    stations() {
      return this._api.call('GET', '/stations');
    }

    /**
     * Kirim dokumen. Gangguan jaringan dicoba ulang dengan requestId yang sama,
     * jadi tidak akan tercetak dobel.
     * @param {{stationId: string, document: any, copies?: number}} request
     */
    async submit(request) {
      const body = Object.assign({ requestId: randomId() }, request);
      for (let attempt = 0; ; attempt++) {
        try {
          return await this._api.call('POST', '/jobs', body);
        } catch (error) {
          const retryable = error.status === 0 || error.status >= 500;
          if (!retryable || attempt === 3) throw error;
          await sleep(1000 * 2 ** attempt);
        }
      }
    }

    cancel(jobId) {
      return this._api.call('POST', path('jobs', jobId, 'cancel'), {});
    }

    /** Pantau sampai status akhir; `onChange` dipanggil tiap status berubah. */
    async watch(jobId, onChange = () => {}) {
      let last;
      for (;;) {
        try {
          const job = await this._api.call('GET', path('jobs', jobId));
          if (job.status !== last) onChange(job);
          last = job.status;
          if (FINAL.includes(job.status)) return job;
        } catch (error) {
          if (error.status >= 400 && error.status < 500) throw error;
        }
        await sleep(1500);
      }
    }
  }

  return { Station, Sender, ShareError };
});
