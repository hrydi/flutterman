# Flutterman

Aplikasi desktop (Windows, macOS, Linux) yang membuat aplikasi web bisa mencetak
langsung tanpa dialog cetak, seperti QZ Tray. Situs terhubung lewat WebSocket
lokal, dan setiap perintah wajib bertanda tangan digital.

Situs: <https://hrydi.github.io/flutterman/>

```
Halaman web ──ws://127.0.0.1:28181──> Flutterman ──> spooler OS ──> printer
     └── minta tanda tangan ──> backend web (pemegang kunci privat)
```

## Memasang

Unduh dari [Releases](https://github.com/hrydi/flutterman/releases/latest).

- **Windows:** jalankan `flutterman-setup.exe`. Tidak perlu hak administrator.
  Untuk banyak PC: `flutterman-setup.exe /VERYSILENT`.
- **macOS dan Linux:** ekstrak paketnya lalu jalankan `flutterman`.

`flutterman-windows-x64.zip` dipakai auto-update dan pemasangan portabel. Isinya
berkas lepas, jadi ekstrak ke folder kosong.

## Menjalankan dari kode


```
flutter pub get
flutter run -d windows        # atau macos / linux
flutter build windows         # hasil: build/windows/x64/runner/Release
```

Setiap OS harus dibangun di OS itu sendiri. Kebutuhan tambahan:

| OS | Kebutuhan |
|---|---|
| Windows | Visual Studio / Build Tools dengan "Desktop development with C++", Developer Mode aktif |
| macOS | Xcode. Sandbox dimatikan, jadi distribusi lewat Developer ID + notarisasi, bukan App Store |
| Linux | `libgtk-3-dev libayatana-appindicator3-dev cups-client`. GNOME perlu ekstensi AppIndicator |

## Mencoba contoh web

```
dart run example/server.dart      # http://localhost:8080, sertifikat dibuat otomatis
```

Buka Flutterman, impor `example/keys/certificate.pem` di halaman **Sertifikat**,
lalu tekan **Hubungkan** di halaman contoh dan pilih **Selalu izinkan**.

Tanpa printer, jalankan `dart run tool/dev_bridge.dart` sebagai pengganti
aplikasi desktop. Hasil cetak ditulis ke `build/dev_prints`.

## Memasang di aplikasi web

1. Buat kunci dan sertifikat:

   ```
   openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 825 -keyout private-key.pem -out certificate.pem -subj "/CN=Nama Aplikasi"
   ```

2. Simpan `private-key.pem` **hanya di server**. Buat endpoint yang menandatangani
   pesan dengan RSA PKCS#1 v1.5 SHA-256 dan mengembalikan base64:

   ```php
   openssl_sign($message, $signature, $privateKey, OPENSSL_ALGO_SHA256);
   echo base64_encode($signature);
   ```

   Endpoint ini wajib di belakang login dan wajib memeriksa isi pesan (lihat
   `_maySign` di [example/server.dart](example/server.dart)). Endpoint yang
   menandatangani apa saja membuat seluruh pengamanan ini percuma.

3. Muat [web_sdk/flutterman.js](web_sdk/flutterman.js):

   ```js
   const fm = new Flutterman({
     certificate: () => fetch('/api/certificate').then((r) => r.text()),
     sign: (message) => fetch('/api/sign', { method: 'POST', body: message }).then((r) => r.text()),
   });

   await fm.printers();
   await fm.print({
     printer: 'Kasir',                       // kosong = printer default
     copies: 1,
     paper: { widthMm: 100, heightMm: 50 },  // opsional, untuk pdf dan image
     items: [{ type: 'raw', data: '^XA^FO40,40^FDHalo^FS^XZ' }],
   });
   ```

   `type`: `raw` (ESC/POS, ZPL, TSPL, ...), `pdf`, `image` (PNG/JPEG).
   HTML belum didukung; ubah dulu menjadi PDF.

4. Bagikan `certificate.pem` ke pengguna untuk diimpor. Untuk banyak aplikasi,
   impor satu CA internal saja dan terbitkan sertifikat tiap situs dari CA itu.

Halaman web harus HTTPS atau localhost (syarat Web Crypto di browser). Chrome
dan Edge dapat meminta izin akses jaringan lokal saat pertama terhubung. Safari
memblokir `ws://` dari HTTPS; untuk itu isi sertifikat TLS di Pengaturan dan
pakai `secure: true`.

## Memasang dengan AI agent

Folder [skills/flutterman](skills/flutterman) mengajari AI agent cara memasang
Flutterman di web app: kode penandatangan untuk PHP, Node.js, dan Python, alat yang
menguji endpoint penandatangan, dan panduan kesalahan. Untuk Claude Code, salin
foldernya ke `.claude/skills/` di proyek Anda. Untuk agent lain, arahkan ke
`SKILL.md`. Versi terkemasnya: <https://hrydi.github.io/flutterman/flutterman.skill>.

## Berbagi printer

Printer yang hanya tersambung ke satu PC (mis. LX-310 lewat USB) bisa dipakai
rekan sekantor lewat web app, dengan backend apa pun. Lihat
[docs/SHARE.md](docs/SHARE.md).

## Keamanan

- Server hanya mendengarkan di 127.0.0.1 dan memeriksa header `Host` (anti DNS
  rebinding) serta `Origin`.
- Handshake membuktikan kepemilikan kunci privat atas nonce acak server, terikat
  ke origin halaman. Dialog izin muncul hanya setelah bukti itu sah.
- Tiap perintah bertanda tangan, terikat sesi, bernomor urut (anti replay), dan
  berlaku 60 detik. Hash tiap dokumen ikut ditandatangani.
- Izin permanen hanya untuk sertifikat yang diimpor atau terbitan CA yang
  diimpor, di halaman HTTPS atau localhost. Mode **Hanya sertifikat tepercaya** menolak sisanya tanpa bertanya.
- Mencabut izin atau sertifikat langsung memutus sesi aktif.
- Tombol izin baru aktif 1,5 detik setelah dialog muncul. Subdomain dihitung
  sebagai satu situs, dan setelah tiga penolakan dalam 10 menit, situs dengan
  sertifikat tak dikenal ditolak tanpa dialog.
- Ukuran pesan, gambar, dan antrean dibatasi sebelum ditampung di memori.
- Log `audit.jsonl` mencatat kejadian, tanpa isi dokumen. Percobaan situs yang
  belum diizinkan masuk ke `rejected.jsonl`.

Batasnya: program lain yang berjalan sebagai pengguna yang sama bisa mengubah
berkas pengaturan atau mencetak sendiri. Program lokal juga bisa menduduki port
Flutterman lebih dulu lalu membaca dokumen yang dikirim halaman web; browser
tidak punya cara membedakannya, jadi jangan andalkan Flutterman di komputer yang
sudah terinfeksi atau dipakai bersama pengguna yang tidak dipercaya. Pencabutan sertifikat (CRL/OCSP) tidak
diperiksa; hapus sertifikatnya dari aplikasi.

PDF dari situs dibuka oleh PDFium tanpa sandbox di Windows. Perbarui versinya di
[windows/pdfium.cmake](windows/pdfium.cmake) pada setiap rilis.

Spesifikasi pesan: [docs/PROTOCOL.md](docs/PROTOCOL.md).

## Rilis dan auto-update

Aplikasi memeriksa GitHub Releases sekali sehari (bisa dimatikan di Pengaturan)
dan menawarkan versi baru lewat halaman Status dan menu tray. Pemasangan dimulai
hanya setelah pengguna menekan **Perbarui**. Versi 1.0.x belum punya fitur ini dan
harus diperbarui manual sekali.

`update.json` di setiap rilis memuat versi dan SHA-256 tiap paket, dan
ditandatangani dengan RSA 4096. Aplikasi menolak tanda tangan lain, versi yang
lebih lama, dan paket yang hash-nya berbeda. Folder aplikasi harus bisa ditulis
pengguna; kalau tidak (mis. Program Files), aplikasi meminta pemasangan manual.

Merilis versi baru:

1. Naikkan `version` di `pubspec.yaml` dan `appVersion` di
   `lib/core/protocol.dart`, lalu isi `CHANGELOG.md`.
2. Commit, push, dan tunggu build lolos.
3. Push tag dengan nomor yang sama: `git tag v1.2.3 && git push origin v1.2.3`.

Workflow memakai GitHub Secret `UPDATE_SIGNING_KEY` (isi PEM kunci privat), yang
gratis. **Cadangkan kunci itu di tempat aman.** Kalau hilang, versi yang sudah
terpasang tidak bisa diperbarui otomatis lagi. Kalau bocor, orang lain yang juga
menguasai halaman rilis bisa mengirim pembaruan palsu.

## Struktur

| Folder | Isi |
|---|---|
| `lib/core` | Dart murni: protokol, keamanan, server, antrean, spooler |
| `lib/platform` | Tray, autostart, satu proses, serah terima pembaruan, PDF Windows |
| `lib/app`, `lib/ui` | Perangkaian aplikasi dan tampilan |
| `installer` | Skrip Inno Setup (butuh Inno Setup 6 untuk membangun) |
| `web_sdk`, `example` | SDK browser dan contoh aplikasi web |
| `skills` | Skill untuk AI agent |
| `site` | Halaman GitHub Pages, terbit otomatis saat push ke `main` |

`flutter test` menjalankan semua tes, termasuk skenario serangan.
`dart run tool/make_icons.dart` membuat ulang ikon.

## Lisensi

[MIT](LICENSE), termasuk SDK web dan skill. Pustaka yang ikut dipaketkan memakai
lisensinya masing-masing.
