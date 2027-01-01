/*! Flutterman Web SDK v1. Tanpa dependensi. Protokol: docs/PROTOCOL.md */
(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.Flutterman = factory();
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  const PREFIX = 'FLUTTERMAN-V1';
  const DEFAULT_PORTS = [28181, 28282, 28383];

  class FluttermanError extends Error {
    constructor(code, message) {
      super(message);
      this.name = 'FluttermanError';
      this.code = code;
    }
  }

  function toBase64(bytes) {
    let binary = '';
    for (let i = 0; i < bytes.length; i += 0x8000) {
      binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    }
    return btoa(binary);
  }

  async function sha256(bytes) {
    const hash = await crypto.subtle.digest('SHA-256', bytes);
    return Array.from(new Uint8Array(hash), (b) => b.toString(16).padStart(2, '0')).join('');
  }

  /** string (UTF-8), ArrayBuffer, typed array, atau Blob menjadi Uint8Array. */
  async function toBytes(data) {
    if (typeof data === 'string') return new TextEncoder().encode(data);
    if (data instanceof ArrayBuffer) return new Uint8Array(data);
    if (ArrayBuffer.isView(data)) {
      return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
    }
    if (typeof Blob !== 'undefined' && data instanceof Blob) {
      return new Uint8Array(await data.arrayBuffer());
    }
    throw new FluttermanError('BAD_REQUEST', 'Tipe data cetak tidak didukung.');
  }

  class Flutterman {
    /**
     * @param {object} options
     * @param {() => Promise<string>} options.certificate  mengembalikan sertifikat PEM
     * @param {(message: string) => Promise<string>} options.sign  kirim pesan ke
     *        backend, kembalikan tanda tangan base64. Kunci privat JANGAN di browser.
     * @param {number[]} [options.ports]
     * @param {string} [options.host]
     * @param {boolean} [options.secure]  pakai wss
     * @param {() => void} [options.onDisconnect]
     */
    constructor(options) {
      if (!options || !options.certificate || !options.sign) {
        throw new TypeError('"certificate" dan "sign" wajib diisi.');
      }
      this._options = Object.assign(
        { ports: options.secure ? [28443] : DEFAULT_PORTS, host: options.secure ? 'localhost' : '127.0.0.1' },
        options
      );
      this._reset();
    }

    get connected() {
      return this._ready;
    }

    /** Aman dipanggil berkali-kali; panggilan bersamaan memakai koneksi yang sama. */
    connect() {
      if (!this._connecting) {
        this._connecting = this._connect().catch((error) => {
          this.disconnect();
          throw error;
        });
      }
      return this._connecting;
    }

    disconnect() {
      const socket = this._socket;
      this._fail(new FluttermanError('DISCONNECTED', 'Koneksi ditutup.'));
      if (socket) socket.close();
    }

    /** @returns {Promise<Array<{name, driver, isDefault, state, interactive}>>} */
    printers() {
      return this._call('printers.list', {}, []);
    }

    /**
     * @param {object} job
     * @param {string} [job.printer]  kosong = printer default
     * @param {string} [job.jobName]
     * @param {number} [job.copies]
     * @param {{widthMm: number, heightMm: number}} [job.paper]
     * @param {Array<{type: 'raw'|'pdf'|'image', data: string|ArrayBuffer|Uint8Array|Blob}>} job.items
     * @returns {Promise<{jobId, printer, status}>}  selesai saat diterima spooler
     */
    async print(job) {
      const buffers = await Promise.all(job.items.map((item) => toBytes(item.data)));
      const params = { items: job.items.map((item, i) => ({ type: item.type, attachment: i })) };
      for (const key of ['printer', 'jobName', 'copies', 'paper']) {
        if (job[key] != null) params[key] = job[key];
      }
      return this._call('print', params, buffers);
    }

    _reset() {
      this._socket = null;
      this._ready = false;
      this._connecting = null;
      this._hello = null;
      this._seq = 0;
      this._nextId = 1;
      this._pending = new Map();
      this._sendQueue = Promise.resolve();
    }

    async _connect() {
      if (!(typeof crypto !== 'undefined' && crypto.subtle)) {
        throw new FluttermanError('INSECURE_CONTEXT', 'Halaman harus dibuka lewat HTTPS atau localhost.');
      }
      for (const port of this._options.ports) {
        const opened = await this._open(port);
        if (opened) {
          this._socket = opened.socket;
          this._hello = opened.hello;
          break;
        }
      }
      if (!this._socket) {
        throw new FluttermanError('NOT_RUNNING', 'Aplikasi Flutterman tidak berjalan di komputer ini.');
      }

      const socket = this._socket;
      const ready = new Promise((resolve, reject) => {
        this._authWaiter = { resolve, reject };
      });
      ready.catch(() => {}); // ditangani lewat await di bawah
      socket.onmessage = (event) => this._onMessage(JSON.parse(event.data));
      socket.onclose = () => {
        if (this._socket !== socket) return;
        const wasReady = this._ready;
        this._fail(new FluttermanError('DISCONNECTED', 'Koneksi ke Flutterman terputus.'));
        if (wasReady && this._options.onDisconnect) this._options.onDisconnect();
      };

      const certificate = await this._options.certificate();
      const payload = JSON.stringify({
        sessionId: this._hello.sessionId,
        nonce: this._hello.nonce,
        origin: location.origin,
        timestamp: Date.now(),
      });
      const signature = await this._options.sign(`${PREFIX}\nAUTH\n${payload}`);
      if (this._socket === socket) {
        socket.send(JSON.stringify({ type: 'auth', certificate, payload, signature }));
      }
      await ready;
    }

    /** Port bisa saja dipakai aplikasi lain, jadi tunggu "hello" yang benar. */
    _open(port) {
      return new Promise((resolve) => {
        const scheme = this._options.secure ? 'wss' : 'ws';
        let socket;
        try {
          socket = new WebSocket(`${scheme}://${this._options.host}:${port}`);
        } catch (_) {
          resolve(null);
          return;
        }
        // Longgar: browser bisa menampilkan izin "akses jaringan lokal" dulu.
        const timer = setTimeout(() => finish(null), 30000);
        const finish = (result) => {
          clearTimeout(timer);
          socket.onmessage = socket.onclose = null;
          if (!result) socket.close();
          resolve(result);
        };
        socket.onclose = () => finish(null);
        socket.onmessage = (event) => {
          try {
            const hello = JSON.parse(event.data);
            const valid = hello.type === 'hello' && hello.app === 'Flutterman' && hello.protocol === 1;
            finish(valid ? { socket, hello } : null);
          } catch (_) {
            finish(null);
          }
        };
      });
    }

    async _call(call, params, buffers) {
      await this.connect();
      const [digests, attachments] = [await Promise.all(buffers.map(sha256)), buffers.map(toBase64)];
      const socket = this._socket;
      const id = String(this._nextId++);
      const result = new Promise((resolve, reject) => this._pending.set(id, { resolve, reject }));

      // Server menuntut "seq" selalu naik, jadi tanda tangan + kirim harus berurutan.
      this._sendQueue = this._sendQueue.then(async () => {
        try {
          if (!socket || this._socket !== socket) {
            throw new FluttermanError('DISCONNECTED', 'Koneksi ke Flutterman terputus.');
          }
          const payload = JSON.stringify({
            sessionId: this._hello.sessionId,
            nonce: this._hello.nonce,
            seq: ++this._seq,
            timestamp: Date.now(),
            call,
            params,
            attachments: digests,
          });
          const signature = await this._options.sign(`${PREFIX}\nCALL\n${payload}`);
          socket.send(JSON.stringify({ type: 'call', id, payload, signature, attachments }));
        } catch (error) {
          this._settle(id, (waiter) => waiter.reject(error));
        }
      });
      return result;
    }

    _onMessage(message) {
      if (message.type === 'ready') {
        this._ready = true;
        this._authWaiter.resolve();
      } else if (message.type === 'result') {
        this._settle(message.id, (waiter) => waiter.resolve(message.result));
      } else if (message.type === 'error') {
        const error = new FluttermanError(message.code, message.message);
        if (!this._ready) this._authWaiter.reject(error);
        else if (message.id != null) this._settle(message.id, (waiter) => waiter.reject(error));
        else this._fail(error);
      }
    }

    _settle(id, action) {
      const waiter = this._pending.get(id);
      this._pending.delete(id);
      if (waiter) action(waiter);
    }

    _fail(error) {
      const pending = this._pending;
      const waiter = this._authWaiter;
      this._reset();
      this._authWaiter = null;
      if (waiter) waiter.reject(error);
      pending.forEach((entry) => entry.reject(error));
    }
  }

  Flutterman.Error = FluttermanError;
  return Flutterman;
});
