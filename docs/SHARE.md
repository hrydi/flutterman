# Berbagi printer (Flutterman Share v1)

Untuk printer yang hanya tersambung ke satu PC, misalnya Epson LX-310 lewat USB.
Pemilik PC membuka halaman **stasiun** di web app; rekan sekantornya mencetak ke
sana dari komputer mana pun. Flutterman tidak berubah dan hanya perlu ada di PC
stasiun.

```
Budi ──kirim──> backend web app <──ambil/lapor── halaman stasiun ──> Flutterman ──> LX-310
```

Setiap web app menyimpan antreannya sendiri. Tidak ada server pusat.

| Bagian | Berkas |
|---|---|
| SDK browser | [web_sdk/flutterman-share.js](../web_sdk/flutterman-share.js) |
| Contoh server | [Dart](../example/print_share.dart) (dengan halaman), [Node](../example/backends/node/print-share.mjs), [PHP](../example/backends/php/PrintShare.php) |
| Contoh halaman | [station.html](../example/public/station.html), [sender.html](../example/public/sender.html) |
| Tes kesesuaian | [tool/share_conformance.dart](../tool/share_conformance.dart) |

## Mencoba

```
dart run example/server.dart
```

Buka `http://localhost:8080/stasiun?user=ani` di PC yang menjalankan Flutterman,
lalu `http://localhost:8080/kirim?user=budi` di jendela lain.

## SDK

```js
// Stasiun
const station = new FluttermanShare.Station({
  baseUrl: '/api/print-share',
  flutterman,                                    // objek Flutterman biasa
  headers: () => ({ 'X-CSRF-Token': csrfToken }),
  onState: (state, message) => { /* tampilkan */ },
});
await station.start({ name: 'LX-310, meja Ani', printer: 'EPSON LX-310' });

// Pengirim
const sender = new FluttermanShare.Sender({ baseUrl: '/api/print-share' });
const printers = await sender.stations();        // matikan tombol bila !online
const job = await sender.submit({ stationId, document: { id: 'INV-001' } });
await sender.watch(job.id, (job) => { /* job.status */ });
```

## Kontrak HTTP

Semua alamat relatif terhadap `baseUrl`. Isi dan jawaban berupa JSON. Pengguna
dikenali dari sesi login web app; tanpa login jawab `401`. Kesalahan berbentuk
`{"code": "...", "message": "..."}`.

"Kantor" ditentukan web app. Stasiun dan pekerjaan di luar hak pengguna dijawab
`404`, bukan `403`, supaya keberadaannya tidak bocor.

### Pengirim

| Permintaan | Jawaban |
|---|---|
| `GET /stations` | Stasiun sekantor yang tidak memblokir pengguna: `[{id, name, printer, owner, online, mine}]` |
| `POST /jobs` `{stationId, document, copies?, requestId}` | `201` pekerjaan, atau `200` bila `requestId` sudah pernah dikirim pengguna itu |
| `GET /jobs/{id}` | Pekerjaan. Hanya untuk pengirim dan pemilik stasiun |
| `POST /jobs/{id}/cancel` | Pekerjaan. `409 NOT_CANCELLABLE` bila sudah diambil |

Kesalahan `POST /jobs`: `404 NOT_FOUND` (stasiun), `404 DOCUMENT_NOT_FOUND`,
`403 NOT_ALLOWED` (diblokir), `409 STATION_OFFLINE`, `400 BAD_REQUEST`.

Pekerjaan: `{id, stationId, title, sender: {id, name}, copies, status, message,
createdAt}`.

### Stasiun (hanya pemiliknya)

| Permintaan | Jawaban |
|---|---|
| `POST /stations` `{name, printer}` | `{id, token}`. Printer yang sama memakai stasiun yang sama; token lama hangus |
| `POST /stations/{id}/claim` `{token, wait}` | `200` satu pekerjaan, atau `204` bila kosong |
| `POST /jobs/{id}/report` `{token, status, message?}` | Pekerjaan. `status`: `spooled`, `failed`, `uncertain` |
| `POST /stations/{id}/pause` `{token}` | `204`. Langsung dianggap offline sampai `claim` berikutnya |
| `GET /stations/{id}/jobs` | Pekerjaan terakhir, terbaru dulu |
| `POST /jobs/{id}/resolve` `{printed}` | Pekerjaan. Hanya untuk `uncertain` |
| `POST /stations/{id}/block` `{userId, blocked}` | `204`. Membatalkan antrean orang itu |
| `DELETE /stations/{id}` | `204`. Membatalkan antrean |

Token yang sudah hangus dijawab `409 STATION_TAKEN_OVER`.

Jawaban `claim`: `{id, title, sender, copies, paper?, items: [{type, data}]}`.
`type` sama dengan `fm.print`, dan `data` selalu base64.

`wait` (0-25 detik) adalah lama server boleh menahan jawaban. Server sederhana
boleh langsung menjawab `204`; SDK akan bertanya lagi tiap 4 detik.

## Status pekerjaan

```
waiting ──> claimed ──> spooled | failed | uncertain
   └──> expired | cancelled             uncertain ──> spooled | failed (resolve)
```

Aturan yang wajib dipenuhi:

1. **Isi cetakan dibuat server.** Pengirim hanya menyebut dokumennya. Periksa hak
   akses pengirim saat `POST /jobs`, lalu bekukan isinya.
2. **Satu pekerjaan hanya diambil sekali.** Di SQL:
   `UPDATE jobs SET status='claimed', claim_token=? WHERE id=? AND status='waiting'`,
   lalu pastikan tepat satu baris berubah.
3. **Jangan pernah mencetak ulang otomatis.** `claimed` menjadi `uncertain` bila
   stasiun meminta pekerjaan baru atau diaktifkan ulang tanpa melapor, atau
   setelah 2 menit. Pemilik yang memutuskan setelah melihat kertasnya.
4. **`requestId` unik per pengguna** (indeks unik di database), agar klik ganda
   dan percobaan ulang tidak tercetak dobel.
5. **`waiting` kedaluwarsa setelah 15 menit.**
6. **`online`** berarti ada `claim` atau `report` dalam 45 detik terakhir.

Nomor 3 dan 5 cukup dihitung setiap ada permintaan; tidak perlu cron.

`spooled` berarti diterima spooler Windows, bukan bukti kertas sudah keluar.

## Contoh backend

Node dan PHP tanpa paket tambahan, memakai tabel yang sama di
[schema.sql](../example/backends/schema.sql). Keduanya hanya API, tanpa halaman:

```
node example/backends/node/server.mjs                       # Node.js 22.13+, port 8081
php -S 127.0.0.1:8082 example/backends/php/index.php        # PHP 5.6+ 64-bit, pdo_sqlite
```

Salin `print-share.mjs` atau `PrintShare.php`, lalu ganti dua hal: pengguna
(contohnya memakai header `X-Demo-User`, yang bisa dipalsukan siapa saja) dan
fungsi `render`. Contoh PHP mengabaikan `wait`, jadi cetakan mulai paling lambat
sekitar 4 detik setelah dikirim.

Contoh memakai SQLite. Untuk MySQL atau PostgreSQL, sesuaikan `AUTOINCREMENT` dan
`BEGIN IMMEDIATE` seperti dijelaskan di awal kedua berkas.

## Menguji backend Anda

Salin [config.example.json](../tool/share/config.example.json), isi dengan empat
akun uji (tiga sekantor, satu kantor lain), lalu:

```
dart run tool/share_conformance.dart konfigurasi.json
```

Jalankan di server uji: tes ini membuat stasiun dan pekerjaan sungguhan. Untuk
menguji batas waktu, pasang batas singkat di server lalu isi `expirySeconds`,
`reportTimeoutSeconds`, dan `onlineWindowSeconds`. Jangan terlalu singkat: di server
lambat, stasiun bisa keburu offline di tengah tes lain. 10 detik biasanya cukup.

## Catatan pemakaian

- Buka stasiun di jendela sendiri dan kecualikan situsnya dari fitur penghemat
  memori browser. PC yang tidur menghentikan stasiun.
- Untuk LX-310 kirim teks ESC/P sebagai `raw`, bukan PDF: jauh lebih cepat. Atur
  panjang halaman (`ESC C n`) sesuai formulir dan akhiri dengan form feed.
- Dokumen keluar di meja orang lain. Jangan izinkan dokumen rahasia.
