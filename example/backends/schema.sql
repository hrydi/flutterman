-- Tabel untuk berbagi printer, dipakai contoh Node dan PHP (SQLite).
-- Semua waktu dalam milidetik sejak 1970.
CREATE TABLE IF NOT EXISTS share_stations (
  id         VARCHAR(40)  NOT NULL PRIMARY KEY,
  owner_id   VARCHAR(64)  NOT NULL,
  owner_name VARCHAR(200) NOT NULL,
  office     VARCHAR(64)  NOT NULL,
  name       VARCHAR(200) NOT NULL,
  printer    VARCHAR(200) NOT NULL,
  token      VARCHAR(40)  NOT NULL, -- kosong = berbagi dihentikan
  last_seen  BIGINT       NOT NULL,
  UNIQUE (owner_id, printer)
);

CREATE TABLE IF NOT EXISTS share_blocks (
  station_id VARCHAR(40) NOT NULL,
  user_id    VARCHAR(64) NOT NULL,
  PRIMARY KEY (station_id, user_id)
);

CREATE TABLE IF NOT EXISTS share_jobs (
  seq         INTEGER PRIMARY KEY AUTOINCREMENT, -- urutan antrean
  id          VARCHAR(40)  NOT NULL UNIQUE,
  station_id  VARCHAR(40)  NOT NULL,
  sender_id   VARCHAR(64)  NOT NULL,
  sender_name VARCHAR(200) NOT NULL,
  request_id  VARCHAR(200) NOT NULL,
  title       VARCHAR(200) NOT NULL,
  content     TEXT         NOT NULL, -- isi cetakan (JSON), dibekukan saat dikirim
  copies      INTEGER      NOT NULL,
  status      VARCHAR(10)  NOT NULL,
  message     TEXT,
  claim_token VARCHAR(40),
  created_at  BIGINT       NOT NULL,
  claimed_at  BIGINT,
  UNIQUE (sender_id, request_id) -- klik ganda tidak menjadi dua cetakan
);

CREATE INDEX IF NOT EXISTS share_jobs_queue ON share_jobs (station_id, status);
