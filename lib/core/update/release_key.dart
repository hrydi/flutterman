/// Kunci publik untuk memeriksa tanda tangan pembaruan. Pasangan privatnya hanya
/// ada di GitHub Secret `UPDATE_SIGNING_KEY` dan cadangan pemilik proyek.
///
/// Harus sama dengan `tool/update-public-key.pem`. Mengganti kunci memutus
/// auto-update untuk semua versi yang sudah terpasang.
const releasePublicKey = '''
-----BEGIN PUBLIC KEY-----
MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEArqEqnJC1qlA56EDC0pw/
dEF8rGAoKzbIokIJQ8TTeYMVsSuio6sG9SO9CHzw4FWnODKBMBs23MF+LwIShPNf
JxMWPiq6Qbt1mI/wxTIoprAXHb4bSh9+LrdtXi2V/UvruqqAME9PqBLBOHsy0StK
nqrLC/TUbToX473XLcY+ZkSKuGEaCQ4bOkuh4E599czTm2Q3LildHpdnzBO3dRo7
sPala+YkfG5bsZ5BqQM0HSeEIaZGgYQrnwd6wPnmVUEV9ghAkyrRj3avdXYI3EaK
M5hFUXt3nZ1LYaDN/jDOgQg6oPWOZwgSvLsNcIljmNfN74NZ9bV6mHWkpQ08PLQq
oyNEMEu+bg8hASLjzFuY0mRoD6+lxfTnCq8uHbAb4D7+MhHZLbVSrGzZH+tHSCUS
aBRQN6gU52aydX/ni/3pZF/7uRTPLKFvhvv0DdTiuOvAqksUQqzMR/8l9Qrm5aH6
TCYaW7qkYlo8IYz7f8y5vhZatOcGPFGynnRpRUXVL/eclPlpm3KXPfVty0x2hxqX
CQuah7mHhNRFVntM7xW0V4wmVS9hBs1/GST6Do2ZM09Pz6delGSSfd6e67objVZ+
3ZRANTGv3KKz6UZL9TrTqQ1Ci9Pq3cFwJpBxgo+mLRchXjXtgNSyv9lvI8yT9coY
/zG+FmC+krv1Vu/t+hMeCvUCAwEAAQ==
-----END PUBLIC KEY-----
''';
