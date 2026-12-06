/**
 * db.js — SQLite database initialisation and query helpers.
 *
 * Uses built-in node:sqlite (DatabaseSync) which is natively supported
 * on Node 22+ and Node 26 without external native compilation dependencies.
 */

import { DatabaseSync } from 'node:sqlite';
import { mkdirSync } from 'fs';
import { dirname } from 'path';
import { config } from './config.js';

// Ensure data/ directory exists.
mkdirSync(dirname(config.dbPath), { recursive: true });

const db = new DatabaseSync(config.dbPath);

// Enable WAL for better concurrent read performance.
db.exec('PRAGMA journal_mode = WAL;');
db.exec('PRAGMA foreign_keys = ON;');

// ── Schema ──────────────────────────────────────────────────────────────────

db.exec(`
  CREATE TABLE IF NOT EXISTS jobs (
    id                  TEXT PRIMARY KEY,
    type                TEXT NOT NULL,
    url                 TEXT NOT NULL,
    name                TEXT NOT NULL,
    state               TEXT NOT NULL,
    stage               TEXT,
    progress_hint       TEXT,
    progress_percent    REAL,
    progress_completed  INTEGER DEFAULT 0,
    progress_total      INTEGER,
    eta_seconds         INTEGER,
    speed_text          TEXT,
    exit_code           INTEGER,
    stdout_tail         TEXT,
    stderr_tail         TEXT,
    created_at          TEXT NOT NULL,
    updated_at          TEXT NOT NULL,
    started_at          TEXT,
    finished_at         TEXT,
    navidrome_verified  INTEGER DEFAULT 0,
    navidrome_checked_at TEXT,
    navidrome_matches   INTEGER DEFAULT 0
  );

  CREATE TABLE IF NOT EXISTS job_tracks (
    id       INTEGER PRIMARY KEY AUTOINCREMENT,
    job_id   TEXT NOT NULL,
    title    TEXT NOT NULL,
    artist   TEXT NOT NULL,
    album    TEXT NOT NULL,
    path     TEXT NOT NULL,
    FOREIGN KEY(job_id) REFERENCES jobs(id) ON DELETE CASCADE
  );
`);

// ── Migrations ───────────────────────────────────────────────────────────────

function columnExists(table, column) {
  const rows = db.prepare(`PRAGMA table_info(${table})`).all();
  return rows.some((row) => row.name === column);
}

// Per-import destination (server-side id → path map); safe to re-run.
if (!columnExists('jobs', 'destination_id')) {
  db.exec('ALTER TABLE jobs ADD COLUMN destination_id TEXT');
}
if (!columnExists('jobs', 'destination_path')) {
  db.exec('ALTER TABLE jobs ADD COLUMN destination_path TEXT');
}

// Live download progress (percent, songs done/total, ETA, throughput).
if (!columnExists('jobs', 'progress_percent')) {
  db.exec('ALTER TABLE jobs ADD COLUMN progress_percent REAL');
}
if (!columnExists('jobs', 'progress_completed')) {
  db.exec('ALTER TABLE jobs ADD COLUMN progress_completed INTEGER DEFAULT 0');
}
if (!columnExists('jobs', 'progress_total')) {
  db.exec('ALTER TABLE jobs ADD COLUMN progress_total INTEGER');
}
if (!columnExists('jobs', 'eta_seconds')) {
  db.exec('ALTER TABLE jobs ADD COLUMN eta_seconds INTEGER');
}
if (!columnExists('jobs', 'speed_text')) {
  db.exec('ALTER TABLE jobs ADD COLUMN speed_text TEXT');
}
if (!columnExists('jobs', 'owner_user_id')) {
  db.exec('ALTER TABLE jobs ADD COLUMN owner_user_id TEXT');
}
if (!columnExists('jobs', 'artist_name')) {
  db.exec('ALTER TABLE jobs ADD COLUMN artist_name TEXT');
}
if (!columnExists('jobs', 'artwork_url')) {
  db.exec('ALTER TABLE jobs ADD COLUMN artwork_url TEXT');
}
db.exec('CREATE INDEX IF NOT EXISTS idx_jobs_owner ON jobs(owner_user_id, created_at DESC);');

// ── Auth tables (users & sessions) ───────────────────────────────────────────

db.exec(`
  CREATE TABLE IF NOT EXISTS users (
    id                     TEXT PRIMARY KEY,
    username               TEXT NOT NULL UNIQUE,
    display_name           TEXT NOT NULL,
    password_hash          TEXT NOT NULL,
    default_destination_id TEXT,
    role                   TEXT NOT NULL DEFAULT 'user',
    avatar_data            BLOB,
    avatar_mime            TEXT,
    avatar_updated_at      TEXT,
    created_at             TEXT NOT NULL,
    updated_at             TEXT NOT NULL
  );

  CREATE TABLE IF NOT EXISTS sessions (
    token_hash   TEXT PRIMARY KEY,
    user_id      TEXT NOT NULL,
    created_at   TEXT NOT NULL,
    last_used_at TEXT NOT NULL,
    expires_at   TEXT NOT NULL,
    FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
  );

  CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id);
`);

if (!columnExists('users', 'avatar_data')) {
  db.exec('ALTER TABLE users ADD COLUMN avatar_data BLOB');
}
if (!columnExists('users', 'avatar_mime')) {
  db.exec('ALTER TABLE users ADD COLUMN avatar_mime TEXT');
}
if (!columnExists('users', 'avatar_updated_at')) {
  db.exec('ALTER TABLE users ADD COLUMN avatar_updated_at TEXT');
}

// ── Monitor tables ────────────────────────────────────────────────────────────

function tableExists(tableName) {
  const row = db.prepare(
    `SELECT name FROM sqlite_master WHERE type='table' AND name=?`
  ).get(tableName);
  return !!row;
}

if (!tableExists('monitor_settings')) {
  db.exec(`
    CREATE TABLE monitor_settings (
      id                      INTEGER PRIMARY KEY DEFAULT 1,
      top10_enabled           INTEGER NOT NULL DEFAULT 0,
      manual_enabled          INTEGER NOT NULL DEFAULT 0,
      check_interval_minutes  INTEGER NOT NULL DEFAULT 360,
      last_check_at           TEXT,
      next_check_at           TEXT,
      storefront              TEXT NOT NULL DEFAULT 'us',
      created_at              TEXT NOT NULL,
      updated_at              TEXT NOT NULL
    )
  `);
  db.prepare(`
    INSERT INTO monitor_settings (top10_enabled, manual_enabled, check_interval_minutes, created_at, updated_at)
    VALUES (0, 0, 360, ?, ?)
  `).run(new Date().toISOString(), new Date().toISOString());
}

if (!tableExists('monitor_artists')) {
  db.exec(`
    CREATE TABLE monitor_artists (
      id                        TEXT PRIMARY KEY,
      name                      TEXT NOT NULL,
      source                    TEXT NOT NULL CHECK(source IN ('auto','manual')),
      rank                      INTEGER,
      scrobble_count            INTEGER DEFAULT 0,
      apple_music_id            TEXT,
      apple_music_name          TEXT,
      apple_music_confidence    REAL DEFAULT 0,
      apple_music_resolved_at   TEXT,
      enabled                   INTEGER NOT NULL DEFAULT 1,
      added_at                  TEXT NOT NULL,
      updated_at                TEXT NOT NULL
    )
  `);
}

if (!tableExists('monitor_catalog_snapshots')) {
  db.exec(`
    CREATE TABLE monitor_catalog_snapshots (
      id              TEXT PRIMARY KEY,
      artist_id       TEXT NOT NULL,
      check_id        TEXT,
      snapshot_json   TEXT NOT NULL,
      album_count     INTEGER DEFAULT 0,
      track_count_total INTEGER DEFAULT 0,
      captured_at     TEXT NOT NULL,
      FOREIGN KEY(artist_id) REFERENCES monitor_artists(id)
    )
  `);
}

if (!tableExists('monitor_detected_releases')) {
  db.exec(`
    CREATE TABLE monitor_detected_releases (
      id                TEXT PRIMARY KEY,
      artist_id         TEXT NOT NULL,
      artist_name       TEXT NOT NULL,
      check_id          TEXT,
      change_type       TEXT NOT NULL,
      album_id          TEXT NOT NULL,
      album_name        TEXT NOT NULL,
      album_artwork_url TEXT,
      album_release_date TEXT,
      album_track_count INTEGER,
      change_detail     TEXT,
      change_hash       TEXT,
      apple_music_url   TEXT,
      detected_at       TEXT NOT NULL,
      seen              INTEGER NOT NULL DEFAULT 0,
      dismissed         INTEGER NOT NULL DEFAULT 0,
      FOREIGN KEY(artist_id) REFERENCES monitor_artists(id)
    )
  `);
  db.exec(`
    CREATE UNIQUE INDEX IF NOT EXISTS idx_monitor_detected_unique
    ON monitor_detected_releases(artist_id, album_id, change_type, change_hash)
  `);
}

if (!tableExists('monitor_check_log')) {
  db.exec(`
    CREATE TABLE monitor_check_log (
      id                TEXT PRIMARY KEY,
      started_at        TEXT NOT NULL,
      finished_at       TEXT,
      status            TEXT NOT NULL DEFAULT 'running',
      artists_checked   INTEGER DEFAULT 0,
      releases_detected INTEGER DEFAULT 0,
      error_message     TEXT
    )
  `);
}

// ── Prepared statements ──────────────────────────────────────────────────────

const stmts = {
  insertJob: db.prepare(`
    INSERT INTO jobs (id, type, url, name, artist_name, artwork_url, state, stage, progress_hint,
                      destination_id, destination_path, owner_user_id, created_at, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `),

  updateJob: db.prepare(`
    UPDATE jobs SET
      name              = ?,
      artist_name       = ?,
      artwork_url       = ?,
      state             = ?,
      stage             = ?,
      progress_hint     = ?,
      progress_percent  = ?,
      progress_completed = ?,
      progress_total    = ?,
      eta_seconds       = ?,
      speed_text        = ?,
      exit_code         = ?,
      stdout_tail       = ?,
      stderr_tail       = ?,
      started_at        = ?,
      finished_at       = ?,
      navidrome_verified  = ?,
      navidrome_checked_at = ?,
      navidrome_matches   = ?,
      updated_at        = ?
    WHERE id = ?
  `),

  getJob: db.prepare(`SELECT * FROM jobs WHERE id = ?`),

  getJobByUrl: db.prepare(`
    SELECT * FROM jobs
    WHERE url = ?
      AND (? IS NULL OR owner_user_id = ?)
      AND state IN ('queued', 'resolving', 'downloading', 'processing',
                    'waiting_for_navidrome', 'verifying')
    LIMIT 1
  `),

  listJobsAll: db.prepare(`
    SELECT j.*, COUNT(t.id) AS added_tracks_count
    FROM jobs j
    LEFT JOIN job_tracks t ON t.job_id = j.id
    WHERE (? IS NULL OR j.owner_user_id = ?)
    GROUP BY j.id
    ORDER BY j.created_at DESC
    LIMIT ?
  `),

  listJobsActive: db.prepare(`
    SELECT j.*, COUNT(t.id) AS added_tracks_count
    FROM jobs j
    LEFT JOIN job_tracks t ON t.job_id = j.id
    WHERE (? IS NULL OR j.owner_user_id = ?)
      AND j.state IN ('queued','resolving','downloading','processing','waiting_for_navidrome','verifying')
    GROUP BY j.id
    ORDER BY j.created_at DESC
    LIMIT ?
  `),

  listJobsCompleted: db.prepare(`
    SELECT j.*, COUNT(t.id) AS added_tracks_count
    FROM jobs j
    LEFT JOIN job_tracks t ON t.job_id = j.id
    WHERE (? IS NULL OR j.owner_user_id = ?)
      AND j.state = 'completed'
    GROUP BY j.id
    ORDER BY j.created_at DESC
    LIMIT ?
  `),

  listJobsFailed: db.prepare(`
    SELECT j.*, COUNT(t.id) AS added_tracks_count
    FROM jobs j
    LEFT JOIN job_tracks t ON t.job_id = j.id
    WHERE (? IS NULL OR j.owner_user_id = ?)
      AND j.state IN ('failed','cancelled')
    GROUP BY j.id
    ORDER BY j.created_at DESC
    LIMIT ?
  `),

  insertTrack: db.prepare(`
    INSERT INTO job_tracks (job_id, title, artist, album, path)
    VALUES (?, ?, ?, ?, ?)
  `),

  getTracksForJob: db.prepare(`
    SELECT title, artist, album, path FROM job_tracks WHERE job_id = ?
  `),

  getActiveJobs: db.prepare(`
    SELECT * FROM jobs
    WHERE state IN ('queued','resolving','downloading','processing',
                    'waiting_for_navidrome','verifying')
  `),

  listJobLogRows: db.prepare(`
    SELECT id, owner_user_id, stdout_tail, stderr_tail, created_at, updated_at, started_at, finished_at
    FROM jobs
    WHERE (? IS NULL OR owner_user_id = ?)
    ORDER BY updated_at DESC
    LIMIT ?
  `),

  getJobLogRow: db.prepare(`
    SELECT id, owner_user_id, stdout_tail, stderr_tail, created_at, updated_at, started_at, finished_at
    FROM jobs
    WHERE id = ?
  `),

  deleteFinishedJobs: db.prepare(`
    DELETE FROM jobs
    WHERE (? IS NULL OR owner_user_id = ?)
      AND state IN ('completed', 'cancelled')
  `),

  deleteJobById: db.prepare(`
    DELETE FROM jobs
    WHERE id = ?
      AND (? IS NULL OR owner_user_id = ?)
      AND state IN ('completed', 'failed', 'cancelled')
  `),
};

// ── Public API ───────────────────────────────────────────────────────────────

/** Insert a new job row. */
export function insertJob(job) {
  stmts.insertJob.run(
    job.id,
    job.type,
    job.url,
    job.name,
    job.artist_name ?? null,
    job.artwork_url ?? null,
    job.state,
    job.stage,
    job.progress_hint,
    job.destination_id ?? null,
    job.destination_path ?? null,
    job.owner_user_id ?? null,
    job.created_at,
    job.updated_at
  );
}

/** Update mutable job fields. */
export function updateJob(id, fields) {
  const existing = stmts.getJob.get(id);
  if (!existing) throw new Error(`Job ${id} not found`);

  stmts.updateJob.run(
    fields.name               ?? existing.name,
    fields.artist_name        ?? existing.artist_name,
    fields.artwork_url        ?? existing.artwork_url,
    fields.state              ?? existing.state,
    fields.stage              ?? existing.stage,
    fields.progress_hint      ?? existing.progress_hint,
    fields.progress_percent   ?? existing.progress_percent,
    fields.progress_completed ?? existing.progress_completed,
    fields.progress_total     ?? existing.progress_total,
    fields.eta_seconds        ?? existing.eta_seconds,
    fields.speed_text         ?? existing.speed_text,
    fields.exit_code          ?? existing.exit_code,
    fields.stdout_tail        ?? existing.stdout_tail,
    fields.stderr_tail        ?? existing.stderr_tail,
    fields.started_at         ?? existing.started_at,
    fields.finished_at        ?? existing.finished_at,
    fields.navidrome_verified ?? existing.navidrome_verified,
    fields.navidrome_checked_at ?? existing.navidrome_checked_at,
    fields.navidrome_matches  ?? existing.navidrome_matches,
    new Date().toISOString(),
    id
  );
}

/** Get a single job by ID, including its tracks. Returns null if not found or not owned. */
export function getJob(id, ownerUserId = null) {
  const row = stmts.getJob.get(id);
  if (!row) return null;
  if (ownerUserId != null && row.owner_user_id !== ownerUserId) return null;
  return hydrateJob(row);
}

/** Get an active job by Apple Music URL (scoped by owner when set). */
export function getActiveJobByUrl(url, ownerUserId = null) {
  const row = stmts.getJobByUrl.get(url, ownerUserId, ownerUserId);
  return row ? hydrateJob(row) : null;
}

/**
 * List jobs with optional status filter and optional owner scoping.
 * @param {'active'|'completed'|'failed'|'all'} filter
 * @param {number} limit
 * @param {string|null} ownerUserId
 */
export function listJobs(filter = 'all', limit = 50, ownerUserId = null) {
  let rows;
  if (filter === 'active') {
    rows = stmts.listJobsActive.all(ownerUserId, ownerUserId, limit);
  } else if (filter === 'completed') {
    rows = stmts.listJobsCompleted.all(ownerUserId, ownerUserId, limit);
  } else if (filter === 'failed') {
    rows = stmts.listJobsFailed.all(ownerUserId, ownerUserId, limit);
  } else {
    rows = stmts.listJobsAll.all(ownerUserId, ownerUserId, limit);
  }
  return rows.map(hydrateJobSummary);
}

/** Insert tracks for a completed job. */
export function insertTracks(jobId, tracks) {
  db.exec('BEGIN TRANSACTION;');
  try {
    for (const t of tracks) {
      stmts.insertTrack.run(jobId, t.title, t.artist, t.album, t.path);
    }
    db.exec('COMMIT;');
  } catch (err) {
    db.exec('ROLLBACK;');
    throw err;
  }
}

/**
 * Delete completed and cancelled jobs (and their tracks). Active and failed jobs are untouched.
 * When `ownerUserId` is supplied, only deletes that user's finished jobs.
 * @returns {number} number of jobs removed
 */
export function deleteFinishedJobs(ownerUserId = null) {
  const result = stmts.deleteFinishedJobs.run(ownerUserId, ownerUserId);
  return Number(result.changes ?? 0);
}

/**
 * Delete a single finished/failed/cancelled job by ID (scoped by owner when set).
 * @returns {number} number of jobs removed (0 or 1)
 */
export function deleteJobById(id, ownerUserId = null) {
  const result = stmts.deleteJobById.run(id, ownerUserId, ownerUserId);
  return Number(result.changes ?? 0);
}

/** Get all in-progress jobs (used at startup for restart recovery). */
export function getActiveJobs() {
  return stmts.getActiveJobs.all();
}

/** Latest N jobs with their captured amdl output (for GET /logs). */
export function listJobLogRows(limit = 500, ownerUserId = null) {
  return stmts.listJobLogRows.all(ownerUserId, ownerUserId, limit);
}

/** Single job's captured amdl output, or null if not found or owned by someone else. */
export function getJobLogRow(id, ownerUserId = null) {
  const row = stmts.getJobLogRow.get(id);
  if (!row) return null;
  if (ownerUserId != null && row.owner_user_id !== ownerUserId) return null;
  return row;
}

// ── User & Session DB API ────────────────────────────────────────────────────

function hydratePublicUser(row) {
  if (!row) return null;
  return {
    id: row.id,
    username: row.username,
    displayName: row.display_name,
    defaultDestinationId: row.default_destination_id ?? null,
    role: row.role || 'user',
    avatarUpdatedAt: row.avatar_updated_at ?? null,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

export function upsertUser({ id, username, displayName, passwordHash, defaultDestinationId = null, role = 'user' }) {
  const normUsername = String(username).trim().toLowerCase();
  const userId = String(id || normUsername).trim().toLowerCase();
  const now = new Date().toISOString();
  db.prepare(`
    INSERT INTO users (id, username, display_name, password_hash, default_destination_id, role, created_at, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      username               = excluded.username,
      display_name           = excluded.display_name,
      password_hash          = excluded.password_hash,
      default_destination_id = excluded.default_destination_id,
      role                   = excluded.role,
      updated_at             = excluded.updated_at
  `).run(userId, normUsername, displayName || normUsername, passwordHash, defaultDestinationId, role, now, now);
  return getUserById(userId);
}

export function getUserRowByUsername(username) {
  const norm = String(username || '').trim().toLowerCase();
  if (!norm) return null;
  return db.prepare('SELECT * FROM users WHERE lower(username) = ? LIMIT 1').get(norm) ?? null;
}

export function getUserRowById(id) {
  return db.prepare('SELECT * FROM users WHERE id = ? LIMIT 1').get(id) ?? null;
}

export function getUserById(id) {
  return hydratePublicUser(getUserRowById(id));
}

export function listUsers() {
  return db.prepare('SELECT * FROM users ORDER BY username ASC').all().map(hydratePublicUser);
}

export function updateUserPassword(id, passwordHash) {
  const now = new Date().toISOString();
  const result = db.prepare('UPDATE users SET password_hash = ?, updated_at = ? WHERE id = ?').run(passwordHash, now, id);
  return Number(result.changes ?? 0) > 0;
}

export function updateUserAvatar(id, avatarBuffer, mimeType) {
  const now = new Date().toISOString();
  db.prepare(
    'UPDATE users SET avatar_data = ?, avatar_mime = ?, avatar_updated_at = ?, updated_at = ? WHERE id = ?'
  ).run(avatarBuffer, mimeType, now, now, id);
  return getUserById(id);
}

export function clearUserAvatar(id) {
  const now = new Date().toISOString();
  db.prepare(
    'UPDATE users SET avatar_data = NULL, avatar_mime = NULL, avatar_updated_at = NULL, updated_at = ? WHERE id = ?'
  ).run(now, id);
  return getUserById(id);
}

export function getUserAvatar(id) {
  const row = db.prepare(
    'SELECT avatar_data, avatar_mime, avatar_updated_at FROM users WHERE id = ? LIMIT 1'
  ).get(id);
  if (!row || !row.avatar_data) return null;
  return {
    data: Buffer.from(row.avatar_data),
    mimeType: row.avatar_mime || 'image/jpeg',
    updatedAt: row.avatar_updated_at ?? null,
  };
}

export function deleteUserById(id) {
  const result = db.prepare('DELETE FROM users WHERE id = ?').run(id);
  return Number(result.changes ?? 0) > 0;
}

export function backfillUnownedJobsByDestination(userId, destinationId) {
  if (!userId || !destinationId) return 0;
  const result = db.prepare(
    'UPDATE jobs SET owner_user_id = ? WHERE owner_user_id IS NULL AND destination_id = ?'
  ).run(userId, destinationId);
  return Number(result.changes ?? 0);
}

export function createSession({ tokenHash, userId, expiresAt }) {
  const now = new Date().toISOString();
  db.prepare(`
    INSERT INTO sessions (token_hash, user_id, created_at, last_used_at, expires_at)
    VALUES (?, ?, ?, ?, ?)
  `).run(tokenHash, userId, now, now, expiresAt);
}

export function getSessionWithUser(tokenHash) {
  if (!tokenHash) return null;
  const now = new Date().toISOString();
  const row = db.prepare(`
    SELECT s.token_hash, s.expires_at,
           u.id AS u_id, u.username AS u_username, u.display_name AS u_display_name,
           u.default_destination_id AS u_default_destination_id, u.role AS u_role,
           u.avatar_updated_at AS u_avatar_updated_at,
           u.created_at AS u_created_at, u.updated_at AS u_updated_at
    FROM sessions s
    JOIN users u ON u.id = s.user_id
    WHERE s.token_hash = ? AND s.expires_at > ?
    LIMIT 1
  `).get(tokenHash, now);
  if (!row) return null;

  db.prepare('UPDATE sessions SET last_used_at = ? WHERE token_hash = ?').run(now, tokenHash);
  return {
    expiresAt: row.expires_at,
    user: {
      id: row.u_id,
      username: row.u_username,
      displayName: row.u_display_name,
      defaultDestinationId: row.u_default_destination_id ?? null,
      role: row.u_role || 'user',
      avatarUpdatedAt: row.u_avatar_updated_at ?? null,
      createdAt: row.u_created_at,
      updatedAt: row.u_updated_at,
    },
  };
}

export function deleteSession(tokenHash) {
  if (!tokenHash) return 0;
  const result = db.prepare('DELETE FROM sessions WHERE token_hash = ?').run(tokenHash);
  return Number(result.changes ?? 0);
}

export function deleteOtherSessionsForUser(userId, keepTokenHash) {
  const result = db.prepare(
    'DELETE FROM sessions WHERE user_id = ? AND token_hash != ?'
  ).run(userId, keepTokenHash || '');
  return Number(result.changes ?? 0);
}

// ── Monitor DB API ────────────────────────────────────────────────────────────

export function getMonitorSettings() {
  return db.prepare('SELECT * FROM monitor_settings WHERE id = 1').get();
}

export function updateMonitorSettings(fields) {
  const existing = getMonitorSettings();
  const now = new Date().toISOString();
  db.prepare(`
    UPDATE monitor_settings SET
      top10_enabled          = ?,
      manual_enabled         = ?,
      check_interval_minutes = ?,
      last_check_at          = ?,
      next_check_at          = ?,
      storefront             = ?,
      updated_at             = ?
    WHERE id = 1
  `).run(
    fields.top10_enabled          ?? existing.top10_enabled,
    fields.manual_enabled         ?? existing.manual_enabled,
    fields.check_interval_minutes ?? existing.check_interval_minutes,
    fields.last_check_at          ?? existing.last_check_at,
    fields.next_check_at          ?? existing.next_check_at,
    fields.storefront             ?? existing.storefront,
    now
  );
  return getMonitorSettings();
}

export function listMonitorArtists() {
  return db.prepare('SELECT * FROM monitor_artists ORDER BY rank ASC, added_at ASC').all();
}

export function getMonitorArtist(id) {
  return db.prepare('SELECT * FROM monitor_artists WHERE id = ?').get(id) ?? null;
}

export function getMonitorArtistByName(name) {
  return db.prepare('SELECT * FROM monitor_artists WHERE lower(name) = lower(?)').get(name) ?? null;
}

export function upsertMonitorArtist(artist) {
  const now = new Date().toISOString();
  db.prepare(`
    INSERT INTO monitor_artists
      (id, name, source, rank, scrobble_count, apple_music_id, apple_music_name,
       apple_music_confidence, apple_music_resolved_at, enabled, added_at, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      name                    = excluded.name,
      source                  = excluded.source,
      rank                    = excluded.rank,
      scrobble_count          = excluded.scrobble_count,
      apple_music_id          = COALESCE(excluded.apple_music_id, apple_music_id),
      apple_music_name        = COALESCE(excluded.apple_music_name, apple_music_name),
      apple_music_confidence  = COALESCE(excluded.apple_music_confidence, apple_music_confidence),
      apple_music_resolved_at = COALESCE(excluded.apple_music_resolved_at, apple_music_resolved_at),
      enabled                 = excluded.enabled,
      updated_at              = excluded.updated_at
  `).run(
    artist.id,
    artist.name,
    artist.source,
    artist.rank ?? null,
    artist.scrobble_count ?? 0,
    artist.apple_music_id ?? null,
    artist.apple_music_name ?? null,
    artist.apple_music_confidence ?? 0,
    artist.apple_music_resolved_at ?? null,
    artist.enabled ?? 1,
    artist.added_at ?? now,
    now
  );
}

export function updateMonitorArtistAppleId(id, appleMusicId, appleMusicName, confidence) {
  db.prepare(`
    UPDATE monitor_artists SET
      apple_music_id = ?, apple_music_name = ?,
      apple_music_confidence = ?, apple_music_resolved_at = ?, updated_at = ?
    WHERE id = ?
  `).run(appleMusicId, appleMusicName, confidence, new Date().toISOString(), new Date().toISOString(), id);
}

export function deleteMonitorArtist(id) {
  db.prepare('DELETE FROM monitor_artists WHERE id = ?').run(id);
}

export function removeAutoMonitorArtists() {
  db.prepare("DELETE FROM monitor_artists WHERE source = 'auto'").run();
}

export function getLatestSnapshot(artistId) {
  return db.prepare(
    'SELECT * FROM monitor_catalog_snapshots WHERE artist_id = ? ORDER BY captured_at DESC LIMIT 1'
  ).get(artistId) ?? null;
}

export function insertSnapshot(snapshot) {
  db.prepare(`
    INSERT INTO monitor_catalog_snapshots (id, artist_id, check_id, snapshot_json, album_count, track_count_total, captured_at)
    VALUES (?, ?, ?, ?, ?, ?, ?)
  `).run(
    snapshot.id,
    snapshot.artist_id,
    snapshot.check_id ?? null,
    snapshot.snapshot_json,
    snapshot.album_count ?? 0,
    snapshot.track_count_total ?? 0,
    snapshot.captured_at
  );
}

export function listDetectedReleases({ unseenOnly = false, dismissed = false, limit = 100 } = {}) {
  let where = dismissed ? '' : 'WHERE dismissed = 0';
  if (unseenOnly && !dismissed) where += ' AND seen = 0';
  else if (unseenOnly) where = 'WHERE seen = 0 AND dismissed = 0';
  return db.prepare(
    `SELECT * FROM monitor_detected_releases ${where} ORDER BY detected_at DESC LIMIT ?`
  ).all(limit);
}

export function insertDetectedRelease(release) {
  try {
    db.prepare(`
      INSERT INTO monitor_detected_releases
        (id, artist_id, artist_name, check_id, change_type, album_id, album_name,
         album_artwork_url, album_release_date, album_track_count,
         change_detail, change_hash, apple_music_url, detected_at, seen, dismissed)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 0)
    `).run(
      release.id,
      release.artist_id,
      release.artist_name,
      release.check_id ?? null,
      release.change_type,
      release.album_id,
      release.album_name,
      release.album_artwork_url ?? null,
      release.album_release_date ?? null,
      release.album_track_count ?? null,
      release.change_detail ?? null,
      release.change_hash ?? null,
      release.apple_music_url ?? null,
      release.detected_at
    );
    return true;
  } catch (err) {
    // Unique constraint violation = duplicate, silently skip
    if (err.message?.includes('UNIQUE')) return false;
    throw err;
  }
}

export function markReleaseSeen(id, seen = true) {
  db.prepare('UPDATE monitor_detected_releases SET seen = ? WHERE id = ?').run(seen ? 1 : 0, id);
}

export function markReleaseDismissed(id, dismissed = true) {
  db.prepare('UPDATE monitor_detected_releases SET dismissed = ? WHERE id = ?').run(dismissed ? 1 : 0, id);
}

export function insertCheckLog(log) {
  db.prepare(`
    INSERT INTO monitor_check_log (id, started_at, status)
    VALUES (?, ?, 'running')
  `).run(log.id, log.started_at);
}

export function updateCheckLog(id, fields) {
  db.prepare(`
    UPDATE monitor_check_log SET
      finished_at = ?, status = ?, artists_checked = ?, releases_detected = ?, error_message = ?
    WHERE id = ?
  `).run(
    fields.finished_at ?? null,
    fields.status ?? 'completed',
    fields.artists_checked ?? 0,
    fields.releases_detected ?? 0,
    fields.error_message ?? null,
    id
  );
}

export function getCheckLog(id) {
  return db.prepare('SELECT * FROM monitor_check_log WHERE id = ?').get(id) ?? null;
}

export function getLatestCheckLog() {
  return db.prepare('SELECT * FROM monitor_check_log ORDER BY started_at DESC LIMIT 1').get() ?? null;
}

// ── Hydration helpers ────────────────────────────────────────────────────────

/** Convert snake_case DB row → camelCase API shape (full detail). */
function hydrateJob(row) {
  const tracks = stmts.getTracksForJob.all(row.id);
  return {
    id:           row.id,
    type:         row.type,
    url:          row.url,
    name:         row.name,
    artistName:   row.artist_name ?? null,
    artworkUrl:   row.artwork_url ?? null,
    state:        row.state,
    stage:        row.stage,
    progressHint: row.progress_hint,
    progressPercent:   row.progress_percent ?? null,
    progressCompleted: row.progress_completed ?? 0,
    progressTotal:     row.progress_total ?? null,
    etaSeconds:        row.eta_seconds ?? null,
    speedText:         row.speed_text ?? null,
    exitCode:     row.exit_code,
    stdoutTail:   row.stdout_tail,
    stderrTail:   row.stderr_tail,
    destinationId:   row.destination_id,
    destinationPath: row.destination_path,
    ownerUserId:     row.owner_user_id ?? null,
    createdAt:    row.created_at,
    updatedAt:    row.updated_at,
    startedAt:    row.started_at,
    finishedAt:   row.finished_at,
    addedTracks:  tracks,
    navidrome: {
      verified:  !!row.navidrome_verified,
      checkedAt: row.navidrome_checked_at,
      matches:   row.navidrome_matches,
    },
  };
}

/** Convert snake_case DB row → camelCase API shape (list summary). */
function hydrateJobSummary(row) {
  const tracks = stmts.getTracksForJob.all(row.id);
  return {
    id:               row.id,
    type:             row.type,
    url:              row.url,
    name:             row.name,
    artistName:       row.artist_name ?? null,
    artworkUrl:       row.artwork_url ?? null,
    state:            row.state,
    stage:            row.stage,
    progressHint:     row.progress_hint,
    progressPercent:   row.progress_percent ?? null,
    progressCompleted: row.progress_completed ?? 0,
    progressTotal:     row.progress_total ?? null,
    etaSeconds:        row.eta_seconds ?? null,
    speedText:         row.speed_text ?? null,
    exitCode:         row.exit_code,
    stdoutTail:       row.stdout_tail,
    stderrTail:       row.stderr_tail,
    destinationId:    row.destination_id,
    destinationPath:  row.destination_path,
    ownerUserId:      row.owner_user_id ?? null,
    createdAt:        row.created_at,
    updatedAt:        row.updated_at,
    startedAt:        row.started_at,
    finishedAt:       row.finished_at,
    addedTracksCount: row.added_tracks_count ?? tracks.length,
    addedTracks:      tracks,
    navidrome: {
      verified:  !!row.navidrome_verified,
      checkedAt: row.navidrome_checked_at,
      matches:   row.navidrome_matches,
    },
  };
}
