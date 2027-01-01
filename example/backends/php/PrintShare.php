<?php
/**
 * Logika server berbagi printer untuk PHP 5.6 ke atas, tanpa paket tambahan.
 * Kontraknya: docs/SHARE.md. Salin berkas ini dan ../schema.sql ke aplikasi Anda.
 *
 * Setiap permintaan berjalan dalam satu transaksi. BEGIN IMMEDIATE mengunci
 * seluruh database SQLite. Di MySQL/PostgreSQL pakai transaksi biasa, kunci
 * baris stasiun dengan SELECT ... FOR UPDATE, dan bila indeks unik requestId
 * dilanggar, jawab dengan pekerjaan yang sudah ada.
 */
class ShareError extends Exception
{
    public $status;
    public $errorCode;

    public function __construct($status, $errorCode, $message)
    {
        parent::__construct($message);
        $this->status = $status;
        $this->errorCode = $errorCode;
    }
}

class PrintShare
{
    private $db;
    private $render;
    private $onlineWindow;
    private $jobExpiry;
    private $reportTimeout;

    /**
     * $render($user, $document) membuat isi cetakan:
     * ['title' => ..., 'content' => ['items' => [...]]], atau null bila dokumen
     * tidak ada atau $user tidak berhak. Batas waktu dalam detik.
     */
    public function __construct(PDO $db, $render, $onlineWindow = 45, $jobExpiry = 900, $reportTimeout = 120)
    {
        $db->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
        $db->setAttribute(PDO::ATTR_DEFAULT_FETCH_MODE, PDO::FETCH_ASSOC);
        $this->db = $db;
        $this->render = $render;
        $this->onlineWindow = $onlineWindow * 1000;
        $this->jobExpiry = $jobExpiry * 1000;
        $this->reportTimeout = $reportTimeout * 1000;
    }

    /**
     * $user: ['id', 'name', 'office'] dari sesi login. $path: bagian alamat
     * setelah baseUrl, mis. ['jobs', $id]. Mengembalikan [status, isi atau null].
     */
    public function handle(array $user, $method, array $path, array $body)
    {
        $id = isset($path[1]) ? $path[1] : null;
        $route = $path;
        if ($id !== null) {
            $route[1] = ':id';
        }
        $this->db->exec('BEGIN IMMEDIATE');
        try {
            $this->sweep();
            $reply = $this->route($method . ' ' . implode(' ', $route), $user, $id, $body);
            $this->db->exec('COMMIT');
            return $reply;
        } catch (ShareError $e) {
            $this->db->exec('ROLLBACK');
            return [$e->status, ['code' => $e->errorCode, 'message' => $e->getMessage()]];
        } catch (Exception $e) {
            $this->db->exec('ROLLBACK');
            throw $e;
        }
    }

    private function route($route, $user, $id, $body)
    {
        switch ($route) {
            case 'GET stations':
                return $this->stations($user);
            case 'POST stations':
                return $this->activate($user, $body);
            case 'DELETE stations :id':
                return $this->deactivate($user, $id);
            case 'POST stations :id claim':
                return $this->claim($user, $id, $body);
            case 'POST stations :id pause':
                return $this->pause($user, $id, $body);
            case 'POST stations :id block':
                return $this->block($user, $id, $body);
            case 'GET stations :id jobs':
                return $this->stationJobs($user, $id);
            case 'POST jobs':
                return $this->submit($user, $body);
            case 'GET jobs :id':
                return $this->reply($user, $id);
            case 'POST jobs :id cancel':
                return $this->cancel($user, $id);
            case 'POST jobs :id report':
                return $this->report($user, $id, $body);
            case 'POST jobs :id resolve':
                return $this->resolve($user, $id, $body);
        }
        throw new ShareError(404, 'NOT_FOUND', 'Alamat tidak dikenal.');
    }

    // --- Stasiun ------------------------------------------------------------

    private function stations($user)
    {
        $rows = $this->run(
            "SELECT * FROM share_stations s WHERE office = ? AND token <> ''
             AND NOT EXISTS (SELECT 1 FROM share_blocks b WHERE b.station_id = s.id AND b.user_id = ?)
             ORDER BY name",
            [$user['office'], $user['id']]
        )->fetchAll();
        $list = [];
        foreach ($rows as $s) {
            $list[] = [
                'id' => $s['id'],
                'name' => $s['name'],
                'printer' => $s['printer'],
                'owner' => $s['owner_name'],
                'online' => $this->online($s),
                'mine' => $s['owner_id'] === $user['id'],
            ];
        }
        return [200, $list];
    }

    private function activate($user, $body)
    {
        $printer = self::text($body, 'printer');
        $name = self::text($body, 'name');
        $token = self::newId();
        // Printer yang sama milik orang yang sama memakai stasiun yang sama,
        // jadi blokir dan riwayatnya tidak hilang saat halaman dibuka ulang.
        $id = $this->run(
            'SELECT id FROM share_stations WHERE owner_id = ? AND printer = ?',
            [$user['id'], $printer]
        )->fetchColumn();
        if ($id !== false) {
            // Tab lama kehilangan haknya; pekerjaan yang ia pegang tidak jelas nasibnya.
            $this->abandon($id);
            $this->run(
                'UPDATE share_stations SET owner_name = ?, office = ?, name = ?, token = ?, last_seen = ?
                 WHERE id = ?',
                [$user['name'], $user['office'], $name, $token, self::now(), $id]
            );
        } else {
            $id = self::newId();
            $this->run(
                'INSERT INTO share_stations (id, owner_id, owner_name, office, name, printer, token, last_seen)
                 VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
                [$id, $user['id'], $user['name'], $user['office'], $name, $printer, $token, self::now()]
            );
        }
        return [200, ['id' => $id, 'token' => $token]];
    }

    private function deactivate($user, $id)
    {
        $this->owned($user, $id);
        $this->abandon($id);
        $this->run(
            "UPDATE share_jobs SET status = 'cancelled', message = ? WHERE station_id = ? AND status = 'waiting'",
            ['Berbagi printer dihentikan.', $id]
        );
        $this->run("UPDATE share_stations SET token = '' WHERE id = ?", [$id]);
        return [204, null];
    }

    /** Langsung terlihat offline sampai permintaan pekerjaan berikutnya. */
    private function pause($user, $id, $body)
    {
        self::requireToken($this->owned($user, $id), $body);
        $this->run('UPDATE share_stations SET last_seen = 0 WHERE id = ?', [$id]);
        return [204, null];
    }

    private function block($user, $id, $body)
    {
        $this->owned($user, $id);
        $target = self::text($body, 'userId');
        $this->run('DELETE FROM share_blocks WHERE station_id = ? AND user_id = ?', [$id, $target]);
        if (self::get($body, 'blocked') === true) {
            $this->run('INSERT INTO share_blocks (station_id, user_id) VALUES (?, ?)', [$id, $target]);
            $this->run(
                "UPDATE share_jobs SET status = 'cancelled', message = ?
                 WHERE station_id = ? AND sender_id = ? AND status = 'waiting'",
                ['Tidak diizinkan pemilik printer.', $id, $target]
            );
        }
        return [204, null];
    }

    private function stationJobs($user, $id)
    {
        $this->owned($user, $id);
        $rows = $this->run(
            'SELECT * FROM share_jobs WHERE station_id = ? ORDER BY seq DESC LIMIT 50',
            [$id]
        )->fetchAll();
        return [200, array_map([$this, 'view'], $rows)];
    }

    /**
     * Ambil satu pekerjaan. Selalu langsung menjawab dan mengabaikan "wait",
     * supaya tidak menahan proses PHP; SDK bertanya lagi tiap 4 detik.
     */
    private function claim($user, $id, $body)
    {
        $station = $this->owned($user, $id);
        self::requireToken($station, $body);
        // Stasiun hanya meminta saat menganggur, jadi pekerjaan yang belum
        // dilaporkan tidak diketahui nasibnya. JANGAN dikirim ulang.
        $this->abandon($id);
        $this->run('UPDATE share_stations SET last_seen = ? WHERE id = ?', [self::now(), $id]);

        $job = $this->run(
            "SELECT * FROM share_jobs WHERE station_id = ? AND status = 'waiting' ORDER BY seq LIMIT 1",
            [$id]
        )->fetch();
        if (!$job) {
            return [204, null];
        }
        // Syarat status dan jumlah baris memastikan hanya satu yang mendapatkannya.
        $taken = $this->run(
            "UPDATE share_jobs SET status = 'claimed', claim_token = ?, claimed_at = ?
             WHERE id = ? AND status = 'waiting'",
            [$station['token'], self::now(), $job['id']]
        )->rowCount();
        if ($taken !== 1) {
            return [204, null];
        }
        return [200, array_merge(json_decode($job['content'], true), [
            'id' => $job['id'],
            'title' => $job['title'],
            'sender' => ['id' => $job['sender_id'], 'name' => $job['sender_name']],
            'copies' => (int) $job['copies'],
        ])];
    }

    // --- Pekerjaan ----------------------------------------------------------

    private function submit($user, $body)
    {
        $requestId = self::text($body, 'requestId');
        $previous = $this->run(
            'SELECT * FROM share_jobs WHERE sender_id = ? AND request_id = ?',
            [$user['id'], $requestId]
        )->fetch();
        if ($previous) {
            return [200, $this->view($previous)];
        }
        $station = $this->station(self::get($body, 'stationId'));
        if (!$station || $station['office'] !== $user['office']) {
            throw new ShareError(404, 'NOT_FOUND', 'Printer tidak ditemukan.');
        }
        $blocked = $this->run(
            'SELECT 1 FROM share_blocks WHERE station_id = ? AND user_id = ?',
            [$station['id'], $user['id']]
        )->fetchColumn();
        if ($blocked) {
            throw new ShareError(403, 'NOT_ALLOWED', 'Pemilik tidak mengizinkan Anda.');
        }
        if (!$this->online($station)) {
            throw new ShareError(409, 'STATION_OFFLINE', 'Printer sedang tidak aktif.');
        }
        $copies = isset($body['copies']) ? $body['copies'] : 1;
        if (!is_int($copies) || $copies < 1 || $copies > 20) {
            throw new ShareError(400, 'BAD_REQUEST', 'Jumlah salinan 1 sampai 20.');
        }
        // Hak akses diperiksa dengan akun pengirim, dan isinya dibekukan sekarang.
        $document = call_user_func($this->render, $user, self::get($body, 'document'));
        if (!$document) {
            throw new ShareError(404, 'DOCUMENT_NOT_FOUND', 'Dokumen tidak ditemukan.');
        }
        $content = json_encode($document['content']);
        if ($content === false) {
            throw new RuntimeException('Isi cetakan bukan JSON yang sah; "data" harus base64.');
        }
        $id = self::newId();
        $this->run(
            "INSERT INTO share_jobs
             (id, station_id, sender_id, sender_name, request_id, title, content, copies, status, created_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'waiting', ?)",
            [$id, $station['id'], $user['id'], $user['name'], $requestId, $document['title'],
                $content, $copies, self::now()]
        );
        return [201, $this->view($this->job($user, $id))];
    }

    private function cancel($user, $id)
    {
        $job = $this->job($user, $id);
        if ($job['status'] !== 'waiting') {
            throw new ShareError(409, 'NOT_CANCELLABLE', 'Pekerjaan sudah diambil stasiun.');
        }
        $this->run("UPDATE share_jobs SET status = 'cancelled' WHERE id = ?", [$id]);
        return $this->reply($user, $id);
    }

    private function report($user, $id, $body)
    {
        $job = $this->job($user, $id);
        $status = self::get($body, 'status');
        $token = self::get($body, 'token');
        $message = self::get($body, 'message');
        if (!in_array($status, ['spooled', 'failed', 'uncertain'], true)) {
            throw new ShareError(400, 'BAD_REQUEST', 'Status tidak dikenal.');
        }
        if ($job['owner_id'] !== $user['id'] || !$job['claim_token'] || $job['claim_token'] !== $token) {
            throw new ShareError(403, 'NOT_ALLOWED', 'Bukan pekerjaan stasiun ini.');
        }
        // Hanya tab yang masih memegang stasiun yang membuatnya tampak aktif.
        $this->run(
            'UPDATE share_stations SET last_seen = ? WHERE id = ? AND token = ?',
            [self::now(), $job['station_id'], $token]
        );
        // Laporan terlambat tetap berguna untuk pekerjaan yang "perlu dicek".
        $this->run(
            "UPDATE share_jobs SET status = ?, message = ? WHERE id = ? AND status IN ('claimed', 'uncertain')",
            [$status, is_string($message) ? $message : null, $id]
        );
        return $this->reply($user, $id);
    }

    /** Pemilik melihat kertasnya dan memutuskan pekerjaan yang tidak jelas. */
    private function resolve($user, $id, $body)
    {
        $job = $this->job($user, $id);
        $printed = self::get($body, 'printed');
        if ($job['owner_id'] !== $user['id']) {
            throw new ShareError(403, 'NOT_ALLOWED', 'Hanya pemilik printer.');
        }
        if ($job['status'] !== 'uncertain' || !is_bool($printed)) {
            throw new ShareError(409, 'NOT_UNCERTAIN', 'Pekerjaan tidak perlu dicek.');
        }
        $this->run('UPDATE share_jobs SET status = ?, message = ? WHERE id = ?', [
            $printed ? 'spooled' : 'failed',
            $printed ? null : 'Tidak tercetak. Silakan kirim ulang.',
            $id,
        ]);
        return $this->reply($user, $id);
    }

    // --- Bantuan ------------------------------------------------------------

    /** Dihitung saat ada permintaan, jadi tidak perlu cron. */
    private function sweep()
    {
        $this->run(
            "UPDATE share_jobs SET status = 'expired', message = ? WHERE status = 'waiting' AND created_at < ?",
            ['Stasiun tidak mengambilnya tepat waktu.', self::now() - $this->jobExpiry]
        );
        $this->run(
            "UPDATE share_jobs SET status = 'uncertain', message = ? WHERE status = 'claimed' AND claimed_at < ?",
            ['Stasiun terputus. Cek kertas di printer.', self::now() - $this->reportTimeout]
        );
    }

    private function abandon($stationId)
    {
        $this->run(
            "UPDATE share_jobs SET status = 'uncertain', message = ? WHERE station_id = ? AND status = 'claimed'",
            ['Stasiun terputus. Cek kertas di printer.', $stationId]
        );
    }

    private function online($station)
    {
        return self::now() - $station['last_seen'] < $this->onlineWindow;
    }

    private function station($id)
    {
        if (!is_string($id)) {
            return false;
        }
        return $this->run("SELECT * FROM share_stations WHERE id = ? AND token <> ''", [$id])->fetch();
    }

    /** 404, bukan 403, agar orang luar tidak tahu stasiun atau pekerjaan itu ada. */
    private function owned($user, $id)
    {
        $station = $this->station($id);
        if (!$station || $station['owner_id'] !== $user['id']) {
            throw new ShareError(404, 'NOT_FOUND', 'Stasiun tidak ditemukan.');
        }
        return $station;
    }

    private function job($user, $id)
    {
        $job = $this->run(
            'SELECT j.*, s.owner_id FROM share_jobs j JOIN share_stations s ON s.id = j.station_id WHERE j.id = ?',
            [$id]
        )->fetch();
        if (!$job || ($job['sender_id'] !== $user['id'] && $job['owner_id'] !== $user['id'])) {
            throw new ShareError(404, 'NOT_FOUND', 'Pekerjaan tidak ditemukan.');
        }
        return $job;
    }

    private function reply($user, $id)
    {
        return [200, $this->view($this->job($user, $id))];
    }

    private function view($job)
    {
        $at = (int) $job['created_at'];
        return [
            'id' => $job['id'],
            'stationId' => $job['station_id'],
            'title' => $job['title'],
            'sender' => ['id' => $job['sender_id'], 'name' => $job['sender_name']],
            'copies' => (int) $job['copies'],
            'status' => $job['status'],
            'message' => $job['message'],
            'createdAt' => gmdate('Y-m-d\TH:i:s', (int) floor($at / 1000)) . sprintf('.%03dZ', $at % 1000),
        ];
    }

    private function run($sql, array $values)
    {
        $statement = $this->db->prepare($sql);
        foreach (array_values($values) as $i => $value) {
            $type = is_int($value) ? PDO::PARAM_INT : ($value === null ? PDO::PARAM_NULL : PDO::PARAM_STR);
            $statement->bindValue($i + 1, $value, $type);
        }
        $statement->execute();
        return $statement;
    }

    private static function requireToken($station, $body)
    {
        if (self::get($body, 'token') !== $station['token']) {
            throw new ShareError(
                409,
                'STATION_TAKEN_OVER',
                'Stasiun ini dibuka di tempat lain atau sudah dihentikan.'
            );
        }
    }

    private static function get($body, $key)
    {
        return isset($body[$key]) ? $body[$key] : null;
    }

    private static function text($body, $key)
    {
        $value = self::get($body, $key);
        $value = is_string($value) ? trim($value) : '';
        if ($value === '' || strlen($value) > 200) {
            throw new ShareError(400, 'BAD_REQUEST', "Kolom \"$key\" tidak ada atau salah.");
        }
        return $value;
    }

    /** Milidetik. Butuh PHP 64-bit. */
    private static function now()
    {
        return (int) floor(microtime(true) * 1000);
    }

    private static function newId()
    {
        // random_bytes baru ada di PHP 7.
        if (function_exists('random_bytes')) {
            $bytes = random_bytes(18);
        } else {
            $strong = false;
            $bytes = openssl_random_pseudo_bytes(18, $strong);
            if ($bytes === false || !$strong) {
                throw new RuntimeException('Sumber acak yang aman tidak tersedia.');
            }
        }
        return strtr(base64_encode($bytes), '+/', '-_');
    }
}
