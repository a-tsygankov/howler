-- Baseline on the shared feedme2-db (Dec 2026).
--
-- howler moved off its own D1 database (howler-db) into feedme2-db, which
-- it shares with feedme2, wyrd, moviecheck and the original feedme, to stay
-- under the free plan's 10-database limit. Every howler table, index and
-- trigger there carries the howler_ prefix (feedme2 already owns devices,
-- firmware_releases, login_qr_tokens and pending_pairings), and wrangler
-- tracks howler's migrations in its own howler_d1_migrations table
-- (wrangler.toml migrations_table).
--
-- This file recreates the schema that migrations/legacy/0000-0017 built in
-- howler-db, renamed, plus the 0011 icon seed. The legacy files stay for
-- history only: wrangler reads just the top level of migrations/, never
-- legacy/.
--
-- The data was copied once by scripts/legacy-db-import.mjs in the deploy
-- job (icons replaced by the live rows, homes written last so the
-- update_counter triggers keep the live counters), which records the copy
-- in howler_legacy_import.

CREATE TABLE howler_homes (
  id            TEXT PRIMARY KEY,
  display_name  TEXT NOT NULL,
  login         TEXT UNIQUE,
  pin_salt      TEXT,
  pin_hash      TEXT,
  tz            TEXT NOT NULL DEFAULT 'UTC',
  avatar_id     TEXT,
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  is_deleted    INTEGER NOT NULL DEFAULT 0
, update_counter INTEGER NOT NULL DEFAULT 0);

CREATE TABLE howler_users (
  id            TEXT PRIMARY KEY,
  home_id       TEXT NOT NULL REFERENCES howler_homes(id),
  display_name  TEXT NOT NULL,
  login         TEXT UNIQUE,
  pin_salt      TEXT,
  pin_hash      TEXT,
  avatar_id     TEXT,
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  is_deleted    INTEGER NOT NULL DEFAULT 0
, bg_color TEXT, is_admin INTEGER NOT NULL DEFAULT 0);

CREATE TABLE howler_labels (
  id            TEXT PRIMARY KEY,
  home_id       TEXT NOT NULL REFERENCES howler_homes(id),
  display_name  TEXT NOT NULL,
  color         TEXT,
  system        INTEGER NOT NULL DEFAULT 0,
  sort_order    INTEGER NOT NULL DEFAULT 0,
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  is_deleted    INTEGER NOT NULL DEFAULT 0
, icon TEXT, avatar_id TEXT);

CREATE TABLE howler_task_results (
  id              TEXT PRIMARY KEY,
  home_id         TEXT NOT NULL REFERENCES howler_homes(id),
  display_name    TEXT NOT NULL,
  unit_name       TEXT NOT NULL,
  min_value       REAL,
  max_value       REAL,
  step            REAL NOT NULL DEFAULT 1,
  default_value   REAL,
  use_last_value  INTEGER NOT NULL DEFAULT 1,
  system          INTEGER NOT NULL DEFAULT 0,
  sort_order      INTEGER NOT NULL DEFAULT 0,
  created_at      INTEGER NOT NULL,
  updated_at      INTEGER NOT NULL,
  is_deleted      INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE howler_tasks (
  id              TEXT PRIMARY KEY,
  home_id         TEXT NOT NULL REFERENCES howler_homes(id),
  creator_user_id TEXT REFERENCES howler_users(id),
  title           TEXT NOT NULL,
  description     TEXT,
  priority        INTEGER NOT NULL DEFAULT 1,
  kind            TEXT NOT NULL CHECK (kind IN ('DAILY','PERIODIC','ONESHOT')),
  deadline_hint   INTEGER,
  avatar_id       TEXT,
  label_id        TEXT REFERENCES howler_labels(id),
  result_type_id  TEXT REFERENCES howler_task_results(id),
  is_private      INTEGER NOT NULL DEFAULT 0,
  active          INTEGER NOT NULL DEFAULT 1,
  created_at      INTEGER NOT NULL,
  updated_at      INTEGER NOT NULL,
  is_deleted      INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE howler_task_assignments (
  task_id     TEXT NOT NULL REFERENCES howler_tasks(id),
  user_id     TEXT NOT NULL REFERENCES howler_users(id),
  created_at  INTEGER NOT NULL,
  PRIMARY KEY (task_id, user_id)
);

CREATE TABLE howler_schedules (
  id            TEXT PRIMARY KEY,
  task_id       TEXT NOT NULL REFERENCES howler_tasks(id),
  template_id   TEXT,
  rule_json     TEXT NOT NULL,
  tz            TEXT NOT NULL,
  next_fire_at  INTEGER,
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  is_deleted    INTEGER NOT NULL DEFAULT 0
, rule_modified_at INTEGER NOT NULL DEFAULT 0);

CREATE TABLE howler_occurrences (
  id                 TEXT PRIMARY KEY,
  task_id            TEXT NOT NULL REFERENCES howler_tasks(id),
  due_at             INTEGER NOT NULL,
  fired_at           INTEGER,
  acked_at           INTEGER,
  status             TEXT NOT NULL DEFAULT 'PENDING'
                     CHECK (status IN ('PENDING','ACKED','SKIPPED','MISSED')),
  acked_by_user_id   TEXT REFERENCES howler_users(id),
  acked_by_device_id TEXT,
  execution_id       TEXT,
  idempotency_key    TEXT UNIQUE,
  created_at         INTEGER NOT NULL,
  updated_at         INTEGER NOT NULL,
  is_deleted         INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE howler_task_executions (
  id              TEXT PRIMARY KEY,
  home_id         TEXT NOT NULL REFERENCES howler_homes(id),
  task_id         TEXT NOT NULL REFERENCES howler_tasks(id),
  occurrence_id   TEXT,
  user_id         TEXT REFERENCES howler_users(id),
  device_id       TEXT,
  label_id        TEXT,
  result_type_id  TEXT,
  result_value    REAL,
  result_unit     TEXT,
  notes           TEXT,
  ts              INTEGER NOT NULL
);

CREATE TABLE howler_devices (
  id           TEXT PRIMARY KEY,
  home_id      TEXT NOT NULL REFERENCES howler_homes(id),
  serial       TEXT NOT NULL,
  fw_version   TEXT,
  hw_model     TEXT NOT NULL,
  tz           TEXT,
  last_seen_at INTEGER,
  created_at   INTEGER NOT NULL,
  updated_at   INTEGER NOT NULL,
  is_deleted   INTEGER NOT NULL DEFAULT 0
, name TEXT);

CREATE TABLE howler_pending_pairings (
  device_id     TEXT PRIMARY KEY,
  pair_code     TEXT NOT NULL,
  serial        TEXT,
  hw_model      TEXT,
  requested_at  INTEGER NOT NULL,
  expires_at    INTEGER NOT NULL,
  cancelled_at  INTEGER,
  confirmed_at  INTEGER,
  home_id       TEXT,
  device_token  TEXT
);

CREATE TABLE howler_login_qr_tokens (
  token         TEXT PRIMARY KEY,
  device_id     TEXT NOT NULL,
  home_id       TEXT NOT NULL,
  created_at    INTEGER NOT NULL,
  expires_at    INTEGER NOT NULL,
  consumed_at   INTEGER
);

CREATE TABLE howler_auth_logs (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  home_id       TEXT,
  user_id       TEXT,
  ts            INTEGER NOT NULL,
  kind          TEXT NOT NULL,
  identifier    TEXT,
  result        TEXT NOT NULL,
  error_message TEXT,
  duration_ms   INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE howler_device_outbox (
  id            TEXT PRIMARY KEY,
  device_id     TEXT NOT NULL REFERENCES howler_devices(id),
  payload_json  TEXT NOT NULL,
  created_at    INTEGER NOT NULL,
  delivered_at  INTEGER
);

CREATE TABLE howler_schedule_templates (
  id            TEXT PRIMARY KEY,
  home_id       TEXT REFERENCES howler_homes(id),
  display_name  TEXT NOT NULL,
  description   TEXT,
  rule_json     TEXT NOT NULL,
  system        INTEGER NOT NULL DEFAULT 0,
  sort_order    INTEGER NOT NULL DEFAULT 0,
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  is_deleted    INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE howler_avatars (
  id            TEXT PRIMARY KEY,
  home_id       TEXT NOT NULL REFERENCES howler_homes(id),
  r2_key        TEXT NOT NULL,
  content_type  TEXT NOT NULL,
  size_bytes    INTEGER NOT NULL,
  created_at    INTEGER NOT NULL,
  is_deleted    INTEGER NOT NULL DEFAULT 0
, bitmap_1bit BLOB, bitmap_1bit_hash TEXT, bitmap_1bit_format_version INTEGER);

CREATE TABLE howler_push_subscriptions (
  id           TEXT PRIMARY KEY,
  home_id      TEXT NOT NULL REFERENCES howler_homes(id),
  user_id      TEXT NOT NULL REFERENCES howler_users(id),
  endpoint     TEXT NOT NULL,
  p256dh       TEXT NOT NULL,
  auth_secret  TEXT NOT NULL,
  user_agent   TEXT,
  created_at   INTEGER NOT NULL,
  updated_at   INTEGER NOT NULL,
  is_deleted   INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE howler_icons (
  name           TEXT PRIMARY KEY,
  format_version INTEGER NOT NULL DEFAULT 1,
  width          INTEGER NOT NULL DEFAULT 24,
  height         INTEGER NOT NULL DEFAULT 24,
  bitmap         BLOB NOT NULL,
  content_hash   TEXT NOT NULL,
  updated_at     INTEGER NOT NULL
);

CREATE TABLE howler_firmware_releases (
  version       TEXT PRIMARY KEY,
  sha256        TEXT NOT NULL,
  r2_key        TEXT NOT NULL,
  size_bytes    INTEGER NOT NULL,
  rollout_rules TEXT,
  active        INTEGER NOT NULL DEFAULT 0,
  created_at    INTEGER NOT NULL,
  promoted_at   INTEGER,
  yanked_at     INTEGER
);

CREATE TABLE howler_task_device_assignments (
  task_id    TEXT NOT NULL,
  device_id  TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (task_id, device_id)
);

CREATE INDEX howler_homes_login_idx ON howler_homes(login);

CREATE INDEX howler_users_home_idx ON howler_users(home_id);

CREATE INDEX howler_labels_home_idx ON howler_labels(home_id);

CREATE INDEX howler_task_results_home_idx ON howler_task_results(home_id);

CREATE INDEX howler_tasks_home_idx    ON howler_tasks(home_id);

CREATE INDEX howler_tasks_label_idx   ON howler_tasks(label_id);

CREATE INDEX howler_tasks_updated_idx ON howler_tasks(updated_at);

CREATE INDEX howler_task_assignments_user_idx ON howler_task_assignments(user_id);

CREATE INDEX howler_schedules_next_fire_idx ON howler_schedules(next_fire_at);

CREATE INDEX howler_schedules_task_idx      ON howler_schedules(task_id);

CREATE INDEX howler_occ_due_idx         ON howler_occurrences(due_at);

CREATE INDEX howler_occ_task_status_idx ON howler_occurrences(task_id, status);

CREATE INDEX howler_task_executions_home_ts_idx     ON howler_task_executions(home_id, ts DESC);

CREATE INDEX howler_task_executions_occurrence_idx  ON howler_task_executions(occurrence_id);

CREATE INDEX howler_task_executions_task_ts_idx     ON howler_task_executions(task_id, ts DESC);

CREATE INDEX howler_devices_home_idx ON howler_devices(home_id);

CREATE INDEX howler_pending_pairings_expires_idx   ON howler_pending_pairings(expires_at);

CREATE INDEX howler_pending_pairings_pair_code_idx ON howler_pending_pairings(pair_code);

CREATE INDEX howler_login_qr_device_idx  ON howler_login_qr_tokens(device_id);

CREATE INDEX howler_login_qr_expires_idx ON howler_login_qr_tokens(expires_at);

CREATE INDEX howler_auth_logs_home_ts_idx ON howler_auth_logs(home_id, ts DESC);

CREATE INDEX howler_auth_logs_ts_idx      ON howler_auth_logs(ts DESC);

CREATE INDEX howler_outbox_dev_undelivered_idx ON howler_device_outbox(device_id, delivered_at);

CREATE INDEX howler_schedule_templates_home_idx ON howler_schedule_templates(home_id);

CREATE INDEX howler_avatars_home_idx ON howler_avatars(home_id);

CREATE UNIQUE INDEX howler_push_endpoint_idx ON howler_push_subscriptions(endpoint);

CREATE INDEX howler_push_user_idx ON howler_push_subscriptions(user_id);

CREATE INDEX howler_firmware_releases_active_version_idx
  ON howler_firmware_releases(active, version);

CREATE INDEX howler_task_device_assignments_device_idx
  ON howler_task_device_assignments(device_id);

CREATE TRIGGER howler_users_bump_counter_del
AFTER DELETE ON howler_users
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = OLD.home_id;
END;

CREATE TRIGGER howler_users_bump_counter_ins
AFTER INSERT ON howler_users
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_users_bump_counter_upd
AFTER UPDATE ON howler_users
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_labels_bump_counter_del
AFTER DELETE ON howler_labels
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = OLD.home_id;
END;

CREATE TRIGGER howler_labels_bump_counter_ins
AFTER INSERT ON howler_labels
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_labels_bump_counter_upd
AFTER UPDATE ON howler_labels
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_task_results_bump_counter_del
AFTER DELETE ON howler_task_results
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = OLD.home_id;
END;

CREATE TRIGGER howler_task_results_bump_counter_ins
AFTER INSERT ON howler_task_results
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_task_results_bump_counter_upd
AFTER UPDATE ON howler_task_results
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_tasks_bump_counter_del
AFTER DELETE ON howler_tasks
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = OLD.home_id;
END;

CREATE TRIGGER howler_tasks_bump_counter_ins
AFTER INSERT ON howler_tasks
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_tasks_bump_counter_upd
AFTER UPDATE ON howler_tasks
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_task_assignments_bump_counter_del
AFTER DELETE ON howler_task_assignments
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = (SELECT home_id FROM howler_tasks WHERE id = OLD.task_id);
END;

CREATE TRIGGER howler_task_assignments_bump_counter_ins
AFTER INSERT ON howler_task_assignments
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = (SELECT home_id FROM howler_tasks WHERE id = NEW.task_id);
END;

CREATE TRIGGER howler_schedules_bump_counter_del
AFTER DELETE ON howler_schedules
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = (SELECT home_id FROM howler_tasks WHERE id = OLD.task_id);
END;

CREATE TRIGGER howler_schedules_bump_counter_ins
AFTER INSERT ON howler_schedules
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = (SELECT home_id FROM howler_tasks WHERE id = NEW.task_id);
END;

CREATE TRIGGER howler_schedules_bump_counter_upd
AFTER UPDATE OF rule_modified_at, is_deleted ON howler_schedules
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = (SELECT home_id FROM howler_tasks WHERE id = NEW.task_id);
END;

CREATE TRIGGER howler_occurrences_bump_counter_del
AFTER DELETE ON howler_occurrences
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = (SELECT home_id FROM howler_tasks WHERE id = OLD.task_id);
END;

CREATE TRIGGER howler_occurrences_bump_counter_ins
AFTER INSERT ON howler_occurrences
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = (SELECT home_id FROM howler_tasks WHERE id = NEW.task_id);
END;

CREATE TRIGGER howler_occurrences_bump_counter_upd
AFTER UPDATE ON howler_occurrences
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = (SELECT home_id FROM howler_tasks WHERE id = NEW.task_id);
END;

CREATE TRIGGER howler_task_executions_bump_counter_ins
AFTER INSERT ON howler_task_executions
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_devices_bump_counter_ins
AFTER INSERT ON howler_devices
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_devices_bump_counter_name_upd
AFTER UPDATE OF name ON howler_devices
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_avatars_bump_counter_del
AFTER DELETE ON howler_avatars
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = OLD.home_id;
END;

CREATE TRIGGER howler_avatars_bump_counter_ins
AFTER INSERT ON howler_avatars
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_avatars_bump_counter_upd
AFTER UPDATE ON howler_avatars
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = NEW.home_id;
END;

CREATE TRIGGER howler_task_device_assignments_bump_counter_del
AFTER DELETE ON howler_task_device_assignments
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = (SELECT home_id FROM howler_tasks WHERE id = OLD.task_id);
END;

CREATE TRIGGER howler_task_device_assignments_bump_counter_ins
AFTER INSERT ON howler_task_device_assignments
BEGIN
  UPDATE howler_homes SET update_counter = update_counter + 1
  WHERE id = (SELECT home_id FROM howler_tasks WHERE id = NEW.task_id);
END;

-- Icon seed (was legacy/0011_seed_icons.sql; regenerate with npm run db:seed-icons).
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('paw', 1, 24, 24, X'000000000000000000000000003700007F8000CD8003FFF006F7F006C0F00380F0003C00007F0000C30001818001818001818001818000FF00000000000000000000000000000000', 'a6e6b7b6a7068f8ba9e8adcd1a90f4b60cb0efef', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('dog', 1, 24, 24, X'0000000000000000000000000000001C3C381FFFF80FC3F00DC3B00FC3F00300C00300C00366C00366C00300C00300C00300C00300C001FF8000FF00000000000000000000000000', '1247f38ab450cd7d711f7e618bda726af0c61d86', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('cat', 1, 24, 24, X'000000000000000000000000007E0001FF800781E00E00700C00300C00300E00700E00700E66700C66300C00300C00300C00300C003007FFE003FFC0000000000000000000000000', 'e8c9cf6e07eb47001ca5d290d15dc036bf54db25', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('broom', 1, 24, 24, X'000000000000000000000600000E00001D800039C00070E000F07001F03803E01803C60000CE0001B80001F00003C0000700000600000C0000180000180000000000000000000000', '82d2189a2d47863e686f36916bf822cd510a2db3', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('home', 1, 24, 24, X'000000000000000000001800003C00007E0000E3000181800300E00E00701E00781E007806006006006006006006006006006006006007FFE007FFE0000000000000000000000000', '4fd597c5a09a5365ca3b652ee4590c448e40789d', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('bowl', 1, 24, 24, X'000000000000000000000000000000000000003C00007E0000C30000C3000000001FFFF81FFFF80800100C00300C003004002006006006006003FFC001FF80000000000000000000', 'c36a6d9ca173bbcdfc34ae111d0b6a8254b5fc89', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('heart', 1, 24, 24, X'00000000000000000000000001E78003FFC00618600C00300C00300C00300C00300400200600600600600300C001818000C300006600003C00001800000000000000000000000000', '299d67e53adcf1b6d67c261874d9d218c34eb040', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('sparkle', 1, 24, 24, X'0000000000000000000018000018000018000018000018000018000018000018001FE7F81FE7F8001800001800001800001800001800001800001800001800000000000000000000', 'da16c1a83e655494dc74291e110dfecda4e49701', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('star', 1, 24, 24, X'000000000000000000001800001800003C00003C0000660001E7801FC3F80C00300E00700700E00381C0018180018180011880037EC003E7C00381C0000000000000000000000000', 'd2a93f4e9dc5908ba005601ce19981c35b354d6d', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('plant', 1, 24, 24, X'0000000000000000000000000000000000000000000381C003E7C0037EC001BD8001DB8000FF00003C0000180000180000180000180000180001FF8001FF80000000000000000000', 'f17f7e5babdc882373cfd3d904b55345dc9b660f', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('flame', 1, 24, 24, X'00000000000000000000000000000000000000C60000E70000F78000DD80019CC00198C00300600200600600600600600600600200400300C001818000FF00003C00000000000000', '9cd5f95afb930ea80330148ba66eb23aca1e6c32', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('bell', 1, 24, 24, X'000000000000000000000000003C0000FF0001C3800300C00300C00600600600600600600600600600600600600600600600600FFFF00FFFF0006600006600003C00001800000000', '1cc8c27c3339c77e84a96b7da38e36f76e521a83', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('briefcase', 1, 24, 24, X'000000000000000000000000007E0000C3000FFFF01FFFF81000081000081000081FFFF81FFFF81000081000081000081000081000081FFFF80FFFF0000000000000000000000000', '33053708b03057ac86d91e8a27990365886126ed', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('book', 1, 24, 24, X'0000000000000000000000000FFFF00FFFF00C3C300C3C300C3C300C3C300C3C300C3C300C3C300C3C300C3C300C3C300C3C300FFFF00FFFF0003C00003C00000000000000000000', '8140b250a842335265311638ce946ea678985466', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('run', 1, 24, 24, X'000000000000000000000780000780000780000780000000000600000600018C0003EC000E78000C1800001800001C00003F0000330000618000618000C0C000C0C0000000000000', 'e414403face38bec18006adf1ec28b8e64948f93', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('pill', 1, 24, 24, X'0000000000000000000000000000000000C00003F0000FB0003F9800771801CE18079C700E39E018738018EE0019FC000DF0000FC000030000000000000000000000000000000000', '124860c188f3e6459cda22a393ada3799b9d299e', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('tooth', 1, 24, 24, X'00000000000000000003C3C007E7E00C3C301800181800181800181800181800180C00300C0030061860063C600224400366C003C3C001C380000000000000000000000000000000', 'c1a7106fd53b27da5efc49f6d4a3420a115ce415', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('clock', 1, 24, 24, X'000000000000000000003C0001FF800381C00600600C18300C1830081810181818181818181C181807180803100C00300C00300600600381C001FF80003C00000000000000000000', '7d9fbe2710e7aae3113d93368d3c14fb452b6a9d', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('calendar', 1, 24, 24, X'00000000000000000000C30000C3000FFFF018C31818C3181800181FFFF81FFFF81800181800181800181800181800181800181800181800180FFFF0000000000000000000000000', '99457624e39943aafc8466940cf6a648d9af823f', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;
INSERT INTO howler_icons (name, format_version, width, height, bitmap, content_hash, updated_at)
VALUES ('check', 1, 24, 24, X'0000000000000000000000000000000000000000000000300000600000C00001800003000C0600060C0003180001B00000E000004000000000000000000000000000000000000000', '8e4b363868f4fd41d91b3ef02b8a60358fd4f229', 1778232998)
ON CONFLICT(name) DO UPDATE SET
  format_version = excluded.format_version,
  width          = excluded.width,
  height         = excluded.height,
  bitmap         = excluded.bitmap,
  content_hash   = excluded.content_hash,
  updated_at     = excluded.updated_at;

-- One row once the data from howler-db has been copied in: the import
-- step skips when it finds it, so redeploys never copy twice.
CREATE TABLE howler_legacy_import (
  source      TEXT    PRIMARY KEY,
  imported_at INTEGER NOT NULL,
  row_counts  TEXT    NOT NULL
);
