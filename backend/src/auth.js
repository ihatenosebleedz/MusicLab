/**
 * auth.js — Bearer token + user session authentication middleware and routes.
 *
 * Accepts either:
 *   1. A per-user session token issued by `POST /auth/login` (`ml_sess_...`),
 *      which scopes `/jobs` and `/logs` to that user (`req.auth.userId`).
 *   2. The server's admin API token from `config.tokenFile`, which retains
 *      full administrative access (`req.auth.type === 'admin'`).
 */

import { Router } from 'express';
import { readFileSync, existsSync } from 'fs';
import { timingSafeEqual } from 'crypto';
import { config } from './config.js';
import {
  getUserRowByUsername,
  getUserRowById,
  createSession,
  getSessionWithUser,
  deleteSession,
  updateUserPassword,
  updateUserAvatar,
  clearUserAvatar,
  getUserAvatar,
  deleteOtherSessionsForUser
} from './db.js';
import {
  hashPassword,
  verifyPassword,
  sha256Hex,
  generateSessionToken
} from './passwords.js';

const SESSION_TTL_DAYS = 180;
const LOGIN_WINDOW_MS = 60_000;
const LOGIN_MAX_ATTEMPTS = 15;
const failedLoginBuckets = new Map();

/** Load the secret token from disk. Cached after first read. */
let _tokenBuf = null;

function getTokenBuf() {
  if (_tokenBuf) return _tokenBuf;
  if (!existsSync(config.tokenFile)) {
    return null;
  }
  const raw = readFileSync(config.tokenFile, 'utf8').trim();
  if (raw.length < 32) {
    throw new Error(`Token in ${config.tokenFile} is too short (min 32 chars).`);
  }
  _tokenBuf = Buffer.from(raw);
  return _tokenBuf;
}

/** Force reload of token (used in tests). */
export function resetTokenCache() {
  _tokenBuf = null;
}

/**
 * Best-effort access to the live secret, used only to redact it out of
 * log responses. Returns null when the token is unavailable.
 */
export function peekToken() {
  try {
    const buf = getTokenBuf();
    return buf ? buf.toString('utf8') : null;
  } catch {
    return null;
  }
}

function constantTimeEquals(expectedBuf, providedString) {
  const provided = Buffer.from(providedString);
  const maxLen = Math.max(expectedBuf.length, provided.length);
  const a = Buffer.alloc(maxLen);
  const b = Buffer.alloc(maxLen);
  expectedBuf.copy(a);
  provided.copy(b);
  return expectedBuf.length === provided.length && timingSafeEqual(a, b);
}

function recordFailedLogin(key) {
  const now = Date.now();
  const bucket = failedLoginBuckets.get(key);
  if (!bucket || now - bucket.windowStart > LOGIN_WINDOW_MS) {
    failedLoginBuckets.set(key, { count: 1, windowStart: now });
    return;
  }
  bucket.count += 1;
}

function isRateLimited(key) {
  const now = Date.now();
  const bucket = failedLoginBuckets.get(key);
  if (!bucket) return false;
  if (now - bucket.windowStart > LOGIN_WINDOW_MS) {
    failedLoginBuckets.delete(key);
    return false;
  }
  return bucket.count >= LOGIN_MAX_ATTEMPTS;
}

/**
 * Express middleware: accepts a valid per-user session token or server API token.
 * Attaches `req.auth = { type, userId, user, token, tokenHash }`.
 */
export function requireAuth(req, res, next) {
  const header = req.headers['authorization'] ?? '';
  const match  = header.match(/^Bearer\s+(.+)$/i);
  if (!match) {
    return res.status(401).json({
      error: { code: 'UNAUTHORIZED', message: 'Missing Authorization: Bearer <token> header.' }
    });
  }

  const rawToken = match[1].trim();
  if (!rawToken) {
    return res.status(401).json({
      error: { code: 'UNAUTHORIZED', message: 'Empty bearer token.' }
    });
  }

  // 1. Check user session tokens (scoped to that user).
  const tokenHash = sha256Hex(rawToken);
  const session = getSessionWithUser(tokenHash);
  if (session) {
    req.auth = {
      type: 'user',
      userId: session.user.id,
      user: session.user,
      token: rawToken,
      tokenHash,
    };
    return next();
  }

  // 2. Fallback to admin static token from token.secret.
  let tokenBuf;
  try {
    tokenBuf = getTokenBuf();
  } catch (err) {
    console.error('[auth] token load error:', err.message);
    return res.status(500).json({
      error: { code: 'SERVER_ERROR', message: 'Token configuration error.' }
    });
  }

  if (tokenBuf && constantTimeEquals(tokenBuf, rawToken)) {
    req.auth = {
      type: 'admin',
      userId: null,
      user: null,
      token: rawToken,
      tokenHash: null,
    };
    return next();
  }

  return res.status(401).json({
    error: { code: 'UNAUTHORIZED', message: 'Invalid or expired bearer token.' }
  });
}

// ── Auth Routes (/auth) ──────────────────────────────────────────────────────

export const authRouter = Router();

// POST /auth/login — Authenticate with username & password, receive session bearer token.
authRouter.post('/login', (req, res) => {
  const clientKey = req.ip || 'unknown';
  if (isRateLimited(clientKey)) {
    return res.status(429).json({
      error: { code: 'TOO_MANY_REQUESTS', message: 'Too many failed login attempts. Please wait a minute.' }
    });
  }

  const { username, password } = req.body || {};
  if (typeof username !== 'string' || !username.trim() || typeof password !== 'string' || !password.length) {
    return res.status(400).json({
      error: { code: 'INVALID_REQUEST', message: 'Username and password are required.' }
    });
  }

  const row = getUserRowByUsername(username);
  if (!row || !verifyPassword(password, row.password_hash)) {
    recordFailedLogin(clientKey);
    return res.status(401).json({
      error: { code: 'INVALID_CREDENTIALS', message: 'Invalid username or password.' }
    });
  }

  failedLoginBuckets.delete(clientKey);

  const sessionToken = generateSessionToken();
  const tokenHash = sha256Hex(sessionToken);
  const expiresAt = new Date(Date.now() + SESSION_TTL_DAYS * 86_400_000).toISOString();

  createSession({ tokenHash, userId: row.id, expiresAt });

  return res.json({
    token: sessionToken,
    expiresAt,
    user: {
      id: row.id,
      username: row.username,
      displayName: row.display_name,
      defaultDestinationId: row.default_destination_id ?? null,
      role: row.role || 'user',
      avatarUpdatedAt: row.avatar_updated_at ?? null,
    },
  });
});

// GET /auth/me — Verify current bearer token and return authenticated user profile.
authRouter.get('/me', requireAuth, (req, res) => {
  return res.json({
    authType: req.auth.type,
    user: req.auth.user,
  });
});

// POST /auth/logout — Invalidate the current session token.
authRouter.post('/logout', requireAuth, (req, res) => {
  if (req.auth.tokenHash) {
    deleteSession(req.auth.tokenHash);
  }
  return res.json({ ok: true });
});

// POST /auth/change-password — Update password for the currently signed-in user.
authRouter.post('/change-password', requireAuth, (req, res) => {
  if (!req.auth.userId) {
    return res.status(403).json({
      error: { code: 'FORBIDDEN', message: 'Only user sessions can change a user password.' }
    });
  }

  const { currentPassword, newPassword } = req.body || {};
  if (typeof currentPassword !== 'string' || typeof newPassword !== 'string') {
    return res.status(400).json({
      error: { code: 'INVALID_REQUEST', message: 'currentPassword and newPassword are required.' }
    });
  }

  if (newPassword.length < 4 || newPassword.length > 128) {
    return res.status(400).json({
      error: { code: 'WEAK_PASSWORD', message: 'New password must be between 4 and 128 characters.' }
    });
  }

  const userRow = getUserRowById(req.auth.userId);
  if (!userRow || !verifyPassword(currentPassword, userRow.password_hash)) {
    return res.status(401).json({
      error: { code: 'INVALID_CREDENTIALS', message: 'Current password is incorrect.' }
    });
  }

  const newHash = hashPassword(newPassword);
  updateUserPassword(req.auth.userId, newHash);
  deleteOtherSessionsForUser(req.auth.userId, req.auth.tokenHash);

  return res.json({ ok: true });
});

const ALLOWED_AVATAR_MIMES = new Set(['image/jpeg', 'image/png', 'image/webp']);
const MAX_AVATAR_BYTES = 2 * 1024 * 1024;

// POST /auth/avatar — Upload or replace the signed-in user's profile picture.
authRouter.post('/avatar', requireAuth, (req, res) => {
  if (!req.auth.userId) {
    return res.status(403).json({
      error: { code: 'FORBIDDEN', message: 'Only user sessions can upload a profile picture.' }
    });
  }

  const { mimeType = 'image/jpeg', dataBase64 } = req.body || {};
  if (typeof mimeType !== 'string' || !ALLOWED_AVATAR_MIMES.has(mimeType)) {
    return res.status(400).json({
      error: { code: 'INVALID_IMAGE_TYPE', message: 'Profile picture must be JPEG, PNG, or WebP.' }
    });
  }
  if (typeof dataBase64 !== 'string' || !dataBase64.trim()) {
    return res.status(400).json({
      error: { code: 'INVALID_REQUEST', message: 'dataBase64 image payload is required.' }
    });
  }

  const cleaned = dataBase64.replace(/^data:image\/[a-zA-Z0-9+.-]+;base64,/, '').trim();
  const buf = Buffer.from(cleaned, 'base64');
  if (buf.length === 0 || buf.length > MAX_AVATAR_BYTES) {
    return res.status(400).json({
      error: { code: 'IMAGE_TOO_LARGE', message: 'Profile picture must be non-empty and under 2 MB.' }
    });
  }

  const user = updateUserAvatar(req.auth.userId, buf, mimeType);
  return res.json({ user });
});

// DELETE /auth/avatar — Remove the signed-in user's profile picture.
authRouter.delete('/avatar', requireAuth, (req, res) => {
  if (!req.auth.userId) {
    return res.status(403).json({
      error: { code: 'FORBIDDEN', message: 'Only user sessions can remove a profile picture.' }
    });
  }
  const user = clearUserAvatar(req.auth.userId);
  return res.json({ user });
});

function serveAvatar(req, res, targetUserId) {
  const userId = String(targetUserId || '').trim().toLowerCase();
  if (!userId) {
    return res.status(404).json({
      error: { code: 'AVATAR_NOT_FOUND', message: 'Profile picture not found.' }
    });
  }
  const avatar = getUserAvatar(userId);
  if (!avatar) {
    return res.status(404).json({
      error: { code: 'AVATAR_NOT_FOUND', message: 'Profile picture not found.' }
    });
  }
  res.setHeader('Content-Type', avatar.mimeType);
  res.setHeader('Cache-Control', 'private, max-age=300');
  return res.send(avatar.data);
}

// GET /auth/avatar — Fetch signed-in user's profile picture bytes.
authRouter.get('/avatar', requireAuth, (req, res) => {
  return serveAvatar(req, res, req.auth.userId);
});

// GET /auth/avatar/:userId — Fetch a user's profile picture bytes.
authRouter.get('/avatar/:userId', requireAuth, (req, res) => {
  return serveAvatar(req, res, req.params.userId);
});
