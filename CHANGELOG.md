# Changelog

## 1.2.0

- Installer Windows, tanpa hak administrator.
- SDK web untuk berbagi printer dengan rekan sekantor (`flutterman-share.js`).
- Contoh backend berbagi printer untuk Node.js dan PHP.

## 1.1.0

- Pembaruan satu klik di Windows, macOS, dan Linux. Paket pembaruan
  ditandatangani, dan versi lama dipulihkan bila pemasangan gagal.

## 1.0.1

Perbaikan keamanan. Semua pengguna 1.0.0 sebaiknya memperbarui.

- Windows: PDFium diperbarui dari versi 2022 (106) ke 162.
- Tombol izin baru aktif 1,5 detik setelah dialog muncul, agar klik yang sedang
  berlangsung tidak menjadi izin.
- Ukuran pesan dibatasi sebelum ditampung di memori, termasuk pesan terpecah.
- Sertifikat dengan eksponen RSA tidak wajar ditolak.
- Dialog izin tidak bisa lagi dibanjiri lewat subdomain atau banyak domain.
- Mode "Hanya sertifikat tepercaya" memutus sesi yang sedang berjalan.
- Gambar dan salinan data raw dibatasi ukurannya.
- Situs HTTP tidak bisa lagi mendapat izin permanen.
- Percobaan yang ditolak dicatat terpisah di `rejected.jsonl`.
- Rincian kesalahan sistem tidak lagi dikirim ke situs.
- Perbaikan build Linux.

## 1.0.0

Rilis pertama.
