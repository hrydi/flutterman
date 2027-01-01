<?php
// Server contoh: API berbagi printer saja, tanpa halaman.
// Jalankan: php -S 127.0.0.1:8082 example/backends/php/index.php
// Butuh PHP 5.6 ke atas (64-bit) dengan pdo_sqlite.
require __DIR__ . '/PrintShare.php';

function setting($key, $fallback)
{
    $value = getenv($key);
    return $value === false ? $fallback : $value;
}

function answer($status, $body)
{
    http_response_code($status);
    header('Cache-Control: no-store');
    if ($body !== null) {
        header('Content-Type: application/json');
        echo json_encode($body);
    }
    exit;
}

// HANYA CONTOH. Di aplikasi nyata ambil pengguna dari sesi login: header ini
// bisa diisi siapa saja. Bila sesi memakai cookie, periksa juga token CSRF, dan
// panggil session_write_close() agar permintaan tidak saling menunggu.
function currentUser()
{
    $users = [
        'ani' => ['id' => 'ani', 'name' => 'Ani', 'office' => 'kantor-pusat'],
        'budi' => ['id' => 'budi', 'name' => 'Budi', 'office' => 'kantor-pusat'],
        'citra' => ['id' => 'citra', 'name' => 'Citra', 'office' => 'kantor-pusat'],
        'dodi' => ['id' => 'dodi', 'name' => 'Dodi', 'office' => 'kantor-cabang'],
    ];
    $id = isset($_SERVER['HTTP_X_DEMO_USER']) ? $_SERVER['HTTP_X_DEMO_USER'] : '';
    return isset($users[$id]) ? $users[$id] : null;
}

/** Isi cetakan dibuat di sini, setelah memastikan pengirim berhak. */
function renderInvoice($user, $document)
{
    $invoices = [
        'INV-001' => ['kantor-pusat', 'PT Maju Jaya', 1250000],
        'INV-900' => ['kantor-cabang', 'UD Cabang', 99000],
    ];
    $id = is_array($document) && isset($document['id']) ? $document['id'] : null;
    if (!is_string($id) || !isset($invoices[$id]) || $invoices[$id][0] !== $user['office']) {
        return null;
    }
    list(, $customer, $total) = $invoices[$id];
    $escp = "\x1b@\x1bC\x21" // reset; panjang halaman 33 baris
        . "FAKTUR $id\r\n"
        . "Kepada : $customer\r\n"
        . "Total  : Rp $total\r\n"
        . "\x0c"; // maju ke awal formulir berikutnya
    return [
        'title' => "Faktur $id",
        'content' => ['items' => [['type' => 'raw', 'data' => base64_encode($escp)]]],
    ];
}

$user = currentUser();
if (!$user) {
    answer(401, ['code' => 'LOGIN_REQUIRED', 'message' => 'Silakan login.']);
}
$base = '/api/print-share/';
$path = (string) parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
if (strpos($path, $base) !== 0) {
    answer(404, ['code' => 'NOT_FOUND', 'message' => 'Alamat tidak dikenal.']);
}
$text = file_get_contents('php://input');
$body = $text === '' ? [] : json_decode($text, true);
if (!is_array($body) || ($text !== '' && substr(ltrim($text), 0, 1) !== '{')) {
    answer(400, ['code' => 'BAD_REQUEST', 'message' => 'Isi permintaan harus objek JSON.']);
}

try {
    $file = setting('SHARE_DB', sys_get_temp_dir() . '/flutterman-share-php.sqlite');
    $db = new PDO('sqlite:' . $file);
    $db->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
    $db->exec('PRAGMA busy_timeout = 5000');
    // Di aplikasi nyata tabel dibuat sekali lewat migrasi.
    $db->exec(file_get_contents(__DIR__ . '/../schema.sql'));
    $share = new PrintShare(
        $db,
        'renderInvoice',
        (int) setting('SHARE_ONLINE_SECONDS', 45),
        (int) setting('SHARE_EXPIRY_SECONDS', 900),
        (int) setting('SHARE_REPORT_SECONDS', 120)
    );
    $segments = explode('/', substr($path, strlen($base)));
    list($status, $reply) = $share->handle($user, $_SERVER['REQUEST_METHOD'], $segments, $body);
} catch (Exception $e) {
    error_log($e);
    answer(500, ['code' => 'SERVER_ERROR', 'message' => 'Terjadi kesalahan di server.']);
}
answer($status, $reply);
