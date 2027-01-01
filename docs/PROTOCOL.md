# Protokol Flutterman v1

Transport: WebSocket, pesan teks JSON, port 28181, 28282, atau 28383 di
127.0.0.1. Klien menunggu `hello` untuk memastikan port itu milik Flutterman.

## Tanda tangan

RSASSA-PKCS1-v1_5 dengan SHA-256, base64, atas byte UTF-8:

```
FLUTTERMAN-V1\n<AUTH|CALL>\n<payload>
```

`payload` adalah **string** JSON yang dikirim persis seperti saat
ditandatangani, jadi tidak ada aturan kanonikalisasi. Kunci RSA 2048-8192 bit
dengan eksponen publik 65537 (nilai lain sampai 32 bit diterima, yang lebih kecil
ditolak).

## Alur

Server membuka sesi:

```json
{"type":"hello","app":"Flutterman","version":"1.0.0","protocol":1,"sessionId":"...","nonce":"..."}
```

Klien, paling lambat 30 detik kemudian:

```json
{"type":"auth","certificate":"<PEM>","payload":"{...}","signature":"..."}
```

Payload: `sessionId`, `nonce`, `origin`, `timestamp` (ms epoch). Pengguna mungkin
ditanya (batas 2 menit), lalu server menjawab `{"type":"ready"}`.

Perintah:

```json
{"type":"call","id":"1","payload":"{...}","signature":"...","attachments":["<base64>"]}
```

Payload: `sessionId`, `nonce`, `seq` (bulat, selalu naik), `timestamp`, `call`,
`params`, `attachments` (SHA-256 heksadesimal tiap lampiran, urutan sama). `id`
hanya pencocok jawaban dan tidak ditandatangani.

Jawaban: `{"type":"result","id":"1","result":...}` atau
`{"type":"error","id":"1","code":"...","message":"..."}`. Urutan jawaban bisa
berbeda dari urutan perintah.

## Perintah

`printers.list`: tanpa parameter. Hasil: daftar `{name, driver, isDefault,
state, interactive}`. `state`: `ready`, `paused`, `offline`, `error`, `unknown`.
`interactive` berarti driver membuka dialog sendiri.

`print`:

| Parameter | Keterangan |
|---|---|
| `items` | Wajib. `[{"type":"raw\|pdf\|image","attachment":0}]` |
| `printer` | Nama persis. Kosong = default |
| `copies` | 1-100 |
| `jobName` | Maksimal 128 karakter |
| `paper` | `{widthMm, heightMm}`, untuk pdf dan image |

Hasil: `{jobId, printer, status:"spooled"}`. `spooled` berarti diterima spooler,
bukan bukti kertas sudah keluar.

Gambar maksimal 40 megapiksel. Data `raw` dikali `copies` maksimal 64 MB.

## Kode kesalahan

| Kode | Sesi ditutup |
|---|---|
| `AUTH_REQUIRED`, `CERTIFICATE_INVALID`, `CERTIFICATE_UNTRUSTED`, `ACCESS_DENIED` | Ya |
| `SIGNATURE_INVALID`, `REPLAY_DETECTED`, `DIGEST_MISMATCH`, `PAYLOAD_TOO_LARGE` | Ya |
| `MESSAGE_EXPIRED`, `BAD_REQUEST` | Saat handshake, atau bila bentuk pesannya rusak |
| `BUSY`, `UNKNOWN_CALL`, `PRINTER_NOT_FOUND`, `PRINT_FAILED`, `INTERNAL_ERROR` | Tidak |

Batas: 64 KB total sebelum `ready`, 48 MB per pesan (sekitar 36 MB dokumen), 16 perintah berjalan per sesi,
16 koneksi per situs, 64 total.
